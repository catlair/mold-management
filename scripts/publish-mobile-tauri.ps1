# 上传 Tauri 移动端 APK 到 Supabase Storage 公开桶 mold-updates，经 CF Worker 反代分发。
# 不更新 update.json / mobile.json（那是桌面 exe 与 Flutter APK 的更新通道，Tauri App 独立分发）。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts/publish-mobile-tauri.ps1 [-ApkPath path\to\app-universal-release.apk]
#
# 分享链接：https://cy.thefish.icu/updates/mold-management-tauri-arm64-<版本>.apk
# 前置条件：根目录 .dev 含 SUPABASE_URL / SUPABASE_ACCESS_TOKEN
param(
    [string]$ApkPath = "",
    [string]$Notes = ""
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$devFile = Join-Path $root ".dev"
if (-not (Test-Path $devFile)) {
    Write-Error "未找到 .dev：$devFile"
    exit 1
}
$devLines = Get-Content $devFile
function Get-DevValue($name) {
    $line = @($devLines | Where-Object { $_ -match "^$name=" })[0]
    if (-not $line) { return "" }
    return ($line -replace "^$name=", "").Trim()
}
$supabaseUrl = Get-DevValue "SUPABASE_URL"
$accessToken = Get-DevValue "SUPABASE_ACCESS_TOKEN"
$secretKey = Get-DevValue "SUPABASE_SECRET_KEY"
if (-not $supabaseUrl) {
    Write-Error ".dev 缺少 SUPABASE_URL"
    exit 1
}
# 有新版 secret key 则无需 ACCESS_TOKEN（后者仅在回退 Management API 时使用）
if (-not $secretKey -and -not $accessToken) {
    Write-Error ".dev 缺少 SUPABASE_SECRET_KEY 与 SUPABASE_ACCESS_TOKEN（至少需其一）"
    exit 1
}
$ref = ($supabaseUrl -replace '^https://([^.]+)\.supabase\.co.*$', '$1')

# ---------- 读取版本号（mobile-web/src-tauri/tauri.conf.json，含中文须显式 UTF8） ----------
$conf = Get-Content (Join-Path $root "mobile-web\src-tauri\tauri.conf.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$version = $conf.version
if (-not $version) {
    Write-Error "无法读取 mobile-web/src-tauri/tauri.conf.json 版本号"
    exit 1
}

# ---------- 定位 APK（默认签名 release 产物） ----------
if (-not $ApkPath) {
    $ApkPath = Join-Path $root "mobile-web\src-tauri\gen\android\app\build\outputs\apk\universal\release\app-universal-release.apk"
}
if (-not (Test-Path $ApkPath)) {
    Write-Error "未找到 APK：$ApkPath（先运行 scripts/build-mobile-tauri.ps1）"
    exit 1
}
if ($ApkPath -match "unsigned") {
    Write-Error "APK 未签名（unsigned 无法安装）：$ApkPath"
    exit 1
}
$objectName = "mold-management-tauri-arm64-$version.apk"
Write-Output "[publish-mobile] 版本 $version，APK $ApkPath（$([math]::Round((Get-Item $ApkPath).Length / 1MB, 1)) MB）"

# ---------- 解析 Storage 写入密钥（与 publish-pc-hot-update.ps1 同法） ----------
# 首选新版 secret key（sb_secret_*）：直接作 Storage 凭据；次选 legacy service_role（Management API 换取）。
# 注：本机 curl.exe 到 supabase 域名 TLS 握手失败（HTTP 000），统一用 Invoke-WebRequest/.NET 栈。
$svcKey = $secretKey
if (-not $svcKey) {
    $keys = Invoke-RestMethod -Uri "https://api.supabase.com/v1/projects/$ref/api-keys" `
        -Headers @{ Authorization = "Bearer $accessToken" } -TimeoutSec 30
    $svcKey = ($keys | Where-Object { $_.type -eq "legacy" -and $_.name -eq "service_role" }).api_key
    if (-not $svcKey) {
        Write-Error "未找到 legacy service_role key（Management API api-keys）"
        exit 1
    }
}

# ---------- 幂等创建公开桶（已存在则无操作；Management API 不可达仅警告不阻断） ----------
if ($accessToken) {
    try {
        $sqlBody = (@{ query = "insert into storage.buckets (id, name, public) values ('mold-updates', 'mold-updates', true) on conflict (id) do nothing;" } | ConvertTo-Json -Compress)
        Invoke-RestMethod -Uri "https://api.supabase.com/v1/projects/$ref/database/query" -Method Post `
            -Headers @{ Authorization = "Bearer $accessToken" } -ContentType "application/json" `
            -Body $sqlBody -TimeoutSec 30 | Out-Null
        Write-Output "[publish-mobile] bucket mold-updates 就绪"
    } catch {
        Write-Warning "bucket 创建请求失败（桶已存在则无碍）：$($_.Exception.Message)"
    }
} else {
    Write-Output "[publish-mobile] 无 ACCESS_TOKEN，跳过 bucket 幂等创建（桶已存在则无碍）"
}

# ---------- 上传 ----------
# 新版 secret key 必须同时放进 apikey 与 Authorization 两个头，缺 apikey 会被网关判 403 Invalid Compact JWS。
$headers = @{
    Authorization   = "Bearer $svcKey"
    apikey          = $svcKey
    "x-upsert"      = "true"
    "cache-control" = "max-age=31536000"
}
try {
    $resp = Invoke-WebRequest -Uri "$supabaseUrl/storage/v1/object/mold-updates/$objectName" -Method Post `
        -Headers $headers -ContentType "application/vnd.android.package-archive" `
        -InFile $ApkPath -UseBasicParsing -TimeoutSec 600
    Write-Output "[publish-mobile] 已上传 mold-updates/$objectName（HTTP $($resp.StatusCode)）"
} catch {
    $code = try { $_.Exception.Response.StatusCode.value__ } catch { "?" }
    Write-Error "上传失败（HTTP $code）：$($_.ErrorDetails.Message)"
    exit 1
}

# ---------- 上传版本清单 tauri-mobile.json（App 内检查更新用；no-cache 保证发版立即可见） ----------
$manifest = @{
    version = $version
    apkUrl  = "https://cy.thefish.icu/updates/$objectName"
    notes   = $Notes
} | ConvertTo-Json -Depth 3
$manifestPath = Join-Path $env:TEMP "tauri-mobile.json"
[System.IO.File]::WriteAllText($manifestPath, $manifest, (New-Object System.Text.UTF8Encoding($false)))
try {
    $mResp = Invoke-WebRequest -Uri "$supabaseUrl/storage/v1/object/mold-updates/tauri-mobile.json" -Method Post `
        -Headers @{
            Authorization   = "Bearer $svcKey"
            apikey          = $svcKey
            "x-upsert"      = "true"
            "cache-control" = "no-cache"
        } -ContentType "application/json" -InFile $manifestPath -UseBasicParsing -TimeoutSec 60
    Write-Output "[publish-mobile] 已上传 mold-updates/tauri-mobile.json（v$version，HTTP $($mResp.StatusCode)）"
} catch {
    $code = try { $_.Exception.Response.StatusCode.value__ } catch { "?" }
    Write-Error "上传版本清单失败（HTTP $code）：$($_.ErrorDetails.Message)"
    exit 1
}
Remove-Item $manifestPath -Force -ErrorAction SilentlyContinue
Write-Output "[publish-mobile] 分享链接：https://cy.thefish.icu/updates/$objectName"
