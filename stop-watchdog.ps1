#Requires -Version 5.1
<#
    停止看门狗 / Stop Proxy Watchdog
    ------------------------------------------------------------
    为什么需要这个脚本(而不是只写个 state\STOP 文件)?
      1) 只发信号: 看门狗如果已经卡死/被强杀, 没人读信号, 停止就"没反应";
      2) 没有反馈: 双击 .cmd 窗口一闪就关, 不知道成功还是失败;
      3) 关窗/强杀会留下孤儿内核和"幽灵端口"(子进程继承了监听句柄),
         下次启动直接报"中转口已被占用", 起不来。

    本脚本按顺序做 6 件事, 每一步都打印出来:
      1. 判断看门狗是否真的在运行(用互斥体, 不被幽灵端口骗)
      2. 写 state\STOP 请求优雅退出, 并倒计时等待
      3. 超时仍未退出 -> 按 PID 记录 + 命令行特征强制结束(看门狗 + 内核)
      4. 确认中转端口 17890/17891 已释放(否则再清一次持有者)
      5. 还原系统代理(指向死端口时关闭, 有备份则按备份还原)
      6. 清理 state 残骸并打印结果汇总

    用法:
      双击 停止看门狗.cmd          (正常用法, 结束后窗口保留, 按任意键关闭)
      powershell -File stop-watchdog.ps1 -NoPause -WaitSeconds 30   (脚本/自动化)
#>
param(
    [switch]$NoPause,
    [int]$WaitSeconds = 60
)

$ErrorActionPreference = 'Continue'
$Root       = $PSScriptRoot
$StateDir   = Join-Path $Root 'state'
$StopFile   = Join-Path $StateDir 'STOP'
$PidFile    = Join-Path $StateDir 'pids.txt'
$MarkerFile = Join-Path $StateDir 'proxy.owned'
$BackupFile = Join-Path $StateDir 'sysproxy.backup'
$RegPath    = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
$MutexName  = 'Local\ProxyWatchdog_1_vpn'
$LogDir     = Join-Path $Root 'logs'
$LogFile    = Join-Path $LogDir ('stop_{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
$U8         = New-Object System.Text.UTF8Encoding($false)

try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
try { $Host.UI.RawUI.WindowTitle = '停止看门狗 / Stop Proxy Watchdog' } catch { }
if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Force -Path $StateDir | Out-Null }
if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }

# ---------- 输出 ----------
function Say {
    param([string]$Msg = '', [string]$Color = 'Gray')
    try { Write-Host $Msg -ForegroundColor $Color } catch { Write-Host $Msg }
    try { [System.IO.File]::AppendAllText($LogFile, ('[{0}] {1}{2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Msg, "`r`n"), $U8) } catch { }
}

function Say-Step {
    param([int]$No, [int]$Total, [string]$Text)
    Say ''
    Say ('[{0}/{1}] {2}' -f $No, $Total, $Text) 'Cyan'
}

# ---------- 底层探测 ----------
function Test-TcpPort {
    param([int]$Port, [int]$TimeoutMs = 400)
    if ($Port -le 0) { return $false }
    $c = $null
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $t = $c.ConnectAsync('127.0.0.1', $Port)
        if (-not $t.Wait($TimeoutMs)) { return $false }
        return [bool]$c.Connected
    } catch { return $false }
    finally { if ($c) { try { $c.Close() } catch { } } }
}

# 用互斥体判断: 端口探测会被"幽灵端口"骗, 互斥体不会
function Test-WatchdogRunning {
    $m = $null
    try {
        $m = New-Object System.Threading.Mutex($false, $MutexName)
        $got = $false
        try { $got = $m.WaitOne(0) }
        catch [System.Threading.AbandonedMutexException] { $got = $true }   # 上一个持有者被强杀, 视为未运行
        if ($got) { try { $m.ReleaseMutex() } catch { }; return $false }
        return $true
    } catch {
        return $false
    } finally {
        if ($m) { try { $m.Dispose() } catch { } }
    }
}

# 本进程的所有祖先(PID 集合): 绝对不能杀, 否则会连带杀掉调用者的终端/上层进程
function Get-AncestorPid {
    $set = @{}
    $cur = $PID
    $guard = 0
    while ($cur -gt 0 -and $guard -lt 32) {
        $set[$cur] = $true
        $pp = 0
        try {
            $p = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $cur) -ErrorAction Stop
            $pp = [int]$p.ParentProcessId
        } catch { break }
        if ($pp -le 0 -or $set.ContainsKey($pp)) { break }
        $cur = $pp
        $guard++
    }
    return $set
}

# 本项目相关的代理进程(看门狗 / 内核 / 前端)
#   只认"命令行里带本项目路径"的进程, 且排除自身祖先链, 避免误杀(曾误杀调用者的 shell)
function Get-ProjectProcess {
    $anc = Get-AncestorPid
    $rootPath = ([string]$Root).TrimEnd('\')
    $markerPid = 0
    try {
        if (Test-Path $MarkerFile) {
            foreach ($line in [System.IO.File]::ReadAllLines($MarkerFile)) {
                if ($line -match '^PID=(\d+)') { $markerPid = [int]$Matches[1] }
            }
        }
    } catch { }

    $out = @()
    foreach ($p in @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
        $id = [int]$p.ProcessId
        if ($id -le 0 -or $anc.ContainsKey($id)) { continue }
        $cl = [string]$p.CommandLine
        $name = [string]$p.Name
        if ($name -match '^(powershell|pwsh)\.exe$') {
            # 看门狗本体: 必须是 -File ...\watchdog.ps1 (明确排除 stop-watchdog.ps1)
            if (-not $cl) { continue }
            if ($cl -match 'stop-watchdog\.ps1') { continue }
            if ($cl -match '[\\/]watchdog\.ps1("|\s|$)') {
                $out += [PSCustomObject]@{ Id = $id; Name = $name; Cmd = $cl; Kind = 'watchdog'; ByMarker = ($id -eq $markerPid) }
            }
            continue
        }
        # 代理内核/前端: 名字严格匹配, 且命令行必须指向本项目目录
        if ($name -match '^(verge-mihomo|core|clash-verge|com\.sakuracat\.app)\.exe$') {
            if ($cl -and $cl.IndexOf($rootPath, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $out += [PSCustomObject]@{ Id = $id; Name = $name; Cmd = $cl; Kind = 'core'; ByMarker = $false }
            }
        }
    }
    return $out
}

function Stop-ProcTree {
    param([int]$ProcId)
    if ($ProcId -le 0) { return }
    try { & taskkill.exe /PID $ProcId /T /F 2>&1 | Out-Null } catch { }
}

# ---------- 系统代理 ----------
function Get-ProxyState {
    $k = Get-ItemProperty -Path $RegPath -ErrorAction SilentlyContinue
    $en = 0
    if ($null -ne $k.ProxyEnable) { $en = [int]$k.ProxyEnable }
    $srv = ''
    if ($k.ProxyServer) { $srv = [string]$k.ProxyServer }
    return [PSCustomObject]@{ Enable = $en; Server = $srv }
}

function Broadcast-ProxyChange {
    try {
        if (-not ('StopWd.Native' -as [type])) {
            Add-Type -Namespace StopWd -Name Native -MemberDefinition @'
[DllImport("user32.dll", SetLastError=true, CharSet=CharSet.Auto)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint flags, uint timeout, out UIntPtr result);
'@
        }
        $r = [UIntPtr]::Zero
        [StopWd.Native]::SendMessageTimeout([IntPtr]0xFFFF, 0x1A, [UIntPtr]::Zero, 'ProxyServer', 2, 5000, [ref]$r) | Out-Null
    } catch { }
}

function Set-SystemProxy {
    param([int]$Enable, [string]$Server)
    try {
        Set-ItemProperty -Path $RegPath -Name ProxyEnable -Value $Enable -Type DWord -ErrorAction SilentlyContinue
        if ([string]::IsNullOrEmpty($Server)) {
            Remove-ItemProperty -Path $RegPath -Name ProxyServer -ErrorAction SilentlyContinue
        } else {
            Set-ItemProperty -Path $RegPath -Name ProxyServer -Value $Server -Type String -ErrorAction SilentlyContinue
        }
        Broadcast-ProxyChange
        return $true
    } catch {
        Say ('  设置系统代理失败: ' + $_.Exception.Message) 'Red'
        return $false
    }
}

# 撤掉看门狗加的 git / 环境变量代理(所有权记在 state\toolproxy.owned)
# 看门狗正常退出会自己撤; 这里兜强制结束/崩溃残留, 否则 git 和读环境变量的程序会一直戳死端口
function Restore-ToolProxy {
    $owned = Join-Path $StateDir 'toolproxy.owned'
    if (-not (Test-Path -LiteralPath $owned)) { return 0 }
    $n = 0
    $gitExe = Get-Command git.exe -ErrorAction SilentlyContinue
    foreach ($l in [System.IO.File]::ReadAllLines($owned)) {
        $p = $l.Split([char]9, 3)
        if ($p.Length -lt 2) { continue }
        $old = if ($p.Length -ge 3) { [string]$p[2] } else { '' }
        try {
            if ($p[0] -eq 'git') {
                if (-not $gitExe) { continue }
                if ($old) { & $gitExe.Source config --global --replace-all $p[1] $old 2>&1 | Out-Null }
                else { & $gitExe.Source config --global --unset-all $p[1] 2>&1 | Out-Null }
                $n++
            } elseif ($p[0] -eq 'env') {
                if ($old) { [Environment]::SetEnvironmentVariable($p[1], $old, 'User') }
                else { [Environment]::SetEnvironmentVariable($p[1], $null, 'User') }
                $n++
            }
        } catch { }
    }
    Remove-Item -LiteralPath $owned -Force -ErrorAction SilentlyContinue
    return $n
}

# 端口是否属于本看门狗的中转(17890/17891)
function Test-OwnRelayServer {
    param([string]$Server, [int[]]$Ports)
    if ([string]::IsNullOrEmpty($Server)) { return $false }
    foreach ($p in $Ports) {
        if ($Server -match (':{0}\b' -f $p)) { return $true }
    }
    return $false
}

function Get-ServerPort {
    param([string]$Server)
    if ([string]::IsNullOrEmpty($Server)) { return 0 }
    if ($Server -match ':(\d+)\s*$') { return [int]$Matches[1] }
    return 0
}

# ---------- 主流程 ----------
$total = 6
$problems = @()

$cfg = $null
try { $cfg = Get-Content -LiteralPath (Join-Path $Root 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
$RelayPort = 17890
$SocksPort = 17891
try { if ($cfg.relay_port) { $RelayPort = [int]$cfg.relay_port } } catch { }
try { if ($cfg.socks_port) { $SocksPort = [int]$cfg.socks_port } } catch { }
$ownPorts = @($RelayPort, $SocksPort)

Say ''
Say '==================================================' 'Green'
Say '  停止看门狗 / Stop Proxy Watchdog' 'Green'
Say ('  目录: {0}' -f $Root) 'DarkGray'
Say '==================================================' 'Green'

# 1) 是否在运行
Say-Step 1 $total '检查看门狗是否在运行...'
$running = Test-WatchdogRunning
$portRelay = Test-TcpPort $RelayPort
$portSocks = Test-TcpPort $SocksPort
Say ('  进程/互斥体: {0}' -f $(if ($running) { '运行中' } else { '未运行' })) $(if ($running) { 'Yellow' } else { 'Green' })
Say ('  端口 {0}: {1}    端口 {2}: {3}' -f $RelayPort, $(if ($portRelay) { '监听中' } else { '空闲' }), $SocksPort, $(if ($portSocks) { '监听中' } else { '空闲' })) 'DarkGray'
if (-not $running) {
    if ($portRelay -or $portSocks) {
        Say '  看门狗本体已经不在, 但中转端口还在监听 -> 这是上次残留的"幽灵端口", 下面一并清理。' 'Yellow'
    } else {
        Say '  看门狗没有在运行。仍会检查并清理残骸。' 'Green'
    }
}

# 2) 请求优雅退出
Say-Step 2 $total '发送停止信号, 等待看门狗自行退出...'
if ($running) {
    try { Set-Content -LiteralPath $StopFile -Value 'STOP' -Encoding ASCII -Force } catch { Say ('  写 STOP 标志失败: ' + $_.Exception.Message) 'Red' }
    $waited = 0
    $done = $false
    while ($waited -lt $WaitSeconds) {
        Start-Sleep -Milliseconds 500
        $waited += 0.5
        $stillRun = Test-WatchdogRunning
        $stillRelay = Test-TcpPort $RelayPort 200
        $stillSocks = Test-TcpPort $SocksPort 200
        if (-not $stillRun -and -not $stillRelay -and -not $stillSocks) { $done = $true; break }
        if ([int]($waited * 2) % 4 -eq 0) {
            Write-Host ('    等待中... {0:N0}s  (看门狗:{1}  端口:{2})' -f $waited, $(if ($stillRun) { '在' } else { '已退出' }), $(if ($stillRelay -or $stillSocks) { '在' } else { '已释放' })) -ForegroundColor DarkGray
        }
    }
    if ($done) { Say ('  看门狗已优雅退出 (用时 {0:N0}s)' -f $waited) 'Green' }
    else { Say ('  {0} 秒内没有退出 -> 进入强制结束' -f $WaitSeconds) 'Yellow' }
} else {
    Say '  未运行, 跳过信号等待。' 'DarkGray'
}

# 3) 强制结束(看门狗 + 内核)
Say-Step 3 $total '强制结束残留进程(看门狗 / 内核 / 前端)...'
$killedList = @()
# 先收掉"异常退出守护": 否则本脚本强杀看门狗时, 守护会把它当成异常退出而重复修复
try {
    $guardPidFile = Join-Path $StateDir 'guard.pid'
    if (Test-Path $guardPidFile) {
        $gtxt = ([System.IO.File]::ReadAllText($guardPidFile)).Trim()
        if ($gtxt -match '^\d+$') {
            $gid = [int]$gtxt
            $gp = Get-CimInstance Win32_Process -Filter "ProcessId=$gid" -ErrorAction SilentlyContinue
            if ($gp -and $gp.CommandLine -and $gp.CommandLine -like '*proxy-guard.ps1*') {
                Write-Host ('  结束 异常退出守护 (PID ' + $gid + ')') -ForegroundColor Yellow
                Stop-Process -Id $gid -Force -ErrorAction SilentlyContinue
                $killedList += ('异常退出守护 (PID {0})' -f $gid)
            }
        }
    }
} catch { }
$liveRun = Test-WatchdogRunning
$procs = Get-ProjectProcess
foreach ($p in $procs) {
    # 互斥体已空闲说明看门狗本体已退出, 此时不再动任何 shell(避免误杀)
    if ($p.Kind -eq 'watchdog' -and -not $liveRun) { continue }
    $label = '{0} (PID {1}, {2})' -f $p.Name, $p.Id, $p.Kind
    Write-Host ('  结束 ' + $label) -ForegroundColor Yellow
    Stop-ProcTree $p.Id
    $killedList += $label
}
# 按 pids.txt 补刀(命令行可能已经取不到)
try {
    if (Test-Path $PidFile) {
        foreach ($line in [System.IO.File]::ReadAllLines($PidFile)) {
            $parts = $line -split "`t"
            if ($parts.Count -ge 2 -and $parts[0] -match '^\d+$') {
                $id = [int]$parts[0]
                if (Get-Process -Id $id -ErrorAction SilentlyContinue) {
                    Write-Host ('  结束 ' + $parts[1] + ' (PID ' + $id + ', 按 PID 记录)') -ForegroundColor Yellow
                    Stop-ProcTree $id
                    $killedList += ('{0} (PID {1}, 按记录)' -f $parts[1], $id)
                }
            }
        }
    }
} catch { }
if ($killedList.Count -eq 0) { Say '  没有需要结束的进程。' 'Green' }
else { Say ('  已结束 {0} 个进程。' -f $killedList.Count) 'Green' }

# 4) 确认端口释放
Say-Step 4 $total '确认中转端口已释放...'
$freed = $false
for ($i = 0; $i -lt 40; $i++) {
    $a = Test-TcpPort $RelayPort 200
    $b = Test-TcpPort $SocksPort 200
    if (-not $a -and -not $b) { $freed = $true; break }
    Start-Sleep -Milliseconds 250
    if ($i -eq 8 -or $i -eq 20) {
        # 端口还被占: 再找一次持有者(可能是刚重启的新内核)
        foreach ($p in @(Get-ProjectProcess)) {
            if ($p.Kind -eq 'core') { Write-Host ('  端口仍被占用, 清理 ' + $p.Name + ' (PID ' + $p.Id + ')') -ForegroundColor Yellow; Stop-ProcTree $p.Id }
        }
    }
}
if ($freed) { Say ('  端口 {0} / {1} 均已释放。' -f $RelayPort, $SocksPort) 'Green' }
else {
    Say ('  端口 {0} / {1} 仍被占用, 可能被其他程序使用(看门狗未运行时可忽略)。' -f $RelayPort, $SocksPort) 'Yellow'
    $problems += ('端口 {0}/{1} 仍被占用' -f $RelayPort, $SocksPort)
}

# 5) 还原系统代理
Say-Step 5 $total '检查并还原系统代理...'
$st = Get-ProxyState
Say ('  当前: ProxyEnable={0}  ProxyServer={1}' -f $st.Enable, $(if ([string]::IsNullOrEmpty($st.Server)) { "(空)" } else { $st.Server })) 'DarkGray'
$changed = $false
if ($st.Enable -eq 1 -and (Test-OwnRelayServer $st.Server $ownPorts)) {
    # 指向本看门狗的中转口: 按备份还原, 没有备份就关闭
    $applied = $false
    if (Test-Path $BackupFile) {
        try {
            $vals = @{}
            foreach ($line in [System.IO.File]::ReadAllLines($BackupFile)) {
                $parts = $line -split "`t", 3
                if ($parts.Count -ge 2) { $vals[$parts[0]] = $parts }
            }
            $en = 0
            $srv = ''
            if ($vals.ContainsKey('ProxyEnable') -and $vals['ProxyEnable'].Count -ge 3) { [void][int]::TryParse($vals['ProxyEnable'][2], [ref]$en) }
            if ($vals.ContainsKey('ProxyServer') -and $vals['ProxyServer'].Count -ge 3 -and $vals['ProxyServer'][1] -eq 'SZ') { $srv = $vals['ProxyServer'][2] }
            if ($en -eq 1 -and -not [string]::IsNullOrEmpty($srv)) {
                $p = Get-ServerPort $srv
                if ($p -gt 0 -and -not (Test-TcpPort $p 300)) {
                    Say ('  备份里的代理端口 {0} 也已失效 -> 关闭系统代理(恢复直连)' -f $p) 'Yellow'
                    $en = 0; $srv = ''
                }
            }
            if (Set-SystemProxy -Enable $en -Server $srv) {
                Say ('  已按备份还原: ProxyEnable={0}  ProxyServer={1}' -f $en, $(if ([string]::IsNullOrEmpty($srv)) { "(空)" } else { $srv })) 'Green'
                $applied = $true
                $changed = $true
            }
        } catch { Say ('  读取备份失败: ' + $_.Exception.Message) 'Yellow' }
    }
    if (-not $applied) {
        if (Set-SystemProxy -Enable 0 -Server '') {
            Say '  无可用备份 -> 已关闭系统代理(恢复直连)' 'Green'
            $changed = $true
        }
    }
} elseif ($st.Enable -eq 1) {
    # 不由本看门狗接管: 只提示, 不动用户设置
    $p = Get-ServerPort $st.Server
    if ($p -gt 0 -and -not (Test-TcpPort $p 300)) {
        Say ('  警告: 系统代理指向本地 {0} 端口, 但该端口没有程序在监听(会断网)。' -f $p) 'Red'
        Say '  如果不是你在用别的代理软件, 请运行 恢复网络.cmd' 'Red'
        $problems += ('系统代理指向死端口 {0}' -f $p)
    } else {
        Say '  系统代理由其他程序接管, 未改动。' 'DarkGray'
    }
} else {
    Say '  系统代理已关闭(直连), 无需处理。' 'Green'
}
if (-not $changed) { Say '  代理设置保持原样。' 'DarkGray' }

# 6) 清理状态文件
Say-Step 6 $total '清理状态残骸...'

# 先撤工具链代理: 否则 git 和读环境变量的程序会一直指着已关闭的中转口
$tp = 0
try { $tp = Restore-ToolProxy } catch { }
if ($tp -gt 0) { Say ('  已撤掉工具链代理(git / 环境变量) {0} 项' -f $tp) 'Green' }
else { Say '  工具链代理无残留。' 'DarkGray' }

$removed = 0
foreach ($f in @($StopFile, $PidFile, $MarkerFile, $BackupFile, (Join-Path $StateDir 'guard.pid'))) {
    try {
        if (Test-Path $f) { Remove-Item -LiteralPath $f -Force -ErrorAction Stop; $removed++; Say ('  已删除 ' + (Split-Path $f -Leaf)) 'DarkGray' }
    } catch { Say ('  删除失败 ' + (Split-Path $f -Leaf) + ': ' + $_.Exception.Message) 'Yellow' }
}
if ($removed -eq 0) { Say '  没有残留状态文件。' 'Green' }
try {
    $left = @(Get-ChildItem -LiteralPath $StateDir -Force -ErrorAction SilentlyContinue)
    Say ('  state 目录现有 {0} 个文件: {1}' -f $left.Count, (($left | ForEach-Object { $_.Name }) -join ', ')) 'DarkGray'
} catch { }

# 汇总
Say ''
Say '==================================================' 'Green'
$finalRun = Test-WatchdogRunning
$finalRelay = Test-TcpPort $RelayPort 300
$finalSocks = Test-TcpPort $SocksPort 300
$ok = (-not $finalRun) -and (-not $finalRelay) -and (-not $finalSocks)
Say ('  看门狗进程 : {0}' -f $(if ($finalRun) { '仍在运行 ✘' } else { '已退出 ✔' })) $(if ($finalRun) { 'Red' } else { 'Green' })
Say ('  中转端口   : {0}' -f $(if ($finalRelay -or $finalSocks) { '仍被占用 ✘' } else { '已释放 ✔' })) $(if ($finalRelay -or $finalSocks) { 'Red' } else { 'Green' })
$fs = Get-ProxyState
Say ('  系统代理   : ProxyEnable={0} Server={1}' -f $fs.Enable, $(if ([string]::IsNullOrEmpty($fs.Server)) { "(空/直连)" } else { $fs.Server })) 'Green'
if ($problems.Count -gt 0) { foreach ($p in $problems) { Say ('  注意: ' + $p) 'Yellow' } }
Say ''
if ($ok) {
    Say '  完成: 看门狗、内核、中转、系统代理 都已收干净。' 'Green'
} else {
    Say '  未完全收干净, 请看上面的提示; 可再运行一次本脚本。' 'Yellow'
}
Say '==================================================' 'Green'
Say ''

$code = 0
if (-not $ok) { $code = 1 }

if (-not $NoPause) {
    try {
        Write-Host '按任意键关闭窗口...' -ForegroundColor DarkGray
        $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
    } catch { Start-Sleep -Seconds 3 }
}

exit $code
