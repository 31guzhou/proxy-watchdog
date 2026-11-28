#Requires -Version 5.1
<#
    查流量 / Check traffic
    ------------------------------------------------------------
    一次输出两样东西:
      1) 两个账号在机场侧的【真实额度用量】(服务器记账, 跨设备)
         - 奶云 MilkCloud : 订阅响应头 subscription-userinfo
         - SakuraCat     : 订阅响应头; 失败则回退面板 API /api/user/getSubscribe
      2) 本机看门狗的【本地流量记账】(只算经 17890/17891 中转的部分)

    为什么分两类: 账号额度在服务器上(别的设备也算), 本机记账只反映这台机器。
    两者的数字不会相等, 用途也不同。

    敏感信息: 订阅地址里带 token, 面板接口带登录 token。
    全部只存在 state\quota_sources.json(已被 .gitignore 排除), 本工具输出只显示域名。

    用法: 双击 "查流量.cmd"; 或 powershell -File 查流量.ps1 [-NoPause] [-Refresh]
#>
param(
    [switch]$NoPause,
    [switch]$Refresh      # 重新从本地客户端配置里抓一次订阅地址
)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
if (-not $Root) { $Root = Split-Path -Parent $MyInvocation.MyCommand.Path }
$CfgPath     = Join-Path $Root 'config.json'
$SourcesFile = Join-Path $Root 'state\quota_sources.json'
$TrafficFile = Join-Path $Root 'state\traffic.json'
$U8NoBom     = New-Object System.Text.UTF8Encoding($false)

try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
try { $Host.UI.RawUI.WindowTitle = 'Check Traffic | 查流量' } catch { }

# ---------------- 小工具 ----------------
function Format-Bytes {
    param([double]$Bytes)
    if ($Bytes -lt 0) { return '--' }
    if ($Bytes -lt 1024) { return ('{0:N0}B' -f $Bytes) }
    if ($Bytes -lt 1048576) { return ('{0:N1}KB' -f ($Bytes / 1024)) }
    if ($Bytes -lt 1073741824) { return ('{0:N1}MB' -f ($Bytes / 1048576)) }
    return ('{0:N2}GB' -f ($Bytes / 1073741824))
}
function Format-Gib {
    param([double]$Bytes)
    if ($Bytes -lt 0) { return '--' }
    return ('{0:N2} GiB' -f ($Bytes / 1073741824))
}
function Get-Host-Of {
    param([string]$Url)
    try { return ([uri]$Url).Host } catch { return '(无效地址)' }
}
function Test-RelayAlive {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $ar = $c.BeginConnect('127.0.0.1', $script:RelayPort, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne(800)) { $c.Close(); return $false }
        $c.EndConnect($ar)
        $c.Close()
        return $true
    } catch { return $false }
}

# 经中转发一个 GET, 只关心响应头/响应体
function Invoke-ViaProxy {
    param([string]$Url, [hashtable]$Headers = @{}, [int]$TimeoutMs = 30000, [string]$UserAgent = 'clash-verge/v2.0.3')
    $req = [System.Net.HttpWebRequest]::Create($Url)
    if ($script:RelayUp) {
        $req.Proxy = New-Object System.Net.WebProxy("http://127.0.0.1:$($script:RelayPort)")
    } else {
        $req.Proxy = $null
    }
    $req.Timeout = $TimeoutMs
    $req.ReadWriteTimeout = $TimeoutMs
    $req.AllowAutoRedirect = $true
    # 机场普遍对 UA 做校验: 非 clash-verge 的 UA 会直接 404(防白嫖), 所以这里必须伪装成客户端
    $req.UserAgent = $UserAgent
    foreach ($k in $Headers.Keys) { try { $req.Headers[$k] = [string]$Headers[$k] } catch { } }
    $resp = $null
    try {
        $resp = $req.GetResponse()
        $h = @{}
        foreach ($k in $resp.Headers.AllKeys) { $h[$k.ToLowerInvariant()] = $resp.Headers[$k] }
        $body = ''
        try {
            $sr = New-Object System.IO.StreamReader($resp.GetResponseStream())
            $body = $sr.ReadToEnd()
            $sr.Close()
        } catch { }
        return @{ Ok = $true; Status = [int]$resp.StatusCode; Headers = $h; Body = $body }
    } catch [System.Net.WebException] {
        $we = $_.Exception
        $code = 0
        $body = ''
        try {
            if ($we.Response) {
                $code = [int]$we.Response.StatusCode
                $sr = New-Object System.IO.StreamReader($we.Response.GetResponseStream())
                $body = $sr.ReadToEnd(); $sr.Close()
            }
        } catch { }
        return @{ Ok = $false; Status = $code; Headers = @{}; Body = $body; Error = $we.Message }
    } catch {
        return @{ Ok = $false; Status = 0; Headers = @{}; Body = ''; Error = $_.Exception.Message }
    } finally {
        if ($resp) { try { $resp.Close() } catch { } }
    }
}

# 解析 subscription-userinfo: upload=..; download=..; total=..; expire=..
function Parse-UserInfo {
    param([string]$Header)
    $o = @{ Upload = -1.0; Download = -1.0; Total = -1.0; Expire = -1.0 }
    if (-not $Header) { return $o }
    foreach ($part in ($Header -split ';')) {
        $kv = $part.Trim() -split '=', 2
        if ($kv.Count -ne 2) { continue }
        $k = $kv[0].Trim().ToLowerInvariant()
        $v = 0.0
        if (-not [double]::TryParse($kv[1].Trim(), [ref]$v)) { continue }
        switch ($k) {
            'upload'   { $o.Upload = $v }
            'download' { $o.Download = $v }
            'total'    { $o.Total = $v }
            'expire'   { $o.Expire = $v }
        }
    }
    return $o
}

function Get-FromSubscription {
    param([string]$Url)
    $r = Invoke-ViaProxy -Url $Url -Headers @{ 'Accept' = '*/*' } -TimeoutMs 30000
    if (-not $r.Ok) {
        if ($r.Status -eq 404 -or $r.Status -eq 403 -or $r.Status -eq 401) {
            return @{ Ok = $false; Error = "订阅地址不可用(HTTP $($r.Status))，token 可能已失效" }
        }
        return @{ Ok = $false; Error = $r.Error }
    }
    $hdr = $r.Headers['subscription-userinfo']
    if (-not $hdr) { return @{ Ok = $false; Error = '响应里没有 subscription-userinfo 头(不是标准订阅地址?)' } }
    $ui = Parse-UserInfo $hdr
    if ($ui.Total -le 0) { return @{ Ok = $false; Error = '响应头缺少 total 字段' } }
    return @{ Ok = $true; UserInfo = $ui }
}

# ---------------- 读取配置与环境 ----------------
if (-not (Test-Path $CfgPath)) { Write-Host "缺少 config.json: $CfgPath" -ForegroundColor Red; exit 1 }
$Cfg = Get-Content $CfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
function Expand-Env([string]$s) {
    if (-not $s) { return $s }
    if ($s -match '%[^%]+%') { return [Environment]::ExpandEnvironmentVariables($s) }
    return $s
}
$script:RelayPort = if ($Cfg.relay_port) { [int]$Cfg.relay_port } else { 17890 }
$script:RelayUp = Test-RelayAlive

Write-Host ''
Write-Host '==================================================' -ForegroundColor Cyan
Write-Host '  查流量 / Check traffic' -ForegroundColor Cyan
Write-Host '==================================================' -ForegroundColor Cyan
if ($script:RelayUp) {
    Write-Host "[信息] 看门狗中转 127.0.0.1:$($script:RelayPort) 在线，查询走中转" -ForegroundColor DarkGray
} else {
    Write-Host "[警告] 看门狗中转不在线，改为直连查询（机场域名可能被墙，失败属正常）" -ForegroundColor Yellow
}
Write-Host ''

# ---------------- 订阅地址来源(敏感, 只存 state\) ----------------
$src = $null
if (Test-Path $SourcesFile) {
    try { $src = Get-Content $SourcesFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $src = $null }
}
$srcChanged = $false
if (-not $src) { $src = [PSCustomObject]@{}; $srcChanged = $true }

function Set-Src([string]$name, $value) {
    $p = $src.PSObject.Properties[$name]
    if ($p) { $script:src.$name = $value } else { $script:src | Add-Member -NotePropertyName $name -NotePropertyValue $value -Force }
}

# 奶云: 从 Clash Verge 的 profiles.yaml 里取订阅地址(本地明文, 不打印)
if ($Refresh -or -not $src.naiyun_sub_url) {
    $vergeYaml = $null
    if ($Cfg.clash -and $Cfg.clash.verge_yaml) { $vergeYaml = Expand-Env ([string]$Cfg.clash.verge_yaml) }
    if ($vergeYaml) {
        $pdir = Split-Path -Parent $vergeYaml
        $prof = Join-Path $pdir 'profiles.yaml'
        if (Test-Path $prof) {
            try {
                $pt = [System.IO.File]::ReadAllText($prof)
                $mm = [regex]::Match($pt, '(?m)^\s*url:\s*(\S+)')
                if ($mm.Success) { Set-Src 'naiyun_sub_url' $mm.Groups[1].Value; $srcChanged = $true }
            } catch { }
        }
    }
}

# SakuraCat: 面板地址 + 客户端登录 token; token 用来换取订阅地址
$prefsPath = Join-Path $env:APPDATA 'SakuraCat\SakuraCat\shared_preferences.json'
if (Test-Path $prefsPath) {
    try {
        $prefs = Get-Content $prefsPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $tk = [string]$prefs.'flutter.auth_token'
        if ($tk) { Set-Src 'sakura_token' $tk; $srcChanged = $true }
    } catch { }
}
if ($src.sakura_api_base -and $src.sakura_token) {
    # 先尝试用 token 换订阅地址(顺带验证 token 是否还有效)
    $api = ([string]$src.sakura_api_base).TrimEnd('/') + '/api/user/getSubscribe'
    $r = Invoke-ViaProxy -Url $api -Headers @{ 'Authorization' = [string]$src.sakura_token; 'Accept' = 'application/json' } -TimeoutMs 25000
    if ($r.Ok -and $r.Body) {
        try {
            $j = $r.Body | ConvertFrom-Json
            if ($j.success -and $j.data) {
                if ($j.data.subscribe_url) {
                    if ([string]$src.sakura_sub_url -ne [string]$j.data.subscribe_url) {
                        Set-Src 'sakura_sub_url' ([string]$j.data.subscribe_url); $srcChanged = $true
                    }
                }
                # 面板 API 自带用量, 先记下来备作回退
                $script:SakuraApiData = $j.data
            }
        } catch { }
    }
}
if ($srcChanged) {
    try {
        $tmp = "$SourcesFile.tmp"
        [System.IO.File]::WriteAllText($tmp, ($src | ConvertTo-Json -Depth 6), $U8NoBom)
        Move-Item -LiteralPath $tmp -Destination $SourcesFile -Force
    } catch { }
}

# ---------------- 1) 账号额度 ----------------
Write-Host '【账号额度 / account quota, 服务器侧】' -ForegroundColor Green
Write-Host '  (跨设备统计; 与本机记账不是同一个数字)' -ForegroundColor DarkGray
Write-Host ''

function Show-Quota {
    param([string]$Name, [string]$HostName, $UserInfo, [string]$Extra = '')
    $up = $UserInfo.Upload; $down = $UserInfo.Download; $total = $UserInfo.Total; $exp = $UserInfo.Expire
    $used = $up + $down
    $left = $total - $used
    $pct = if ($total -gt 0) { ($used / $total) * 100 } else { 0 }
    $barLen = 28
    $fill = [int][Math]::Round($barLen * ($pct / 100))
    if ($fill -lt 0) { $fill = 0 }
    if ($fill -gt $barLen) { $fill = $barLen }
    $bar = ('#' * $fill) + ('.' * ($barLen - $fill))
    $expText = '无期限'
    if ($exp -gt 0) {
        try {
            $dt = [datetimeoffset]::FromUnixTimeSeconds([long]$exp).ToLocalTime()
            $days = [int]($dt.DateTime - (Get-Date)).TotalDays
            $expText = $dt.ToString('yyyy-MM-dd HH:mm') + "（还剩 $days 天）"
        } catch { $expText = '解析失败' }
    }
    Write-Host ("  {0}  ({1})" -f $Name, $HostName) -ForegroundColor White
    Write-Host ("    [{0}] {1,6:N2}%" -f $bar, $pct) -ForegroundColor $(if ($pct -ge 85) { 'Red' } elseif ($pct -ge 60) { 'Yellow' } else { 'Cyan' })
    Write-Host ("    已用   {0,12} / {1}" -f (Format-Gib $used), (Format-Gib $total))
    Write-Host ("          上传 {0}   下载 {1}" -f (Format-Gib $up), (Format-Gib $down)) -ForegroundColor DarkGray
    Write-Host ("    剩余   {0,12}" -f (Format-Gib $left)) -ForegroundColor $(if ($left -lt (10GB)) { 'Yellow' } else { 'Gray' })
    Write-Host ("    到期   {0}" -f $expText) -ForegroundColor DarkGray
    if ($Extra) { Write-Host ("    {0}" -f $Extra) -ForegroundColor DarkGray }
    Write-Host ''
}

$okCount = 0
# 奶云
if ($src.naiyun_sub_url) {
    $res = Get-FromSubscription ([string]$src.naiyun_sub_url)
    if ($res.Ok) {
        Show-Quota -Name '奶云 MilkCloud / Clash' -HostName (Get-Host-Of ([string]$src.naiyun_sub_url)) -UserInfo $res.UserInfo
        $okCount++
    } else {
        Write-Host ("  奶云 MilkCloud / Clash  ({0})" -f (Get-Host-Of ([string]$src.naiyun_sub_url))) -ForegroundColor White
        Write-Host ("    查询失败: {0}" -f $res.Error) -ForegroundColor Red
        Write-Host '    处理: 打开 Clash Verge 更新一次订阅(会刷新 token)，或删除 state\quota_sources.json 后带 -Refresh 重跑' -ForegroundColor DarkGray
        Write-Host ''
    }
} else {
    Write-Host '  奶云 MilkCloud: 没有订阅地址(找不到 Clash Verge 的 profiles.yaml)' -ForegroundColor Yellow
    Write-Host ''
}

# SakuraCat
$sakHost = if ($src.sakura_sub_url) { Get-Host-Of ([string]$src.sakura_sub_url) } elseif ($src.sakura_api_base) { Get-Host-Of ([string]$src.sakura_api_base) } else { '(未知)' }
$sakOk = $false
if ($src.sakura_sub_url) {
    $res = Get-FromSubscription ([string]$src.sakura_sub_url)
    if ($res.Ok) {
        Show-Quota -Name 'SakuraCat' -HostName $sakHost -UserInfo $res.UserInfo
        $sakOk = $true; $okCount++
    }
}
if (-not $sakOk -and $script:SakuraApiData) {
    $d = $script:SakuraApiData
    $ui = @{ Upload = [double]$d.u; Download = [double]$d.d; Total = [double]$d.transfer_enable; Expire = -1.0 }
    $planName = ''
    if ($d.plan -and $d.plan.name) { $planName = "套餐: $($d.plan.name)" }
    Show-Quota -Name 'SakuraCat' -HostName $sakHost -UserInfo $ui -Extra $planName
    $sakOk = $true; $okCount++
}
if (-not $sakOk) {
    Write-Host ("  SakuraCat  ({0})" -f $sakHost) -ForegroundColor White
    if (-not $src.sakura_api_base) {
        Write-Host '    查询失败: 缺少面板地址(state\quota_sources.json 里的 sakura_api_base)' -ForegroundColor Red
        Write-Host '    处理: 打开面板 https://<你的面板域名>/dashboard 复制域名填进去，或手动填入订阅地址' -ForegroundColor DarkGray
    } elseif (-not $src.sakura_sub_url) {
        Write-Host '    查询失败: 没有订阅地址，且面板接口不可用(登录 token 可能过期)' -ForegroundColor Red
        Write-Host '    处理: 打开一次 SakuraCat 客户端让它刷新登录状态，再运行 查流量.cmd -Refresh' -ForegroundColor DarkGray
    } else {
        Write-Host '    查询失败: 订阅地址与面板接口都没拿到用量' -ForegroundColor Red
    }
    Write-Host ''
}

# ---------------- 2) 本机记账 ----------------
Write-Host '【本机记账 / local, 只算经看门狗中转的流量】' -ForegroundColor Green
if (Test-Path $TrafficFile) {
    try {
        $t = Get-Content $TrafficFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $d1 = $t.day; $d2 = $t.total
        $dc = [double]$d1.clash_up + [double]$d1.clash_down
        $ds = [double]$d1.sakura_up + [double]$d1.sakura_down
        $tc = [double]$d2.clash_up + [double]$d2.clash_down
        $ts = [double]$d2.sakura_up + [double]$d2.sakura_down
        Write-Host ("  统计日期: {0}   累计起始: {1}" -f $d1.date, $t.since) -ForegroundColor DarkGray
        Write-Host ("  今日  Clash ↑{0} ↓{1}  合计 {2}" -f (Format-Bytes $d1.clash_up), (Format-Bytes $d1.clash_down), (Format-Bytes $dc))
        Write-Host ("        SakuraCat ↑{0} ↓{1}  合计 {2}" -f (Format-Bytes $d1.sakura_up), (Format-Bytes $d1.sakura_down), (Format-Bytes $ds))
        Write-Host ("  累计  Clash ↑{0} ↓{1}  合计 {2}" -f (Format-Bytes $d2.clash_up), (Format-Bytes $d2.clash_down), (Format-Bytes $tc)) -ForegroundColor White
        Write-Host ("        SakuraCat ↑{0} ↓{1}  合计 {2}" -f (Format-Bytes $d2.sakura_up), (Format-Bytes $d2.sakura_down), (Format-Bytes $ts)) -ForegroundColor White
    } catch {
        Write-Host "  读取 state\traffic.json 失败: $($_.Exception.Message)" -ForegroundColor Red
    }
} else {
    Write-Host '  还没有记账数据(看门狗 v3.6 起才会写 state\traffic.json)' -ForegroundColor DarkGray
}
Write-Host ''

Write-Host '--------------------------------------------------' -ForegroundColor DarkGray
Write-Host '说明 / notes' -ForegroundColor DarkGray
Write-Host '  · 账号额度由机场服务器统计，包含所有设备；本机记账只包含这台机器经中转的部分。' -ForegroundColor DarkGray
Write-Host '  · 敏感信息(订阅 token / 面板 token)只保存在 state\quota_sources.json，不进仓库。' -ForegroundColor DarkGray
Write-Host ("  · 成功查询的账号数: {0}/2" -f $okCount) -ForegroundColor DarkGray

$exitCode = 0
if ($okCount -eq 0) { $exitCode = 1 }
if (-not $NoPause) {
    Write-Host ''
    Write-Host '按回车退出 / press Enter to exit ...' -ForegroundColor DarkGray
    try { [void](Read-Host) } catch { }
}
exit $exitCode
