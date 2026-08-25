# 发布自动更新文件到 Supabase Storage 公开 bucket mold-updates。
# 生成 Tauri 2 updater 清单 update.json（桌面端）与移动端清单 mobile.json，
# 上传桌面安装包 + 签名 + 清单 + APK，供 cy.thefish.icu 反向代理加速分发。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts/publish-update.ps1 [-Notes "更新说明"] [-ApkPath path\to\app-release.apk]
#
# 前置条件：
#   1. 已用 build_desktop.ps1 构建（产物 src-tauri\target\release\bundle\nsis\螺丝管理_<ver>_x64-setup.exe + .sig）
#   2. 根目录 .dev 含 SUPABASE_URL / SUPABASE_ACCESS_TOKEN
#   3. （可选）移动端 APK：mold_mobile\build\app\outputs\flutter-apk\app-release.apk，或 -ApkPath 指定
param(
    [string]$Notes = "",
    [string]$ApkPath = ""
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$devFile = Join-Path $root ".dev"
if (-not (Test-Path $devFile)) {
    Write-Error "未找到 .dev：$devFile"
    exit 1
}

# ---------- 读取配置 ----------
$devLines = Get-Content $devFile
function Get-DevValue($name) {
    $line = @($devLines | Where-Object { $_ -match "^$name=" })[0]
    if (-not $line) { return "" }
    return ($line -replace "^$name=", "").Trim()
}
$supabaseUrl = Get-DevValue "SUPABASE_URL"
$accessToken = Get-DevValue "SUPABASE_ACCESS_TOKEN"
if (-not $supabaseUrl -or -not $accessToken) {
    Write-Error ".dev 缺少 SUPABASE_URL 或 SUPABASE_ACCESS_TOKEN"
    exit 1
}
$ref = ($supabaseUrl -replace '^https://([^.]+)\.supabase\.co.*$', '$1')
if ($ref -eq $supabaseUrl) {
    Write-Error "无法从 SUPABASE_URL 解析项目 ref：$supabaseUrl"
    exit 1
}

# ---------- 读取版本号 ----------
$confPath = Join-Path $root "src-tauri\tauri.conf.json"
$conf = Get-Content $confPath -Raw | ConvertFrom-Json
$version = $conf.version
if (-not $version) {
    Write-Error "无法读取 tauri.conf.json 版本号"
    exit 1
}
Write-Output "[publish] 版本 $version，项目 ref $ref"

# ---------- 获取 legacy service_role JWT ----------
# 新格式 SUPABASE_SECRET_KEY（sb_secret_ 前缀）不能作为 Storage REST Bearer（报 Invalid Compact JWS），
# 因此从 Management API 动态获取 legacy service_role JWT 用于上传。
$keysResp = curl.exe -s "https://api.supabase.com/v1/projects/$ref/api-keys" -H "Authorization: Bearer $accessToken"
$keys = $keysResp | ConvertFrom-Json
$svcKey = ($keys | Where-Object { $_.type -eq "legacy" -and $_.name -eq "service_role" }).api_key
if (-not $svcKey) {
    Write-Error "未找到 legacy service_role key（Management API api-keys）"
    exit 1
}
Write-Output "[publish] 已获取 legacy service_role key（用于 Storage 上传）"

# ---------- 幂等创建公开 bucket ----------
$sql = "insert into storage.buckets (id, name, public) values ('mold-updates', 'mold-updates', true) on conflict (id) do nothing;"
$sqlBody = (@{ query = $sql } | ConvertTo-Json -Compress)
# 写入临时文件再 -d "@file"，避免 PowerShell 把内联 JSON 的双引号剥离导致 400
$sqlFile = Join-Path $env:TEMP "mold-bucket-sql.json"
[System.IO.File]::WriteAllText($sqlFile, $sqlBody, (New-Object System.Text.UTF8Encoding($false)))
$bucketResp = curl.exe -s -w "`n%{http_code}" -X POST "https://api.supabase.com/v1/projects/$ref/database/query" `
    -H "Authorization: Bearer $accessToken" -H "Content-Type: application/json" -d "@$sqlFile"
$bucketCode = ($bucketResp -split "`n")[-1]
if ($bucketCode -ne "201" -and $bucketCode -ne "200") {
    Write-Error "创建 bucket 失败（HTTP $bucketCode）：$bucketResp"
    exit 1
}
Write-Output "[publish] bucket mold-updates 就绪（public）"

# ---------- 定位桌面安装包与签名 ----------
$nsisDir = Join-Path $root "src-tauri\target\release\bundle\nsis"
$exeCandidates = Get-ChildItem -Path $nsisDir -Filter "*setup*.exe" -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like "*${version}*" }
$setupExe = $exeCandidates | Select-Object -First 1
if (-not $setupExe) {
    Write-Error "未找到安装包：$nsisDir 下 *setup*${version}*.exe"
    exit 1
}
$sigFile = [System.IO.Path]::ChangeExtension($setupExe.FullName, ".exe.sig")
if (-not (Test-Path $sigFile)) {
    Write-Error "未找到签名文件：$sigFile（确认 build_desktop.ps1 已注入签名私钥并生成 .sig）"
    exit 1
}
$signature = (Get-Content $sigFile -Raw).Trim()
Write-Output "[publish] 安装包：$($setupExe.Name)，签名已读取（$($signature.Length) 字符）"

# ---------- 预计算 APK 文件名（早于 update.json，使其可带顶层 apkUrl） ----------
$defaultApkPath = Join-Path $root "mold_mobile\build\app\outputs\flutter-apk\app-release.apk"
$exeUrlName = "mold-management-setup-$version-x64.exe"
$apkUrlName = ""
$apkExists = $false
if ($ApkPath) {
    # 调用者显式传入 -ApkPath 却不存在 → 硬失败（静默降级会发布残缺清单，误导双端用户）
    if (-not (Test-Path $ApkPath)) {
        Write-Error "-ApkPath 指定的文件不存在：$ApkPath"
        exit 1
    }
} elseif (Test-Path $defaultApkPath) {
    # 未显式指定时才允许自动探测默认路径；探测不到降级为仅桌面端（见下方警告）
    $ApkPath = $defaultApkPath
}
if ($ApkPath -and (Test-Path $ApkPath)) {
    $apkUrlName = "mold-management-arm64-$version.apk"
    $apkExists = $true
}

# ---------- 生成 update.json（Tauri 2 静态清单） ----------
# 下载直链走 CF Worker 反代（cy.thefish.icu/updates/*）：JSON 每次回源，exe/apk 边缘缓存加速。
# 文件本体仍上传到 Supabase Storage（源站），清单内 URL 指向 CF 反代域。
$updateBase = "https://cy.thefish.icu/updates"
# 顶层 apkUrl 便于 Web 端一次请求拿齐「桌面 exe + 移动 apk」下载直链。
$updateJson = @{
    version  = $version
    notes    = $Notes
    pub_date = (Get-Date).ToUniversalTime().ToString("o")
    apkUrl   = if ($apkExists) { "$updateBase/$apkUrlName" } else { $null }
    platforms = @{
        "windows-x86_64" = @{
            signature = $signature
            url       = "$updateBase/$exeUrlName"
        }
    }
} | ConvertTo-Json -Depth 5

# ---------- 生成 mobile.json（移动端清单） ----------
$mobileJson = $null
if ($apkExists) {
    $mobileJson = @{
        version = $version
        apkUrl  = "$updateBase/$apkUrlName"
        notes   = $Notes
    } | ConvertTo-Json -Depth 3
    Write-Output "[publish] APK：$ApkPath → $apkUrlName"
} else {
    Write-Warning "未找到 APK（未显式指定 -ApkPath），仅发布桌面端（mobile.json 不上传）"
}

# ---------- 上传函数 ----------
function Upload-Object([string]$ObjectPath, [string]$LocalFile, [int]$CacheControl, [string]$ContentType) {
    $out = curl.exe -s -w "`n%{http_code}" -X POST "$supabaseUrl/storage/v1/object/mold-updates/$ObjectPath" `
        -H "Authorization: Bearer $svcKey" `
        -H "Content-Type: $ContentType" `
        -H "x-upsert: true" `
        -H "cache-control: max-age=$CacheControl" `
        --data-binary "@$LocalFile"
    $code = ($out -split "`n")[-1]
    if ($code -ne "200" -and $code -ne "201") {
        Write-Error "上传 $ObjectPath 失败（HTTP $code）：$out"
    }
    Write-Output "[publish] 已上传 $ObjectPath（HTTP $code）"
}

# ---------- 上传桌面端产物 ----------
$tmpDir = Join-Path $env:TEMP "mold-publish"
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

# 安装包复制为 ASCII 文件名（避免中文/空格 URL 编码问题）
$exeCopy = Join-Path $tmpDir $exeUrlName
Copy-Item $setupExe.FullName $exeCopy -Force

# update.json / mobile.json 写入临时目录
$updateJsonPath = Join-Path $tmpDir "update.json"
[System.IO.File]::WriteAllText($updateJsonPath, $updateJson, (New-Object System.Text.UTF8Encoding($false)))

Upload-Object $exeUrlName $exeCopy 31536000 "application/octet-stream"
Upload-Object "update.json" $updateJsonPath 0 "application/json"
if ($mobileJson) {
    $mobileJsonPath = Join-Path $tmpDir "mobile.json"
    [System.IO.File]::WriteAllText($mobileJsonPath, $mobileJson, (New-Object System.Text.UTF8Encoding($false)))
    Upload-Object "mobile.json" $mobileJsonPath 0 "application/json"
    $apkCopy = Join-Path $tmpDir $apkUrlName
    Copy-Item $ApkPath $apkCopy -Force
    Upload-Object $apkUrlName $apkCopy 31536000 "application/vnd.android.package-archive"
}

# 清理临时目录
Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

Write-Output "[publish] 完成。更新源：https://cy.thefish.icu/updates/（CF 边缘加速）"
