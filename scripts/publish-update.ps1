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
#   4. 版本号已升到「全局最新 + 1」：npm run version:bump（桌面端）—— 脚本会硬校验，不通过直接退出
param(
    [string]$Notes = "",
    [string]$ApkPath = "",
    # 更新说明也可经 UTF-8 文件传入（推荐）：命令行直接传中文在部分环境会被错误转码进清单
    [string]$NotesFile = ""
)

$ErrorActionPreference = "Stop"

if ($NotesFile) {
    if (-not (Test-Path $NotesFile)) {
        Write-Error "-NotesFile 指定的文件不存在：$NotesFile"
        exit 1
    }
    $Notes = [System.IO.File]::ReadAllText($NotesFile).Trim()
}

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
if (-not $supabaseUrl) {
    Write-Error ".dev 缺少 SUPABASE_URL"
    exit 1
}
# 仅在回退到 Management API 时才需要 ACCESS_TOKEN（有 SUPABASE_SECRET_KEY 则用不到）
if (-not (Get-DevValue "SUPABASE_SECRET_KEY") -and -not $accessToken) {
    Write-Error ".dev 缺少 SUPABASE_SECRET_KEY 与 SUPABASE_ACCESS_TOKEN（至少需其一）"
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

# ---------- 0b. 版本序列硬校验（发布端必须持有「全局最新」号） ----------
# 全局单序列规则（2026-09-17 定稿）：发布某端时该端取「全局最新 + 1」；没发布的端保持原号。
# 因此发布这一刻，本端必须正好是全局最新号 —— 否则说明这个号已被另一端发布时用掉、或本端忘了升号，
# 继续发就会与序列里已发过的版本撞号。拦在这里，别发出去才发现。
$nodeExe = (Get-Command node.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if ($nodeExe) {
    # node 往 stderr 打的提示会被 PowerShell 记为错误，配合本脚本开头 $ErrorActionPreference="Stop"
    # 会在校验刚启动时把脚本带走（构建脚本踩过同一个坑），故临时放宽。
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    # node 输出 UTF-8；控制台默认代码页（GBK）会把中文提示显示成乱码
    try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
    & $nodeExe (Join-Path $root "scripts\sync-version.mjs") --require-latest --group desktop
    $verSeqOk = ($LASTEXITCODE -eq 0)
    $ErrorActionPreference = $prevEap
    if (-not $verSeqOk) {
        Write-Error "版本号序列校验未通过：先 npm run version:bump（桌面端升到「全局最新 + 1」）再发布"
        exit 1
    }
} else {
    Write-Warning "[publish] 未找到 node.exe，跳过版本号序列校验"
}

# ---------- 获取 Storage 写入密钥 ----------
# 首选新版 secret key（SUPABASE_SECRET_KEY，sb_secret_ 前缀）：可直接作 Storage 凭据，
# 但必须同时放进 apikey 与 Authorization 两个头；只带 Authorization 会 403 Invalid Compact JWS。
# 次选 legacy service_role JWT：经 Management API api-keys 换取（需有效的 SUPABASE_ACCESS_TOKEN）。
# 注：本机 curl.exe 到 supabase 域名 TLS 握手失败（HTTP 000），统一用 Invoke-RestMethod/.NET 栈。
$svcKey = Get-DevValue "SUPABASE_SECRET_KEY"
if ($svcKey) {
    Write-Output "[publish] 使用 .dev 的 SUPABASE_SECRET_KEY（新版 secret key）"
} else {
    $keys = Invoke-RestMethod -Uri "https://api.supabase.com/v1/projects/$ref/api-keys" `
        -Headers @{ Authorization = "Bearer $accessToken" } -TimeoutSec 30
    $svcKey = ($keys | Where-Object { $_.type -eq "legacy" -and $_.name -eq "service_role" }).api_key
    if (-not $svcKey) {
        Write-Error "未找到 legacy service_role key（Management API api-keys）"
        exit 1
    }
    Write-Output "[publish] 已获取 legacy service_role key（用于 Storage 上传）"
}

# ---------- 幂等创建公开 bucket ----------
# bucket 已存在则无操作；Management API 不可达仅警告不阻断（上传步骤会硬失败暴露真实问题）
$sql = "insert into storage.buckets (id, name, public) values ('mold-updates', 'mold-updates', true) on conflict (id) do nothing;"
$sqlBody = (@{ query = $sql } | ConvertTo-Json -Compress)
try {
    Invoke-RestMethod -Uri "https://api.supabase.com/v1/projects/$ref/database/query" -Method Post `
        -Headers @{ Authorization = "Bearer $accessToken" } -ContentType "application/json" `
        -Body $sqlBody -TimeoutSec 30 | Out-Null
    Write-Output "[publish] bucket mold-updates 就绪（public）"
} catch {
    Write-Warning "bucket 创建请求失败（桶已存在则无碍）：$($_.Exception.Message)"
}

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
# 安装包对象名带内容哈希：exe 在 CF 边缘是 immutable 长缓存，覆盖同名对象边缘不会失效，
# 每次构建哈希不同 → URL 必然不同 → 天然绕开旧缓存（update.json 每次回源，始终指向最新 URL）。
$exeHash8 = (Get-FileHash $setupExe.FullName -Algorithm SHA256).Hash.Substring(0, 8).ToLower()
$exeUrlName = "mold-management-setup-$version-$exeHash8-x64.exe"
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

# ---------- 上传函数（.NET 栈：本机 curl.exe 到 supabase 域 TLS 失败） ----------
function Upload-Object([string]$ObjectPath, [string]$LocalFile, [int]$CacheControl, [string]$ContentType) {
    $resp = Invoke-WebRequest -Uri "$supabaseUrl/storage/v1/object/mold-updates/$ObjectPath" -Method Post `
        -Headers @{
            Authorization   = "Bearer $svcKey"
            apikey          = $svcKey
            "x-upsert"      = "true"
            "cache-control" = "max-age=$CacheControl"
        } `
        -ContentType $ContentType -InFile $LocalFile -UseBasicParsing -TimeoutSec 600
    Write-Output "[publish] 已上传 $ObjectPath（HTTP $($resp.StatusCode)）"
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
