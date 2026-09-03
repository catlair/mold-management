# 发布前端热更包（tauri-plugin-hot-update OTA bundle）到 Supabase mold-updates 桶。
# App 壳（APK）不变，前端改动走此脚本：打包 dist → minisign 签名 → 上传 manifest+签名+tar.gz。
# App 启动时静默检查下载，下次冷启动生效。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts/publish-hot-update.ps1 -Version 0.2.6 [-MinShell 0.2.5]
#
# 说明：
#   - Version：热更 bundle 版本（semver，必须严格大于已发布的 bundle 版本；与 APK 壳版本独立递增）
#   - MinShell：最低壳版本门槛（低于此版本的壳忽略该 bundle，等 APK 更新）
#   - 依赖：hot-update-sign（cargo install tauri-plugin-hot-update --features cli）
#   - 密钥：mobile-web/src-tauri/hot-update.key（minisign 私钥，无密码；丢失则无法再签热更包）
#   - 注意：发布前确保 mobile-web/tauri.conf.json 的 version 与前端内容一致（App 内展示用）
param(
    [Parameter(Mandatory = $true)][string]$Version,
    [string]$MinShell = "0.2.5"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$mobileDir = Join-Path $root "mobile-web"
$outDir = Join-Path $env:TEMP "mold-hot-update-release"
$base = "https://cy.thefish.icu/updates/tauri-hot-update"

# ---------- 0. 前置检查 ----------
if (-not (Get-Command hot-update-sign -ErrorAction SilentlyContinue)) {
    Write-Error "未找到 hot-update-sign（cargo install tauri-plugin-hot-update --features cli）"
    exit 1
}

# ---------- 1. 构建前端（tauri 模式：无 PWA、注入 .env.web 云端配置） ----------
Push-Location $mobileDir
try {
    npm run build:tauri
    if ($LASTEXITCODE -ne 0) { Write-Error "前端构建失败"; exit 1 }
} finally {
    Pop-Location
}

# ---------- 2. 打包 + 签名（产出 bundle-$Version.tar.gz / manifest.json / manifest.json.minisig） ----------
if (Test-Path $outDir) { Remove-Item $outDir -Recurse -Force }
# 私钥密码从 hot-update.properties 注入环境变量（空/缺密码时 CLI 会交互式等待导致挂起）
$propPath = Join-Path $mobileDir "src-tauri\hot-update.properties"
if (-not (Test-Path $propPath)) { Write-Error "缺少热更密钥密码配置：$propPath"; exit 1 }
$propLine = @(Get-Content $propPath | Where-Object { $_ -match "^password=" })[0]
$env:HOT_UPDATE_KEY_PASSWORD = ($propLine -replace "^password=", "").Trim()
# Tauri signer 产出的私钥是 base64 包装格式，hot-update-sign 需要标准 minisign 格式（.minisign 文件由转换而来）
hot-update-sign `
    --dist (Join-Path $mobileDir "dist") `
    --version $Version `
    --min-shell $MinShell `
    --key (Join-Path $mobileDir "src-tauri\hot-update.key.minisign") `
    --base-url $base `
    --out $outDir
if ($LASTEXITCODE -ne 0) { Write-Error "hot-update-sign 失败（exit $LASTEXITCODE）"; exit 1 }
$tarGz = Join-Path $outDir "bundle-$Version.tar.gz"
$manifest = Join-Path $outDir "manifest.json"
$manifestSig = Join-Path $outDir "manifest.json.minisig"
foreach ($f in @($tarGz, $manifest, $manifestSig)) {
    if (-not (Test-Path $f)) { Write-Error "签名产物缺失：$f"; exit 1 }
}
Write-Output "[hot-update] 已生成 bundle v$Version（tar.gz $([math]::Round((Get-Item $tarGz).Length / 1MB, 1)) MB）"

# ---------- 3. 获取 legacy service_role key（与 publish-mobile-tauri.ps1 同法） ----------
$devFile = Join-Path $root ".dev"
$devLines = Get-Content $devFile
function Get-DevValue($name) {
    $line = @($devLines | Where-Object { $_ -match "^$name=" })[0]
    if (-not $line) { return "" }
    return ($line -replace "^$name=", "").Trim()
}
$supabaseUrl = Get-DevValue "SUPABASE_URL"
$accessToken = Get-DevValue "SUPABASE_ACCESS_TOKEN"
if (-not $supabaseUrl -or -not $accessToken) { Write-Error ".dev 缺少 SUPABASE_URL 或 SUPABASE_ACCESS_TOKEN"; exit 1 }
$ref = ($supabaseUrl -replace '^https://([^.]+)\.supabase\.co.*$', '$1')
$keys = Invoke-RestMethod -Uri "https://api.supabase.com/v1/projects/$ref/api-keys" `
    -Headers @{ Authorization = "Bearer $accessToken" } -TimeoutSec 30
$svcKey = ($keys | Where-Object { $_.type -eq "legacy" -and $_.name -eq "service_role" }).api_key
if (-not $svcKey) { Write-Error "未找到 legacy service_role key"; exit 1 }

# ---------- 4. 上传（tar.gz 边缘缓存 immutable；manifest/签名 no-cache 保证发版立即可见） ----------
function Upload-Object([string]$Name, [string]$File, [string]$CacheControl, [string]$ContentType) {
    $resp = Invoke-WebRequest -Uri "$supabaseUrl/storage/v1/object/mold-updates/tauri-hot-update/$Name" -Method Post `
        -Headers @{ Authorization = "Bearer $svcKey"; "x-upsert" = "true"; "cache-control" = $CacheControl } `
        -ContentType $ContentType -InFile $File -UseBasicParsing -TimeoutSec 600
    Write-Output "[hot-update] 已上传 tauri-hot-update/$Name（HTTP $($resp.StatusCode)）"
}
Upload-Object "bundle-$Version.tar.gz" $tarGz "max-age=31536000" "application/gzip"
Upload-Object "manifest.json" $manifest "no-cache" "application/json"
Upload-Object "manifest.json.minisig" $manifestSig "no-cache" "text/plain"
Remove-Item $outDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "[hot-update] 完成。App 冷启动后自动生效。"
