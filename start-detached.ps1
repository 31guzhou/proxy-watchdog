#Requires -Version 5.1
<#
    start-detached.ps1 - 在"作业对象之外"启动看门狗 (D:\all\1-vpn)
    ------------------------------------------------------------------
    为什么需要它:
      如果看门狗是从"命令运行器 / 终端宿主 / 自动化脚本"里启动的, 它往往会
      继承调用方的作业对象(Job Object)。一旦调用方回收该作业(带
      KILL_ON_JOB_CLOSE), 看门狗 + 内核 + 守护会被一起静默强杀:
        * 没有 Ctrl 事件 -> 关窗处理器不执行 -> 注册表残留 ProxyEnable=1
          + 127.0.0.1:17890 -> 浏览器报"代理服务器有问题"
      用 WMI(Win32_Process.Create) 创建的进程, 父进程是 WmiPrvSE, 既不继承
      调用方控制台, 也不在调用方作业对象里, 因此不会被连带杀掉。

    手动双击 启动看门狗.cmd 不受影响(资源管理器不在这类作业里), 本脚本是给
    自动化/代理环境用的: 启动后立刻返回, 看门狗在独立控制台窗口里运行。

    用法:
        powershell -NoProfile -ExecutionPolicy Bypass -File D:\all\1-vpn\start-detached.ps1
#>

$Root = $PSScriptRoot
if (-not $Root) { $Root = Split-Path -Parent $MyInvocation.MyCommand.Path }

$launcher = Join-Path $Root '启动看门狗.cmd'
if (-not (Test-Path $launcher)) {
    Write-Host "找不到启动器: $launcher"
    exit 1
}

# 先确认没有实例在跑(单实例互斥体是唯一权威判据)
$already = $false
try {
    $mtx = New-Object System.Threading.Mutex($false, 'Local\ProxyWatchdog_1_vpn')
    try { $already = -not $mtx.WaitOne(0) } catch { $already = $false }
    if (-not $already) { try { $mtx.ReleaseMutex() } catch { } }
    try { $mtx.Dispose() } catch { }
} catch { }

if ($already) {
    Write-Host '看门狗已在运行，无需重复启动。'
    exit 0
}

# cmd /c start "" <launcher>  ->  派生一个独立控制台窗口, 且由 WMI 进程创建, 脱离调用方作业
$cmdLine = 'cmd.exe /c start "" "{0}"' -f $launcher
try {
    $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmdLine } -ErrorAction Stop
    if (-not ($r -and [int]$r.ReturnValue -eq 0)) {
        Write-Host ("WMI 启动失败, ReturnValue=" + $r.ReturnValue)
        exit 1
    }
} catch {
    Write-Host ('WMI 启动失败: ' + $_.Exception.Message)
    exit 1
}

# 等待看门狗真正就绪(最多 180 秒; 冷启动要编译内核+探速+首轮体检, 60 秒不够)
$deadline = (Get-Date).AddSeconds(180)
$ok = $false
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 700
    $listening = $false
    try {
        $c = Get-NetTCPConnection -LocalPort 17890 -State Listen -ErrorAction SilentlyContinue
        if ($c) { $listening = $true }
    } catch { }
    if ($listening) {
        try {
            $p = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
            if ([int]$p.ProxyEnable -eq 1 -and $p.ProxyServer -like '*17890*') { $ok = $true; break }
        } catch { }
    }
}

if ($ok) {
    Write-Host '看门狗已启动(独立窗口), 系统代理已接管 127.0.0.1:17890'
    exit 0
}

Write-Host '看门狗启动超时: 请查看 logs\watchdog_*.log'
exit 1
