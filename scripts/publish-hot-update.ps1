# 发布前端热更包（tauri-plugin-hot-update OTA bundle）到 Supabase mold-updates 桶。
# App 壳（APK）不变，前端改动走此脚本：打包 dist → minisign 签名 → 上传 manifest+签名+tar.gz。
# App 启动时静默检查下载，下次冷启动生效。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts/publish-hot-update.ps1 -Version 0.2.44 [-MinShell 0.2.43]
#
# 说明：
#   - Version：热更 bundle 版本，**必须严格大于当前 App 壳版本**（脚本第 0b 步会硬校验）。
#     水位线机制与 PC 端一致：manifest.version <= max_version_seen（初值 = 壳内置前端版本）即被拒。
#     壳版本号即移动端版本号（权威源 = mobile-web/package.json，由 scripts/sync-version.mjs 派生同步；
#     版本号走**全局单序列**：发布移动端时取「全局最新 + 1」，桌面端没发布就保持原号）。
#   - MinShell：最低壳版本门槛（低于此版本的壳忽略该 bundle，等 APK 更新）；
#     省略时自动取当前壳版本（读 mobile-web/src-tauri/tauri.conf.json），不要再手工硬编码
#   - 依赖：hot-update-sign（cargo install tauri-plugin-hot-update --features cli）
#   - 密钥：mobile-web/src-tauri/hot-update.key（minisign 私钥，无密码；丢失则无法再签热更包）
param(
    [Parameter(Mandatory = $true)][string]$Version,
    # 留空则由第 0b 步填充为当前壳版本（避免硬编码随版本推进而漂移）
    [string]$MinShell = ""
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

# ---------- 0b. 版本合法性硬校验（防「发了热更客户端没反应」） ----------
# 插件 update.rs::gate：manifest.version <= max_version_seen 即拒绝；水位线初值 = 壳内置前端版本。
# 因此 bundle 版本必须严格大于壳版本（注意 0.2.42-1 这种 prerelease 反而 < 0.2.42，会被永久拒绝）。
function Compare-Semver([string]$A, [string]$B) {
    $pa = @($A -split '-', 2)
    $pb = @($B -split '-', 2)
    $na = @($pa[0] -split '\.')
    $nb = @($pb[0] -split '\.')
    for ($i = 0; $i -lt 3; $i++) {
        $xa = 0; $xb = 0
        if ($i -lt $na.Count) { [void][int]::TryParse($na[$i], [ref]$xa) }
        if ($i -lt $nb.Count) { [void][int]::TryParse($nb[$i], [ref]$xb) }
        if ($xa -ne $xb) { if ($xa -gt $xb) { return 1 } else { return -1 } }
    }
    $ra = ""; $rb = ""
    if ($pa.Count -gt 1) { $ra = $pa[1] }
    if ($pb.Count -gt 1) { $rb = $pb[1] }
    if ($ra -eq "" -and $rb -eq "") { return 0 }
    if ($ra -eq "") { return 1 }    # 无 prerelease 者更大
    if ($rb -eq "") { return -1 }
    $sa = @($ra -split '\.'); $sb = @($rb -split '\.')
    $n = [Math]::Min($sa.Count, $sb.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $xn = 0; $yn = 0
        $xs = [int]::TryParse($sa[$i], [ref]$xn)
        $ys = [int]::TryParse($sb[$i], [ref]$yn)
        if ($xs -and $ys) {
            if ($xn -ne $yn) { if ($xn -gt $yn) { return 1 } else { return -1 } }
        } elseif ($xs -ne $ys) {
            if ($xs) { return -1 } else { return 1 }
        } else {
            $c = [string]::CompareOrdinal($sa[$i], $sb[$i])
            if ($c -ne 0) { if ($c -gt 0) { return 1 } else { return -1 } }
        }
    }
    if ($sa.Count -ne $sb.Count) { if ($sa.Count -gt $sb.Count) { return 1 } else { return -1 } }
    return 0
}
$shellVersion = (Get-Content (Join-Path $mobileDir "src-tauri\tauri.conf.json") -Raw -Encoding UTF8 | ConvertFrom-Json).version
if (-not $shellVersion) { Write-Error "无法读取 mobile-web/src-tauri/tauri.conf.json 的壳版本号"; exit 1 }
if ((Compare-Semver $Version $shellVersion) -le 0) {
    Write-Error "bundle 版本 $Version 必须严格大于壳版本 $shellVersion —— 否则客户端水位线会把它判为「已是最新」而永久拒绝（不报错、不下载）"
    exit 1
}
Write-Output "[hot-update] 版本校验通过：bundle $Version > 壳 $shellVersion"
# MinShell 默认取当前壳版本：manifest 声明的门槛必须与真实壳版本一致，
# 否则过低门槛会把旧壳放行到不兼容的新前端（此处曾硬编码 0.2.5，随版本推进而漂移）。
if (-not $MinShell) { $MinShell = $shellVersion }
Write-Output "[hot-update] 最低壳版本门槛 MinShell = $MinShell"

# ---------- 1. 构建前端（tauri 模式：无 PWA、注入 .env.web 云端配置） ----------
# 注意：PowerShell 5.1 在 $ErrorActionPreference='Stop' 下会把原生命令写往 stderr 的
# 「非错误警告」（如 vite 的 [PLUGIN_TIMINGS]）当终止性错误抛出，导致构建成功后脚本中止。
# 因此调用外部命令时临时把 EAP 降为 Continue，仅以退出码判定成败。
function Invoke-Native([string]$Exe, [string[]]$ArgList, [string]$WorkDir) {
    $eap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    Push-Location $WorkDir
    try {
        & $Exe @ArgList 2>&1 | ForEach-Object { Write-Output $_ }
        $script:NativeExit = $LASTEXITCODE
    } finally {
        Pop-Location
        $ErrorActionPreference = $eap
    }
}
Invoke-Native "npm" @("run", "build:tauri") $mobileDir
if ($script:NativeExit -ne 0) { Write-Error "前端构建失败（exit $script:NativeExit）"; exit 1 }

# ---------- 2. 打包 + 签名（产出 bundle-$Version.tar.gz / manifest.json / manifest.json.minisig） ----------
if (Test-Path $outDir) { Remove-Item $outDir -Recurse -Force }
# 私钥密码从 hot-update.properties 注入环境变量（空/缺密码时 CLI 会交互式等待导致挂起）
$propPath = Join-Path $mobileDir "src-tauri\hot-update.properties"
if (-not (Test-Path $propPath)) { Write-Error "缺少热更密钥密码配置：$propPath"; exit 1 }
$propLine = @(Get-Content $propPath | Where-Object { $_ -match "^password=" })[0]
$env:HOT_UPDATE_KEY_PASSWORD = ($propLine -replace "^password=", "").Trim()
# Tauri signer 产出的私钥是 base64 包装格式，hot-update-sign 需要标准 minisign 格式（.minisign 文件由转换而来）
Invoke-Native "hot-update-sign" @(
    "--dist", (Join-Path $mobileDir "dist"),
    "--version", $Version,
    "--min-shell", $MinShell,
    "--key", (Join-Path $mobileDir "src-tauri\hot-update.key.minisign"),
    "--base-url", $base,
    "--out", $outDir
) $mobileDir
if ($script:NativeExit -ne 0) { Write-Error "hot-update-sign 失败（exit $script:NativeExit）"; exit 1 }
$tarGz = Join-Path $outDir "bundle-$Version.tar.gz"
$manifest = Join-Path $outDir "manifest.json"
$manifestSig = Join-Path $outDir "manifest.json.minisig"
foreach ($f in @($tarGz, $manifest, $manifestSig)) {
    if (-not (Test-Path $f)) { Write-Error "签名产物缺失：$f"; exit 1 }
}
Write-Output "[hot-update] 已生成 bundle v$Version（tar.gz $([math]::Round((Get-Item $tarGz).Length / 1MB, 1)) MB）"

# ---------- 3. 获取 Storage 写入密钥（与 publish-pc-hot-update.ps1 同法） ----------
$devFile = Join-Path $root ".dev"
$devLines = Get-Content $devFile
function Get-DevValue($name) {
    $line = @($devLines | Where-Object { $_ -match "^$name=" })[0]
    if (-not $line) { return "" }
    return ($line -replace "^$name=", "").Trim()
}
$supabaseUrl = Get-DevValue "SUPABASE_URL"
if (-not $supabaseUrl) { Write-Error ".dev 缺少 SUPABASE_URL"; exit 1 }
$svcKey = Get-DevValue "SUPABASE_SECRET_KEY"
if (-not $svcKey) {
    $accessToken = Get-DevValue "SUPABASE_ACCESS_TOKEN"
    if (-not $accessToken) { Write-Error ".dev 缺少 SUPABASE_SECRET_KEY 与 SUPABASE_ACCESS_TOKEN"; exit 1 }
    $ref = ($supabaseUrl -replace '^https://([^.]+)\.supabase\.co.*$', '$1')
    $keys = Invoke-RestMethod -Uri "https://api.supabase.com/v1/projects/$ref/api-keys" `
        -Headers @{ Authorization = "Bearer $accessToken" } -TimeoutSec 30
    $svcKey = ($keys | Where-Object { $_.type -eq "legacy" -and $_.name -eq "service_role" }).api_key
    if (-not $svcKey) { Write-Error "未找到 legacy service_role key"; exit 1 }
}

# ---------- 4. 上传（tar.gz 边缘缓存 immutable；manifest/签名 no-cache 保证发版立即可见） ----------
# 新版 secret key 必须同时放进 apikey 与 Authorization 两个头，缺 apikey 会被网关判 403 Invalid Compact JWS。
function Upload-Object([string]$Name, [string]$File, [string]$CacheControl, [string]$ContentType) {
    $resp = Invoke-WebRequest -Uri "$supabaseUrl/storage/v1/object/mold-updates/tauri-hot-update/$Name" -Method Post `
        -Headers @{
            Authorization   = "Bearer $svcKey"
            apikey          = $svcKey
            "x-upsert"      = "true"
            "cache-control" = $CacheControl
        } `
        -ContentType $ContentType -InFile $File -UseBasicParsing -TimeoutSec 600
    Write-Output "[hot-update] 已上传 tauri-hot-update/$Name（HTTP $($resp.StatusCode)）"
}
Upload-Object "bundle-$Version.tar.gz" $tarGz "max-age=31536000" "application/gzip"
Upload-Object "manifest.json" $manifest "no-cache" "application/json"
Upload-Object "manifest.json.minisig" $manifestSig "no-cache" "text/plain"
Remove-Item $outDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "[hot-update] 完成。App 冷启动后自动生效。"
