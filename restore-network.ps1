#Requires -Version 5.1
<#
    恢复网络 - 一键修复"看门狗被强杀后系统代理指向死端口"导致的断网
    ---------------------------------------------------------------
    只做一件事: 检查并修复系统代理设置。
    不启动看门狗、不动任何代理进程、不影响你正在用的东西。
    用法: 双击 恢复网络.cmd
#>
$ErrorActionPreference = 'Stop'
$Root     = $PSScriptRoot
$RegPath  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
$U8       = New-Object System.Text.UTF8Encoding($false)
$LogDir   = Join-Path $Root 'logs'
$LogFile  = Join-Path $LogDir ("restore_{0}.log" -f (Get-Date -Format 'yyyyMMdd'))

try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
try { $Host.UI.RawUI.WindowTitle = '恢复网络' } catch { }
if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }

function Say {
    param([string]$Msg, [string]$Color = 'Gray')
    Write-Host $Msg -ForegroundColor $Color
    try { [System.IO.File]::AppendAllText($LogFile, ("[{0}] {1}`r`n" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Msg), $U8) } catch { }
}

function Test-LocalPort {
    param([int]$Port)
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $t = $c.ConnectAsync('127.0.0.1', $Port)
        if (-not $t.Wait(500)) { return $false }
        return [bool]$c.Connected
    } catch { return $false }
    finally { try { $c.Close() } catch { } }
}

function Get-ProxyState {
    $k = Get-ItemProperty -Path $RegPath -ErrorAction SilentlyContinue
    return [PSCustomObject]@{
        Enable   = if ($null -ne $k.ProxyEnable) { [int]$k.ProxyEnable } else { 0 }
        Server   = if ($k.ProxyServer) { [string]$k.ProxyServer } else { '' }
        AutoConf = if ($k.AutoConfigURL) { [string]$k.AutoConfigURL } else { '' }
    }
}

function Get-ServerPort {
    param([string]$Server)
    if (-not $Server) { return $null }
    $s = $Server
    if ($s -match '=') { $s = ($s -split ';')[0]; if ($s -match '=(.+)$') { $s = $Matches[1] } }
    if ($s -match '://') { try { return ([uri]$s).Port } catch { } }
    if ($s -match ':(\d+)\s*$') { return [int]$Matches[1] }
    return $null
}

function Test-Loopback {
    param([string]$Server)
    if (-not $Server) { return $false }
    return ($Server -match '127\.0\.0\.1|localhost|\[::1\]|^:?\d+$')
}

function Set-SystemProxy {
    param([int]$Enable, [string]$Server)
    $k = Get-ItemProperty -Path $RegPath -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $RegPath -Name ProxyEnable -Value $Enable -Type DWord
    if ([string]::IsNullOrEmpty($Server)) {
        Remove-ItemProperty -Path $RegPath -Name ProxyServer -ErrorAction SilentlyContinue
    } else {
        Set-ItemProperty -Path $RegPath -Name ProxyServer -Value $Server -Type String
    }
    if ($Enable -eq 0 -and $k.AutoConfigURL) {
        # 关闭代理时保留 PAC, 交由用户后续决定; 这里不做多余改动
    }
    # 通知系统代理设置已变更(否则部分程序仍用旧值)
    try {
        if (-not ('RestoreNet.Native' -as [type])) {
            Add-Type -Namespace RestoreNet -Name Native -MemberDefinition @'
[DllImport("user32.dll", SetLastError=true, CharSet=CharSet.Auto)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint flags, uint timeout, out UIntPtr result);
'@
        }
        $r = [UIntPtr]::Zero
        [RestoreNet.Native]::SendMessageTimeout([IntPtr]0xFFFF, 0x1A, [UIntPtr]::Zero, 'ProxyServer', 2, 5000, [ref]$r) | Out-Null
    } catch { }
}

function Test-WinInet {
    param([string]$Url)
    try {
        $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 8 -ErrorAction Stop
        return ($r.StatusCode -ge 200 -and $r.StatusCode -lt 400)
    } catch { return $false }
}

function Get-WatchdogRunning {
    # 用互斥体判断: 端口探测会被"幽灵端口"(子进程继承了监听句柄)骗到, 互斥体不会
    $m = $null
    try {
        $m = New-Object System.Threading.Mutex($false, 'Local\ProxyWatchdog_1_vpn')
        $got = $false
        try { $got = $m.WaitOne(0) }
        catch [System.Threading.AbandonedMutexException] { $got = $true }
        if ($got) { try { $m.ReleaseMutex() } catch { }; return $false }
        return $true
    } catch {
        return (Test-LocalPort 17890)
    } finally {
        if ($m) { try { $m.Dispose() } catch { } }
    }
}

# ============ 主流程 ============
Say '================ 恢复网络 ================' 'Green'

$st = Get-ProxyState
Say ("当前系统代理: ProxyEnable={0}  ProxyServer='{1}'  AutoConfigURL='{2}'" -f $st.Enable, $st.Server, $st.AutoConf)

if ($st.Enable -eq 0 -and [string]::IsNullOrEmpty($st.Server)) {
    Say '系统代理本来就是关闭状态，无需修复。' 'Green'
    Say ("联网自检: " + $(if (Test-WinInet 'http://www.baidu.com') { '正常' } else { '失败(可能没连网)' }))
    Say '================ 结束 ================' 'Green'
    exit 0
}

# 判断当前代理是不是"指向本地死端口"
$dead = $false
$port = Get-ServerPort $st.Server
if (Test-Loopback $st.Server) {
    if ($null -eq $port) {
        $dead = $true
    } elseif (-not (Test-LocalPort $port)) {
        $dead = $true
        Say ("检测到: 系统代理指向 127.0.0.1:{0}，但该端口没有程序在监听 -> 这就是断网原因。" -f $port) 'Yellow'
    }
}

if (-not $dead) {
    $ok = Test-WinInet 'http://www.baidu.com'
    if ($ok) {
        Say '系统代理指向的端口是活的，联网正常，无需修复。' 'Green'
    } else {
        Say '系统代理端口活着但联网失败，可能是代理本身/网络问题，不属于本脚本处理范围。' 'Yellow'
    }
    Say '================ 结束 ================' 'Green'
    exit 0
}

$watchdogRunning = Get-WatchdogRunning
if ($watchdogRunning) {
    Say '检测到看门狗正在运行，但系统代理指向的端口是死的，仍会修复。' 'Yellow'
}

# 选一个可用的还原目标
$targetEnable = 0
$targetServer = ''
$reason = '没有可用的代理，关闭系统代理(直连上网)'

$backupFile = Join-Path $Root 'state\sysproxy.backup'
if (Test-Path $backupFile) {
    try {
        $vals = @{}
        foreach ($line in [System.IO.File]::ReadAllLines($backupFile)) {
            $p = $line.Split([char]9, 3)
            if ($p.Length -ge 2) { $vals[$p[0]] = $p }
        }
        if ($vals.ContainsKey('ProxyServer') -and $vals['ProxyServer'][1] -eq 'SZ' -and $vals['ProxyServer'].Length -ge 3) {
            $bs = [string]$vals['ProxyServer'][2]
            $bp = Get-ServerPort $bs
            if ($bs -and $bp -and (Test-Loopback $bs) -and (Test-LocalPort $bp)) {
                $targetEnable = 1; $targetServer = $bs
                $reason = "按崩溃前备份还原到 $bs (端口存活)"
            }
        }
    } catch { }
}

if ($targetEnable -eq 0) {
    $cands = @(
        @{ Port = 12450; Server = 'http://127.0.0.1:12450'; Name = 'SakuraCat' },
        @{ Port = 7897;  Server = 'http://127.0.0.1:7897';  Name = 'Clash Verge' }
    )
    foreach ($c in $cands) {
        if (Test-LocalPort $c.Port) {
            $targetEnable = 1; $targetServer = $c.Server
            $reason = "发现 $($c.Name) 正在运行(端口 $($c.Port))，接管为系统代理"
            break
        }
    }
}

Say ("修复方案: {0}" -f $reason) 'Yellow'
Set-SystemProxy -Enable $targetEnable -Server $targetServer

# 一并撤掉看门狗加的 git / 环境变量代理, 否则 git 还指着死端口
$ownedFile = Join-Path $Root 'state\toolproxy.owned'
if (Test-Path $ownedFile) {
    $gitExe = Get-Command git.exe -ErrorAction SilentlyContinue
    foreach ($l in [System.IO.File]::ReadAllLines($ownedFile)) {
        $p = $l.Split([char]9, 3)
        if ($p.Length -lt 2) { continue }
        $old = if ($p.Length -ge 3) { [string]$p[2] } else { '' }
        try {
            if ($p[0] -eq 'git' -and $gitExe) {
                if ($old) { & $gitExe.Source config --global --replace-all $p[1] $old 2>&1 | Out-Null }
                else { & $gitExe.Source config --global --unset-all $p[1] 2>&1 | Out-Null }
            } elseif ($p[0] -eq 'env') {
                if ($old) { [Environment]::SetEnvironmentVariable($p[1], $old, 'User') }
                else { [Environment]::SetEnvironmentVariable($p[1], $null, 'User') }
            }
        } catch { }
    }
    Remove-Item $ownedFile -Force -ErrorAction SilentlyContinue
    Say '已撤掉看门狗设置的 git / 环境变量代理' 'Green'
}

Start-Sleep -Milliseconds 500
$st2 = Get-ProxyState
Say ("修复后: ProxyEnable={0}  ProxyServer='{1}'" -f $st2.Enable, $st2.Server) 'Green'

$ok = Test-WinInet 'http://www.baidu.com'
if ($ok) {
    Say '联网自检: 正常。网络已恢复。' 'Green'
} else {
    Say '联网自检: 仍然失败 —— 可能本机没联网，或代理软件没启动。' 'Red'
    Say '提示: 若你还需要走代理上网，请先启动 Clash Verge / SakuraCat，再运行本脚本。' 'Yellow'
}

# 清理崩溃残留(仅在无看门狗运行时)，避免下次启动沿用陈旧备份
if (-not $watchdogRunning) {
    foreach ($f in @('state\pids.txt', 'state\sysproxy.backup', 'state\STOP')) {
        $p = Join-Path $Root $f
        if (Test-Path $p) {
            try { Remove-Item $p -Force -ErrorAction Stop; Say "已清理残留: $f" } catch { }
        }
    }
}

Say '================ 结束 ================' 'Green'
