#Requires -Version 5.1
<#
    Proxy Guard - 看门狗异常退出守护 (D:\all\1-vpn)
    ---------------------------------------------------------------
    背景: 看门狗优雅退出时会自己还原系统代理; 但如果它被"强杀"
    (任务管理器结束进程、Ctrl+Break、控制台宿主崩溃、蓝屏前强退),
    Windows 不会给任何清理机会 -> 注册表里残留 ProxyEnable=1 +
    127.0.0.1:17890, 而中转已随作业对象一起消失 -> 浏览器直接报
    "代理服务器和防火墙有问题 / 无法连接代理服务器"。

    本脚本由 watchdog.ps1 在接管系统代理后以"隐藏进程"方式拉起:
      * 独立控制台, 不属于看门狗的作业对象 -> 不会被连带杀掉
        (v3.8: WMI 创建时带 -WindowStyle Hidden, 控制台窗口隐藏, 不再弹黑窗)
      * 每秒检查一次: 看门狗还活着吗? 所有权标记 state\proxy.owned 还在吗?
      * 看门狗正常退出会删掉标记 -> 本进程立即自行退出(不留残留)
      * 看门狗异常消失且标记还在 -> 调用 watchdog.ps1 -RepairNetwork
        还原系统代理、杀掉遗留内核、清状态文件, 然后退出

    用法(仅由看门狗调用, 不要手工启动):
        powershell -NoProfile -File proxy-guard.ps1 -ParentPid <看门狗PID> -Root D:\all\1-vpn
#>
param(
    [int]$ParentPid = 0,
    [string]$Root = ''
)

if (-not $Root) { $Root = $PSScriptRoot }
if (-not $Root) { $Root = Split-Path -Parent $MyInvocation.MyCommand.Path }

$marker   = Join-Path $Root 'state\proxy.owned'
$guardPid = Join-Path $Root 'state\guard.pid'
$logFile  = Join-Path $Root ("logs\guard_{0}.log" -f (Get-Date -Format 'yyyyMMdd'))
$U8       = New-Object System.Text.UTF8Encoding($false)

function G-Log {
    param([string]$Message)
    try {
        [System.IO.File]::AppendAllText($logFile, ("[{0}] {1}`r`n" -f (Get-Date -Format 'HH:mm:ss'), $Message), $U8)
    } catch { }
}

if ($ParentPid -le 0) { G-Log '缺少 -ParentPid，守护退出'; exit 1 }

try { New-Item -ItemType Directory -Force -Path (Join-Path $Root 'logs') | Out-Null } catch { }

# 只有标记里的 PID 就是我们要盯的那只看门狗, 才继续盯
$mPid = 0
try {
    if (Test-Path $marker) {
        foreach ($l in [System.IO.File]::ReadAllLines($marker)) {
            if ($l -match '^PID=(\d+)') { $mPid = [int]$Matches[1]; break }
        }
    }
} catch { }
if ($mPid -ne 0 -and $mPid -ne $ParentPid) {
    G-Log ("标记里的 PID=$mPid 与 -ParentPid=$ParentPid 不一致，守护退出(可能是上一轮残留)")
    exit 0
}

G-Log "守护启动: 盯住 watchdog PID=$ParentPid"

# ---------- 主循环: 每秒检查两件事 ----------
# toolproxy.owned 只在"git / 环境变量代理还没撤"时存在: 关窗口那种被系统直接收走的退出,
# 看门狗来不及走到 finally, 标记已被清掉但它还在 -> 这种情况也要进修复流程.
$toolOwned = Join-Path $Root 'state\toolproxy.owned'
while ($true) {
    if (-not (Test-Path $marker) -and -not (Test-Path $toolOwned)) {
        G-Log '看门狗已正常退出(所有权标记已清除)，守护结束'
        exit 0
    }
    $alive = $false
    try {
        $p = Get-Process -Id $ParentPid -ErrorAction Stop
        $alive = -not $p.HasExited
    } catch { $alive = $false }
    if (-not $alive) { break }
    Start-Sleep -Milliseconds 1000
}

G-Log "看门狗 PID=$ParentPid 异常消失，检查网络是否需要修复..."
Start-Sleep -Milliseconds 1500      # 给可能正在进行的正常收尾留一点时间

if (-not (Test-Path $marker) -and -not (Test-Path $toolOwned)) {
    G-Log '所有权标记已清除(正常收尾)，无需修复'
    exit 0
}

# 若已经有新的看门狗实例在跑, 交给它自己自愈, 本进程不插手
$busy = $false
try {
    $mtx = New-Object System.Threading.Mutex($false, 'Local\ProxyWatchdog_1_vpn')
    try { $busy = -not $mtx.WaitOne(0) }
    catch [System.Threading.AbandonedMutexException] { $busy = $false }
    catch { $busy = $false }
    try { $mtx.ReleaseMutex() } catch { }
    try { $mtx.Dispose() } catch { }
} catch { $busy = $false }
if ($busy) {
    G-Log '检测到新的看门狗实例已在运行, 跳过修复(由它自愈)'
    exit 0
}

# ---------- 修复 ----------
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path $psExe)) { $psExe = 'powershell.exe' }
$wd = Join-Path $Root 'watchdog.ps1'
if (-not (Test-Path $wd)) {
    G-Log ('找不到 watchdog.ps1: ' + $wd + ' , 无法修复')
    exit 1
}

G-Log '开始修复: 还原系统代理 / 清理残留内核 / 清状态文件'
try {
    # v3.8: 必须用 CreateNoWindow 启动修复子进程.
    # 守护自己是没有控制台的, 若用 `& $psExe ...` 直接调, 子进程会被分配一个新控制台 ->
    # 默认终端是 Windows Terminal 时就会弹一个黑窗口. 这里显式禁止.
    # 子进程自己会把 [REPAIR] 明细写进同一个 guard 日志, 这里不再回显(避免编码不一致的乱码行).
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $psExe
    $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $wd + '" -RepairNetwork'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $pr = [System.Diagnostics.Process]::Start($psi)
    $null = $pr.StandardOutput.ReadToEnd()
    $null = $pr.StandardError.ReadToEnd()
    $null = $pr.WaitForExit(60000)
    $rc = $pr.ExitCode
    if ($null -eq $rc) { $rc = -1 }
    G-Log ("修复子进程结束, 退出码=" + $rc)
} catch {
    G-Log ('修复调用失败: ' + $_.Exception.Message)
}

try { if (Test-Path $guardPid) { Remove-Item $guardPid -Force -ErrorAction SilentlyContinue } } catch { }
G-Log '守护结束'
exit 0
