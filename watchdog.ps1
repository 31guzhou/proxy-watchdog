#Requires -Version 5.1
<#
    Proxy Watchdog - 代理看门狗   (D:\all\1-vpn)
    ---------------------------------------------------------------
    本次升级 (v2):
      1. 关机/注销/关窗口: 只做毫秒级系统代理还原, 不再等待杀进程
      2. 所有权标记 proxy.owned: 下次启动自动识别"上次异常退出"并修复断网
      3. 还原逻辑改为"探测端口存活", 不再写死 12450/7897
      4. 测速拆两档: 每10秒延迟探测(几KB) + 每60秒吞吐测量(各64KB)
      5. 吞吐测量改为顺序执行 + 交替顺序, 避免互相抢带宽
      6. verge.yaml 改前备份、退出按字段还原、原子写入
      7. 异常退出后丢弃陈旧备份, 以当前真实值重建
    用法: 双击 "启动看门狗.cmd"
#>
param(
    [int]$RunSeconds = 0,          # >0: 自动运行N秒后退出(测试用)
    [switch]$ForceThroughputTest,  # 启动后立刻做一次吞吐测量与节点校验(测试用)
    [switch]$Setup,
    [switch]$RepairNetwork         # 修复模式: 只还原系统代理+清残留, 不启动任何东西(由 proxy-guard.ps1 调用)
)

$ErrorActionPreference = 'Stop'
$script:Root        = $PSScriptRoot
$script:Stop        = $false
$script:StartTime   = Get-Date
$script:LogFile     = Join-Path $script:Root ("logs\watchdog_{0}.log" -f (Get-Date -Format 'yyyyMMdd'))
$script:PidFile     = Join-Path $script:Root 'state\pids.txt'
$script:BackupFile  = Join-Path $script:Root 'state\sysproxy.backup'
$script:MarkerFile  = Join-Path $script:Root 'state\proxy.owned'
$script:StopFile    = Join-Path $script:Root 'state\STOP'
$script:ToolOwnedFile = Join-Path $script:Root 'state\toolproxy.owned'
$script:VergeBak    = Join-Path $script:Root 'state\verge.yaml.wdbackup'
$script:ClashSecretBak = Join-Path $script:Root 'state\clash.secret.bak'
$U8NoBom = New-Object System.Text.UTF8Encoding($false)

try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
try { $Host.UI.RawUI.WindowTitle = 'Proxy Watchdog | 中转 127.0.0.1:17890 | 按Q退出' } catch { }

New-Item -ItemType Directory -Force -Path (Join-Path $script:Root 'logs'), (Join-Path $script:Root 'state') | Out-Null

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = "[{0}] [{1,-5}] {2}" -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message
    $color = switch ($Level) {
        'EVT'   { 'Yellow' }
        'ERROR' { 'Red' }
        'WARN'  { 'DarkYellow' }
        'START' { 'Green' }
        'STOP'  { 'Green' }
        default { 'Gray' }
    }
    Write-Host $line -ForegroundColor $color
    try { [System.IO.File]::AppendAllText($script:LogFile, $line + "`r`n", $U8NoBom) } catch { }
}
function Write-Status {
    param([string]$Message)
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $Message
    Write-Host $line -ForegroundColor Cyan
    try { [System.IO.File]::AppendAllText($script:LogFile, $line + "`r`n", $U8NoBom) } catch { }
}

# ---------- 工具链代理: git / 环境变量 ----------
# 开着看门狗时让 git clone/fetch/push 和 pip/npm/curl 自动走中转; 退出时把自己加的撤掉.
# 所有权记在 state\toolproxy.owned, 每行 <kind>\t<名称>\t<原值>(原值空=原来没有, 还原时删掉).
# 定义在这里(而不是 Assert-SysProxy 旁边), 因为 -RepairNetwork 修复分支要先用到它.
function Add-ToolOwned {
    param([string]$Line)
    if ($null -eq $script:ToolOwnedSeen) {
        $script:ToolOwnedSeen = @{}
        try {
            if (Test-Path -LiteralPath $script:ToolOwnedFile) {
                foreach ($l in [System.IO.File]::ReadAllLines($script:ToolOwnedFile)) { if ($l) { $script:ToolOwnedSeen[$l] = 1 } }
            }
        } catch { }
    }
    if ($script:ToolOwnedSeen.ContainsKey($Line)) { return }
    $script:ToolOwnedSeen[$Line] = 1
    try { [System.IO.File]::AppendAllText($script:ToolOwnedFile, $Line + "`r`n", $U8NoBom) } catch { }
}

function Get-GitExe {
    $g = Get-Command git.exe -ErrorAction SilentlyContinue
    if ($g) { return [string]$g.Source }
    return ''
}

function Restore-ToolProxy {
    if (-not (Test-Path -LiteralPath $script:ToolOwnedFile)) { return 0 }
    $n = 0
    $gitExe = Get-GitExe
    foreach ($line in [System.IO.File]::ReadAllLines($script:ToolOwnedFile)) {
        $p = $line.Split([char]9, 3)
        if ($p.Length -lt 2) { continue }
        $old = if ($p.Length -ge 3) { [string]$p[2] } else { '' }
        try {
            if ($p[0] -eq 'git') {
                if (-not $gitExe) { continue }
                if ($old) { & $gitExe config --global --replace-all $p[1] $old 2>&1 | Out-Null }
                else { & $gitExe config --global --unset-all $p[1] 2>&1 | Out-Null }
                $n++
            } elseif ($p[0] -eq 'env') {
                if ($old) { [Environment]::SetEnvironmentVariable($p[1], $old, 'User') }
                else { [Environment]::SetEnvironmentVariable($p[1], $null, 'User') }
                $n++
            }
        } catch { }
    }
    Remove-Item -LiteralPath $script:ToolOwnedFile -Force -ErrorAction SilentlyContinue
    $script:ToolOwnedSeen = $null
    return $n
}

function Assert-ToolProxy {
    $tp = $null
    try { $tp = $script:Cfg.tool_proxy } catch { }
    if ($null -eq $tp -or -not [bool]$tp.enabled) { return }
    $relay = "http://127.0.0.1:$($script:RelayPort)"

    $hosts = @()
    try { if ($tp.git_hosts) { $hosts = @($tp.git_hosts) } } catch { }
    if ($hosts.Count -gt 0) {
        $gitExe = Get-GitExe
        if (-not $gitExe) {
            Write-Log '工具链代理: 未找到 git.exe, 跳过 git 配置' 'WARN'
        } else {
            $done = 0
            $changed = 0
            foreach ($h in $hosts) {
                if (-not $h) { continue }
                $key = "http.https://$h/.proxy"
                $cur = ''
                try {
                    $out = & $gitExe config --global --get $key 2>$null
                    if ($LASTEXITCODE -eq 0 -and $out) { $cur = ([string]($out -join "`n")).Trim() }
                } catch { }
                if ($cur -eq $relay) {
                    # 已经指向中转: 也记成自己的, 否则关了看门狗 git 会一直戳死端口
                    Add-ToolOwned ("git`t{0}`t" -f $key)
                    $done++
                    continue
                }
                try {
                    & $gitExe config --global --replace-all $key $relay 2>&1 | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "git config 退出码 $LASTEXITCODE" }
                    Add-ToolOwned ("git`t{0}`t{1}" -f $key, $cur)
                    $done++
                    $changed++
                } catch {
                    Write-Log ("工具链代理: 设置 $h 失败: " + $_.Exception.Message) 'WARN'
                }
            }
            # 只在真改过时打日志, 否则每轮巡检都会刷一行
            if ($changed -gt 0) { Write-Log ("git 代理已就位: $done 个域名 -> $relay") 'EVT' }
        }
    }

    if ([bool]$tp.env) {
        $envDone = 0
        foreach ($name in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY')) {
            $old = [Environment]::GetEnvironmentVariable($name, 'User')
            if ($old -eq $relay) { Add-ToolOwned ("env`t{0}`t" -f $name); $envDone++; continue }
            try {
                [Environment]::SetEnvironmentVariable($name, $relay, 'User')
                Add-ToolOwned ("env`t{0}`t{1}" -f $name, [string]$old)
                $envDone++
            } catch { Write-Log ("工具链代理: 写环境变量 $name 失败: " + $_.Exception.Message) 'WARN' }
        }
        # NO_PROXY 必须把国内服务(尤其 DeepSeek)排掉: 走了国外节点就是超时/失败,
        # 而不是"慢一点". 列表可配 no_proxy, 默认就给这几项.
        $npList = @('127.0.0.1', 'localhost', '::1', '.local', 'api.deepseek.com', '.deepseek.com', 'chat.z.ai', 'z.ai')
        try { if ($tp.no_proxy) { $npList = @($tp.no_proxy) } } catch { }
        $npVal = ($npList | Where-Object { $_ }) -join ','
        $np = [Environment]::GetEnvironmentVariable('NO_PROXY', 'User')
        if ($np -ne $npVal) {
            try {
                [Environment]::SetEnvironmentVariable('NO_PROXY', $npVal, 'User')
                Add-ToolOwned ("env`tNO_PROXY`t{0}" -f [string]$np)
                $envDone++
            } catch { }
        }
        if ($envDone -gt 0) { Write-Log ("环境变量已就位: HTTP_PROXY/HTTPS_PROXY/ALL_PROXY=$relay (只对之后新开的程序生效)") 'EVT' }
    }
}

function Rotate-Logs {
    try {
        if (Test-Path $script:LogFile) {
            $fi = Get-Item $script:LogFile
            if ($fi.Length -gt 5MB) {
                $bak = "$($script:LogFile).1"
                if (Test-Path $bak) { Remove-Item $bak -Force -ErrorAction SilentlyContinue }
                Move-Item -LiteralPath $script:LogFile -Destination $bak -Force
            }
        }
        Get-ChildItem (Join-Path $script:Root 'logs') -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-7) -and ($_.Name -match '^watchdog_.*\.log' -or $_.Name -match '^core_.*\.log') } |
            Remove-Item -Force -ErrorAction SilentlyContinue
        # 单个内核日志超过 5MB 就清掉(每次启动会重建)
        foreach ($f in @('core_clash.out.log', 'core_clash.err.log', 'core_sakura.out.log', 'core_sakura.err.log')) {
            $p = Join-Path (Join-Path $script:Root 'logs') $f
            if ((Test-Path $p) -and ((Get-Item $p).Length -gt 5MB)) { Remove-Item $p -Force -ErrorAction SilentlyContinue }
        }
    } catch { }
}

# 收紧缓存文件权限: 只保留当前用户, 去掉继承
function Protect-CacheFile {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return }
    try {
        $who = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        if (-not $who) { $who = "$env:USERDOMAIN\$env:USERNAME" }
        & icacls.exe $Path /inheritance:r /grant:r "${who}:(M)" 2>&1 | Out-Null
    } catch { }
}

Write-Log '================ 代理看门狗 v3.12 启动 ================' 'START'
Rotate-Logs

# ---------- 单实例互斥 ----------
$script:Mutex = New-Object System.Threading.Mutex($false, 'Local\ProxyWatchdog_1_vpn')
$got = $false
try { $got = $script:Mutex.WaitOne(0) }
catch [System.Threading.AbandonedMutexException] { $got = $true }
catch { $got = $false }
if (-not $got -and -not $Setup) { Write-Log '检测到另一个看门狗实例正在运行，本实例退出。' 'WARN'; exit 0 }

# ---------- C# 组件 ----------
if (-not ('WdRelay' -as [type])) {
    $cs = @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32;

public static class WdRelay
{
    static volatile int _backendPort;
    static TcpListener _listener;
    static volatile bool _running;
    static int _seq;
    static int _upFails;
    static int _classPortA = -1;   // clash 侧端口
    static int _classPortB = -1;   // sakura 侧端口
    static long _cUp, _cDown, _sUp, _sDown;
    static readonly ConcurrentDictionary<int, TcpClient> _live = new ConcurrentDictionary<int, TcpClient>();

    public static void Configure(int backendPort) { _backendPort = backendPort; }
    public static int BackendPort { get { return _backendPort; } }
    public static int LiveCount { get { return _live.Count; } }
    // 浏览器经中转到后端代理的连接失败次数: 这是"用户那里打不开网页"最直接的证据
    public static int UpstreamFails { get { return _upFails; } }

    // 本机流量记账: 按后端分侧累计 上行(客户端->代理) / 下行(代理->客户端) 字节数.
    // 记账点在搬运字节的地方, 所以统计的是"真的经过中转的字节", 不含直连流量.
    public static void SetKnownPorts(int clashPort, int sakuraPort) { _classPortA = clashPort; _classPortB = sakuraPort; }
    internal static int ClassOf(int port)
    {
        if (port == _classPortA) return 0;   // clash
        if (port == _classPortB) return 1;   // sakura
        return -1;
    }
    internal static void AddTraffic(int cls, bool upload, int n)
    {
        if (cls == 0) { if (upload) Interlocked.Add(ref _cUp, n); else Interlocked.Add(ref _cDown, n); }
        else if (cls == 1) { if (upload) Interlocked.Add(ref _sUp, n); else Interlocked.Add(ref _sDown, n); }
    }
    public static string Stats()
    {
        return Interlocked.Read(ref _cUp).ToString(CultureInfo.InvariantCulture) + "|"
             + Interlocked.Read(ref _cDown).ToString(CultureInfo.InvariantCulture) + "|"
             + Interlocked.Read(ref _sUp).ToString(CultureInfo.InvariantCulture) + "|"
             + Interlocked.Read(ref _sDown).ToString(CultureInfo.InvariantCulture);
    }

    public static void Start(int listenPort)
    {
        _listener = new TcpListener(IPAddress.Loopback, listenPort);
        _listener.Start();
        WdJob.NoInherit(_listener.Server.Handle);   // 监听句柄不可被子进程继承, 否则子进程存活会留下"幽灵端口"
        _running = true;
        Thread t = new Thread(AcceptLoop);
        t.IsBackground = true;
        t.Start();
    }

    static void AcceptLoop()
    {
        while (_running)
        {
            try
            {
                TcpClient c = _listener.AcceptTcpClient();
                WdJob.NoInherit(c.Client.Handle);
                int id = Interlocked.Increment(ref _seq);
                _live[id] = c;
                Thread p = new Thread(delegate() { Pipe(id, c); });
                p.IsBackground = true;
                p.Start();
            }
            catch
            {
                if (!_running) break;
                Thread.Sleep(50);
            }
        }
    }

    static void Pipe(int id, TcpClient client)
    {
        TcpClient up = null;
        try
        {
            int upPort = _backendPort;
            int cls = ClassOf(upPort);
            up = new TcpClient();
            try { up.Connect(IPAddress.Loopback, upPort); }
            catch { Interlocked.Increment(ref _upFails); throw; }
            NetworkStream a = client.GetStream();
            NetworkStream b = up.GetStream();
            Thread t1 = new Thread(delegate() { CopyOneWay(a, b, up, cls, true); });
            Thread t2 = new Thread(delegate() { CopyOneWay(b, a, client, cls, false); });
            t1.IsBackground = true; t2.IsBackground = true;
            t1.Start(); t2.Start();
            t1.Join(); t2.Join();
        }
        catch { }
        finally
        {
            try { client.Close(); } catch { }
            try { if (up != null) up.Close(); } catch { }
            TcpClient tmp;
            _live.TryRemove(id, out tmp);
        }
    }

    // 单向搬运 + 半关闭: 一端 EOF 只关闭"发送方向", 让另一端把剩余数据传完
    internal static void CopyOneWay(NetworkStream from, NetworkStream to, TcpClient toSide, int cls, bool upload)
    {
        byte[] buf = new byte[65536];
        try
        {
            while (true)
            {
                int n = from.Read(buf, 0, buf.Length);
                if (n <= 0) break;
                to.Write(buf, 0, n);
                to.Flush();
                AddTraffic(cls, upload, n);
            }
        }
        catch { }
        finally
        {
            try { toSide.Client.Shutdown(SocketShutdown.Send); } catch { }
        }
    }

    public static void Stop()
    {
        _running = false;
        try { if (_listener != null) _listener.Stop(); } catch { }
        foreach (KeyValuePair<int, TcpClient> kv in _live)
        {
            try { kv.Value.Close(); } catch { }
        }
        _live.Clear();
    }
}

// SOCKS5 中转: 客户端连 socks 端口, 内部用 HTTP CONNECT 转给后端代理
public static class WdSocks
{
    static TcpListener _listener;
    static volatile bool _running;
    static volatile int _backendPort;

    public static void Configure(int backendPort) { _backendPort = backendPort; }

    public static void Start(int listenPort)
    {
        _listener = new TcpListener(IPAddress.Loopback, listenPort);
        _listener.Start();
        WdJob.NoInherit(_listener.Server.Handle);   // 同上: 防止子进程继承监听句柄
        _running = true;
        Thread t = new Thread(Loop);
        t.IsBackground = true;
        t.Start();
    }

    static void Loop()
    {
        while (_running)
        {
            try
            {
                TcpClient c = _listener.AcceptTcpClient();
                WdJob.NoInherit(c.Client.Handle);
                Thread th = new Thread(delegate() { Handle(c); });
                th.IsBackground = true;
                th.Start();
            }
            catch
            {
                if (!_running) break;
                Thread.Sleep(50);
            }
        }
    }

    static byte[] ReadN(NetworkStream s, int n)
    {
        byte[] b = new byte[n];
        int got = 0;
        while (got < n)
        {
            int r = s.Read(b, got, n - got);
            if (r <= 0) throw new IOException("closed");
            got += r;
        }
        return b;
    }

    static void Handle(TcpClient c)
    {
        TcpClient up = null;
        try
        {
            NetworkStream s = c.GetStream();
            byte[] hdr = ReadN(s, 2);
            if (hdr[0] != 5) { c.Close(); return; }
            ReadN(s, hdr[1]);
            s.Write(new byte[] { 5, 0 }, 0, 2);
            s.Flush();

            byte[] req = ReadN(s, 4);
            if (req[0] != 5 || req[1] != 1)
            {
                s.Write(new byte[] { 5, 7, 0, 1, 0, 0, 0, 0, 0, 0 }, 0, 10);
                c.Close(); return;
            }

            string host;
            if (req[3] == 1) { host = new IPAddress(ReadN(s, 4)).ToString(); }
            else if (req[3] == 3) { int len = ReadN(s, 1)[0]; host = Encoding.ASCII.GetString(ReadN(s, len)); }
            else if (req[3] == 4) { host = new IPAddress(ReadN(s, 16)).ToString(); }
            else { c.Close(); return; }

            byte[] pb = ReadN(s, 2);
            int port = (pb[0] << 8) | pb[1];

            up = new TcpClient();
            int upPort = _backendPort;
            up.Connect(IPAddress.Loopback, upPort);
            int cls = WdRelay.ClassOf(upPort);
            NetworkStream us = up.GetStream();
            string creq = "CONNECT " + host + ":" + port.ToString(CultureInfo.InvariantCulture)
                        + " HTTP/1.1\r\nHost: " + host + ":" + port.ToString(CultureInfo.InvariantCulture)
                        + "\r\nProxy-Connection: keep-alive\r\n\r\n";
            byte[] cb = Encoding.ASCII.GetBytes(creq);
            us.Write(cb, 0, cb.Length);
            us.Flush();

            StringBuilder sb = new StringBuilder();
            bool ok = false;
            while (true)
            {
                int b = us.ReadByte();
                if (b < 0) break;
                sb.Append((char)b);
                if (sb.Length >= 4 && sb.ToString(sb.Length - 4, 4) == "\r\n\r\n")
                {
                    string resp = sb.ToString();
                    ok = resp.StartsWith("HTTP/1.1 200") || resp.StartsWith("HTTP/1.0 200");
                    break;
                }
                if (sb.Length > 8192) break;
            }
            if (!ok) { c.Close(); up.Close(); return; }

            s.Write(new byte[] { 5, 0, 0, 1, 0, 0, 0, 0, 0, 0 }, 0, 10);
            s.Flush();

            Thread t1 = new Thread(delegate() { WdRelay.CopyOneWay(s, us, up, cls, true); });
            Thread t2 = new Thread(delegate() { WdRelay.CopyOneWay(us, s, c, cls, false); });
            t1.IsBackground = true; t2.IsBackground = true;
            t1.Start(); t2.Start();
            t1.Join(); t2.Join();
        }
        catch { }
        finally
        {
            try { c.Close(); } catch { }
            try { if (up != null) up.Close(); } catch { }
        }
    }

    public static void Stop()
    {
        _running = false;
        try { if (_listener != null) _listener.Stop(); } catch { }
    }
}

// 窗口控制: 把指定进程的可见窗口隐藏, 让两个代理前端不弹出来
public static class WdWin
{
    delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll")]
    static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    public static int HideForPids(string pidList)
    {
        HashSet<uint> set = new HashSet<uint>();
        if (!string.IsNullOrEmpty(pidList))
        {
            foreach (string s in pidList.Split(','))
            {
                uint v;
                if (uint.TryParse(s.Trim(), out v) && v > 0) set.Add(v);
            }
        }
        if (set.Count == 0) return 0;
        int n = 0;
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (set.Contains(pid) && IsWindowVisible(h))
            {
                ShowWindow(h, 0);   // SW_HIDE
                n++;
            }
            return true;
        }, IntPtr.Zero);
        return n;
    }
}

public static class WdNet
{
    static readonly Encoding U8 = new UTF8Encoding(false);
    public static string Api(string method, string url, string body, string auth, int timeoutMs)
    {
        HttpWebResponse resp = null;
        try
        {
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
            req.Method = method;
            req.Proxy = null;
            req.Timeout = timeoutMs;
            req.ReadWriteTimeout = timeoutMs;
            if (!string.IsNullOrEmpty(auth))
                req.Headers[HttpRequestHeader.Authorization] = "Bearer " + auth;
            if (!string.IsNullOrEmpty(body))
            {
                byte[] data = U8.GetBytes(body);
                req.ContentType = "application/json";
                req.ContentLength = data.Length;
                using (Stream s = req.GetRequestStream()) s.Write(data, 0, data.Length);
            }
            resp = (HttpWebResponse)req.GetResponse();
            using (StreamReader r = new StreamReader(resp.GetResponseStream(), U8))
                return ((int)resp.StatusCode).ToString(CultureInfo.InvariantCulture) + "|" + r.ReadToEnd();
        }
        catch (WebException we)
        {
            try
            {
                if (we.Response != null)
                {
                    using (StreamReader r = new StreamReader(we.Response.GetResponseStream(), U8))
                        return ((int)((HttpWebResponse)we.Response).StatusCode).ToString(CultureInfo.InvariantCulture) + "|" + r.ReadToEnd();
                }
            }
            catch { }
            return "ERR|" + we.Message;
        }
        catch (Exception e) { return "ERR|" + e.Message; }
        finally { if (resp != null) { try { resp.Close(); } catch { } } }
    }

    // 轻量延迟探测: 只关心"通不通 + 多快", 流量接近 0
    public static string Probe(int port, string url, int timeoutMs)
    {
        Stopwatch sw = Stopwatch.StartNew();
        HttpWebResponse resp = null;
        try
        {
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
            req.Method = "GET";
            req.Proxy = new WebProxy("http://127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture));
            req.Timeout = timeoutMs;
            req.ReadWriteTimeout = timeoutMs;
            req.AllowAutoRedirect = true;
            req.KeepAlive = false;
            resp = (HttpWebResponse)req.GetResponse();
            sw.Stop();
            int st = (int)resp.StatusCode;
            if (st >= 400) return "FAIL|HTTP" + st.ToString(CultureInfo.InvariantCulture);
            try
            {
                using (Stream s = resp.GetResponseStream())
                {
                    byte[] b = new byte[4096];
                    int guard = 0;
                    while (guard < 8 && s.Read(b, 0, b.Length) > 0) guard++;
                }
            }
            catch { }
            return "OK|" + sw.ElapsedMilliseconds.ToString(CultureInfo.InvariantCulture);
        }
        catch (Exception e) { return "FAIL|" + e.GetType().Name; }
        finally { if (resp != null) { try { resp.Close(); } catch { } } }
    }

    public static string ProbePair(int portA, int portB, string url, int timeoutMs, bool swap)
    {
        string ra = null, rb = null;
        if (!swap) { ra = Probe(portA, url, timeoutMs); rb = Probe(portB, url, timeoutMs); }
        else       { rb = Probe(portB, url, timeoutMs); ra = Probe(portA, url, timeoutMs); }
        return "[A]" + ra + "[B]" + rb;
    }

    // 吞吐测量: 顺序执行(不并发), 避免两侧互相抢带宽
    public static string Speed(int port, string url, long maxBytes, int timeoutMs)
    {
        Stopwatch sw = null;
        HttpWebResponse resp = null;
        long total = 0;
        try
        {
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
            req.Method = "GET";
            req.Proxy = new WebProxy("http://127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture));
            req.Timeout = timeoutMs;
            req.ReadWriteTimeout = timeoutMs;
            req.AllowAutoRedirect = true;
            req.KeepAlive = false;
            sw = Stopwatch.StartNew();
            resp = (HttpWebResponse)req.GetResponse();
            int status = (int)resp.StatusCode;
            if (status >= 400) return "FAIL|HTTP" + status.ToString(CultureInfo.InvariantCulture);

            sw.Restart();
            long markBytes = maxBytes / 4;   // 跳过前 25%, 避开 TCP 慢启动
            long markTime = -1;
            long markTotal = 0;
            byte[] buf = new byte[16384];
            using (Stream s = resp.GetResponseStream())
            {
                try
                {
                    while (total < maxBytes)
                    {
                        int n = s.Read(buf, 0, buf.Length);
                        if (n <= 0) break;
                        total += n;
                        if (markTime < 0 && total >= markBytes)
                        {
                            markTime = sw.ElapsedMilliseconds;
                            markTotal = total;
                        }
                    }
                }
                catch (Exception) { }
            }
            sw.Stop();
            if (total < 8192) return "FAIL|TOOFEW(" + total.ToString(CultureInfo.InvariantCulture) + ")";
            double secs;
            long bytes;
            if (markTime >= 0 && total > markTotal && sw.ElapsedMilliseconds > markTime)
            {
                secs = (sw.ElapsedMilliseconds - markTime) / 1000.0;
                bytes = total - markTotal;
            }
            else
            {
                secs = sw.Elapsed.TotalSeconds;
                bytes = total;
            }
            if (secs <= 0) secs = 0.001;
            double kbs = (bytes / 1024.0) / secs;
            return "OK|" + status.ToString(CultureInfo.InvariantCulture)
                 + "|" + total.ToString(CultureInfo.InvariantCulture)
                 + "|" + sw.ElapsedMilliseconds.ToString(CultureInfo.InvariantCulture)
                 + "|" + kbs.ToString("F1", CultureInfo.InvariantCulture);
        }
        catch (Exception e) { return "FAIL|" + e.GetType().Name; }
        finally { if (resp != null) { try { resp.Close(); } catch { } } }
    }

    public static string SpeedSeq(int portA, int portB, string url, long maxBytes, int timeoutMs, bool swap)
    {
        string ra = null, rb = null;
        if (!swap) { ra = Speed(portA, url, maxBytes, timeoutMs); rb = Speed(portB, url, maxBytes, timeoutMs); }
        else       { rb = Speed(portB, url, maxBytes, timeoutMs); ra = Speed(portA, url, maxBytes, timeoutMs); }
        return "[A]" + ra + "[B]" + rb;
    }

    // 真实连通性体检: 挨个打开几个"真实站点", 返回通了几个.
    // 动机: 测速文件(大文件 CDN)能下载, 不代表真的能浏览网页 —— 节点半死时
    //       测速源那条路由通, 而 baidu/普通 HTTPS 站点大面积握手失败, 用户看到的就是断网.
    // 判据: HTTP 状态 < 500 就算链路通(401/403 也说明连上了, 只是没权限).
    public static bool RealHealthOne(int port, string url, int timeoutMs)
    {
        HttpWebResponse resp = null;
        try
        {
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
            req.Method = "GET";
            req.Proxy = new WebProxy("http://127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture));
            req.Timeout = timeoutMs;
            req.ReadWriteTimeout = timeoutMs;
            req.AllowAutoRedirect = true;
            req.KeepAlive = false;
            req.UserAgent = "ProxyWatchdog/3";
            resp = (HttpWebResponse)req.GetResponse();
            int st = (int)resp.StatusCode;
            try
            {
                using (Stream s = resp.GetResponseStream())
                {
                    // 读到首包就够判连通; 多读一轮就多烧几 KB, 30 秒一次会积成每天几十 MB.
                    byte[] b = new byte[2048];
                    s.Read(b, 0, b.Length);
                }
            }
            catch { }
            return st < 500;
        }
        catch (WebException we)
        {
            // 拿到 4xx(401/403/404)= 代理链路本身通, 只是该站点不给我们看;
            // 拿到 5xx(如 502)= 代理/节点把请求转丢了, 恰恰是"半死"的典型症状, 不能算通.
            try
            {
                if (we.Response != null)
                {
                    int st2 = (int)((HttpWebResponse)we.Response).StatusCode;
                    try { ((HttpWebResponse)we.Response).Close(); } catch { }
                    return st2 < 500;
                }
            }
            catch { }
            return false;
        }
        catch { return false; }
        finally { if (resp != null) { try { resp.Close(); } catch { } } }
    }

    public static int RealHealth(int port, string urlsNl, int timeoutMs)
    {
        string[] urls = urlsNl.Split(new char[] { '\n' }, StringSplitOptions.RemoveEmptyEntries);
        int ok = 0;
        for (int i = 0; i < urls.Length; i++)
        {
            string u = urls[i].Trim();
            if (u.Length == 0) continue;
            if (RealHealthOne(port, u, timeoutMs)) ok++;
        }
        return ok;
    }

    // 抓取小段文本正文(出口 IP / 国别查询用), 走指定端口的代理
    public static string Fetch(int port, string url, int timeoutMs, int maxChars)
    {
        HttpWebResponse resp = null;
        try
        {
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
            req.Method = "GET";
            req.Proxy = new WebProxy("http://127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture));
            req.Timeout = timeoutMs;
            req.ReadWriteTimeout = timeoutMs;
            req.AllowAutoRedirect = true;
            req.KeepAlive = false;
            req.UserAgent = "ProxyWatchdog/3";
            resp = (HttpWebResponse)req.GetResponse();
            int status = (int)resp.StatusCode;
            if (status >= 400) return "FAIL|HTTP" + status.ToString(CultureInfo.InvariantCulture);
            using (StreamReader rd = new StreamReader(resp.GetResponseStream(), U8))
            {
                char[] buf = new char[maxChars];
                int n = rd.Read(buf, 0, maxChars);
                if (n <= 0) return "FAIL|EMPTY";
                return "OK|" + status.ToString(CultureInfo.InvariantCulture) + "|" + new string(buf, 0, n);
            }
        }
        catch (Exception e) { return "ERR|" + e.GetType().Name; }
        finally { if (resp != null) { try { resp.Close(); } catch { } } }
    }

    public static string DelayBatch(string apiBase, string auth, string namesNl, string testUrl, int timeoutMs, int workers)
    {
        string[] names = namesNl.Split(new char[] { '\n' }, StringSplitOptions.RemoveEmptyEntries);
        ConcurrentQueue<string> q = new ConcurrentQueue<string>(names);
        ConcurrentDictionary<string, long> res = new ConcurrentDictionary<string, long>();
        List<Thread> ts = new List<Thread>();
        for (int i = 0; i < workers; i++)
        {
            Thread t = new Thread(delegate()
            {
                string name;
                while (q.TryDequeue(out name))
                {
                    long delay = -1;
                    try
                    {
                        string u = apiBase + "/proxies/" + Uri.EscapeDataString(name)
                                 + "/delay?timeout=" + timeoutMs.ToString(CultureInfo.InvariantCulture)
                                 + "&url=" + Uri.EscapeDataString(testUrl);
                        string r = Api("GET", u, null, auth, timeoutMs + 3000);
                        if (r.StartsWith("200|"))
                        {
                            int i1 = r.IndexOf("\"delay\"");
                            if (i1 >= 0)
                            {
                                int c = r.IndexOf(':', i1);
                                int e = r.IndexOf('}', c);
                                if (c > 0 && e > c)
                                    long.TryParse(r.Substring(c + 1, e - c - 1).Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out delay);
                            }
                        }
                    }
                    catch { delay = -1; }
                    res[name] = delay;
                }
            });
            t.IsBackground = true;
            ts.Add(t);
            t.Start();
        }
        foreach (Thread t in ts) t.Join();
        StringBuilder sb = new StringBuilder();
        foreach (KeyValuePair<string, long> kv in res)
            sb.Append(kv.Key).Append('\t').Append(kv.Value.ToString(CultureInfo.InvariantCulture)).Append('\n');
        return sb.ToString();
    }
}

// ---------------------------------------------------------------------------
// 进程守护: Job Object (KILL_ON_JOB_CLOSE)
//   把内核进程放进作业对象, 本进程无论怎么死(关窗/强杀/崩溃), 内核都会被系统连带杀死,
//   不会留下"孤儿内核 + 幽灵端口"。同时提供句柄不可继承的辅助方法。
// ---------------------------------------------------------------------------
public static class WdJob
{
    [StructLayout(LayoutKind.Sequential)]
    struct IO_COUNTERS
    {
        public ulong ReadOperationCount;
        public ulong WriteOperationCount;
        public ulong OtherOperationCount;
        public ulong ReadTransferCount;
        public ulong WriteTransferCount;
        public ulong OtherTransferCount;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct JOBOBJECT_BASIC_LIMIT_INFORMATION
    {
        public long PerProcessUserTimeLimit;
        public long PerJobUserTimeLimit;
        public uint LimitFlags;
        public UIntPtr MinimumWorkingSetSize;
        public UIntPtr MaximumWorkingSetSize;
        public uint ActiveProcessLimit;
        public UIntPtr Affinity;
        public uint PriorityClass;
        public uint SchedulingClass;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct JOBOBJECT_EXTENDED_LIMIT_INFORMATION
    {
        public JOBOBJECT_BASIC_LIMIT_INFORMATION BasicLimitInformation;
        public IO_COUNTERS IoInfo;
        public UIntPtr ProcessMemoryLimit;
        public UIntPtr JobMemoryLimit;
        public UIntPtr PeakProcessMemoryUsed;
        public UIntPtr PeakJobMemoryUsed;
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateJobObject(IntPtr lpJobAttributes, string lpName);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetInformationJobObject(IntPtr hJob, int infoClass, IntPtr lpInfo, uint cbInfoLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool AssignProcessToJobObject(IntPtr hJob, IntPtr hProcess);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool TerminateJobObject(IntPtr hJob, uint uExitCode);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr hObject);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, int dwProcessId);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetHandleInformation(IntPtr hObject, uint dwMask, uint dwFlags);

    const int JobObjectExtendedLimitInformation = 9;
    const uint JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x2000;
    const uint PROCESS_TERMINATE = 0x0001;
    const uint PROCESS_SET_QUOTA = 0x0100;
    const uint HANDLE_FLAG_INHERIT = 0x0001;

    static IntPtr _job = IntPtr.Zero;
    static readonly object _sync = new object();

    public static bool Created { get { return _job != IntPtr.Zero; } }
    public static int Assigned;

    // 创建作业对象(已存在的作业不重复创建)。成功后本进程退出 -> 作业内进程全部被杀。
    public static bool Create()
    {
        lock (_sync)
        {
            if (_job != IntPtr.Zero) return true;
            IntPtr h = CreateJobObject(IntPtr.Zero, null);
            if (h == IntPtr.Zero) return false;
            JOBOBJECT_EXTENDED_LIMIT_INFORMATION info = new JOBOBJECT_EXTENDED_LIMIT_INFORMATION();
            info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            int len = Marshal.SizeOf(typeof(JOBOBJECT_EXTENDED_LIMIT_INFORMATION));
            IntPtr p = Marshal.AllocHGlobal(len);
            try
            {
                Marshal.StructureToPtr(info, p, false);
                if (!SetInformationJobObject(h, JobObjectExtendedLimitInformation, p, (uint)len))
                {
                    CloseHandle(h);
                    return false;
                }
            }
            catch
            {
                try { CloseHandle(h); } catch { }
                return false;
            }
            finally { Marshal.FreeHGlobal(p); }
            _job = h;
            return true;
        }
    }

    // 把进程加入作业对象
    public static bool Add(int pid)
    {
        lock (_sync)
        {
            if (_job == IntPtr.Zero || pid <= 0) return false;
            IntPtr hp = IntPtr.Zero;
            try
            {
                hp = OpenProcess(PROCESS_TERMINATE | PROCESS_SET_QUOTA, false, pid);
                if (hp == IntPtr.Zero) return false;
                if (!AssignProcessToJobObject(_job, hp)) return false;
                Assigned++;
                return true;
            }
            catch { return false; }
            finally { try { if (hp != IntPtr.Zero) CloseHandle(hp); } catch { } }
        }
    }

    // 立刻杀死作业内所有进程(毫秒级, 用于关窗/注销/关机)
    public static bool Kill()
    {
        lock (_sync)
        {
            try { return _job != IntPtr.Zero && TerminateJobObject(_job, 1); }
            catch { return false; }
        }
    }

    public static void Close()
    {
        lock (_sync)
        {
            try { if (_job != IntPtr.Zero) CloseHandle(_job); } catch { }
            _job = IntPtr.Zero;
        }
    }

    // 清除句柄的"可继承"标志: 子进程不会再继承该套接字, 避免父进程死后端口仍被占用
    public static void NoInherit(IntPtr h)
    {
        try { if (h != IntPtr.Zero) SetHandleInformation(h, HANDLE_FLAG_INHERIT, 0); }
        catch { }
    }
}

// 无窗口启动子进程(v3.8): CREATE_NO_WINDOW 让子进程根本不带控制台窗口.
// 背景: 本机默认终端是 Windows Terminal, 任何"分配了可见控制台"的子进程都会弹一个黑窗口.
// 内核用 Start-Process -WindowStyle Hidden 已经够用; 守护进程额外需要 CREATE_NO_WINDOW 兜底.
public static class WdSpawn
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO
    {
        public int cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION
    {
        public IntPtr hProcess, hThread;
        public int dwProcessId, dwThreadId;
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcess(string lpApplicationName, string lpCommandLine, IntPtr lpProcessAttributes, IntPtr lpThreadAttributes, bool bInheritHandles, uint dwCreationFlags, IntPtr lpEnvironment, string lpCurrentDirectory, ref STARTUPINFO lpStartupInfo, out PROCESS_INFORMATION lpProcessInformation);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr h);

    const uint CREATE_NO_WINDOW = 0x08000000;
    const uint CREATE_NEW_PROCESS_GROUP = 0x00000200;
    const int STARTF_USESHOWWINDOW = 0x00000001;

    public static int StartNoWindow(string exe, string args, string cwd)
    {
        try
        {
            STARTUPINFO si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            si.dwFlags = STARTF_USESHOWWINDOW;
            si.wShowWindow = 0;   // SW_HIDE
            PROCESS_INFORMATION pi;
            string cmd = "\"" + exe + "\" " + args;
            if (!CreateProcess(null, cmd, IntPtr.Zero, IntPtr.Zero, false,
                               CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP,
                               IntPtr.Zero, cwd, ref si, out pi))
                return -1;
            int pid = pi.dwProcessId;
            CloseHandle(pi.hThread);
            CloseHandle(pi.hProcess);
            return pid;
        }
        catch { return -1; }
    }
}

public static class WdCleanup
{
    const string RegPath = @"Software\Microsoft\Windows\CurrentVersion\Internet Settings";
    public static volatile bool Requested;
    public static volatile bool TookOver;
    public static string[] ExtraFiles;      // 额外需要清理的状态文件(标记/STOP), 由脚本侧赋值
    static string _pidFile;
    static string _backupFile;
    static int _relayPort;

    public static void Init(string pidFile, string backupFile, int relayPort)
    {
        _pidFile = pidFile; _backupFile = backupFile; _relayPort = relayPort;
    }

    delegate bool CtrlDelegate(int ctrlType);
    static CtrlDelegate _keep;

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetConsoleCtrlHandler(CtrlDelegate handler, bool add);

    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, UIntPtr wParam, string lParam, uint flags, uint timeout, out UIntPtr result);

    public static void Broadcast()
    {
        UIntPtr r;
        SendMessageTimeout(new IntPtr(0xFFFF), 0x1A, UIntPtr.Zero, "ProxyServer", 2, 5000, out r);
    }

    public static void InstallHandler()
    {
        _keep = OnCtrl;
        SetConsoleCtrlHandler(_keep, true);
    }

    // 按 pid 记录快速强杀(关窗/强杀兜底, 不等待)
    static void KillRecorded()
    {
        try
        {
            if (string.IsNullOrEmpty(_pidFile) || !File.Exists(_pidFile)) return;
            foreach (string line in File.ReadAllLines(_pidFile))
            {
                string[] p = line.Split('\t');
                int pid;
                if (p.Length >= 2 && int.TryParse(p[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out pid))
                {
                    try
                    {
                        Process pr = Process.GetProcessById(pid);
                        if (!pr.HasExited && PathOk(pr, p[1])) pr.Kill();
                    }
                    catch { }
                }
            }
        }
        catch { }
    }

    // 删除状态文件(pid/备份/标记/STOP), 避免下次启动误判为"异常退出"
    static void DropStateFiles()
    {
        List<string> fs = new List<string>();
        if (!string.IsNullOrEmpty(_pidFile)) fs.Add(_pidFile);
        if (!string.IsNullOrEmpty(_backupFile)) fs.Add(_backupFile);
        if (ExtraFiles != null) foreach (string f in ExtraFiles) if (!string.IsNullOrEmpty(f)) fs.Add(f);
        foreach (string f in fs)
        {
            try { if (File.Exists(f)) File.Delete(f); } catch { }
        }
    }

    // 关窗口(2) / 注销(5) / 关机(6): 系统只给几秒, 全部走毫秒级收尾
    static bool OnCtrl(int t)
    {
        Requested = true;
        if (t == 2 || t == 5 || t == 6)
        {
            // 1) 先杀内核: 作业对象一次性终止 + 按 PID 记录补刀(双保险)
            try { WdJob.Kill(); } catch { }
            try { KillRecorded(); } catch { }
            // 2) 还原系统代理(避免重启后指向死端口)
            try
            {
                if (t == 5 || t == 6) Restore(_backupFile, _relayPort, true, true);   // 关机/注销: 直接关闭系统代理
                else Restore(_backupFile, _relayPort, true, false);                  // 关窗口: 按备份还原(探测端口存活)
            }
            catch { }
            // 3) 清状态文件
            try { DropStateFiles(); } catch { }
        }
        return true;
    }

    public static bool PortAlive(int port, int timeoutMs)
    {
        TcpClient c = new TcpClient();
        try
        {
            IAsyncResult ar = c.BeginConnect(IPAddress.Loopback, port, null, null);
            if (!ar.AsyncWaitHandle.WaitOne(timeoutMs)) return false;
            c.EndConnect(ar);
            return c.Connected;
        }
        catch { return false; }
        finally { try { c.Close(); } catch { } }
    }

    static int ParsePort(string server)
    {
        if (string.IsNullOrEmpty(server)) return 0;
        int colon = server.LastIndexOf(':');
        if (colon < 0) return 0;
        int p;
        if (int.TryParse(server.Substring(colon + 1).Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out p)) return p;
        return 0;
    }

    public static void WriteBackup(string path)
    {
        using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RegPath, false))
        {
            List<string> lines = new List<string>();
            lines.Add(Bl(k, "ProxyEnable", true));
            lines.Add(Bl(k, "ProxyServer", false));
            lines.Add(Bl(k, "AutoConfigURL", false));
            lines.Add(Bl(k, "ProxyOverride", false));
            File.WriteAllLines(path, lines.ToArray(), new UTF8Encoding(false));
        }
    }

    static string Bl(RegistryKey k, string name, bool dword)
    {
        object v = k.GetValue(name, null, RegistryValueOptions.DoNotExpandEnvironmentNames);
        if (v == null) return name + "\tDEL\t";
        if (dword) return name + "\tDWORD\t" + Convert.ToInt32(v).ToString(CultureInfo.InvariantCulture);
        return name + "\tSZ\t" + Convert.ToString(v, CultureInfo.InvariantCulture);
    }

    static Dictionary<string, string[]> ReadValues(string path)
    {
        try
        {
            if (string.IsNullOrEmpty(path) || !File.Exists(path)) return null;
            Dictionary<string, string[]> d = new Dictionary<string, string[]>();
            foreach (string line in File.ReadAllLines(path))
            {
                if (string.IsNullOrEmpty(line)) continue;
                string[] p = line.Split(new char[] { '\t' }, 3);
                if (p.Length >= 2) d[p[0]] = p;
            }
            return d;
        }
        catch { return null; }
    }

    public static void TakeOver(int port)
    {
        if (Requested) return;
        using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RegPath, true))
        {
            k.SetValue("ProxyEnable", 1, RegistryValueKind.DWord);
            k.SetValue("ProxyServer", "127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture), RegistryValueKind.String);
            k.DeleteValue("AutoConfigURL", false);
        }
        TookOver = true;
        Broadcast();
    }

    public static string Current()
    {
        using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RegPath, false))
        {
            object e = k.GetValue("ProxyEnable", 0);
            object s = k.GetValue("ProxyServer", "");
            object p = k.GetValue("AutoConfigURL", "");
            return Convert.ToInt32(e, CultureInfo.InvariantCulture) + "|" + Convert.ToString(s) + "|" + Convert.ToString(p);
        }
    }

    static void Apply(Dictionary<string, string[]> vals, int enable, string server)
    {
        using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RegPath, true))
        {
            k.SetValue("ProxyEnable", enable, RegistryValueKind.DWord);
            if (string.IsNullOrEmpty(server)) k.DeleteValue("ProxyServer", false);
            else k.SetValue("ProxyServer", server, RegistryValueKind.String);

            foreach (string name in new string[] { "AutoConfigURL", "ProxyOverride" })
            {
                if (vals != null && vals.ContainsKey(name))
                {
                    string[] v = vals[name];
                    try
                    {
                        if (v[1] == "DEL") k.DeleteValue(name, false);
                        else k.SetValue(name, v.Length >= 3 ? v[2] : "", RegistryValueKind.String);
                    }
                    catch { }
                }
            }
        }
        Broadcast();
    }

    // 启动兜底: 系统代理若指向本地死端口, 直接关闭, 先保证能上网
    public static string RepairDeadProxy()
    {
        string cur = Current();
        string[] parts = cur.Split('|');
        int enable = 0;
        if (parts.Length < 1 || !int.TryParse(parts[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out enable))
            return "系统代理状态读取失败";
        if (enable != 1) return "系统代理未启用(无需修复)";
        string server = parts.Length >= 2 ? parts[1] : "";
        int p = ParsePort(server);
        if (p <= 0) return "系统代理非本地端口(无需修复)";
        if (PortAlive(p, 300)) return "系统代理端口 " + p.ToString(CultureInfo.InvariantCulture) + " 存活(无需修复)";
        Apply(null, 0, "");
        return "系统代理指向死端口 " + p.ToString(CultureInfo.InvariantCulture) + " -> 已关闭(恢复直连)";
    }

    // 探测式还原: 备份里启用代理但端口已死 -> 关闭系统代理(避免指向死端口)
    public static string Restore(string backupFile, int relayPort, bool onlyIfOwned, bool forceDisable)
    {
        StringBuilder sb = new StringBuilder();
        string cur = Current();
        bool owned = cur.Contains(":" + relayPort.ToString(CultureInfo.InvariantCulture));
        if (onlyIfOwned && !owned) return "系统代理未被接管(未改动)";

        Dictionary<string, string[]> vals = ReadValues(backupFile);
        if (vals == null)
        {
            if (owned) { Apply(null, 0, ""); return "无备份->已关闭系统代理"; }
            return "系统代理未被接管(未改动)";
        }

        int enable = 0;
        string server = "";
        if (vals.ContainsKey("ProxyEnable")) int.TryParse(vals["ProxyEnable"][2], NumberStyles.Integer, CultureInfo.InvariantCulture, out enable);
        if (vals.ContainsKey("ProxyServer") && vals["ProxyServer"].Length >= 3 && vals["ProxyServer"][1] == "SZ") server = vals["ProxyServer"][2];

        if (forceDisable)
        {
            sb.Append("关机/注销->关闭系统代理");
            enable = 0; server = "";
        }
        else if (enable == 1 && !string.IsNullOrEmpty(server))
        {
            int p = ParsePort(server);
            if (p > 0 && !PortAlive(p, 300))
            {
                sb.Append("原代理端口" + p.ToString(CultureInfo.InvariantCulture) + "已失效->关闭系统代理");
                enable = 0; server = "";
            }
            else sb.Append("系统代理已还原为原设置");
        }
        else sb.Append("系统代理已还原为原设置");

        Apply(vals, enable, server);
        return sb.ToString();
    }

    public static string Run(string pidFile, string backupFile, int relayPort, bool force)
    {
        StringBuilder sb = new StringBuilder();
        try { WdRelay.Stop(); } catch { }
        try { WdSocks.Stop(); } catch { }
        sb.Append("中转已停; ");

        int closed = 0, killed = 0;
        try
        {
            if (File.Exists(pidFile))
            {
                List<KeyValuePair<int, string>> list = new List<KeyValuePair<int, string>>();
                foreach (string line in File.ReadAllLines(pidFile))
                {
                    string[] p = line.Split('\t');
                    int pid;
                    if (p.Length >= 2 && int.TryParse(p[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out pid))
                        list.Add(new KeyValuePair<int, string>(pid, p[1]));
                }
                if (!force)
                {
                    foreach (KeyValuePair<int, string> it in list)
                    {
                        try { Process pr = Process.GetProcessById(it.Key); if (PathOk(pr, it.Value)) { pr.CloseMainWindow(); closed++; } } catch { }
                    }
                    // 尽力优雅关闭: taskkill 不带 /F 会给进程发关闭信号(含隐藏控制台的 CTRL_CLOSE)
                    foreach (KeyValuePair<int, string> it in list) { TryGraceful(it.Key); }
                    Thread.Sleep(2500);
                }
                foreach (KeyValuePair<int, string> it in list)
                {
                    try
                    {
                        Process pr = Process.GetProcessById(it.Key);
                        if (PathOk(pr, it.Value) && !pr.HasExited) { pr.Kill(); killed++; }
                    }
                    catch { }
                }
            }
        }
        catch (Exception e) { sb.Append("kill-err:").Append(e.Message).Append("; "); }
        sb.Append("优雅关闭=").Append(closed).Append(" 强停=").Append(killed).Append("; ");

        // 先杀进程再还原: 这样"探测端口存活"能看到最终状态, 不会还原成死端口
        sb.Append(Restore(backupFile, relayPort, true, false));
        try { if (File.Exists(pidFile)) File.Delete(pidFile); } catch { }
        return sb.ToString();
    }

    static bool PathOk(Process p, string path)
    {
        try { return string.Equals(p.MainModule.FileName, path, StringComparison.OrdinalIgnoreCase); }
        catch { return false; }
    }

    static void TryGraceful(int pid)
    {
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo("taskkill.exe", "/PID " + pid.ToString(CultureInfo.InvariantCulture));
            psi.CreateNoWindow = true;
            psi.UseShellExecute = false;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            Process p = Process.Start(psi);
            if (p != null) p.WaitForExit(3000);
        }
        catch { }
    }
}
'@
    try {
        Add-Type -TypeDefinition $cs -Language CSharp -ReferencedAssemblies @('System.dll', 'System.Core.dll') -ErrorAction Stop
        Write-Log '核心组件编译完成 (中转/探测/测速/清理)' 'INFO'
    } catch {
        Write-Log ('C# 组件编译失败: ' + $_.Exception.Message) 'ERROR'
        exit 1
    }
}

# ---------- 修复模式 (由 proxy-guard.ps1 在看门狗被强杀后调用) ----------
if ($RepairNetwork) {
    $repairLog = Join-Path $script:Root ("logs\guard_{0}.log" -f (Get-Date -Format 'yyyyMMdd'))
    $repairLines = New-Object System.Collections.Generic.List[string]
    function Write-RepairLog {
        param([string]$Message)
        $line = "[{0}] [REPAIR] {1}" -f (Get-Date -Format 'HH:mm:ss'), $Message
        Write-Host $line -ForegroundColor DarkYellow
        try { [System.IO.File]::AppendAllText($repairLog, $line + "`r`n", $U8NoBom) } catch { }
    }
    try {
        $rp = 17890
        $backupLines = @()
        if (Test-Path $script:MarkerFile) {
            foreach ($l in [System.IO.File]::ReadAllLines($script:MarkerFile)) {
                if ($l -match '^RELAY=(\d+)') { $rp = [int]$Matches[1] }
                elseif ($l.StartsWith('B|')) { $backupLines += $l.Substring(2) }
            }
        }
        Write-RepairLog ("修复模式启动: 中转口={0}, 标记备份行数={1}" -f $rp, $backupLines.Count)
        # 备份文件缺失时用标记里保存的原值重建(与正常启动的自愈逻辑一致)
        if ($backupLines.Count -gt 0 -and -not (Test-Path $script:BackupFile)) {
            try { [System.IO.File]::WriteAllLines($script:BackupFile, $backupLines, $U8NoBom) } catch { }
            Write-RepairLog '已用所有权标记中的原值重建系统代理备份'
        }
        # 强杀后内核可能还活着(作业对象没机会收), 用强停模式一次性收拾
        $note = [WdCleanup]::Run($script:PidFile, $script:BackupFile, $rp, $true)
        Write-RepairLog ("清理完成: " + $note)
        # 一并撤掉 git / 环境变量里的中转(否则 git 还指着死端口)
        try { Write-RepairLog ("工具链代理已还原: {0} 项" -f (Restore-ToolProxy)) } catch { }
        # 清状态文件(与正常退出保持一致, 避免下次启动误判)
        foreach ($f in @($script:PidFile, $script:BackupFile, $script:MarkerFile, $script:StopFile, (Join-Path $script:Root 'state\guard.pid'))) {
            try { if (Test-Path $f) { Remove-Item $f -Force -ErrorAction SilentlyContinue } } catch { }
        }
        Write-RepairLog '状态文件已清理, 系统代理已还原 -> 浏览器可正常上网'
    } catch {
        Write-RepairLog ("修复异常: " + $_.Exception.Message)
        # 兜底: 直接关掉系统代理, 保证浏览器不再指向死端口
        try {
            $ik = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
            Set-ItemProperty $ik -Name ProxyEnable -Value 0 -Type DWord -ErrorAction Stop
            Remove-ItemProperty $ik -Name ProxyServer -ErrorAction SilentlyContinue
            [WdCleanup]::Broadcast()
            Write-RepairLog '兜底完成: 系统代理已直接关闭'
        } catch { Write-RepairLog ("兜底也失败: " + $_.Exception.Message) }
    }
    try { $script:Mutex.ReleaseMutex() } catch { }
    try { $script:Mutex.Dispose() } catch { }
    exit 0
}

# ---------- 配置: config.json(通用) + config.local.json(本机覆盖, git 忽略) ----------
$cfgPath  = Join-Path $script:Root 'config.json'
$cfgLocal = Join-Path $script:Root 'config.local.json'
if (-not (Test-Path $cfgPath)) { Write-Log "缺少配置文件: $cfgPath" 'ERROR'; exit 1 }

function Merge-CfgDeep {
    param($Base, $Over)
    if ($null -eq $Over -or $null -eq $Base) { return $Base }
    foreach ($p in $Over.PSObject.Properties) {
        $bp = $Base.PSObject.Properties[$p.Name]
        if ($null -eq $bp) { $Base | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force }
        elseif ($bp.Value -is [pscustomobject] -and $p.Value -is [pscustomobject]) { [void](Merge-CfgDeep $bp.Value $p.Value) }
        else { $bp.Value = $p.Value }
    }
    return $Base
}

try { $script:Cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json }
catch { Write-Log ('config.json 解析失败: ' + $_.Exception.Message) 'ERROR'; exit 1 }
if (Test-Path $cfgLocal) {
    try { $script:Cfg = Merge-CfgDeep $script:Cfg (Get-Content $cfgLocal -Raw -Encoding UTF8 | ConvertFrom-Json) }
    catch { Write-Log ('config.local.json 解析失败(已忽略, 用 config.json): ' + $_.Exception.Message) 'WARN' }
}

# 路径里允许写 %APPDATA% / %USERPROFILE% 这类环境变量。
# 这样 config.json 里不必出现本机用户名, 提交到仓库(脱敏)也不会暴露本机路径。
function Expand-ConfigEnvPaths {
    param($Obj)
    if ($null -eq $Obj) { return }
    if ($Obj -is [string]) { return }
    if ($Obj -is [System.Collections.IList]) {
        for ($i = 0; $i -lt $Obj.Count; $i++) {
            $v = $Obj[$i]
            if ($v -is [string]) {
                if ($v -match '%[^%]+%') { $Obj[$i] = [Environment]::ExpandEnvironmentVariables($v) }
            } else { Expand-ConfigEnvPaths $v }
        }
        return
    }
    if ($Obj -is [System.Management.Automation.PSCustomObject]) {
        foreach ($p in $Obj.PSObject.Properties) {
            if ($p.Value -is [string]) {
                if ($p.Value -match '%[^%]+%') { $Obj.($p.Name) = [Environment]::ExpandEnvironmentVariables($p.Value) }
            } elseif ($null -ne $p.Value) { Expand-ConfigEnvPaths $p.Value }
        }
    }
}
Expand-ConfigEnvPaths $script:Cfg

# ---------- 通用化: 配置里没写路径时自动找 ----------
$script:WdDetect = @{}
function Find-ExistingPath {
    param([string[]]$Candidates)
    foreach ($c in $Candidates) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    return ''
}
function Set-CfgValue {
    param($Obj, [string]$Name, $Value)
    if ($null -eq $Obj) { return }
    $prop = $Obj.PSObject.Properties[$Name]
    if ($null -eq $prop) { Add-Member -InputObject $Obj -NotePropertyName $Name -NotePropertyValue $Value -Force }
    else { $prop.Value = $Value }
}
function Resolve-WdConfig {
    param($Cfg)
    if (-not $Cfg.clash) { $Cfg | Add-Member -NotePropertyName clash -NotePropertyValue ([pscustomobject]@{}) -Force }
    $cvDirs = @()
    foreach ($base in @($env:LOCALAPPDATA, $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($base) { $cvDirs += (Join-Path $base 'Programs\Clash Verge'); $cvDirs += (Join-Path $base 'Clash Verge') }
    }
    if (-not (Find-ExistingPath @([string]$Cfg.clash.app_exe))) {
        foreach ($d in $cvDirs) {
            $a = Find-ExistingPath @((Join-Path $d 'Clash Verge.exe'))
            if ($a) { Set-CfgValue $Cfg.clash 'app_exe' $a; $script:WdDetect['clash.app_exe'] = $a; break }
        }
        # 绿色版/自定义安装目录: 从卸载注册表里捞 InstallLocation / DisplayIcon
        if (-not (Find-ExistingPath @([string]$Cfg.clash.app_exe))) {
            foreach ($rk in @('HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
                              'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                              'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
                try {
                    $ent = Get-ItemProperty $rk -ErrorAction SilentlyContinue |
                        Where-Object { $_.DisplayName -like '*Clash Verge*' } | Select-Object -First 1
                    if (-not $ent) { continue }
                    $cand = @()
                    $il = ([string]$ent.InstallLocation).Trim().Trim('"').TrimEnd('\')
                    if ($il) { $cand += (Join-Path $il 'Clash Verge.exe') }
                    $di = (([string]$ent.DisplayIcon) -replace ',\d+$', '').Trim().Trim('"')
                    if ($di) { $cand += $di }
                    $a = Find-ExistingPath $cand
                    if ($a) { Set-CfgValue $Cfg.clash 'app_exe' $a; $script:WdDetect['clash.app_exe'] = $a; break }
                } catch { }
            }
        }
    }
    if (-not (Find-ExistingPath @([string]$Cfg.clash.core_exe))) {
        $core = ''
        if ($Cfg.clash.app_exe) { $core = Find-ExistingPath @((Join-Path (Split-Path -Parent ([string]$Cfg.clash.app_exe)) 'verge-mihomo.exe')) }
        if (-not $core) { foreach ($d in $cvDirs) { $core = Find-ExistingPath @((Join-Path $d 'verge-mihomo.exe')); if ($core) { break } } }
        if ($core) { Set-CfgValue $Cfg.clash 'core_exe' $core; $script:WdDetect['clash.core_exe'] = $core }
    }
    $vergeDir = if ($env:APPDATA) { Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev' } else { '' }
    if ($vergeDir -and -not (Find-ExistingPath @([string]$Cfg.clash.verge_yaml))) {
        $v = Find-ExistingPath @((Join-Path $vergeDir 'verge.yaml'))
        if ($v) { Set-CfgValue $Cfg.clash 'verge_yaml' $v }
    }
    if ($vergeDir -and -not (Find-ExistingPath @([string]$Cfg.clash.clash_yaml))) {
        $v = Find-ExistingPath @((Join-Path $vergeDir 'config.yaml'))
        if ($v) { Set-CfgValue $Cfg.clash 'clash_yaml' $v }
    }
    if (-not $Cfg.sakura) { $Cfg | Add-Member -NotePropertyName sakura -NotePropertyValue ([pscustomobject]@{}) -Force }
    if (-not (Find-ExistingPath @([string]$Cfg.sakura.core_exe)) -and $env:APPDATA) {
        $c = Find-ExistingPath @((Join-Path $env:APPDATA 'SakuraCat\SakuraCat\core.exe'))
        if ($c) { Set-CfgValue $Cfg.sakura 'core_exe' $c; $script:WdDetect['sakura.core_exe'] = $c }
    }
    foreach ($k in @('clash', 'sakura')) {
        $o = $Cfg.$k
        if ($null -eq $o) { continue }
        $hasCore = [bool](Find-ExistingPath @([string]$o.core_exe))
        $hasApp = [bool](Find-ExistingPath @([string]$o.app_exe))
        if (-not $o.PSObject.Properties['enabled']) { Set-CfgValue $o 'enabled' $true }
        if (-not $hasCore -and -not $hasApp) { Set-CfgValue $o 'enabled' $false; $script:WdDetect["$k.enabled"] = $false }
    }
    return $Cfg
}
$script:Cfg = Resolve-WdConfig $script:Cfg

function Test-PortFree {
    param([int]$Port)
    try {
        $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
        $l.Start(); $l.Stop(); return $true
    } catch { return $false }
}

function Invoke-WdSetup {
    Write-Host ''
    Write-Host '==== Proxy Watchdog 本机配置向导 / setup ====' -ForegroundColor Cyan
    foreach ($k in @('clash', 'sakura')) {
        $o = $script:Cfg.$k
        $core = Find-ExistingPath @([string]$o.core_exe)
        $app = Find-ExistingPath @([string]$o.app_exe)
        $mark = if ($core -or $app) { '[OK] ' } else { '[缺] ' }
        $coreTxt = if ($core) { $core } else { '(未找到, 该侧会被禁用)' }
        $appTxt = if ($app) { $app } else { '(未找到)' }
        Write-Host ("  {0}{1,-12} 内核: {2}" -f $mark, [string]$o.name, $coreTxt)
        Write-Host ("       {0,-12} 前端: {1}" -f '', $appTxt)
    }
    Write-Host ''
    foreach ($pv in @(@('HTTP 中转', [int]$script:Cfg.relay_port), @('SOCKS 中转', [int]$script:Cfg.socks_port))) {
        $free = Test-PortFree $pv[1]
        $tag = if ($free) { '空闲' } else { '被占用(改 config.local.json 里的端口)' }
        Write-Host ("  端口 {0,-10} {1,-6} {2}" -f $pv[0], $pv[1], $tag)
    }
    Write-Host ''
    $lp = Join-Path $script:Root 'config.local.json'
    $existing = $null
    if (Test-Path $lp) { try { $existing = Get-Content $lp -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
    $local = [ordered]@{}
    foreach ($k in @('clash', 'sakura')) {
        $o = $script:Cfg.$k
        $node = [ordered]@{}
        $old = if ($existing) { $existing.$k } else { $null }
        foreach ($f in @('app_exe', 'core_exe', 'verge_yaml', 'clash_yaml')) {
            if ($old -and $old.PSObject.Properties[$f] -and $old.$f) { $node[$f] = [string]$old.$f }
            elseif ($o.PSObject.Properties[$f] -and $o.$f) { $node[$f] = [string]$o.$f }
        }
        $node['enabled'] = [bool]$o.enabled
        if ($old) { foreach ($pr in $old.PSObject.Properties) { if (-not $node.Contains($pr.Name)) { $node[$pr.Name] = $pr.Value } } }
        $local[$k] = $node
    }
    [IO.File]::WriteAllText($lp, ($local | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
    Write-Host ("  已写入本机覆盖配置: {0}" -f $lp) -ForegroundColor Green
    Write-Host '  下一步: 双击 启动看门狗.cmd；只装了 Clash Verge 的机器会自动只用那一侧。' -ForegroundColor Green
    Write-Host ''
}

if ($Setup) { Invoke-WdSetup; exit 0 }

$script:TestUrls       = @($script:Cfg.speed.urls)
$script:TestUrlIdx     = 0
$script:LastUrlRotate  = [datetime]::MinValue
$script:ProbeUrl       = [string]$script:Cfg.speed.probe_url
$script:ProbeTimeout   = [int]$script:Cfg.speed.probe_timeout_ms
$script:MinK           = [double]$script:Cfg.speed.min_kbs
$script:PreferSide     = if ($script:Cfg.prefer -and $script:Cfg.prefer.side) { [string]$script:Cfg.prefer.side } else { '' }
$script:PreferStickiness  = if ($script:Cfg.prefer -and $null -ne $script:Cfg.prefer.stickiness) { [double]$script:Cfg.prefer.stickiness } else { 1.25 }
$script:PreferReturnRatio = if ($script:Cfg.prefer -and $null -ne $script:Cfg.prefer.return_ratio) { [double]$script:Cfg.prefer.return_ratio } else { 0.8 }
$script:LaunchMode     = if ($script:Cfg.launch_mode) { [string]$script:Cfg.launch_mode } else { 'core' }
# ---------- 真实连通性体检 ----------
# 为什么需要它: 中转选边/切节点原来只看"吞吐(测速下载)"与"单点延迟探测".
# 实测过两种情况: ①测速源能跑 487KB/s, 但真实站点 baidu 握手失败/gstatic 502 -> 浏览器一片打不开;
#                ②延迟探测一直失败, 但吞吐数字好看 -> 判定"可用", 永不切换.
# 所以把"几个真实站点能不能打开"作为独立判据, 它既能否决测速数字, 也能触发切侧/切节点.
$script:HealthEnabled  = $true
$script:HealthEvery    = 30       # 每隔多少秒体检一次
$script:HealthMinGap   = 12       # 两次体检的最小间隔(体检本身要几秒, 避免拖慢主循环)
$script:HealthTimeout  = 3500     # 单个站点超时
$script:HealthMinRatio = 0.6      # 至少 60% 站点可用才算"这条线真的好"
$script:HealthUrls     = @('http://www.gstatic.com/generate_204', 'https://www.baidu.com/', 'https://www.bing.com/')
$script:HealthClash    = -1       # 最近一次体检结果(通了几个); -1 = 还没测
$script:HealthSakura   = -1
$script:HealthTotal    = 3
$script:HealthMinOk    = 2
$script:HealthAt       = [datetime]::MinValue
$script:HealthClashAt  = [datetime]::MinValue
$script:HealthSakuraAt = [datetime]::MinValue
$script:LastHealthTry  = [datetime]::MinValue
$script:LastUpFails    = 0        # 上一轮看到的中转上游失败计数(用于算增量)
function Read-HealthConfig {
    param($Cfg)
    if (-not $Cfg -or -not $Cfg.health) { return }
    $h = $Cfg.health
    if ($null -ne $h.enabled)         { $script:HealthEnabled = [bool]$h.enabled }
    if ($null -ne $h.every_seconds)   { $script:HealthEvery = [int]$h.every_seconds }
    if ($null -ne $h.min_gap_seconds) { $script:HealthMinGap = [int]$h.min_gap_seconds }
    if ($null -ne $h.timeout_ms)      { $script:HealthTimeout = [int]$h.timeout_ms }
    if ($null -ne $h.min_ok_ratio)    { $script:HealthMinRatio = [double]$h.min_ok_ratio }
    if ($null -ne $h.urls)            { $script:HealthUrls = @($h.urls | ForEach-Object { [string]$_ }) }
    $script:HealthTotal = [int]$script:HealthUrls.Count
    if ($script:HealthTotal -lt 1) { $script:HealthTotal = 1 }
    $script:HealthMinOk = [int][Math]::Ceiling($script:HealthTotal * $script:HealthMinRatio)
    if ($script:HealthMinOk -lt 1) { $script:HealthMinOk = 1 }
}
Read-HealthConfig $script:Cfg
# ---------- 出口 IP / 国别守护 ----------
$script:GeoEnabled    = $false
$script:GeoEvery      = 600
$script:GeoApi        = 'http://ip-api.com/json/?lang=zh-CN'
$script:GeoDomesticCc = @('CN')
$script:GeoAvoid      = $false
$script:GeoBadNodes   = @()
$script:GeoShow       = $true
$script:GeoState      = @{}
$script:GeoNodeSeen   = @{}
$script:GeoBlockLogged = $false
$script:LastGeoTime   = [datetime]::MinValue
function Read-GeoConfig {
    param($Cfg)
    if (-not $Cfg -or -not $Cfg.geo) { return }
    $g = $Cfg.geo
    if ($null -ne $g.enabled)      { $script:GeoEnabled = [bool]$g.enabled }
    if ($null -ne $g.check_every_seconds) { $script:GeoEvery = [int]$g.check_every_seconds }
    if ($g.api)                   { $script:GeoApi = [string]$g.api }
    if ($null -ne $g.domestic_countries) { $script:GeoDomesticCc = @($g.domestic_countries | ForEach-Object { ([string]$_).ToUpper() }) }
    if ($null -ne $g.avoid_domestic_exit) { $script:GeoAvoid = [bool]$g.avoid_domestic_exit }
    if ($null -ne $g.domestic_nodes) { $script:GeoBadNodes = @($g.domestic_nodes) }
    if ($null -ne $g.show_in_status) { $script:GeoShow = [bool]$g.show_in_status }
}
Read-GeoConfig $script:Cfg
$script:ClashCoreCfgFile = Join-Path $script:Root 'state\clash_core.yaml'
$script:SakuraCoreCfgFile = Join-Path $script:Root 'state\sakura_core_cfg.json'
$script:SakuraCacheDays  = if ($script:Cfg.sakura -and $null -ne $script:Cfg.sakura.cache_days) { [double]$script:Cfg.sakura.cache_days } else { 2 }
$script:SakuraSubUrl     = if ($script:Cfg.sakura -and $script:Cfg.sakura.sub_url) { [string]$script:Cfg.sakura.sub_url } else { '' }
$script:ClashCoreSecret  = ''
$script:CoreLogDir       = Join-Path $script:Root 'logs'
$script:OverlayWarned    = $false
$script:RelayPort      = [int]$script:Cfg.relay_port
$script:SocksPort      = [int]$script:Cfg.socks_port
$script:CfgMTime       = (Get-Item $cfgPath).LastWriteTime
if (Test-Path $cfgLocal) { $m = (Get-Item $cfgLocal).LastWriteTime; if ($m -gt $script:CfgMTime) { $script:CfgMTime = $m } }
$script:ThrEvery       = [int]$script:Cfg.speed.throughput_every_seconds
$script:ThrMinGap      = [int]$script:Cfg.speed.throughput_min_gap_seconds
$script:RelayBackend   = $null
$script:CurFail        = 0
$script:CurProbeFails  = 0
$script:Cand           = $null
$script:CandCycles     = 0
$script:BothDeadLogged = $false
$script:ThrClash       = -1.0
$script:ThrSakura      = -1.0
$script:LastThrTime    = [datetime]::MinValue
$script:LastThrTry     = [datetime]::MinValue
$script:SwapOrder      = $false
$script:PreTakeover    = $true
$script:VergeChanged   = $false

function Get-TestUrl { return [string]$script:TestUrls[$script:TestUrlIdx] }
function Format-Kbs([double]$k) { if ($k -lt 0) { return '--' } else { return ('{0:N0}' -f $k) } }
function Format-Ms([double]$m)  { if ($m -lt 0) { return '--' } else { return ('{0:N0}ms' -f $m) } }
function Format-Health([int]$ok) { if ($ok -lt 0) { return '--' } else { return ([string]$ok) } }

function New-Side {
    param($Obj, [string]$Key)
    return [PSCustomObject]@{
        Key = $Key; Name = [string]$Obj.name; Enabled = if ($null -ne $Obj.enabled) { [bool]$Obj.enabled } else { $true }
        Exe = [string]$Obj.app_exe; CoreExe = [string]$Obj.core_exe
        ProxyPort = [int]$Obj.proxy_port; ApiBase = [string]$Obj.api_base; ApiPort = [int]$Obj.api_port
        Auth = ''; GuiPid = 0; ApiOk = $false; ApiFails = 0; SwitchApiFails = 0
        DeadCycles = 0; CtlRestarts = 0; LaunchedByUs = $false
        LastLaunch = [datetime]::MinValue; Slow = 0; LastSwitch = [datetime]::MinValue
        MainGroup = $null; Kbs = -1.0; ProbeMs = -1.0; Ready = $false; Blacklist = @{}
        ThrHistory = @(); LastAuthTry = [datetime]::MinValue; NodeFailStreak = 0; RapidCrashes = 0
    }
}
$script:Sides = @{
    clash  = New-Side $script:Cfg.clash  'clash'
    sakura = New-Side $script:Cfg.sakura 'sakura'
}

# ---------- 本机流量记账 / local traffic accounting ----------
# 目的: 回答"这台机器把多少流量压在了哪条线"。数据来自中转层实际搬运的字节数,
#       不含直连流量, 也不等于机场账号的总用量(账号还含其它设备/其它程序)。
# 落盘 state\traffic.json(已被 .gitignore 排除), 每 60 秒原子写一次, 强杀最多丢 1 分钟。
try { [WdRelay]::SetKnownPorts($script:Sides.clash.ProxyPort, $script:Sides.sakura.ProxyPort) } catch { }
$script:TrafficFile     = Join-Path $script:Root 'state\traffic.json'
$script:TrafficSince    = (Get-Date -Format 'yyyy-MM-dd')
$script:TrafficLast     = @{ cUp = [long]0; cDown = [long]0; sUp = [long]0; sDown = [long]0 }
$script:TrafficDay      = @{ date = (Get-Date -Format 'yyyy-MM-dd'); cUp = [long]0; cDown = [long]0; sUp = [long]0; sDown = [long]0 }
$script:TrafficTotal    = @{ cUp = [long]0; cDown = [long]0; sUp = [long]0; sDown = [long]0 }
$script:LastTrafficSave = [datetime]::MinValue
$script:TrafficKeys     = @('cUp', 'cDown', 'sUp', 'sDown')

function Format-Bytes {
    param([double]$Bytes)
    if ($Bytes -lt 0) { return '--' }
    if ($Bytes -lt 1024) { return ('{0:N0}B' -f $Bytes) }
    if ($Bytes -lt 1048576) { return ('{0:N1}KB' -f ($Bytes / 1024)) }
    if ($Bytes -lt 1073741824) { return ('{0:N1}MB' -f ($Bytes / 1048576)) }
    return ('{0:N2}GB' -f ($Bytes / 1073741824))
}

function Get-TrafficSession {
    $s = ''
    try { $s = [WdRelay]::Stats() } catch { }
    if (-not $s) { return @{ cUp = 0; cDown = 0; sUp = 0; sDown = 0 } }
    $p = $s.Split('|')
    return @{ cUp = [long]$p[0]; cDown = [long]$p[1]; sUp = [long]$p[2]; sDown = [long]$p[3] }
}

function Read-TrafficStore {
    if (-not (Test-Path $script:TrafficFile)) { return }
    try {
        $o = Get-Content $script:TrafficFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($o.since) { $script:TrafficSince = [string]$o.since }
        if ($o.day) {
            $script:TrafficDay = @{ date = [string]$o.day.date
                cUp = [long]$o.day.clash_up; cDown = [long]$o.day.clash_down
                sUp = [long]$o.day.sakura_up; sDown = [long]$o.day.sakura_down }
        }
        if ($o.total) {
            $script:TrafficTotal = @{ cUp = [long]$o.total.clash_up; cDown = [long]$o.total.clash_down
                sUp = [long]$o.total.sakura_up; sDown = [long]$o.total.sakura_down }
        }
        if ($script:TrafficDay.date -ne (Get-Date -Format 'yyyy-MM-dd')) {
            $script:TrafficDay = @{ date = (Get-Date -Format 'yyyy-MM-dd'); cUp = [long]0; cDown = [long]0; sUp = [long]0; sDown = [long]0 }
        }
    } catch { }
}

function Save-TrafficStore {
    $cur = Get-TrafficSession
    $today = Get-Date -Format 'yyyy-MM-dd'
    if ($script:TrafficDay.date -ne $today) {
        # 跨天: 新的一天从 0 开始(累计 total 不重置)
        $script:TrafficDay = @{ date = $today; cUp = [long]0; cDown = [long]0; sUp = [long]0; sDown = [long]0 }
    }
    foreach ($k in $script:TrafficKeys) {
        $delta = [long]$cur[$k] - [long]$script:TrafficLast[$k]
        if ($delta -lt 0) { $delta = 0 }
        if ($delta -gt 0) {
            $script:TrafficDay[$k]   = [long]$script:TrafficDay[$k] + $delta
            $script:TrafficTotal[$k] = [long]$script:TrafficTotal[$k] + $delta
        }
    }
    $script:TrafficLast = $cur
    $script:LastTrafficSave = Get-Date
    $obj = [ordered]@{
        updated     = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        since       = $script:TrafficSince
        note        = 'local traffic through the watchdog relay (bytes). NOT account quota.'
        day         = [ordered]@{ date = $script:TrafficDay.date
                                  clash_up = $script:TrafficDay.cUp; clash_down = $script:TrafficDay.cDown
                                  sakura_up = $script:TrafficDay.sUp; sakura_down = $script:TrafficDay.sDown }
        total       = [ordered]@{ clash_up = $script:TrafficTotal.cUp; clash_down = $script:TrafficTotal.cDown
                                  sakura_up = $script:TrafficTotal.sUp; sakura_down = $script:TrafficTotal.sDown }
    }
    try {
        $tmp = "$($script:TrafficFile).tmp"
        [System.IO.File]::WriteAllText($tmp, ($obj | ConvertTo-Json -Depth 5), $U8NoBom)
        Move-Item -LiteralPath $tmp -Destination $script:TrafficFile -Force
    } catch { }
}

function Get-TrafficBrief {
    $c = [double]$script:TrafficDay.cUp + [double]$script:TrafficDay.cDown
    $s = [double]$script:TrafficDay.sUp + [double]$script:TrafficDay.sDown
    return ('今日 C {0} / S {1}' -f (Format-Bytes $c), (Format-Bytes $s))
}

Read-TrafficStore
$script:TrafficDayStart = [double]$script:TrafficDay.cUp + [double]$script:TrafficDay.cDown + [double]$script:TrafficDay.sUp + [double]$script:TrafficDay.sDown
if ($script:TrafficDayStart -gt 0) {
    Write-Log ("本机记账(今日): Clash ↑{0} ↓{1} | Sakura ↑{2} ↓{3}" -f `
        (Format-Bytes $script:TrafficDay.cUp), (Format-Bytes $script:TrafficDay.cDown), `
        (Format-Bytes $script:TrafficDay.sUp), (Format-Bytes $script:TrafficDay.sDown)) 'INFO'
}

Write-Log ("配置: 中转={0} 间隔={1}s 探测={2} 吞吐每{3}s/{4}KB 低速阈值={5}KB/s" -f `
    $script:RelayPort, $script:Cfg.interval_seconds, $script:ProbeUrl, `
    $script:ThrEvery, [Math]::Round([double]$script:Cfg.speed.max_bytes / 1024), $script:MinK) 'INFO'

# ---------- 退出钩子 ----------
try { [WdCleanup]::Init($script:PidFile, $script:BackupFile, $script:RelayPort) } catch { }
try { [WdCleanup]::ExtraFiles = @($script:MarkerFile, $script:StopFile) } catch { }
# 作业对象: 本进程无论怎么死(关窗/强杀/崩溃), 内核都会被系统连带终止, 不留孤儿
try {
    if ([WdJob]::Create()) { Write-Log '已创建作业对象(内核随看门狗退出而终止)' 'INFO' }
    else { Write-Log '作业对象创建失败(改为 PID 记录强杀兜底)' 'WARN' }
} catch { Write-Log ('作业对象初始化失败: ' + $_.Exception.Message) 'WARN' }
try { [WdCleanup]::InstallHandler(); Write-Log '已注册退出钩子(关窗/注销/关机: 立即杀内核 + 还原代理 + 清状态)' 'INFO' } catch { Write-Log ('退出钩子注册失败: ' + $_.Exception.Message) 'WARN' }
try {
    $null = [Console]::add_CancelKeyPress({
        param($sender, $e)
        $e.Cancel = $true
        $script:Stop = $true
    })
} catch { }

$script:ConsoleInteractive = $false
try { $null = [Console]::KeyAvailable; $script:ConsoleInteractive = $true } catch { $script:ConsoleInteractive = $false }

# ================= 基础工具 =================
function Test-ListenPort {
    param([int]$Port)
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $t = $c.ConnectAsync('127.0.0.1', $Port)
        if (-not $t.Wait(400)) { return $false }
        return [bool]$c.Connected
    } catch { return $false }
    finally { try { $c.Close() } catch { } }
}

function Get-ExeProcess {
    param([string]$Exe)
    Get-Process -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $Exe } catch { $false }
    } | Select-Object -First 1
}

function Stop-Tree {
    param([int]$ProcId)
    if ($ProcId -le 0) { return }
    try { & taskkill.exe /PID $ProcId /T /F 2>&1 | Out-Null } catch { }
}

# 把刚启动的内核放进作业对象(看门狗一死, 内核被系统连带杀死)
function Add-JobMember {
    param($Proc, [string]$Tag)
    try {
        if ($null -eq $Proc) { return }
        $id = [int]$Proc.Id
        if ($id -le 0) { return }
        if ([WdJob]::Add($id)) { Write-Log "内核已纳入作业对象: $Tag (PID $id)" 'INFO' }
        else { Write-Log "内核未能纳入作业对象: $Tag (PID $id)，将按 PID 记录兜底强杀" 'WARN' }
    } catch { }
}

# ---------- 异常退出守护(proxy-guard): 被强杀也能还原系统代理 ----------
function Stop-Guardian {
    $gf = Join-Path $script:Root 'state\guard.pid'
    try {
        if (Test-Path $gf) {
            $gid = 0
            $txt = ([System.IO.File]::ReadAllText($gf)).Trim()
            if ($txt -match '^\d+$') { $gid = [int]$txt }
            if ($gid -gt 0 -and $gid -ne $PID) {
                $gp = Get-CimInstance Win32_Process -Filter "ProcessId=$gid" -ErrorAction SilentlyContinue
                # 只杀确实是本项目的守护进程, 绝不误杀.
                # WMI 创建的进程 CommandLine 可能为空 -> 退一步: 空命令行 + powershell.exe 才认
                # (PID 来自我们自己的 state\guard.pid, 不是扫描来的)
                $isGuard = $false
                if ($gp) {
                    if ($gp.CommandLine -and $gp.CommandLine -like '*proxy-guard.ps1*') { $isGuard = $true }
                    elseif ([string]::IsNullOrWhiteSpace([string]$gp.CommandLine) -and $gp.Name -eq 'powershell.exe') { $isGuard = $true }
                }
                if ($isGuard) {
                    Stop-Process -Id $gid -Force -ErrorAction SilentlyContinue
                }
            }
            Remove-Item $gf -Force -ErrorAction SilentlyContinue
        }
    } catch { }
}

function Test-GuardianAlive {
    $gf = Join-Path $script:Root 'state\guard.pid'
    if (-not (Test-Path $gf)) { return $false }
    $gid = 0
    try {
        $txt = ([System.IO.File]::ReadAllText($gf)).Trim()
        if ($txt -match '^\d+$') { $gid = [int]$txt }
    } catch { return $false }
    if ($gid -le 0) { return $false }
    $gp = Get-CimInstance Win32_Process -Filter "ProcessId=$gid" -ErrorAction SilentlyContinue
    if (-not $gp) { return $false }
    # 只认本项目的守护进程, 防止 PID 复用误判
    if ($gp.CommandLine -and $gp.CommandLine -notlike '*proxy-guard.ps1*') { return $false }
    return $true
}

function Start-Guardian {
    $gf = Join-Path $script:Root 'state\guard.pid'
    $guard = Join-Path $script:Root 'proxy-guard.ps1'
    if (-not (Test-Path $guard)) {
        Write-Log '缺少 proxy-guard.ps1，异常退出守护未启用(被强杀后需手动运行 恢复网络.cmd)' 'WARN'
        return $false
    }
    Stop-Guardian          # 先清理上一轮残留
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path $psExe)) { $psExe = 'powershell.exe' }
    # v3.8: 守护进程必须"没有控制台窗口".
    # 本机默认终端是 Windows Terminal, 任何被分配控制台(哪怕 SW_HIDE)的子进程都会多开一个
    # 终端窗口/标签 -> 用户看到"老是有弹窗". 唯一可靠的做法是 CREATE_NO_WINDOW:
    # 子进程根本不带可显示的控制台窗口. (实测: WMI 裸创建=可见; -WindowStyle Hidden=仍多开会话;
    # CREATE_NO_WINDOW=无窗口)
    $argList = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
                 '-File', ('"' + $guard + '"'), '-ParentPid', [string]$PID, '-Root', ('"' + [string]$script:Root + '"'))
    $gpid = 0
    $how = ''
    # 首选: CreateProcess + CREATE_NO_WINDOW -> 绝对没有控制台窗口(不会有任何弹窗)
    try {
        $p = [WdSpawn]::StartNoWindow($psExe, ($argList -join ' '), $script:Root)
        if ($p -gt 0) { $gpid = $p; $how = 'CREATE_NO_WINDOW(无控制台窗口)' }
        else { Write-Log 'CREATE_NO_WINDOW 创建守护失败, 回退 WMI' 'WARN' }
    } catch {
        Write-Log ('CREATE_NO_WINDOW 创建守护失败: ' + $_.Exception.Message) 'WARN'
    }
    # 回退: WMI 创建 -> 父进程 WmiPrvSE, 脱离进程树(但会多一个终端窗口)
    if ($gpid -le 0) {
        try {
            $cmdLine = ('"{0}" ' -f $psExe) + ($argList -join ' ')
            $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmdLine } -ErrorAction Stop
            if ($r -and [int]$r.ReturnValue -eq 0 -and [int]$r.ProcessId -gt 0) {
                $gpid = [int]$r.ProcessId
                $how = 'WMI(脱离进程树, 可能多一个窗口)'
            } else {
                Write-Log ('WMI 创建守护失败 (ReturnValue=' + $r.ReturnValue + ')') 'WARN'
            }
        } catch {
            Write-Log ('WMI 创建守护失败: ' + $_.Exception.Message) 'WARN'
        }
    }
    # 最后回退: 普通隐藏进程
    if ($gpid -le 0) {
        try {
            $gp = Start-Process -FilePath $psExe -ArgumentList $argList -WindowStyle Hidden -PassThru
            if ($gp) { $gpid = [int]$gp.Id; $how = 'Start-Process(继承作业对象)' }
        } catch {
            Write-Log ('异常退出守护启动失败: ' + $_.Exception.Message) 'WARN'
        }
    }
    if ($gpid -le 0) { return $false }
    try { [System.IO.File]::WriteAllText($gf, [string]$gpid, $U8NoBom) } catch { }
    Write-Log ("异常退出守护已就绪 (guard.pid={0}, 方式={1})：即使本进程被强杀，也会自动还原系统代理" -f $gpid, $how) 'EVT'
    return $true
}


function Clear-StaleRelayPort {
    param([int]$Port)
    if (-not (Test-ListenPort $Port)) { return $true }
    Write-Log ("中转口 {0} 已被占用，检查是否上次残留..." -f $Port) 'WARN'
    $root = [string]$script:Root
    $killed = 0
    # 1) 按命令行特征找上次残留的代理内核(命令行里带本项目路径)
    try {
        foreach ($pr in @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
            if ($pr.Name -notmatch '^(verge-mihomo|core|clash-verge|com\.sakuracat\.app)\.exe$') { continue }
            $cl = [string]$pr.CommandLine
            if ($cl -and $cl.IndexOf($root, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                Write-Log ("清理上次残留内核: {0} (PID {1})" -f $pr.Name, $pr.ProcessId) 'WARN'
                Stop-Tree ([int]$pr.ProcessId)
                $killed++
            }
        }
    } catch { }
    # 2) 按 state\pids.txt 补刀
    try {
        if (Test-Path $script:PidFile) {
            foreach ($line in [System.IO.File]::ReadAllLines($script:PidFile)) {
                $parts = $line -split "`t"
                if ($parts.Count -ge 2 -and $parts[0] -match '^\d+$') {
                    Write-Log ("按 PID 记录清理残留: {0} ({1})" -f $parts[1], $parts[0]) 'WARN'
                    Stop-Tree ([int]$parts[0])
                    $killed++
                }
            }
        }
    } catch { }
    # 3) 等端口释放
    for ($i = 0; $i -lt 24; $i++) {
        if (-not (Test-ListenPort $Port)) { break }
        Start-Sleep -Milliseconds 250
    }
    $free = -not (Test-ListenPort $Port)
    if ($free) {
        if ($killed -gt 0) { Write-Log ("中转口 {0} 已释放(清理 {1} 个残留进程)" -f $Port, $killed) 'EVT' }
        return $true
    }
    Write-Log ("中转口 {0} 仍被占用，无法启动" -f $Port) 'ERROR'
    return $false
}

function Invoke-WdApi {
    param([string]$Method, [string]$Url, [string]$Body, [string]$Auth, [int]$Timeout = 5000)
    $r = [WdNet]::Api($Method, $Url, $Body, $Auth, $Timeout)
    $i = $r.IndexOf('|')
    if ($i -lt 0) { return [PSCustomObject]@{ Code = 'ERR'; Ok = $false; Body = $r } }
    $code = $r.Substring(0, $i)
    return [PSCustomObject]@{ Code = $code; Ok = ($code -eq '200'); Body = $r.Substring($i + 1) }
}

function Parse-Speed {
    param([string]$Raw)
    try {
        if ($Raw.StartsWith('OK|')) {
            $f = $Raw -split '\|', 5
            if ($f.Length -ge 5) {
                $st = [int]$f[1]
                if ($st -lt 400) {
                    $k = [Convert]::ToDouble($f[4], [System.Globalization.CultureInfo]::InvariantCulture)
                    if ($k -ge 0) { return $k }
                }
            }
        }
    } catch { }
    return -1.0
}

function Parse-Probe {
    param([string]$Raw)
    try {
        if ($Raw.StartsWith('OK|')) {
            return [double]$Raw.Substring(3)
        }
    } catch { }
    return -1.0
}

function Split-Pair {
    param([string]$Raw)
    $iA = $Raw.IndexOf('[A]'); $iB = $Raw.IndexOf('[B]')
    $a = 'FAIL|PARSE'; $b = 'FAIL|PARSE'
    if ($iA -ge 0 -and $iB -gt $iA) { $a = $Raw.Substring($iA + 3, $iB - $iA - 3) }
    if ($iB -ge 0) { $b = $Raw.Substring($iB + 3) }
    return @{ A = $a; B = $b }
}

function Save-Pids {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($sk in @('clash', 'sakura')) {
        $s = $script:Sides[$sk]
        if ($script:PreTakeover -and -not $s.LaunchedByUs) { continue }
        $gui = Get-ExeProcess $s.Exe
        if ($gui) { $s.GuiPid = $gui.Id; $lines.Add("$($gui.Id)`t$($s.Exe)") }
        $core = Get-ExeProcess $s.CoreExe
        if ($core) { $lines.Add("$($core.Id)`t$($s.CoreExe)") }
    }
    try { [System.IO.File]::WriteAllLines($script:PidFile, $lines.ToArray(), $U8NoBom) } catch { }
}

# ---------- verge.yaml: 备份 / 原子修改 / 按字段还原 ----------
function Get-VergeField {
    param([string]$Text, [string]$Name)
    if ($Text -match "(?m)^\s*$([regex]::Escape($Name))\s*:\s*(.+?)\s*$") { return $Matches[1] }
    return $null
}

function Set-VergeField {
    param([string]$Text, [string]$Name, [string]$Value)
    $pattern = "(?m)^(\s*$([regex]::Escape($Name))\s*:\s*).+?$"
    if ($Text -match $pattern) { return [regex]::Replace($Text, $pattern, ("`${1}" + $Value)) }
    return $Text
}

function Write-FileAtomic {
    param([string]$Path, [string]$Content)
    $enc = New-Object System.Text.UTF8Encoding($false)
    $tmp = "$Path.wdtmp"
    try {
        [System.IO.File]::WriteAllText($tmp, $Content, $enc)
        $replaced = $false
        if (Test-Path $Path) {
            try { Remove-Item $Path -Force -ErrorAction Stop } catch { }
            $replaced = -not (Test-Path $Path)
        }
        if ($replaced) {
            Move-Item -LiteralPath $tmp -Destination $Path -Force
        } else {
            # 目标存在且删不掉(权限收紧后可能如此): 直接覆盖, 保证能写入
            [System.IO.File]::WriteAllText($Path, $Content, $enc)
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        }
    } catch {
        try { Remove-Item $tmp -Force -ErrorAction SilentlyContinue } catch { }
        throw
    }
}

function Backup-VergeYaml {
    $p = [string]$script:Cfg.clash.verge_yaml
    if (-not (Test-Path $p)) { return }
    if (-not (Test-Path $script:VergeBak)) {
        try {
            Copy-Item -LiteralPath $p -Destination $script:VergeBak -Force
            Write-Log '已备份 verge.yaml 原文件' 'INFO'
        } catch { Write-Log ('备份 verge.yaml 失败: ' + $_.Exception.Message) 'WARN' }
    }
}

function Set-VergeYaml {
    $p = [string]$script:Cfg.clash.verge_yaml
    if (-not (Test-Path $p)) { Write-Log "找不到 verge.yaml: $p" 'WARN'; return $false }
    try {
        $t = [System.IO.File]::ReadAllText($p)
        $orig = $t
        $t = $t -replace 'enable_external_controller:\s*false', 'enable_external_controller: true'
        $t = $t -replace 'enable_system_proxy:\s*true', 'enable_system_proxy: false'
        $t = $t -replace 'enable_proxy_guard:\s*true', 'enable_proxy_guard: false'
        $t = $t -replace 'enable_silent_start:\s*false', 'enable_silent_start: true'
        if ($t -ne $orig) {
            Write-FileAtomic $p $t
            $script:VergeChanged = $true
            Write-Log '已修改 verge.yaml: 开启外部控制器 / 关闭系统代理与代理守卫' 'EVT'
            return $true
        }
    } catch { Write-Log ('修改 verge.yaml 失败: ' + $_.Exception.Message) 'ERROR' }
    return $false
}

function Restore-VergeYaml {
    # 只要备份还在就按字段还原(不依赖"本次会话是否改过"), 这样上次崩溃遗留的修改也能修回来
    if (-not (Test-Path $script:VergeBak)) { return }
    $p = [string]$script:Cfg.clash.verge_yaml
    try {
        if (Test-Path $p) {
            $cur = [System.IO.File]::ReadAllText($p)
            $bak = [System.IO.File]::ReadAllText($script:VergeBak)
            $changed = $false
            foreach ($f in @('enable_external_controller', 'enable_system_proxy', 'enable_proxy_guard', 'enable_silent_start')) {
                $v = Get-VergeField $bak $f
                if ($null -ne $v) {
                    $curV = Get-VergeField $cur $f
                    if ($curV -ne $v) {
                        $cur = Set-VergeField $cur $f $v
                        $changed = $true
                    }
                }
            }
            if ($changed) {
                Write-FileAtomic $p $cur
                Write-Log '已按字段还原 verge.yaml (外部控制器/系统代理/代理守卫)' 'EVT'
            }
        }
        if (Test-Path $script:VergeBak) { Remove-Item $script:VergeBak -Force }
    } catch { Write-Log ('还原 verge.yaml 失败: ' + $_.Exception.Message) 'WARN' }
}

function Update-ClashAuth {
    $s = $script:Sides.clash
    $cands = @()
    if ($script:LaunchMode -eq 'core' -and $script:ClashCoreSecret) { $cands += $script:ClashCoreSecret }
    try {
        $cy = [System.IO.File]::ReadAllText([string]$script:Cfg.clash.clash_yaml)
        if ($cy -match '(?m)^secret:\s*(.+?)\s*$') { $cands += $Matches[1].Trim() }
    } catch { }
    $cands += ''
    foreach ($secret in ($cands | Select-Object -Unique)) {
        $r = Invoke-WdApi GET "$($s.ApiBase)/version" $null $secret 3000
        if ($r.Ok) {
            $s.Auth = $secret
            $s.ApiOk = $true
            Write-Log "Clash 控制API就绪 ($($s.ApiBase))" 'EVT'
            return $true
        }
    }
    $s.Auth = ''
    $s.ApiOk = $false
    Write-Log 'Clash 控制API认证失败(试过内核密钥/配置文件密钥/无密钥)' 'WARN'
    return $false
}

# ---------- 自适应阈值 ----------
function Get-AdaptiveMinK {
    param($Side)
    if ($Side.ThrHistory.Count -lt 3) { return $script:MinK }
    $sorted = @($Side.ThrHistory | Sort-Object)
    $med = [double]$sorted[[int]($sorted.Count / 2)]
    $th = $med * 0.3
    if ($th -lt $script:MinK) { $th = $script:MinK }
    return $th
}

function Add-ThrHistory {
    param($Side, [double]$Value)
    if ($Value -lt 0) { return }
    $Side.ThrHistory = @($Side.ThrHistory + $Value)
    if ($Side.ThrHistory.Count -gt 10) {
        $Side.ThrHistory = @($Side.ThrHistory | Select-Object -Last 10)
    }
}

# ---------- 主节点组刷新(每5分钟/模式变化) ----------
function Refresh-MainGroups {
    foreach ($sk in @('clash', 'sakura')) {
        $s = $script:Sides[$sk]
        if (-not $s.ApiOk) { continue }
        $r = Invoke-WdApi GET "$($s.ApiBase)/proxies" $null $s.Auth 4000
        if (-not $r.Ok) { continue }
        try { $px = $r.Body | ConvertFrom-Json } catch { continue }
        $old = $s.MainGroup
        $new = Resolve-MainGroup $s $px
        $s.MainGroup = $new
        if ($new -ne $old) {
            $oldTxt = if ($old) { $old } else { '(空)' }
            $newTxt = if ($new) { $new } else { '(空)' }
            Write-Log ("[{0}] 主节点组重新解析: {1} -> {2}" -f $s.Name, $oldTxt, $newTxt) 'EVT'
        }
    }
}

# ---------- 配置热加载 ----------
function Reload-ConfigIfChanged {
    try {
        $fi = Get-Item $cfgPath
        $mt = $fi.LastWriteTime
        if (Test-Path $cfgLocal) { $lt = (Get-Item $cfgLocal).LastWriteTime; if ($lt -gt $mt) { $mt = $lt } }
        if ($mt -eq $script:CfgMTime) { return }
        $script:CfgMTime = $mt
        $new = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if (Test-Path $cfgLocal) { $new = Merge-CfgDeep $new (Get-Content $cfgLocal -Raw -Encoding UTF8 | ConvertFrom-Json) }
        Expand-ConfigEnvPaths $new
    } catch {
        Write-Log ('config.json 热加载失败(保持旧配置): ' + $_.Exception.Message) 'WARN'
        return
    }
    if ([int]$new.relay_port -ne $script:RelayPort -or [int]$new.socks_port -ne $script:SocksPort) {
        Write-Log 'config.json 中中转/ SOCKS 端口有变更，需要重启看门狗才生效' 'WARN'
    }
    if ($new.launch_mode -and ([string]$new.launch_mode -ne $script:LaunchMode)) {
        Write-Log 'config.json 中 launch_mode 有变更，需要重启看门狗才生效' 'WARN'
    }
    if ($new.sakura -and $null -ne $new.sakura.cache_days) { $script:SakuraCacheDays = [double]$new.sakura.cache_days }
    if ($new.sakura -and $null -ne $new.sakura.sub_url) { $script:SakuraSubUrl = [string]$new.sakura.sub_url }
    $script:Cfg           = $new
    $script:MinK          = [double]$new.speed.min_kbs
    $script:ThrEvery      = [int]$new.speed.throughput_every_seconds
    $script:ThrMinGap     = [int]$new.speed.throughput_min_gap_seconds
    $script:ProbeUrl      = [string]$new.speed.probe_url
    $script:ProbeTimeout  = [int]$new.speed.probe_timeout_ms
    $script:TestUrls      = @($new.speed.urls)
    if ($new.prefer) {
        if ($new.prefer.side) { $script:PreferSide = [string]$new.prefer.side }
        if ($null -ne $new.prefer.stickiness) { $script:PreferStickiness = [double]$new.prefer.stickiness }
        if ($null -ne $new.prefer.return_ratio) { $script:PreferReturnRatio = [double]$new.prefer.return_ratio }
    }
    Read-GeoConfig $new
    Read-HealthConfig $new
    if ($script:TestUrlIdx -ge $script:TestUrls.Count) { $script:TestUrlIdx = 0 }
    try { Restore-ToolProxy | Out-Null; Assert-ToolProxy } catch { }
    Write-Log 'config.json 已热更新(阈值/测速源/间隔生效; 端口类需重启)' 'EVT'
}

# ---------- Clash 控制口随机密钥 ----------
function Set-NewClashSecret {
    $cy = [string]$script:Cfg.clash.clash_yaml
    if (-not (Test-Path $cy)) { return $false }
    try {
        $t = [System.IO.File]::ReadAllText($cy)
        if ($t -notmatch '(?m)^secret:\s*(.*)$') { return $false }
        $orig = $Matches[1].Trim()
        if (-not (Test-Path $script:ClashSecretBak)) {
            [System.IO.File]::WriteAllText($script:ClashSecretBak, $orig, $U8NoBom)
        }
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        $bytes = New-Object byte[] 24
        $rng.GetBytes($bytes)
        $rng.Dispose()
        $newSecret = (($bytes | ForEach-Object { $_.ToString('x2') }) -join '')
        $t = [regex]::Replace($t, '(?m)^secret:\s*.*$', "secret: $newSecret")
        Write-FileAtomic $cy $t
        Write-Log '已为 Clash 控制口生成随机密钥(退出时还原)' 'INFO'
        return $true
    } catch {
        Write-Log ('设置随机密钥失败: ' + $_.Exception.Message) 'WARN'
        return $false
    }
}

function Restore-ClashSecret {
    $cy = [string]$script:Cfg.clash.clash_yaml
    try {
        if ((Test-Path $script:ClashSecretBak) -and (Test-Path $cy)) {
            $orig = ([System.IO.File]::ReadAllText($script:ClashSecretBak)).Trim()
            $t = [System.IO.File]::ReadAllText($cy)
            $t = [regex]::Replace($t, '(?m)^secret:\s*.*$', "secret: $orig")
            Write-FileAtomic $cy $t
            Write-Log '已还原 Clash 控制口原密钥' 'EVT'
        }
        if (Test-Path $script:ClashSecretBak) { Remove-Item $script:ClashSecretBak -Force }
    } catch { Write-Log ('还原 Clash 密钥失败: ' + $_.Exception.Message) 'WARN' }
}

# ---------- 启动/关闭两侧 ----------
# ---------- 隐藏代理前端窗口 ----------
function Hide-SideWindows {
    param([int]$Seconds = 0)
    $deadline = (Get-Date).AddSeconds($Seconds)
    $total = 0
    while ($true) {
        $pids = @()
        foreach ($sk in @('clash', 'sakura')) {
            $s = $script:Sides[$sk]
            $p = Get-ExeProcess $s.Exe
            if ($p) { $pids += $p.Id }
        }
        if ($pids.Count -gt 0) {
            try { $total += [WdWin]::HideForPids(($pids -join ',')) } catch { }
        }
        if ((Get-Date) -ge $deadline) { break }
        Start-Sleep -Milliseconds 50
    }
    return $total
}

function New-RandomSecret {
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $b = New-Object byte[] 24
    $rng.GetBytes($b)
    $rng.Dispose()
    return (($b | ForEach-Object { $_.ToString('x2') }) -join '')
}

# ---------- 内核模式: Clash ----------
function Get-ClashProfileFile {
    $av = Split-Path -Parent ([string]$script:Cfg.clash.clash_yaml)
    $py = Join-Path $av 'profiles.yaml'
    if (Test-Path $py) {
        try {
            $t = [System.IO.File]::ReadAllText($py)
            if ($t -match '(?m)^current:\s*(\S+)') {
                $uid = $Matches[1].Trim()
                $f = Join-Path (Join-Path $av 'profiles') ($uid + '.yaml')
                if (Test-Path $f) { return $f }
            }
        } catch { }
    }
    $f = Get-ChildItem (Join-Path $av 'profiles') -Filter '*.yaml' -File -ErrorAction SilentlyContinue |
         Where-Object { $_.Length -gt 2048 } | Sort-Object Length -Descending | Select-Object -First 1
    if ($f) { return $f.FullName }
    return $null
}

function Test-OverlayMeaningful {
    param([string]$Path)
    try {
        $raw = [System.IO.File]::ReadAllText($Path)
        $lines = @($raw -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object {
            $_ -ne '' -and -not $_.StartsWith('#') -and -not $_.StartsWith('//')
        })
        if ($lines.Count -eq 0) { return $false }
        # 默认模板里的占位内容不算"有实质配置"
        $harmless = @('profile:', 'store-selected: true', 'prepend: []', 'append: []', 'delete: []',
                      'function main(config, profileName) {', 'return config;', '}', '[]', '{}')
        foreach ($l in $lines) { if ($harmless -notcontains $l) { return $true } }
        return $false
    } catch { return $false }
}

function Check-VergeOverlays {
    if ($script:OverlayWarned) { return }
    $script:OverlayWarned = $true
    try {
        $pdir = Join-Path (Split-Path -Parent ([string]$script:Cfg.clash.clash_yaml)) 'profiles'
        $cur = Get-ClashProfileFile
        $nonEmpty = @()
        foreach ($f in (Get-ChildItem $pdir -File -ErrorAction SilentlyContinue |
                        Where-Object { $_.Extension -in '.yaml', '.yml', '.js' })) {
            if ($cur -and ($f.FullName -eq $cur)) { continue }
            if (Test-OverlayMeaningful $f.FullName) { $nonEmpty += $f.Name }
        }
        if ($nonEmpty.Count -gt 0) {
            Write-Log ("检测到 Clash 增强层有实际配置({0})，内核模式未应用；如需与界面完全一致请把 launch_mode 改为 gui" -f ($nonEmpty -join ',')) 'WARN'
        } else {
            Write-Log 'Clash 增强层均为默认空模板，内核配置与界面一致' 'INFO'
        }
    } catch { }
}

function Build-ClashCoreConfig {
    $prof = Get-ClashProfileFile
    if (-not $prof) { Write-Log 'Clash 订阅文件未找到，无法生成内核配置' 'ERROR'; return $false }
    try {
        $t = [System.IO.File]::ReadAllText($prof)
        $s = $script:Sides.clash
        if ($t -match '(?m)^mixed-port:') { $t = [regex]::Replace($t, '(?m)^mixed-port:.*$', "mixed-port: $($s.ProxyPort)") }
        else { $t = "mixed-port: $($s.ProxyPort)`r`n" + $t }
        if ($t -match '(?m)^socks-port:') { $t = [regex]::Replace($t, '(?m)^socks-port:.*$', "socks-port: $($s.ProxyPort + 1)") }
        if ($t -match '(?m)^external-controller:') { $t = [regex]::Replace($t, '(?m)^external-controller:.*$', "external-controller: 127.0.0.1:$($s.ApiPort)") }
        else { $t = "external-controller: 127.0.0.1:$($s.ApiPort)`r`n" + $t }
        if ($t -match '(?m)^secret:') { $t = [regex]::Replace($t, '(?m)^secret:.*$', "secret: $($script:ClashCoreSecret)") }
        else { $t = "secret: $($script:ClashCoreSecret)`r`n" + $t }
        if ($t -match '(?m)^allow-lan:') { $t = [regex]::Replace($t, '(?m)^allow-lan:.*$', 'allow-lan: false') }
        if ($t -match '(?m)^mode:') { $t = [regex]::Replace($t, '(?m)^mode:.*$', 'mode: rule') }
        if ($t -match '(?m)^log-level:') { $t = [regex]::Replace($t, '(?m)^log-level:.*$', 'log-level: info') }

        # 强制关闭 TUN: 内核模式没有管理员权限, 且系统代理已由看门狗接管
        if ([regex]::IsMatch($t, '(?ms)^tun:\s*\r?\n(?:[ \t]+.*\r?\n?)+')) {
            $t = [regex]::Replace($t, '(?ms)^tun:\s*\r?\n(?:[ \t]+.*\r?\n?)+', "tun:`r`n  enable: false`r`n")
        } else {
            $t = "tun:`r`n  enable: false`r`n" + $t
        }

        # 自定义前置规则(优先级最高): 用于覆盖订阅里"把某域名判成直连"的规则
        #   例: chat.z.ai 解析到国内 IP, 命中 RULE-SET,cn,DIRECT -> 直连 -> 网站看到真实国内 IP
        #   写成 DOMAIN,chat.z.ai,<代理组> 就能强制走代理节点
        $pre = @()
        try { if ($script:Cfg.clash.PSObject.Properties['prepend_rules'] -and $script:Cfg.clash.prepend_rules) { $pre = @($script:Cfg.clash.prepend_rules) } } catch { }
        if ($pre.Count -gt 0) {
            $lines = @()
            foreach ($r in $pre) {
                $rule = ([string]$r).Trim()
                if (-not $rule) { continue }
                $parts = $rule -split ','
                $target = ''
                if ($parts.Count -ge 3) { $target = $parts[$parts.Count - 1].Trim() }
                if ($target -and $target -notin @('DIRECT', 'REJECT', 'PASS')) {
                    $pat1 = '(?m)name:\s*' + [regex]::Escape($target) + '\s*[,}]'
                    $exists = [regex]::IsMatch($t, $pat1)
                    if (-not $exists) {
                        Write-Log ("前置规则已跳过(目标 '$target' 不在当前订阅里): $rule") 'WARN'
                        continue
                    }
                }
                $lines += ("    - '" + ($rule -replace "'", "''") + "'")
            }
            if ($lines.Count -gt 0) {
                $mRules = [regex]::Match($t, '(?m)^rules:[ \t]*\r?\n')
                if ($mRules.Success) {
                    $block = ($lines -join "`r`n") + "`r`n"
                    $t = $t.Insert($mRules.Index + $mRules.Length, $block)
                    Write-Log ("已写入 {0} 条自定义前置规则(优先于订阅规则)" -f $lines.Count) 'EVT'
                } else {
                    Write-Log '订阅里没有 rules: 段，自定义前置规则未写入' 'WARN'
                }
            }
        }

        Write-FileAtomic $script:ClashCoreCfgFile $t
        Protect-CacheFile $script:ClashCoreCfgFile
        Check-VergeOverlays
        Write-Log ("Clash 内核配置已生成(来源 {0}, {1:N1}KB, TUN已关闭)" -f (Split-Path $prof -Leaf), ((Get-Item $script:ClashCoreCfgFile).Length / 1KB)) 'INFO'
        return $true
    } catch {
        Write-Log ('生成 Clash 内核配置失败: ' + $_.Exception.Message) 'ERROR'
        return $false
    }
}

# ---------- 内核模式: SakuraCat ----------
function Invoke-SakuraCapture {
    $s = $script:Sides.sakura
    $workdir = Split-Path -Parent $s.CoreExe
    $tmp = Join-Path $workdir 'config.json.tmp'
    Write-Log 'SakuraCat 需要前端生成明文配置(仅首次或缓存过期时)，正在启动前端抓取...' 'WARN'
    # 先停掉我们自己可能在跑的内核，避免它占着端口导致前端内核起不来
    try { Close-Side 'sakura' } catch { }
    try { if (Test-Path $tmp) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue } } catch { }
    $captured = $false
    try {
        Start-Process -FilePath $s.Exe -WorkingDirectory (Split-Path -Parent $s.Exe) | Out-Null
        $deadline = (Get-Date).AddSeconds(45)
        while ((Get-Date) -lt $deadline -and -not $captured) {
            # 前端窗口一出现就藏起来，减少闪烁
            try {
                $g = Get-ExeProcess $s.Exe
                if ($g) { [void][WdWin]::HideForPids([string]$g.Id) }
            } catch { }
            if (Test-Path $tmp) {
                try {
                    $fs = [System.IO.File]::Open($tmp, 'Open', 'Read', 'ReadWrite')
                    $ms = New-Object System.IO.MemoryStream
                    $fs.CopyTo($ms)
                    $fs.Close()
                    if ($ms.Length -gt 1024) {
                        [System.IO.File]::WriteAllBytes($script:SakuraCoreCfgFile, $ms.ToArray())
                        Protect-CacheFile $script:SakuraCoreCfgFile
                        $captured = $true
                    }
                } catch { }
            }
            Start-Sleep -Milliseconds 15
        }
    } catch { }
    Close-Side 'sakura'
    if ($captured) {
        Write-Log ("SakuraCat 明文配置已缓存 ({0:N1}KB)，以后启动无需前端" -f ((Get-Item $script:SakuraCoreCfgFile).Length / 1KB)) 'EVT'
    } else {
        Write-Log 'SakuraCat 配置抓取失败，将回退到前端模式' 'WARN'
    }
    [void](Repair-SakuraDns)
    return $captured
}

function Repair-SakuraDns {
    # 机场节点域名会被国内 UDP DNS 投毒：拿到毒 IP 后 TLS 直接被重置(EOF)，整侧节点全灭。
    # 只保留 DoH/DoT 解析器，缓存每次过期/复用时都修一遍。
    if (-not (Test-Path $script:SakuraCoreCfgFile)) { return $false }
    try {
        $j = Get-Content $script:SakuraCoreCfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $j.dns -or -not $j.dns.servers) { return $false }
        $changed = $false
        for ($i = 0; $i -lt $j.dns.servers.Count; $i++) {
            $s = $j.dns.servers[$i]
            if ($s.type -eq 'group' -and $s.servers) {
                $keep = @($s.servers | Where-Object { $_ -notlike '*udp*' })
                if ($keep.Count -gt 0 -and $keep.Count -ne @($s.servers).Count) { $s.servers = $keep; $changed = $true }
            }
        }
        if (-not $changed) { return $false }
        [System.IO.File]::WriteAllText($script:SakuraCoreCfgFile, ($j | ConvertTo-Json -Depth 40), $U8NoBom)
        Write-Log 'SakuraCat 配置已去掉 UDP DNS（只留 DoH/DoT），避免毒 IP 打空整侧节点' 'EVT'
        return $true
    } catch { return $false }
}

function Get-SakuraLiveEndpoints {
    # 机场会换节点域名: 快照里的老域名现在解析成一堆野 IP(整侧 502/EOF).
    # 订阅链接里的地址才是当前的; 这里只取 地址/端口/密码/SNI, 骨架(规则/分组)仍用快照.
    if (-not $script:SakuraSubUrl) { return $null }
    $proxy = $null
    if (Test-ListenPort $script:Sides.clash.ProxyPort) { $proxy = "http://127.0.0.1:$($script:Sides.clash.ProxyPort)" }
    elseif (Test-ListenPort $script:RelayPort) { $proxy = "http://127.0.0.1:$($script:RelayPort)" }
    else { Write-Log 'Sakura 订阅刷新: 没有可用代理(Clash 未就绪)，稍后重试' 'WARN'; return $null }
    try {
        $r = Invoke-WebRequest -Uri $script:SakuraSubUrl -Proxy $proxy -UserAgent 'clash-verge/2.4.2' `
            -UseBasicParsing -TimeoutSec 30
        $t = [string]$r.Content
    } catch {
        Write-Log ('Sakura 订阅刷新失败: ' + $_.Exception.Message) 'WARN'
        return $null
    }
    if ($t -notmatch 'proxies:') { Write-Log 'Sakura 订阅内容不是 Clash 配置，忽略' 'WARN'; return $null }
    $rx = [regex]"(?m)^\s*-\s*\{\s*name:\s*'?(?<n>[^',}]+?)'?,\s*type:\s*trojan,\s*server:\s*(?<s>[^,]+?),\s*port:\s*(?<p>\d+),\s*password:\s*(?<w>[^,]+?),\s*udp:\s*true(?:,\s*sni:\s*(?<ni>[^,}]+?))?"
    $map = @{}
    foreach ($m in $rx.Matches($t)) {
        $map[$m.Groups['n'].Value.Trim()] = [pscustomobject]@{
            Server = $m.Groups['s'].Value.Trim()
            Port   = [int]$m.Groups['p'].Value
            Pass   = $m.Groups['w'].Value.Trim()
            Sni    = if ($m.Groups['ni'].Success) { $m.Groups['ni'].Value.Trim() } else { '' }
        }
    }
    if ($map.Count -eq 0) { Write-Log 'Sakura 订阅里没解析到节点，忽略' 'WARN'; return $null }
    return $map
}

function Update-SakuraEndpoints {
    if (-not $script:SakuraSubUrl) { return $false }
    if (-not (Test-Path $script:SakuraCoreCfgFile)) { return $false }
    $map = Get-SakuraLiveEndpoints
    if (-not $map) { return $false }
    try { $j = Get-Content $script:SakuraCoreCfgFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $false }
    if (-not $j.outbounds) { return $false }
    $changed = 0; $miss = 0
    foreach ($o in @($j.outbounds)) {
        if ($o.type -ne 'trojan') { continue }
        $k = [string]$o.tag
        if (-not $map.ContainsKey($k)) { $miss++; continue }
        $v = $map[$k]
        if ($o.server -ne $v.Server -or [int]$o.server_port -ne $v.Port -or $o.password -ne $v.Pass) { $changed++ }
        $o.server = $v.Server
        $o.server_port = $v.Port
        $o.password = $v.Pass
        if ($v.Sni) {
            if (-not $o.tls) { $o | Add-Member -NotePropertyName tls -NotePropertyValue ([pscustomobject]@{ enabled = $true }) -Force }
            $o.tls.enabled = $true
            $o.tls.server_name = $v.Sni
            if ($null -eq $o.tls.insecure) { $o.tls | Add-Member -NotePropertyName insecure -NotePropertyValue $true -Force }
        }
    }
    if ($changed -eq 0) { return $false }
    [System.IO.File]::WriteAllText($script:SakuraCoreCfgFile, ($j | ConvertTo-Json -Depth 40), $U8NoBom)
    Write-Log ("Sakura 节点地址已按订阅刷新 ({0} 个变更; 快照里没有的 {1} 个新节点未加)" -f $changed, $miss) 'EVT'
    return $true
}

function Set-SakuraRuleMode {
    # 前端把模式存成 global(全量走节点): 国内流量也去耗机场额度, 体检也被拖慢.
    # 每次内核起来后改回 rule(国内直连, 只有外网走节点).
    $s = $script:Sides.sakura
    $r = Invoke-WdApi PATCH "$($s.ApiBase)/configs" '{"mode":"rule"}' $s.Auth 4000
    if ($r.Ok -or $r.Code -eq '204') { return $true }
    Write-Log ("Sakura 运行模式设置失败: HTTP {0} {1}" -f $r.Code, $r.Body) 'WARN'
    return $false
}
function Test-SakuraCfgValid {
    try {
        $j = Get-Content $script:SakuraCoreCfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
        return [bool]($j.inbounds -and $j.outbounds)
    } catch { return $false }
}

function Test-SakuraCacheUsable {
    if (-not (Test-Path $script:SakuraCoreCfgFile)) { return $false }
    $age = ((Get-Date) - (Get-Item $script:SakuraCoreCfgFile).LastWriteTime).TotalDays
    if ($age -gt $script:SakuraCacheDays) { return $false }
    return (Test-SakuraCfgValid)
}

function Get-SakuraCoreConfig {
    [void](Repair-SakuraDns)
    if (Test-Path $script:SakuraCoreCfgFile) {
        if ($script:SakuraSubUrl) {
            # 有订阅链接: 骨架长期有效, 每次启动只把节点地址刷成订阅里的新地址.
            # (前端可能已掉登录, 靠它重新生成配置并不可靠)
            if (Test-SakuraCfgValid) {
                [void](Update-SakuraEndpoints)
                Protect-CacheFile $script:SakuraCoreCfgFile
                return $true
            }
        } else {
            $age = ((Get-Date) - (Get-Item $script:SakuraCoreCfgFile).LastWriteTime).TotalDays
            if ($age -le $script:SakuraCacheDays -and (Test-SakuraCfgValid)) {
                Protect-CacheFile $script:SakuraCoreCfgFile
                return $true
            }
            if ($age -le $script:SakuraCacheDays) {
                Write-Log 'SakuraCat 配置缓存内容无效，重新抓取' 'WARN'
            } else {
                Write-Log ("SakuraCat 配置缓存已 {0:N1} 天，准备刷新" -f $age) 'INFO'
            }
        }
        try { Remove-Item $script:SakuraCoreCfgFile -Force -ErrorAction SilentlyContinue } catch { }
    }
    if ($script:SakuraSubUrl) {
        Write-Log 'Sakura 需要 SakuraCat 生成过一次内核配置骨架(规则/分组)，没有骨架则跳过该侧' 'ERROR'
        return $false
    }
    return (Invoke-SakuraCapture)
}

function Get-SideProc {
    param([string]$Sk)
    $s = $script:Sides[$Sk]
    if ($script:LaunchMode -eq 'core') {
        $p = Get-ExeProcess $s.CoreExe
        if ($p) { return $p }
        return (Get-ExeProcess $s.Exe)
    }
    $p = Get-ExeProcess $s.Exe
    if ($p) { return $p }
    return (Get-ExeProcess $s.CoreExe)
}

function Close-Side {
    param([string]$Sk)
    $s = $script:Sides[$Sk]
    $gui = Get-ExeProcess $s.Exe
    if ($gui) {
        try { $null = $gui.CloseMainWindow() } catch { }
        $deadline = (Get-Date).AddSeconds(4)
        while ((Get-Date) -lt $deadline) {
            if (-not (Get-ExeProcess $s.Exe)) { break }
            Start-Sleep -Milliseconds 200
        }
    }
    foreach ($exe in @($s.Exe, $s.CoreExe)) {
        $p = Get-ExeProcess $exe
        if ($p) { Stop-Tree $p.Id }
    }
    Start-Sleep -Milliseconds 300
}

function Wait-SidePorts {
    param([string]$Sk, [switch]$HideWindows)
    $s = $script:Sides[$Sk]
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline) {
        if (Test-ListenPort $s.ProxyPort) { break }
        if ($HideWindows) { [void](Hide-SideWindows -Seconds 0) }
        Start-Sleep -Milliseconds 300
    }
    if (-not (Test-ListenPort $s.ProxyPort)) {
        Write-Log "$($s.Name) 60秒内代理端口 $($s.ProxyPort) 未就绪" 'ERROR'
        return $false
    }
    $s.Ready = $true
    $dl2 = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $dl2 -and -not (Test-ListenPort $s.ApiPort)) {
        if ($HideWindows) { [void](Hide-SideWindows -Seconds 0) }
        Start-Sleep -Milliseconds 300
    }
    if (Test-ListenPort $s.ApiPort) {
        if ($Sk -eq 'clash') { Update-ClashAuth | Out-Null }
        else { $s.ApiOk = $true; if ($Sk -eq 'sakura') { $null = Set-SakuraRuleMode } }
    } else {
        $s.ApiOk = $false
        Write-Log "$($s.Name) 控制API端口 $($s.ApiPort) 未开启，该侧节点切换暂不可用" 'WARN'
    }
    Save-Pids
    Write-Log "$($s.Name) 就绪 (代理口 $($s.ProxyPort))" 'EVT'
    return $true
}

function Start-Core {
    param([string]$Sk, [switch]$NoWait)
    $s = $script:Sides[$Sk]
    $s.Ready = $false
    $newProc = $null
    if ($Sk -eq 'clash') {
        if (-not $script:ClashCoreSecret) { $script:ClashCoreSecret = New-RandomSecret }
        if (-not (Build-ClashCoreConfig)) { return $false }
        $workdir = Split-Path -Parent ([string]$script:Cfg.clash.clash_yaml)
        try {
            $newProc = Start-Process -FilePath $s.CoreExe -ArgumentList @('-d', $workdir, '-f', $script:ClashCoreCfgFile) `
                -WorkingDirectory (Split-Path -Parent $s.CoreExe) -WindowStyle Hidden `
                -RedirectStandardOutput (Join-Path $script:CoreLogDir 'core_clash.out.log') `
                -RedirectStandardError (Join-Path $script:CoreLogDir 'core_clash.err.log') -PassThru
            Write-Log '正在启动 Clash Verge 内核（无界面）...' 'EVT'
        } catch {
            Write-Log ("启动 Clash 内核失败: " + $_.Exception.Message) 'ERROR'
            return $false
        }
    } else {
        if (-not (Get-SakuraCoreConfig)) { return $false }
        $workdir = Split-Path -Parent $s.CoreExe
        try {
            $newProc = Start-Process -FilePath $s.CoreExe -ArgumentList @('run', '-c', $script:SakuraCoreCfgFile) `
                -WorkingDirectory $workdir -WindowStyle Hidden `
                -RedirectStandardOutput (Join-Path $script:CoreLogDir 'core_sakura.out.log') `
                -RedirectStandardError (Join-Path $script:CoreLogDir 'core_sakura.err.log') -PassThru
            Write-Log '正在启动 SakuraCat 内核（无界面）...' 'EVT'
        } catch {
            Write-Log ("启动 SakuraCat 内核失败: " + $_.Exception.Message) 'ERROR'
            return $false
        }
    }
    if ($newProc) { Add-JobMember $newProc $Sk }
    $s.LastLaunch = Get-Date
    $s.LaunchedByUs = $true
    if ($NoWait) {
        # 运行中重启: 不阻塞主循环, 端口就绪由后续健康检查接管
        Save-Pids
        return $true
    }
    return (Wait-SidePorts $Sk)
}

function Start-SideGui {
    param([string]$Sk)
    $s = $script:Sides[$Sk]
    $s.Ready = $false
    if ($Sk -eq 'clash') {
        Set-VergeYaml | Out-Null
        Set-NewClashSecret | Out-Null
    }
    try {
        $newProc = Start-Process -FilePath $s.Exe -WorkingDirectory (Split-Path -Parent $s.Exe) -WindowStyle Hidden -PassThru
        if ($newProc) { Add-JobMember $newProc $Sk }
        $s.LastLaunch = Get-Date
        $s.LaunchedByUs = $true
        Write-Log "正在启动 $($s.Name)(前端模式) ..." 'EVT'
    } catch {
        Write-Log "启动 $($s.Name) 失败: $($_.Exception.Message)" 'ERROR'
        return $false
    }
    return (Wait-SidePorts $Sk -HideWindows)
}

function Start-Side {
    param([string]$Sk, [switch]$Runtime)
    if (-not $script:Sides[$Sk].Enabled) { return $false }
    if ($script:LaunchMode -eq 'core') {
        if ($Runtime -and $Sk -eq 'sakura') {
            # 运行中重启: 不抓配置(会阻塞且闪窗), 缓存不可用就放弃该侧
            if (-not (Test-SakuraCacheUsable)) {
                Write-Log 'SakuraCat 配置缓存需刷新，运行中不抓取(避免闪窗)，请重启看门狗刷新' 'WARN'
                return $false
            }
            return (Start-Core -Sk $Sk -NoWait)
        }
        if (Start-Core -Sk $Sk -NoWait:$Runtime) { return $true }
        # 失败: 清掉可能损坏/陈旧的缓存, 重新生成后再试一次
        Close-Side $Sk
        if ($Sk -eq 'sakura') {
            if ($Runtime) { return $false }
            Write-Log 'SakuraCat 内核启动失败，清除配置缓存并重新抓取后重试' 'WARN'
            try { Remove-Item $script:SakuraCoreCfgFile -Force -ErrorAction SilentlyContinue } catch { }
        } else {
            Write-Log 'Clash 内核启动失败，重新生成配置后重试' 'WARN'
            try { Remove-Item $script:ClashCoreCfgFile -Force -ErrorAction SilentlyContinue } catch { }
            $script:ClashCoreSecret = New-RandomSecret
        }
        if (Start-Core -Sk $Sk -NoWait:$Runtime) { return $true }
        if ($Runtime) { return $false }
        Write-Log "$($script:Sides[$Sk].Name) 内核模式两次启动失败，回退前端模式" 'WARN'
        Close-Side $Sk
    }
    return (Start-SideGui $Sk)
}

function Ensure-Side {
    param([string]$Sk)
    $s = $script:Sides[$Sk]
    if (-not $s.Enabled) { $s.Ready = $false; return $false }
    $proc = Get-SideProc $Sk
    $portOk = Test-ListenPort $s.ProxyPort
    $apiOk = Test-ListenPort $s.ApiPort
    if ($proc -and $portOk -and $apiOk) {
        $s.GuiPid = $proc.Id
        $authOk = $true
        if ($Sk -eq 'clash') {
            $authOk = Update-ClashAuth
        } else {
            $s.ApiOk = $true
        }
        if ($authOk) {
            $s.Ready = $true
            Write-Log "采用已在运行的 $($s.Name) (PID $($proc.Id))" 'INFO'
            Save-Pids
            return $true
        }
        # 残留实例的密钥对不上(通常是上次被强杀遗留), 直接重启而不是将就采用
        Write-Log "$($s.Name) 残留实例API密钥不匹配(上次异常退出遗留)，重启该侧" 'WARN'
        Close-Side $Sk
        return (Start-Side $Sk)
    }
    if ($proc -and $portOk -and -not $apiOk) {
        Write-Log "$($s.Name) 控制API未开启，重启以启用" 'WARN'
        Close-Side $Sk
        return (Start-Side $Sk)
    }
    if ($proc) {
        Write-Log "$($s.Name) 状态异常(代理口=$portOk API口=$apiOk)，重启" 'WARN'
        Close-Side $Sk
    }
    return (Start-Side $Sk)
}

# ---------- 测量 ----------
function Measure-Probe {
    $r = [WdNet]::ProbePair($script:Sides.clash.ProxyPort, $script:Sides.sakura.ProxyPort, `
        $script:ProbeUrl, $script:ProbeTimeout, $script:SwapOrder)
    $script:SwapOrder = -not $script:SwapOrder
    $p = Split-Pair $r
    return @{ Clash = (Parse-Probe $p.A); Sakura = (Parse-Probe $p.B) }
}

function Measure-Throughput {
    param([double]$ProbeClash = -1, [double]$ProbeSakura = -1)
    # 探测是门槛: 一侧探测不通、另一侧通, 就不为那一侧白烧流量(网都走不通, 数字没意义).
    # 两侧都不通或都没测过 -> 照旧都测, 避免把"半死线路(能下载、打不开网页)"误判掉.
    $script:LastThrTry = Get-Date
    $script:LastThrTime = Get-Date
    $skipClash = ($ProbeClash -lt 0 -and $ProbeSakura -ge 0)
    $skipSak   = ($ProbeSakura -lt 0 -and $ProbeClash -ge 0)
    if ($skipClash -or $skipSak) {
        $url = Get-TestUrl
        $mx = [long]$script:Cfg.speed.max_bytes
        $to = [int]$script:Cfg.speed.timeout_ms
        $c = [double]$script:ThrClash
        $k = [double]$script:ThrSakura
        if (-not $skipClash) { $c = Parse-Speed ([WdNet]::Speed([int]$script:Sides.clash.ProxyPort, $url, $mx, $to)) }
        if (-not $skipSak)   { $k = Parse-Speed ([WdNet]::Speed([int]$script:Sides.sakura.ProxyPort, $url, $mx, $to)) }
        Write-Log ('测速跳过 {0} (探测不通, 省流量)' -f $(if ($skipClash) { 'Clash' } else { 'Sakura' })) 'INFO'
        return @{ Clash = $c; Sakura = $k }
    }
    $r = [WdNet]::SpeedSeq($script:Sides.clash.ProxyPort, $script:Sides.sakura.ProxyPort, `
        (Get-TestUrl), [long]$script:Cfg.speed.max_bytes, [int]$script:Cfg.speed.timeout_ms, $script:SwapOrder)
    $p = Split-Pair $r
    return @{ Clash = (Parse-Speed $p.A); Sakura = (Parse-Speed $p.B) }
}

function Measure-HealthSide {
    param([string]$Sk)
    $s = $script:Sides[$Sk]
    if (-not $s -or -not $s.ProxyPort) { return -1 }
    if (-not (Test-ListenPort $s.ProxyPort)) { return -1 }
    $ok = [WdNet]::RealHealth([int]$s.ProxyPort, ($script:HealthUrls -join "`n"), [int]$script:HealthTimeout)
    return [int]$ok
}

function Set-HealthResult {
    param([string]$Sk, [int]$Ok)
    if ($Ok -lt 0) { return }
    if ($Sk -eq 'clash') {
        $script:HealthClash = $Ok; $script:HealthClashAt = Get-Date
    } else {
        $script:HealthSakura = $Ok; $script:HealthSakuraAt = Get-Date
    }
    $script:HealthAt = Get-Date
}

function Get-HealthOf {
    param([string]$Sk)
    if (-not $script:HealthEnabled) { return -1 }
    if ($Sk -eq 'clash') { return [int]$script:HealthClash }
    return [int]$script:HealthSakura
}

function Test-HealthFresh {
    param([string]$Sk = '')
    if (-not $script:HealthEnabled) { return $false }
    if ($script:HealthTotal -lt 1) { return $false }
    $at = $script:HealthAt
    if ($Sk) {
        $at = if ($Sk -eq 'clash') { $script:HealthClashAt } else { $script:HealthSakuraAt }
    }
    if ($at -eq [datetime]::MinValue) { return $false }
    return (((Get-Date) - $at).TotalSeconds -lt ($script:HealthEvery * 3 + 15))
}

# 空闲侧也要定期体检: 只测当前侧的话, 另一侧的数字会一直停在启动那一次(显示 S=0/3 但实际早就好了)
function Test-HealthStale {
    param([string]$Sk)
    if (-not $script:HealthEnabled) { return $false }
    $at = if ($Sk -eq 'clash') { $script:HealthClashAt } else { $script:HealthSakuraAt }
    if ($at -eq [datetime]::MinValue) { return $true }
    return (((Get-Date) - $at).TotalSeconds -ge ($script:HealthEvery * 4))
}

function Test-SideSick {
    param([string]$Sk)
    if (-not (Test-HealthFresh $Sk)) { return $false }
    $h = Get-HealthOf $Sk
    return ($h -ge 0 -and $h -lt $script:HealthMinOk)
}

# ---------- 出口 IP / 国别守护 ----------
# 目的: 有些机场的"香港/日本"节点出口 IP 其实落在中国电信/联通号段里,
#       国际 IP 库判成 HK/JP, 但国内 IP 库(以及 z.ai 这类国内公司的站点)会判成中国,
#       于是登录页会提示"识别到你在国内站点"。本模块把出口 IP 与国别测出来并写进状态行,
#       必要时阻止切到被判定为国内的出口。
function Get-SideExitGeo {
    param([string]$Sk)
    $s = $script:Sides[$Sk]
    if (-not $s -or -not $s.ProxyPort) { return $null }
    $r = [WdNet]::Fetch([int]$s.ProxyPort, $script:GeoApi, 8000, 2000)
    if (-not $r -or -not $r.StartsWith('OK|')) { return $null }
    $parts = $r.Split('|', 3)
    if ($parts.Count -lt 3) { return $null }
    try { $j = $parts[2] | ConvertFrom-Json } catch { return $null }
    # 兼容两种格式: ip-api.com 用 query/countryCode, ipinfo.io 用 ip/country
    $ip = ''
    if ($j.query) { $ip = [string]$j.query }
    elseif ($j.ip) { $ip = [string]$j.ip }
    $cc = ''
    if ($j.countryCode) { $cc = ([string]$j.countryCode).ToUpper() }
    elseif ($j.country -and ([string]$j.country).Length -eq 2) { $cc = ([string]$j.country).ToUpper() }
    $country = ''
    if ($j.countryName) { $country = [string]$j.countryName }
    elseif ($j.country) { $country = [string]$j.country }
    if (-not $ip -or -not $cc) { return $null }
    return @{ Ip = $ip; Cc = $cc; Country = $country; Domestic = $false; At = (Get-Date) }
}

function Test-SideDomestic {
    param([string]$Sk)
    if (-not $script:GeoEnabled) { return $false }
    $st = $script:GeoState[$Sk]
    if (-not $st) { return $false }
    return [bool]$st.Domestic
}

function Get-SideExitText {
    param([string]$Sk)
    $st = $script:GeoState[$Sk]
    if (-not $st -or -not $st.Ip) { return '出口 未知' }
    $mark = if ($st.Domestic) { '(国内)' } else { '' }
    return ("出口 {0} {1}{2}" -f $st.Ip, $st.Cc, $mark)
}

function Update-ExitGeo {
    if (-not $script:GeoEnabled) { return }
    $now = Get-Date
    # 节点名变了 -> 立刻重查(出口 IP 跟着节点走)
    $nodeChanged = $false
    foreach ($sk in @('clash','sakura')) {
        try {
            $info = [string](Get-ActiveNodeInfo $sk)
            if ($info) {
                $prev = [string]$script:GeoNodeSeen[$sk]
                if ($prev -and $prev -ne $info) { $nodeChanged = $true }
                $script:GeoNodeSeen[$sk] = $info
            }
        } catch { }
    }
    if ((($now - $script:LastGeoTime).TotalSeconds -lt $script:GeoEvery) -and -not $nodeChanged) { return }
    $script:LastGeoTime = $now
    foreach ($sk in @('clash','sakura')) {
        $g = Get-SideExitGeo $sk
        if (-not $g) { continue }
        $g.Domestic = ($script:GeoDomesticCc -contains [string]$g.Cc)
        if ($script:GeoBadNodes.Count -gt 0) {
            $nm = [string]$script:GeoNodeSeen[$sk]
            foreach ($n in $script:GeoBadNodes) {
                if ($n -and $nm -and ($nm -like "*$n*")) { $g.Domestic = $true; break }
            }
        }
        $old = $script:GeoState[$sk]
        $changed = (-not $old) -or ($old.Ip -ne $g.Ip) -or ($old.Cc -ne $g.Cc) -or ([bool]$old.Domestic -ne [bool]$g.Domestic)
        $script:GeoState[$sk] = $g
        if ($changed) {
            $tag = if ($g.Domestic) { ' [判定为国内出口, 国内站点/国内 IP 库会认成中国]' } else { '' }
            Write-Log ("出口 {0}: {1} / {2} {3}{4}" -f $sk, $g.Ip, $g.Cc, $g.Country, $tag) 'EVT'
        }
    }
}

# ---------- 中转选边 ----------
function Update-Relay {
    param([double]$ClashKbs, [double]$SakKbs, [double]$ClashProbe = -1, [double]$SakProbe = -1)
    $cur = $script:RelayBackend
    if (-not $cur) { return $false }
    $curK = if ($cur -eq 'clash') { $ClashKbs } else { $SakKbs }
    $othK = if ($cur -eq 'clash') { $SakKbs } else { $ClashKbs }
    $curProbe = if ($cur -eq 'clash') { $ClashProbe } else { $SakProbe }
    $othProbe = if ($cur -eq 'clash') { $SakProbe } else { $ClashProbe }
    $othKey = if ($cur -eq 'clash') { 'sakura' } else { 'clash' }
    $prefer = [string]$script:PreferSide
    $preferK = if ($prefer -eq 'clash') { $ClashKbs } else { $SakKbs }
    $preferProbe = if ($prefer -eq 'clash') { $ClashProbe } else { $SakProbe }
    $margin = [double]$script:Cfg.switch.relay_margin
    $stick = [double]$script:PreferStickiness
    $retRatio = [double]$script:PreferReturnRatio

    # ---- 真实连通性(最硬的证据) ----
    # 测速数字只说明"大文件下载这条路顺", 真实浏览还要走 DNS/握手/多站点, 两者经常不一致.
    $hCur = Get-HealthOf $cur
    $hOth = Get-HealthOf $othKey
    $hFresh = Test-HealthFresh
    $hTot = [int]$script:HealthTotal
    $hMinOk = [int]$script:HealthMinOk
    $curSick = $hFresh -and ($hCur -ge 0) -and ($hCur -lt $hMinOk)
    $othSick = $hFresh -and ($hOth -ge 0) -and ($hOth -lt $hMinOk)
    $othWell = $hFresh -and ($hOth -ge $hMinOk)
    $preferSick = if ($prefer) { [bool](Test-SideSick $prefer) } else { $false }

    $curOk = $curK -ge $script:MinK
    $othOk = $othK -ge $script:MinK
    $preferOk = $preferK -ge $script:MinK
    # 可用 = 吞吐达标, 或"探测通但吞吐没测出来"(说明网络能走, 只是测速源不顺)
    $curUsable = $curOk -or ($curProbe -ge 0 -and $curK -lt 0)
    $othUsable = $othOk -or ($othProbe -ge 0 -and $othK -lt 0)
    $preferUsable = $preferOk -or ($preferProbe -ge 0 -and $preferK -lt 0)
    # 真实站点大面积打不开 -> 测速数字再好看也不算"可用"
    if ($curSick) { $curUsable = $false }
    if ($othSick) { $othUsable = $false }
    if ($preferSick) { $preferUsable = $false }
    if ($curUsable) { $script:CurFail = 0 } else { $script:CurFail++ }
    if ($curProbe -lt 0) { $script:CurProbeFails++ } else { $script:CurProbeFails = 0 }

    $switchTo = $null; $reason = ''
    # 出口国别守护: 另一侧出口被判为国内时, 当前侧还能用就不切过去
    $curDomestic = Test-SideDomestic $cur
    $othDomestic = Test-SideDomestic $othKey
    $geoBlock = ($script:GeoAvoid -and $othDomestic -and -not $curDomestic)
    if ($curSick -and $othWell) {
        # 保网优先: 当前侧真实站点打不开(浏览器已经在报错), 另一侧能打开 -> 立刻换,
        # 这条优先级高于测速门槛、回切比例和出口国别判断.
        $switchTo = $othKey
        $reason = ('当前侧真实连通性差({0}/{1} 站点可用)' -f $hCur, $hTot)
    } elseif ($othUsable -and $script:CurFail -ge [int]$script:Cfg.switch.fail_cycles_to_switch_relay) {
        # 当前侧连续不可用 -> 立即换到另一侧(保网优先, 即使那一侧出口被判为国内)
        $switchTo = $othKey
        $reason = "当前侧连续$($script:CurFail)次不可用"
    } elseif ($geoBlock -and $curUsable) {
        # 当前侧可用且出口正常 -> 拒绝切到国内出口
        $script:Cand = $null; $script:CandCycles = 0
        if (-not $script:GeoBlockLogged) {
            $script:GeoBlockLogged = $true
            $ip = [string]$script:GeoState[$othKey].Ip
            Write-Log ("国别守护: 拒绝切到 $othKey (出口 $ip 被判定为国内), 保持 $($cur)") 'WARN'
        }
    } elseif ($cur -eq $prefer) {
        # 当前就是偏好侧: 只有另一侧"明显更快"(要跨过更高的门槛)才切走
        if ($othOk -and $curOk -and -not $othSick -and $othProbe -ge 0 -and $othK -ge ($curK * $margin * $stick)) {
            if ($script:Cand -eq $othKey) { $script:CandCycles++ } else { $script:Cand = $othKey; $script:CandCycles = 1 }
            if ($script:CandCycles -ge [int]$script:Cfg.switch.relay_confirm_cycles) {
                $switchTo = $othKey
                $reason = ('另一侧明显更快(需超过{0}倍)' -f [Math]::Round($margin * $stick, 2))
            }
        } else {
            $script:Cand = $null; $script:CandCycles = 0
        }
    } else {
        # 当前是备用侧: 偏好侧恢复可用就切回来
        if ($script:GeoAvoid -and $curDomestic -and -not $othDomestic -and $preferUsable) {
            # 当前侧出口被判为国内, 另一侧出口正常且可用 -> 优先切回
            $switchTo = $prefer
            $reason = '当前侧出口判定为国内, 切回境外出口'
        } elseif ($preferUsable -and -not $curUsable) {
            $switchTo = $prefer
            $reason = '当前侧不可用, 回切偏好侧'
        } elseif (($script:CurProbeFails -ge [int]$script:Cfg.switch.fail_cycles_to_switch_relay) -and ($preferProbe -ge 0) -and $preferUsable) {
            # 备用侧"测速好看但探测一直失败"= 浏览器实际打不开, 不能因为数字大就赖着不走
            $switchTo = $prefer
            $reason = "当前侧延迟探测连续 $($script:CurProbeFails) 次失败, 回切偏好侧"
        } elseif ($preferOk -and $curOk -and -not $preferSick -and $preferK -ge ($curK * $retRatio)) {
            if ($script:Cand -eq $prefer) { $script:CandCycles++ } else { $script:Cand = $prefer; $script:CandCycles = 1 }
            if ($script:CandCycles -ge [int]$script:Cfg.switch.relay_confirm_cycles) {
                $switchTo = $prefer
                $reason = '偏好侧已恢复且速度接近, 切回'
            }
        } else {
            $script:Cand = $null; $script:CandCycles = 0
        }
    }
    if ($switchTo) {
        [WdRelay]::Configure($script:Sides[$switchTo].ProxyPort)
        try { [WdSocks]::Configure($script:Sides[$switchTo].ProxyPort) } catch { }
        Write-Log ("中转切换: {0} -> {1} ({2}; Clash={3}KB/s, Sakura={4}KB/s)" -f `
            $cur, $switchTo, $reason, (Format-Kbs $ClashKbs), (Format-Kbs $SakKbs)) 'EVT'
        if (Test-SideDomestic $switchTo) {
            Write-Log ('注意: 已切到 ' + $switchTo + ', 其出口 IP 被判定为国内(部分站点会提示国内站点)') 'WARN'
        }
        $script:RelayBackend = $switchTo
        $script:CurFail = 0; $script:Cand = $null; $script:CandCycles = 0
        $script:Sides[$switchTo].Slow = 0
        return $true
    }
    return $false
}

# ---------- 节点切换 ----------
function Get-LeafNodes {
    param($Proxies)
    $exclude = @('Selector', 'URLTest', 'Fallback', 'LoadBalance', 'Direct', 'Reject', 'Pass',
                 'Compatible', 'Block', 'DNS', 'Log', 'Drop', 'Relay', 'RejectDrop', 'DNSPod', 'Tor')
    $out = @()
    foreach ($p in $Proxies.proxies.PSObject.Properties) {
        $t = [string]$p.Value.type
        if ($exclude -notcontains $t -and $p.Name -ne 'GLOBAL' -and $p.Name -ne 'DIRECT' -and $p.Name -ne 'REJECT') {
            $out += $p.Name
        }
    }
    return $out
}

function Resolve-MainGroup {
    param($S, $Proxies)
    $mode = ''
    $c = Invoke-WdApi GET "$($S.ApiBase)/configs" $null $S.Auth 4000
    if ($c.Ok) { try { $mode = [string]($c.Body | ConvertFrom-Json).mode } catch { } }
    $gProp = $Proxies.proxies.PSObject.Properties['GLOBAL']
    $gType = if ($gProp) { [string]$gProp.Value.type } else { '' }
    $gNow  = if ($gProp) { [string]$gProp.Value.now } else { '' }
    $sels = @()
    foreach ($p in $Proxies.proxies.PSObject.Properties) {
        if ([string]$p.Value.type -eq 'Selector' -and $p.Name -ne 'GLOBAL') { $sels += $p.Name }
    }
    if ($mode -eq 'global') {
        if ($gProp -and $gType -eq 'Selector') { return 'GLOBAL' }
        if ($gNow -and ($sels -contains $gNow)) { return $gNow }
        if ($sels.Count -gt 0) { return $sels[0] }
        if ($gProp) { return 'GLOBAL' }
        return $null
    }
    if ($sels.Count -eq 0) {
        if ($gProp) { return 'GLOBAL' }
        return $null
    }
    $rc = Invoke-WdApi GET "$($S.ApiBase)/rules" $null $S.Auth 4000
    if ($rc.Ok) {
        try {
            $rules = ($rc.Body | ConvertFrom-Json).rules
            $cnt = @{}
            foreach ($rl in $rules) {
                $t = [string]$rl.proxy
                if ($t -and ($sels -contains $t)) { $cnt[$t] = 1 + [int]$cnt[$t] }
            }
            if ($cnt.Count -gt 0) {
                $top = $cnt.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1
                return [string]$top.Key
            }
        } catch { }
    }
    return $sels[0]
}

function Try-NodeSwitch {
    param([string]$Sk)
    $s = $script:Sides[$Sk]
    $now = Get-Date
    if (-not $s.ApiOk) { return }
    if (($now - $s.LastSwitch).TotalSeconds -lt [int]$script:Cfg.switch.node_min_interval_seconds) { return }

    $r = Invoke-WdApi GET "$($s.ApiBase)/proxies" $null $s.Auth 4000
    if (-not $r.Ok) {
        $s.SwitchApiFails++
        Write-Log "$($s.Name) 获取节点列表失败(HTTP $($r.Code))" 'WARN'
        if ($s.SwitchApiFails -ge 3 -and $s.CtlRestarts -lt [int]$script:Cfg.switch.max_side_restarts -and
            ($now - $s.LastLaunch).TotalSeconds -ge [int]$script:Cfg.switch.side_restart_cooldown_seconds) {
            $s.CtlRestarts++
            Write-Log "$($s.Name) 控制API连续失败，重启该侧(第 $($s.CtlRestarts) 次)" 'WARN'
            Close-Side $Sk
            Start-Side -Sk $Sk -Runtime | Out-Null
        }
        return
    }
    $s.SwitchApiFails = 0
    try { $px = $r.Body | ConvertFrom-Json } catch { return }

    if (-not $s.MainGroup) { $s.MainGroup = Resolve-MainGroup $s $px }
    $g = $s.MainGroup
    if (-not $g) { Write-Log "$($s.Name) 找不到可切换的节点组" 'WARN'; return }
    $gp = $px.proxies.PSObject.Properties[$g]
    if (-not $gp) { $s.MainGroup = $null; return }
    $current = [string]$gp.Value.now

    $leaves = Get-LeafNodes $px
    $gAll = @()
    try { if ($gp.Value.all) { $gAll = @($gp.Value.all) } } catch { }
    $pool = if ($gAll.Count -gt 0) { @($leaves | Where-Object { $gAll -contains $_ }) } else { @($leaves) }
    foreach ($k in @($s.Blacklist.Keys)) { if ($s.Blacklist[$k] -lt $now) { $s.Blacklist.Remove($k) } }
    $cands = @($pool | Where-Object { -not $s.Blacklist.ContainsKey($_) })
    if ($cands.Count -eq 0) { $s.Blacklist.Clear(); $cands = @($pool) }
    if ($cands.Count -eq 0) { $cands = @($leaves) }
    if ($cands.Count -eq 0) { return }

    Write-Log "$($s.Name) 正在测速 $($cands.Count) 个候选节点 ..." 'INFO'
    $batch = [WdNet]::DelayBatch($s.ApiBase, $s.Auth, ($cands -join "`n"), `
        [string]$script:Cfg.switch.delay_url, [int]$script:Cfg.switch.delay_timeout_ms, [int]$script:Cfg.switch.delay_workers)
    $rows = @()
    foreach ($line in ($batch -split "`n")) {
        if ($line -match "^(.+)\t(-?\d+)$") { $rows += [PSCustomObject]@{ Name = $Matches[1]; Delay = [int]$Matches[2] } }
    }
    $ok = @($rows | Where-Object { $_.Delay -ge 0 } | Sort-Object Delay)
    if ($ok.Count -eq 0) {
        $s.NodeFailStreak++
        Write-Log "$($s.Name) 所有候选节点测速失败(连续 $($s.NodeFailStreak) 次)" 'ERROR'
        if ($Sk -eq 'sakura' -and $s.NodeFailStreak -ge 2) {
            $s.NodeFailStreak = 0
            if ($script:SakuraSubUrl) {
                if (Update-SakuraEndpoints) {
                    Write-Log 'Sakura 全部节点不通，节点地址已按订阅刷新，重启该侧' 'WARN'
                    Close-Side 'sakura'
                    [void](Start-Side 'sakura' -Runtime)
                }
            } else {
                Write-Log 'SakuraCat 节点全部不可用，标记配置缓存过期(下次启动将自动刷新)' 'WARN'
                try { Remove-Item $script:SakuraCoreCfgFile -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
        return
    }
    $s.NodeFailStreak = 0
    $best = $ok[0]
    $target = $best.Name
    if ($target -eq $current) {
        if ($s.Slow -ge (2 * [int]$script:Cfg.switch.node_fail_cycles) -and $ok.Count -gt 1) {
            $s.Blacklist[$current] = $now.AddSeconds([int]$script:Cfg.switch.node_cooldown_seconds)
            $target = ($ok | Where-Object { $_.Name -ne $current } | Select-Object -First 1).Name
            if (-not $target) { $s.Slow = 0; return }
        } else {
            $s.Slow = 0
            Write-Log "$($s.Name) 当前节点「$current」已是测速最优，继续观察" 'INFO'
            return
        }
    }
    $body = (@{ name = $target } | ConvertTo-Json -Compress)
    $pu = Invoke-WdApi PUT "$($s.ApiBase)/proxies/$([uri]::EscapeDataString($g))" $body $s.Auth 4000
    if ($pu.Ok -or $pu.Code -eq '204') {
        $oldDelay = ($rows | Where-Object { $_.Name -eq $current } | Select-Object -First 1)
        $oldTxt = if ($oldDelay) { "$($oldDelay.Delay)ms" } else { '未知' }
        $s.LastSwitch = $now
        if ($current) { $s.Blacklist[$current] = $now.AddSeconds([int]$script:Cfg.switch.node_cooldown_seconds) }
        $s.Slow = 0
        Write-Log ("节点切换 [{0}] 组「{1}」: {2} -> {3} (新延迟 {4}ms, 旧 {5})" -f `
            $s.Name, $g, $current, $target, $best.Delay, $oldTxt) 'EVT'
    } else {
        Write-Log "$($s.Name) 切换节点失败: HTTP $($pu.Code) $($pu.Body)" 'ERROR'
    }
}

function Get-ActiveNodeInfo {
    param([string]$Sk)
    $s = $script:Sides[$Sk]
    if (-not $s.ApiOk) { return 'API不可用' }
    $r = Invoke-WdApi GET "$($s.ApiBase)/proxies" $null $s.Auth 4000
    if (-not $r.Ok) { return 'API无响应' }
    try { $px = $r.Body | ConvertFrom-Json } catch { return '?' }
    if (-not $s.MainGroup) { $s.MainGroup = Resolve-MainGroup $s $px }
    $g = $s.MainGroup
    if (-not $g) { return '?' }
    $gp = $px.proxies.PSObject.Properties[$g]
    if ($gp -and $gp.Value.now) { return "[$g] $($gp.Value.now)" }
    return $g
}

# ---------- 系统代理守护 ----------
function Assert-SysProxy {
    $cur = [WdCleanup]::Current()
    $expect = "1|127.0.0.1:$($script:RelayPort)|"
    if ($cur -ne $expect) {
        if ([WdCleanup]::Requested) { return }
        [WdCleanup]::TakeOver($script:RelayPort)
        Write-Log "检测到系统代理被改动(现: $cur)，已纠正回中转口" 'WARN'
    }
}

# ---------- 健康检查 ----------
function Update-Health {
    param([string]$Sk)
    $s = $script:Sides[$Sk]
    $now = Get-Date
    $proc = Get-SideProc $Sk
    if (-not $proc) {
        $s.DeadCycles++
        $sinceLaunch = ($now - $s.LastLaunch).TotalSeconds
        # 进程彻底消失是明确故障 -> 不需要 60 秒冷却, 立即重启; 但短时间连续崩溃要退避
        if ($sinceLaunch -ge 5) {
            if ($sinceLaunch -lt 25) { $s.RapidCrashes++ } else { $s.RapidCrashes = 0 }
            if ($s.RapidCrashes -le 5) {
                Write-Log "$($s.Name) 进程已消失，立即重启(第 $($s.DeadCycles) 次)" 'WARN'
                Start-Side -Sk $Sk -Runtime | Out-Null
            } elseif ($s.RapidCrashes -eq 6) {
                Write-Log "$($s.Name) 短时间内连续崩溃，暂停自动重启直到下次启动" 'ERROR'
            }
        }
        return
    }
    $s.GuiPid = $proc.Id
    $s.RapidCrashes = 0
    if (Test-ListenPort $s.ProxyPort) { $s.DeadCycles = 0 }
    else {
        $s.DeadCycles++
        if ($s.DeadCycles -ge 3 -and ($now - $s.LastLaunch).TotalSeconds -ge [int]$script:Cfg.switch.side_restart_cooldown_seconds) {
            Write-Log "$($s.Name) 代理端口 $($s.ProxyPort) 无响应，重启该侧" 'WARN'
            Close-Side $Sk
            Start-Side -Sk $Sk -Runtime | Out-Null
            return
        }
    }
    if (Test-ListenPort $s.ApiPort) {
        if (-not $s.ApiOk) {
            # 认证失败时限流重试, 避免每轮刷日志
            if (((Get-Date) - $s.LastAuthTry).TotalSeconds -ge 60) {
                $s.LastAuthTry = Get-Date
                if ($Sk -eq 'clash') { [void](Update-ClashAuth) } else { $s.ApiOk = $true }
            }
        }
        $s.ApiFails = 0
    } else {
        $s.ApiFails++
        if ($s.ApiFails -ge 3 -and $s.CtlRestarts -lt [int]$script:Cfg.switch.max_side_restarts -and
            ($now - $s.LastLaunch).TotalSeconds -ge [int]$script:Cfg.switch.side_restart_cooldown_seconds) {
            $s.CtlRestarts++
            Write-Log "$($s.Name) 控制API失联，重启该侧(第 $($s.CtlRestarts) 次)" 'WARN'
            Close-Side $Sk
            Start-Side -Sk $Sk -Runtime | Out-Null
        } elseif ($s.ApiFails -eq 3) {
            $s.ApiOk = $false
            Write-Log "$($s.Name) 控制API不可用，节点切换暂不可用" 'WARN'
        }
    }
}

# ---------- 等待(可响应退出) ----------
function Wait-Slice {
    param([int]$Ms)
    if ($Ms -lt 0) { $Ms = 0 }
    $done = 0
    while ($done -lt $Ms) {
        Start-Sleep -Milliseconds 250
        $done += 250
        if ($script:Stop -or [WdCleanup]::Requested) { return }
        if (Test-Path $script:StopFile) { Write-Log '检测到 STOP 标志文件，准备退出...' 'STOP'; $script:Stop = $true; return }
        if ($RunSeconds -gt 0 -and ((Get-Date) - $script:StartTime).TotalSeconds -ge $RunSeconds) { $script:Stop = $true; return }
        if ($script:ConsoleInteractive) {
            try {
                if ([Console]::KeyAvailable) {
                    $k = [Console]::ReadKey($true)
                    if ($k.Key -eq [ConsoleKey]::Q) { Write-Log '收到 Q 键，准备退出...' 'STOP'; $script:Stop = $true; return }
                }
            } catch { $script:ConsoleInteractive = $false }
        }
    }
}

# ---------- 所有权标记 ----------
function Write-OwnerMarker {
    try {
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.AppendLine("PID=$PID")
        [void]$sb.AppendLine("TIME=$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))")
        [void]$sb.AppendLine("RELAY=$($script:RelayPort)")
        if (Test-Path $script:BackupFile) {
            foreach ($line in [System.IO.File]::ReadAllLines($script:BackupFile)) { [void]$sb.AppendLine("B|$line") }
        }
        [System.IO.File]::WriteAllText($script:MarkerFile, $sb.ToString(), $U8NoBom)
    } catch { Write-Log ('写所有权标记失败: ' + $_.Exception.Message) 'WARN' }
}

function Read-OwnerMarker {
    if (-not (Test-Path $script:MarkerFile)) { return $null }
    try {
        $info = @{ PID = 0; TIME = ''; RELAY = 0; BackupLines = @() }
        foreach ($line in [System.IO.File]::ReadAllLines($script:MarkerFile)) {
            if ($line.StartsWith('B|')) { $info.BackupLines += $line.Substring(2) }
            elseif ($line -match '^PID=(\d+)') { $info.PID = [int]$Matches[1] }
            elseif ($line -match '^TIME=(.*)$') { $info.TIME = $Matches[1] }
            elseif ($line -match '^RELAY=(\d+)') { $info.RELAY = [int]$Matches[1] }
        }
        return $info
    } catch { return $null }
}

function Remove-StateFiles {
    foreach ($f in @($script:PidFile, $script:BackupFile, $script:MarkerFile, $script:StopFile)) {
        try { if (Test-Path $f) { Remove-Item $f -Force } } catch { }
    }
}

# ================= 主流程 =================
$exitCode = 0
try {
    # 0) 清理上次的 STOP 标志
    if (Test-Path $script:StopFile) { Remove-Item $script:StopFile -Force -ErrorAction SilentlyContinue }

    # 1) 自愈: 上次是否异常退出?
    $marker = Read-OwnerMarker
    if ($marker) {
        Write-Log ("检测到上次异常退出标记 (PID={0}, 时间={1})，先修复网络..." -f $marker.PID, $marker.TIME) 'WARN'
        # 用标记里保存的原值重建备份文件
        try {
            if ($marker.BackupLines.Count -gt 0) {
                [System.IO.File]::WriteAllLines($script:BackupFile, $marker.BackupLines, $U8NoBom)
            }
        } catch { }
        $note = [WdCleanup]::Restore($script:BackupFile, $script:RelayPort, $false, $false)
        Write-Log ("自愈结果: {0}" -f $note) 'WARN'
        # 丢弃陈旧状态(备份/pid/标记), 稍后以当前真实值重新备份
        Remove-StateFiles
        # 上次残留的代理进程: 按 pid 记录已丢失, 采用"发现即采用"策略(下一步 Ensure-Side 会处理)
    }

    # 1.5) 上次被强杀残留在跑的代理 -> 由 Ensure-Side 采用后统一管理

    # 1.8) 启动兜底: 若系统代理指向死端口(例如上次崩溃残留), 先关掉, 保证启动期间能上网
    try {
        $rep = [WdCleanup]::RepairDeadProxy()
        Write-Log ("启动网络兜底: {0}" -f $rep) 'INFO'
    } catch { }

    # 2) 备份当前系统代理
    if (-not (Test-Path $script:BackupFile)) {
        [WdCleanup]::WriteBackup($script:BackupFile)
        Write-Log ('已备份当前系统代理: ' + (([System.IO.File]::ReadAllLines($script:BackupFile)) -join ' | ')) 'INFO'
    }

    # 3) 备份 verge.yaml(仅前端模式会改它)
    if ($script:LaunchMode -eq 'gui') { Backup-VergeYaml }

    # 4) 中转口预检(上次残留的孤儿内核/幽灵端口自动清理)
    if (-not (Clear-StaleRelayPort $script:RelayPort)) {
        throw "中转口 $($script:RelayPort) 已被其他程序占用，请修改 config.json 的 relay_port"
    }

    # 5) 启动/采用两侧
    $okClash  = Ensure-Side 'clash'
    $okSakura = Ensure-Side 'sakura'
    if (-not $okClash -and -not $okSakura) { throw '两个代理都未能就绪（本次未接管系统代理）' }
    if (-not $okClash)  { Write-Log 'Clash Verge 不可用，本轮只用 SakuraCat' 'WARN' }
    if (-not $okSakura) { Write-Log 'SakuraCat 不可用，本轮只用 Clash Verge' 'WARN' }

    # 5.5) 隐藏两个代理的前端窗口, 只保留看门狗终端
    $hid = Hide-SideWindows -Seconds 3
    Write-Log '代理前端窗口已隐藏，只保留本终端窗口' 'EVT'

    # 6) 首轮吞吐测量(顺序)
    $thr = Measure-Throughput
    if ([Math]::Max($thr.Clash, $thr.Sakura) -lt $script:MinK -and $script:TestUrls.Count -gt 1) {
        $script:TestUrlIdx = ($script:TestUrlIdx + 1) % $script:TestUrls.Count
        Write-Log "吞吐测量失败，换测速源: $(Get-TestUrl)" 'WARN'
        $thr = Measure-Throughput
    }
    $script:ThrClash = $thr.Clash; $script:ThrSakura = $thr.Sakura
    $bestK = [Math]::Max($thr.Clash, $thr.Sakura)
    if ($bestK -lt $script:MinK) {
        throw ("两个代理首轮测速均不达标(Clash={0}KB/s, Sakura={1}KB/s)，退出且不接管系统代理" -f `
            (Format-Kbs $thr.Clash), (Format-Kbs $thr.Sakura))
    }
    # 初始选边: 偏好侧(奶云/Clash)优先, 除非另一侧明显更快或偏好侧不可用
    $pSide = $script:PreferSide
    if ($pSide) {
        $pK = if ($pSide -eq 'clash') { $thr.Clash } else { $thr.Sakura }
        $oK = if ($pSide -eq 'clash') { $thr.Sakura } else { $thr.Clash }
        $pOk = $pK -ge $script:MinK
        $oOk = $oK -ge $script:MinK
        if ($pOk) {
            # 偏好侧能用就先用它。另一侧即便测速更快, 也交给运行中的确认机制(要连续几轮、跨过更高的倍数)
            # 再切, 避免"一上来就被一发大文件测速带去备用侧, 之后再也回不来"。
            $script:RelayBackend = $pSide
        } elseif ($oOk) {
            $script:RelayBackend = if ($pSide -eq 'clash') { 'sakura' } else { 'clash' }
        } else {
            $script:RelayBackend = $pSide
        }
    } else {
        $script:RelayBackend = if ($thr.Clash -ge $thr.Sakura) { 'clash' } else { 'sakura' }
    }
    Write-Log ("首轮吞吐: Clash={0}KB/s, Sakura={1}KB/s -> 走 {2}" -f `
        (Format-Kbs $thr.Clash), (Format-Kbs $thr.Sakura), $script:RelayBackend) 'EVT'

    # 6.5) 首轮真实连通性体检: 测速好看的线路未必真能打开网页, 双方各测一遍再定选边
    if ($script:HealthEnabled) {
        $hC = Measure-HealthSide 'clash'
        $hS = Measure-HealthSide 'sakura'
        Set-HealthResult 'clash' $hC | Out-Null
        Set-HealthResult 'sakura' $hS | Out-Null
        Write-Log ("真实连通性: Clash={0}/{1}, Sakura={2}/{3} 站点可用" -f `
            (Format-Health $hC), $script:HealthTotal, (Format-Health $hS), $script:HealthTotal) 'EVT'
        $hMap = @{ clash = [int]$hC; sakura = [int]$hS }
        $chosen = $script:RelayBackend
        $otherKey = if ($chosen -eq 'clash') { 'sakura' } else { 'clash' }
        if (($hMap[$chosen] -ge 0) -and ($hMap[$chosen] -lt $script:HealthMinOk) -and
            ($hMap[$otherKey] -ge $script:HealthMinOk)) {
            Write-Log ("首轮连通性否决: {0} 只有 {1}/{2} 站点可用, 改用 {3}" -f `
                $chosen, $hMap[$chosen], $script:HealthTotal, $otherKey) 'EVT'
            $script:RelayBackend = $otherKey
        }
    }

    # 7) 启动中转 + 自检(探测)
    [WdRelay]::Configure($script:Sides[$script:RelayBackend].ProxyPort)
    [WdRelay]::Start($script:RelayPort)
    $rt = -1.0
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        for ($i = 1; $i -le 2; $i++) {
            $rt = Parse-Probe ([WdNet]::Probe($script:RelayPort, $script:ProbeUrl, $script:ProbeTimeout))
            if ($rt -ge 0) { break }
            Start-Sleep -Milliseconds 700
        }
        if ($rt -ge 0) { break }
        if ($attempt -lt 3) { Start-Sleep -Seconds 1 }
    }
    if ($rt -lt 0) {
        # 分层判断: 后端直连能不能通? 能通 -> 是中转问题(致命); 都不通 -> 多半是当前节点/网络抖动
        $direct = Parse-Probe ([WdNet]::Probe($script:Sides[$script:RelayBackend].ProxyPort, $script:ProbeUrl, $script:ProbeTimeout))
        if ($direct -ge 0) {
            throw '中转自检失败（后端代理直连正常，说明是中转层异常）'
        }
        $small = Parse-Speed ([WdNet]::Speed($script:RelayPort, (Get-TestUrl), 32768, [int]$script:Cfg.speed.timeout_ms))
        if ($small -lt 0) {
            Write-Log '中转自检未通过(探测与小额下载均失败)：可能是当前节点/网络问题，继续运行并持续观察' 'WARN'
        } else {
            Write-Log ("中转自检: 探测失败但小额下载正常({0}KB/s)，按可用处理" -f (Format-Kbs $small)) 'WARN'
        }
    }
    Write-Log ("中转 127.0.0.1:{0} 已启动并自检通过 ({1}) -> {2}" -f `
        $script:RelayPort, (Format-Ms $rt), $script:RelayBackend) 'EVT'

    # 7.5) 启动 SOCKS5 中转(17891), 与 HTTP 中转共用同一后端
    try {
        if (Test-ListenPort $script:SocksPort) {
            Write-Log "SOCKS5 端口 $($script:SocksPort) 已被占用，跳过 SOCKS5" 'WARN'
        } else {
            [WdSocks]::Configure($script:Sides[$script:RelayBackend].ProxyPort)
            [WdSocks]::Start($script:SocksPort)
            Write-Log ("SOCKS5 中转 127.0.0.1:{0} 已启动 -> {1}" -f $script:SocksPort, $script:RelayBackend) 'EVT'
        }
    } catch {
        Write-Log ('SOCKS5 中转启动失败(不影响 HTTP 中转): ' + $_.Exception.Message) 'WARN'
    }

    # 8) 记录进程 + 接管系统代理 + 写所有权标记
    $script:PreTakeover = $false
    Save-Pids
    [WdCleanup]::TakeOver($script:RelayPort)
    Write-OwnerMarker
    Write-Log "系统代理已接管 -> 127.0.0.1:$($script:RelayPort) (已写所有权标记)" 'EVT'
    # 8.1) 工具链代理: 先撤上一次强杀残留的, 再按当前配置挂上(git / 环境变量)
    try { $stale = Restore-ToolProxy; if ($stale -gt 0) { Write-Log "已撤掉上次残留的工具链代理: $stale 项" 'INFO' } } catch { }
    try { Assert-ToolProxy } catch { Write-Log ('工具链代理配置失败: ' + $_.Exception.Message) 'WARN' }
    Start-Guardian | Out-Null
    # 父进程链诊断: 若从自动化宿主(命令运行器/IDE/脚本调度器)里启动, 宿主退出/重启时
    # 可能把整棵进程树静默终止 -> 关窗处理器来不及还原系统代理. 守护进程已改为 WMI 创建
    # (父进程 WmiPrvSE, 不是本进程的子孙), 这种场景下仍能兜底还原代理.
    try {
        $chain = New-Object System.Collections.Generic.List[string]
        $cur = $PID
        for ($i = 0; $i -lt 5; $i++) {
            $pp = Get-CimInstance Win32_Process -Filter "ProcessId=$cur" -ErrorAction SilentlyContinue
            if (-not $pp) { break }
            $chain.Add(('{0}({1})' -f $pp.Name, $pp.ProcessId))
            $cur = [int]$pp.ParentProcessId
            if ($cur -le 0) { break }
        }
        Write-Log ('进程父链: ' + ($chain -join ' <- ')) 'INFO'
        $autoHost = $chain | Where-Object { $_ -match 'Harness|node\.exe|Code\.exe|devenv|python' }
        if ($autoHost) {
            Write-Log ('注意: 由自动化宿主启动 (' + ($autoHost -join ', ') + ')，宿主重启会连带终止本进程；已由守护进程兜底还原代理。长期使用请双击 启动看门狗.cmd') 'WARN'
        }
    } catch { }
    Write-Log '就绪。按 Q / Ctrl+C / 关闭窗口 = 全部退出；关机/注销会自动还原网络' 'START'

    if ($ForceThroughputTest) {
        Write-Log 'TEST: 校验两侧节点信息...' 'WARN'
        foreach ($tk in @('clash', 'sakura')) { Write-Log "TEST: [$tk] 主组节点 = $(Get-ActiveNodeInfo $tk)" 'WARN' }
    }

    # 9) 主循环
    $script:LastGroupRefresh = Get-Date
    $script:LastLogRotate = Get-Date
    $script:LastGuardCheck = Get-Date
    $script:GuardRespawns = 0
    Refresh-MainGroups
    while (-not $script:Stop -and -not [WdCleanup]::Requested -and -not (Test-Path $script:StopFile)) {
        $cycleStart = Get-Date
        if ($RunSeconds -gt 0 -and ((Get-Date) - $script:StartTime).TotalSeconds -ge $RunSeconds) { $script:Stop = $true; break }

        try {
            Reload-ConfigIfChanged
            if (((Get-Date) - $script:LastGroupRefresh).TotalSeconds -ge 300) {
                Refresh-MainGroups
                # 顺手确认工具链代理还在(被别的工具改掉/删掉能自愈; 没变时不写日志)
                try { Assert-ToolProxy } catch { }
                $script:LastGroupRefresh = Get-Date
            }
            if (((Get-Date) - $script:LastLogRotate).TotalSeconds -ge 600) {
                Rotate-Logs
                $script:LastLogRotate = Get-Date
            }

            # 守护进程存活巡检: 守护若被杀, 看门狗再被强杀就没人还原系统代理了 -> 每分钟补拉
            if (((Get-Date) - $script:LastGuardCheck).TotalSeconds -ge 60) {
                $script:LastGuardCheck = Get-Date
                if (-not (Test-GuardianAlive)) {
                    $script:GuardRespawns = [int]$script:GuardRespawns + 1
                    Write-Log ("异常退出守护已消失，重新拉起(第 {0} 次, 无窗口)" -f $script:GuardRespawns) 'WARN'
                    Start-Guardian | Out-Null
                }
            }

            Update-Health 'clash'
            Update-Health 'sakura'

            # 出口 IP / 国别检测(自带节流, 节点变化时立即刷新)
            Update-ExitGeo

            # 轻量延迟探测(每轮, 几KB)
            $pr = Measure-Probe
            $script:Sides.clash.ProbeMs = $pr.Clash
            $script:Sides.sakura.ProbeMs = $pr.Sakura

            # 是否需要做吞吐测量: 周期到 或 当前侧探测失败且另一侧健康
            $now = Get-Date
            $curKey = $script:RelayBackend
            $curProbe = if ($curKey -eq 'clash') { $pr.Clash } else { $pr.Sakura }
            $othProbe = if ($curKey -eq 'clash') { $pr.Sakura } else { $pr.Clash }
            $curThr = if ($curKey -eq 'clash') { $script:ThrClash } else { $script:ThrSakura }
            $curThrFreshGood = ((($now - $script:LastThrTime).TotalSeconds -lt 150) -and $curThr -ge $script:MinK)

            # 真实连通性体检(节流): 决定"网页到底能不能打开", 而不是"测速数字好不好看".
            # 触发: 周期到 / 中转上游连接失败 / 当前侧延迟探测失败.
            $upFailsTotal = 0
            try { $upFailsTotal = [WdRelay]::UpstreamFails } catch { }
            $upFailsDelta = [int]$upFailsTotal - [int]$script:LastUpFails
            if ($upFailsDelta -lt 0) { $upFailsDelta = 0 }
            if ($upFailsDelta -gt 0) { $script:LastUpFails = [int]$upFailsTotal }
            if ($script:HealthEnabled) {
                $needHealth = $false
                if ($script:HealthAt -eq [datetime]::MinValue) { $needHealth = $true }
                if ((($now - $script:HealthAt).TotalSeconds -ge $script:HealthEvery)) { $needHealth = $true }
                if ($upFailsDelta -ge 2) { $needHealth = $true }
                if ($curProbe -lt 0) { $needHealth = $true }
                if ($needHealth -and (($now - $script:LastHealthTry).TotalSeconds -ge $script:HealthMinGap)) {
                    $script:LastHealthTry = $now
                    $hCurNow = Measure-HealthSide $curKey
                    Set-HealthResult $curKey $hCurNow | Out-Null
                    if ($upFailsDelta -gt 0) {
                        Write-Log ("浏览器侧中转失败 {0} 次(累计 {1})" -f $upFailsDelta, $upFailsTotal) 'WARN'
                    }
                    $hOthKey = if ($curKey -eq 'clash') { 'sakura' } else { 'clash' }
                    if ($hCurNow -ge 0 -and $hCurNow -lt $script:HealthMinOk) {
                        # 当前侧疑似坏线: 马上测另一侧, 好让选边逻辑在同一轮就能换过去
                        $hOthNow = Measure-HealthSide $hOthKey
                        Set-HealthResult $hOthKey $hOthNow | Out-Null
                        Write-Log ("真实连通性: 当前侧 {0} 只有 {1}/{2} 站点可用 (另一侧 {3}/{2})" -f `
                            $curKey, $hCurNow, $script:HealthTotal, $hOthNow) 'WARN'
                    } elseif (Test-HealthStale $hOthKey) {
                        # 空闲侧也隔一阵测一次(~2 分钟, 三个站点各读首包), 免得状态行里的 S=x/3 永远是旧的
                        Set-HealthResult $hOthKey (Measure-HealthSide $hOthKey) | Out-Null
                    }
                }
            }
            $due = (($now - $script:LastThrTime).TotalSeconds -ge $script:ThrEvery)
            $urgent = ($curProbe -lt 0 -and -not $curThrFreshGood -and $othProbe -ge 0 -and (($now - $script:LastThrTry).TotalSeconds -ge $script:ThrMinGap))
            if ($due -or $urgent) {
                $thr = Measure-Throughput $pr.Clash $pr.Sakura
                if ([Math]::Max($thr.Clash, $thr.Sakura) -lt $script:MinK -and $script:TestUrls.Count -gt 1 -and
                    (($now - $script:LastUrlRotate).TotalSeconds -ge 30)) {
                    $script:TestUrlIdx = ($script:TestUrlIdx + 1) % $script:TestUrls.Count
                    $script:LastUrlRotate = Get-Date
                    Write-Log "吞吐测量失败，轮换测速源: $(Get-TestUrl)" 'WARN'
                }
                $script:ThrClash = $thr.Clash; $script:ThrSakura = $thr.Sakura
                Add-ThrHistory $script:Sides.clash $thr.Clash
                Add-ThrHistory $script:Sides.sakura $thr.Sakura
                Write-Log ("吞吐测量: Clash={0}KB/s, Sakura={1}KB/s" -f (Format-Kbs $thr.Clash), (Format-Kbs $thr.Sakura)) 'INFO'
            }

            # 选边(基于吞吐 + 探测可用性 + 偏好侧 + 真实连通性)
            Update-Relay $script:ThrClash $script:ThrSakura $pr.Clash $pr.Sakura | Out-Null

            # 当前侧健康 -> 切节点(吞吐/探测/真实连通性 三者任一异常都算)
            $active = $script:RelayBackend
            $activeProbe = if ($active -eq 'clash') { $pr.Clash } else { $pr.Sakura }
            $activeThr = if ($active -eq 'clash') { $script:ThrClash } else { $script:ThrSakura }
            $thrFresh = (($now - $script:LastThrTime).TotalSeconds -lt 150)
            $s = $script:Sides[$active]
            $effMin = Get-AdaptiveMinK $s
            $activeSick = Test-SideSick $active
            if ($thrFresh -and $activeThr -ge $effMin -and -not $activeSick) {
                # 吞吐已证明可用且真实站点也通: 即使探测失败也不切节点, 避免无谓抖动
                $s.Slow = 0
            } elseif ($activeSick -or $activeProbe -lt 0 -or ($thrFresh -and $activeThr -lt $effMin)) {
                $s.Slow++
            } else {
                $s.Slow = 0
            }
            if ($s.Slow -ge [int]$script:Cfg.switch.node_fail_cycles) { Try-NodeSwitch $active }

            # 系统代理守护
            Assert-SysProxy

            # 状态行
            $nodeInfo = Get-ActiveNodeInfo $active
            $actName = $script:Sides[$active].Name
            if ($script:PreferSide -eq $active) { $actName = "$actName ★首选" }
            $prefName = switch ($script:PreferSide) {
                'clash'  { '奶云/Clash' }
                'sakura' { 'SakuraCat' }
                default  { '无' }
            }
            $geoText = if ($script:GeoShow) { Get-SideExitText $active } else { '' }
            $sep = if ($script:GeoShow) { ' | ' } else { '' }
            $healthText = if ($script:HealthEnabled) {
                ('连通 C={0}/{1} S={2}/{3}' -f (Format-Health $script:HealthClash), $script:HealthTotal, `
                    (Format-Health $script:HealthSakura), $script:HealthTotal)
            } else { '' }
            $healthSep = if ($healthText) { ' | ' } else { '' }
            $statusLine = ("探测 Clash={0}/Sakura={1} | 吞吐 Clash={2}/Sakura={3}KB/s | 用 {4}:{5} | 中转:{6}/{7} | 节点 {8} | 连接 {9} | 首选 {10}{11}{12}{13}{14}" -f `
                (Format-Ms $pr.Clash), (Format-Ms $pr.Sakura), `
                (Format-Kbs $script:ThrClash), (Format-Kbs $script:ThrSakura), `
                $actName, $script:Sides[$active].ProxyPort, `
                $script:RelayPort, $script:SocksPort, $nodeInfo, [WdRelay]::LiveCount, $prefName, `
                $sep, $geoText, $healthSep, $healthText)
            Write-Status ($statusLine + ' | ' + (Get-TrafficBrief))

            # 记账落盘(每 60 秒一次; 强杀最多丢 1 分钟, 正常退出还会再写一次)
            if ($script:LastTrafficSave -eq [datetime]::MinValue -or (($now - $script:LastTrafficSave).TotalSeconds -ge 60)) {
                Save-TrafficStore
            }
        } catch {
            Write-Log ("循环异常: " + $_.Exception.Message) 'ERROR'
        }

        $elapsedMs = ((Get-Date) - $cycleStart).TotalMilliseconds
        $remain = ([int]$script:Cfg.interval_seconds * 1000) - [int]$elapsedMs
        Wait-Slice $remain
    }
} catch {
    Write-Log ("致命错误: " + $_.Exception.Message) 'ERROR'
    if ($_.ScriptStackTrace) { Write-Log ('位置: ' + (($_.ScriptStackTrace -split "`n")[0])) 'ERROR' }
    $exitCode = 1
} finally {
    # 先记账再清理(中转还活着时才能读到最后一笔字节)
    try {
        Save-TrafficStore
        $sess = Get-TrafficSession
        $cAll = [double]$sess.cUp + [double]$sess.cDown
        $sAll = [double]$sess.sUp + [double]$sess.sDown
        if (($cAll + $sAll) -gt 0) {
            Write-Log ("流量: 本次经中转 Clash ↑{0} ↓{1} | Sakura ↑{2} ↓{3} | 合计 {4}（本机记账, 非账号总额）" -f `
                (Format-Bytes $sess.cUp), (Format-Bytes $sess.cDown), `
                (Format-Bytes $sess.sUp), (Format-Bytes $sess.sDown), (Format-Bytes ($cAll + $sAll))) 'STAT'
        }
    } catch { }
    try {
        $tn = Restore-ToolProxy
        if ($tn -gt 0) { Write-Log "工具链代理已还原: $tn 项(git / 环境变量)" 'INFO' }
    } catch { }
    try {
        $note = [WdCleanup]::Run($script:PidFile, $script:BackupFile, $script:RelayPort, $false)
        Write-Log "退出清理完成: $note" 'STOP'
    } catch {
        Write-Log ("清理异常: " + $_.Exception.Message) 'ERROR'
    }
    try { Restore-VergeYaml } catch { }
    try { Restore-ClashSecret } catch { }
    try { Remove-StateFiles } catch { }
    try { Stop-Guardian } catch { }         # 标记已清, 守护会自行退出; 这里再兜一下保证不留进程
    try { [WdJob]::Kill() } catch { }      # 兜底: 作业内若还有漏网进程, 一并终止
    try { [WdJob]::Close() } catch { }
    Write-Log '================ 看门狗已退出 ================' 'STOP'
    try { $script:Mutex.ReleaseMutex() } catch { }
    try { $script:Mutex.Dispose() } catch { }
}
exit $exitCode
