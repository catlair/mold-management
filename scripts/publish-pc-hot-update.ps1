# 发布 PC 桌面端前端热更包（tauri-plugin-hot-update OTA bundle）到 Supabase mold-updates 桶。
# PC 壳（安装包）不变，纯前端改动走此脚本：打包桌面 dist → minisign 签名 → 上传 manifest+签名+tar.gz。
# 客户端启动 8s 后静默检查下载，下次冷启动生效。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts/publish-pc-hot-update.ps1 -Version 0.2.44 [-MinShell 0.2.43]
#
# 说明：
#   - Version：热更 bundle 版本，**必须严格大于当前壳版本**（脚本第 0b 步会硬校验），
#     建议按 <次版本递增> 单调往上走：壳 0.2.43 → bundle 0.2.44 → 0.2.45 → …
#     壳版本号即桌面端版本号（权威源 = 根 package.json，由 scripts/sync-version.mjs 派生同步；
#     版本号走**全局单序列**：发布桌面端时取「全局最新 + 1」，移动端没发布就保持原号）。
#     ⚠ 绝不可写成 0.2.8-1 / 0.2.8-2 这种「壳版本 + prerelease 后缀」：
#       semver 里 prerelease 排在正式版之前，0.2.8-2 < 0.2.8，客户端水位线
#       （= max(壳内置前端版本, 已提交 OTA 版本)）会把它永久判为「已是最新」，
#       表现为「发了热更但客户端毫无反应」，且不报任何错。
#   - MinShell：最低壳版本门槛（低于此版本的壳忽略该 bundle，等安装包更新）；
#     省略时自动取当前壳版本（读 src-tauri/tauri.conf.json），不要再手工硬编码
#   - 依赖：hot-update-sign（cargo install tauri-plugin-hot-update --features cli）
#   - 密钥：与移动端热更共用 mobile-web/src-tauri/hot-update.key.minisign（丢失则无法再签热更包）
param(
    [Parameter(Mandatory = $true)][string]$Version,
    # 留空则由第 0b 步填充为当前壳版本（避免硬编码随版本推进而漂移）
    [string]$MinShell = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $env:TEMP "mold-pc-hot-update-release"
$base = "https://cy.thefish.icu/updates/pc-hot-update"

# ---------- 0. 前置检查 ----------
if (-not (Get-Command hot-update-sign -ErrorAction SilentlyContinue)) {
    Write-Error "未找到 hot-update-sign（cargo install tauri-plugin-hot-update --features cli）"
    exit 1
}

# ---------- 0b. 版本合法性硬校验（防「发了热更客户端没反应」） ----------
# 插件 update.rs::gate 的规则：manifest.version <= max_version_seen 即拒绝（UpToDate）。
# max_version_seen 是单调水位线，初值 = 壳内置前端版本（app.package_info().version）。
# 所以 bundle 版本与壳版本共用同一个 semver 命名空间，bundle 必须严格大于壳版本。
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
    if ($ra -eq "") { return 1 }    # 无 prerelease 者更大（0.2.8 > 0.2.8-2）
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
            if ($xs) { return -1 } else { return 1 }   # 数字标识符优先级低于字母
        } else {
            $c = [string]::CompareOrdinal($sa[$i], $sb[$i])
            if ($c -ne 0) { if ($c -gt 0) { return 1 } else { return -1 } }
        }
    }
    if ($sa.Count -ne $sb.Count) { if ($sa.Count -gt $sb.Count) { return 1 } else { return -1 } }
    return 0
}
$shellVersion = (Get-Content (Join-Path $root "src-tauri\tauri.conf.json") -Raw -Encoding UTF8 | ConvertFrom-Json).version
if (-not $shellVersion) { Write-Error "无法读取 src-tauri/tauri.conf.json 的壳版本号"; exit 1 }
if ((Compare-Semver $Version $shellVersion) -le 0) {
    Write-Error "bundle 版本 $Version 必须严格大于壳版本 $shellVersion —— 否则客户端水位线会把它判为「已是最新」而永久拒绝（不报错、不下载）"
    exit 1
}
Write-Output "[pc-hot-update] 版本校验通过：bundle $Version > 壳 $shellVersion"
# MinShell 默认取当前壳版本：manifest 里声明的门槛必须与真实壳版本一致，
# 否则过低门槛会把旧壳放行到不兼容的新前端（此处曾硬编码 0.2.8，随版本推进而漂移）。
if (-not $MinShell) { $MinShell = $shellVersion }
Write-Output "[pc-hot-update] 最低壳版本门槛 MinShell = $MinShell"

# ---------- 1. 构建桌面前端（根目录 dist） ----------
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
Invoke-Native "npm" @("run", "build") $root
if ($script:NativeExit -ne 0) { Write-Error "前端构建失败（exit $script:NativeExit）"; exit 1 }

# ---------- 2. 打包 + 签名（产出 bundle-$Version.tar.gz / manifest.json / manifest.json.minisig） ----------
if (Test-Path $outDir) { Remove-Item $outDir -Recurse -Force }
# 私钥密码从 hot-update.properties 注入环境变量（空/缺密码时 CLI 会交互式等待导致挂起）
$propPath = Join-Path $root "mobile-web\src-tauri\hot-update.properties"
if (-not (Test-Path $propPath)) { Write-Error "缺少热更密钥密码配置：$propPath"; exit 1 }
$propLine = @(Get-Content $propPath | Where-Object { $_ -match "^password=" })[0]
$env:HOT_UPDATE_KEY_PASSWORD = ($propLine -replace "^password=", "").Trim()
# 与移动端共用同一密钥对（公钥已编译进 PC 壳 tauri.conf.json pubkeys）
Invoke-Native "hot-update-sign" @(
    "--dist", (Join-Path $root "dist"),
    "--version", $Version,
    "--min-shell", $MinShell,
    "--key", (Join-Path $root "mobile-web\src-tauri\hot-update.key.minisign"),
    "--base-url", $base,
    "--out", $outDir
) $root
if ($script:NativeExit -ne 0) { Write-Error "hot-update-sign 失败（exit $script:NativeExit）"; exit 1 }
$tarGz = Join-Path $outDir "bundle-$Version.tar.gz"
$manifest = Join-Path $outDir "manifest.json"
$manifestSig = Join-Path $outDir "manifest.json.minisig"
foreach ($f in @($tarGz, $manifest, $manifestSig)) {
    if (-not (Test-Path $f)) { Write-Error "签名产物缺失：$f"; exit 1 }
}
Write-Output "[pc-hot-update] 已生成 bundle v$Version（tar.gz $([math]::Round((Get-Item $tarGz).Length / 1MB, 1)) MB）"

# ---------- 3. 获取 Storage 写入密钥 ----------
$devFile = Join-Path $root ".dev"
$devLines = Get-Content $devFile
function Get-DevValue($name) {
    $line = @($devLines | Where-Object { $_ -match "^$name=" })[0]
    if (-not $line) { return "" }
    return ($line -replace "^$name=", "").Trim()
}
$supabaseUrl = Get-DevValue "SUPABASE_URL"
if (-not $supabaseUrl) { Write-Error ".dev 缺少 SUPABASE_URL"; exit 1 }
# 首选新版 secret key（sb_secret_*）：直接作为 Storage 凭据，不依赖 Management API。
# 次选 legacy service_role JWT：走 Management API api-keys 换取（需要有效的 SUPABASE_ACCESS_TOKEN）。
$svcKey = Get-DevValue "SUPABASE_SECRET_KEY"
if (-not $svcKey) {
    $accessToken = Get-DevValue "SUPABASE_ACCESS_TOKEN"
    if (-not $accessToken) { Write-Error ".dev 缺少 SUPABASE_SECRET_KEY 与 SUPABASE_ACCESS_TOKEN"; exit 1 }
    $ref = ($supabaseUrl -replace '^https://([^.]+)\.supabase\.co.*$', '$1')
    $keys = Invoke-RestMethod -Uri "https://api.supabase.com/v1/projects/$ref/api-keys" `
        -Headers @{ Authorization = "Bearer $accessToken" } -TimeoutSec 30
    $svcKey = ($keys | Where-Object { $_.type -eq "legacy" -and $_.name -eq "service_role" }).api_key
    if (-not $svcKey) { Write-Error "未找到 legacy service_role key（Management API 返回空）"; exit 1 }
}

# ---------- 4. 上传（tar.gz 边缘缓存 immutable；manifest/签名 no-cache 保证发版立即可见） ----------
# 新版 secret key 必须同时放进 apikey 与 Authorization 两个头，缺 apikey 会被网关判 403 Invalid Compact JWS。
function Upload-Object([string]$Name, [string]$File, [string]$CacheControl, [string]$ContentType) {
    $resp = Invoke-WebRequest -Uri "$supabaseUrl/storage/v1/object/mold-updates/pc-hot-update/$Name" -Method Post `
        -Headers @{
            Authorization   = "Bearer $svcKey"
            apikey          = $svcKey
            "x-upsert"      = "true"
            "cache-control" = $CacheControl
        } `
        -ContentType $ContentType -InFile $File -UseBasicParsing -TimeoutSec 600
    Write-Output "[pc-hot-update] 已上传 pc-hot-update/$Name（HTTP $($resp.StatusCode)）"
}
Upload-Object "bundle-$Version.tar.gz" $tarGz "max-age=31536000" "application/gzip"
Upload-Object "manifest.json" $manifest "no-cache" "application/json"
Upload-Object "manifest.json.minisig" $manifestSig "no-cache" "text/plain"
Remove-Item $outDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "[pc-hot-update] 完成。PC 客户端冷启动后自动生效。"
