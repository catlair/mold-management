# 安卓版打包脚本：从 .dev 读取 Supabase 配置，通过 --dart-define 注入构建。
# 用法：powershell -ExecutionPolicy Bypass -File build_apk.ps1 [--arm64|--fat]
param(
    [string]$Target = "arm64"
)

$ErrorActionPreference = "Stop"
$dev = Join-Path (Split-Path $PSScriptRoot -Parent) ".dev"
if (-not (Test-Path $dev)) {
    Write-Error "未找到 .dev 配置文件：$dev"
    exit 1
}

$env = @{}
foreach ($line in Get-Content $dev) {
    if ($line -match '^([A-Za-z_][A-Za-z0-9_]*)=(.*)$') {
        $env[$matches[1]] = $matches[2]
    }
}

$url = $env["SUPABASE_URL"]
# 构建用 anon/publishable key（APK/PWA 全平台统一走员工账号登录）
$key = $env["SUPABASE_PUBLISHABLE_KEY"]
if (-not $url -or -not $key) {
    Write-Error ".dev 中缺少 SUPABASE_URL / SUPABASE_PUBLISHABLE_KEY"
    exit 1
}

Write-Host "从 .dev 注入 Supabase 配置（key 不落源码/命令历史）..."

# 确保在 mold_mobile 目录下执行（flutter 命令要求项目根）
Set-Location $PSScriptRoot

# Flutter SDK 路径：优先 PATH 中的 flutter，否则回退到 E 盘已迁移的 SDK
$flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
if ($flutterCmd) {
    $flutter = $flutterCmd.Source
} elseif (Test-Path "E:\devtools\flutter-sdk4\flutter\bin\flutter.bat") {
    $flutter = "E:\devtools\flutter-sdk4\flutter\bin\flutter.bat"
} else {
    $flutter = "C:\Users\Administrator\flutter-sdk3\flutter\bin\flutter.bat"
}
$args = @("build", "apk", "--release",
          "--dart-define=SUPABASE_URL=$url",
          "--dart-define=SUPABASE_ANON_KEY=$key")

$vLine = Select-String -Path (Join-Path $PSScriptRoot "pubspec.yaml") -Pattern "^version:\s*([0-9]+\.[0-9]+\.[0-9]+)" | Select-Object -First 1
if ($vLine) {
    $appVer = $vLine.Matches[0].Groups[1].Value
    # 追加 git 短哈希，便于「关于」页区分构建来源（建议打包前先 commit，哈希才准确对应改动）。
    # 注意：git 仓库在 mold_mobile 的父目录（mold-management/），而本脚本在 mold_mobile/ 下执行，
    # 因此必须用 --show-toplevel 找到仓库根目录后再取 hash，否则 git rev-parse 会因找不到 .git 而静默失败。
    $repoRoot = (& git rev-parse --show-toplevel 2>$null)
    if (-not $repoRoot) { $repoRoot = (Split-Path $PSScriptRoot -Parent) }
    $gitHash = (& git -C $repoRoot rev-parse --short HEAD 2>$null)
    if ($gitHash) { $appVer = "$appVer-$gitHash" }
    $args += "--dart-define=APP_VERSION=$appVer"
    Write-Host "inject APP_VERSION=$appVer"
}
$agentEndpoint = $env["AGENT_ENDPOINT"]
if ($agentEndpoint) {
    $args += "--dart-define=AGENT_ENDPOINT=$agentEndpoint"
}
$agentModel = $env["AGENT_MODEL"]
if ($agentModel) {
    $args += "--dart-define=AGENT_MODEL=$agentModel"
}
$agentKey = $env["AGENT_API_KEY"]
if ($agentKey) {
    $args += "--dart-define=AGENT_API_KEY=$agentKey"
}
if ($Target -eq "arm64") {
    $args += "--target-platform=android-arm64"
}

Write-Host "flutter $($args -join ' ')"
& $flutter @args
exit $LASTEXITCODE
