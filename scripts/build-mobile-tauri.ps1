# 构建 Tauri 移动端 Android APK（读取 android-signing.properties 配置签名）。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts/build-mobile-tauri.ps1 [[-Target] aarch64] [-Debug]
#
# 产物：
#   release: mobile-web/src-tauri/gen/android/app/build/outputs/apk/universal/release/app-universal-release.apk
#   debug:   mobile-web/src-tauri/gen/android/app/build/outputs/apk/universal/debug/app-universal-debug.apk
#
# 签名链路：
#   android-signing.properties（仓库内，密码/别名）
#     → 本脚本生成 gen/android/keystore.properties（gitignore，storeFile 指向仓库内 keystore）
#     → app/build.gradle.kts 的 signingConfigs 读取并签 release。
#   注：Tauri CLI 的 TAURI_ANDROID_KEYSTORE_* 环境变量在本 CLI 版本不生效，故走标准 gradle 签名；
#       重跑 `tauri android init` 会覆盖 build.gradle.kts，本脚本会自动补回签名块。
#
# 前置条件：
#   1. Rust Android targets + JDK 17（JAVA_HOME）+ Android SDK/NDK（ANDROID_HOME）
#   2. mobile-web/src-tauri/mold-mobile.keystore + android-signing.properties
param(
    [string]$Target = "aarch64",
    [switch]$Debug
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$tauriDir = Join-Path $root "mobile-web\src-tauri"
$androidDir = Join-Path $tauriDir "gen\android"

# ---------- npx shim 解析 ----------
# 必须显式用 npx.cmd：PATH 里的 npx 会命中 npm 自带的 npx.ps1，而当前执行策略
# （Restricted / RemoteSigned）禁止运行脚本 → 静默失败或长时间无输出（假死）。
$npx = (Get-Command npx.cmd -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $npx) { $npx = "npx.cmd" }
Write-Output "[build-mobile] npx = $npx"

# ---------- 读取签名配置 ----------
$signPropsPath = Join-Path $tauriDir "android-signing.properties"
$keystorePath = Join-Path $tauriDir "mold-mobile.keystore"
if (-not (Test-Path $signPropsPath) -or -not (Test-Path $keystorePath)) {
    Write-Error "缺少签名文件：android-signing.properties / mold-mobile.keystore（$tauriDir）"
    exit 1
}
function Get-SignValue($name) {
    $line = @(Get-Content $signPropsPath | Where-Object { $_ -match "^$name=" })[0]
    if (-not $line) { return "" }
    return ($line -replace "^$name=", "").Trim()
}
$storePassword = Get-SignValue "storePassword"
$keyAlias = Get-SignValue "keyAlias"
$keyPassword = Get-SignValue "keyPassword"

# ---------- gen/android 源补丁（gen 整目录被 gitignore，tauri android init 会重建；构建前幂等注入） ----------
# windowSoftInputMode=adjustResize：软键盘弹出压缩 WebView 视口，fixed bottom 的公差辅助键盘条
# 才不会被系统输入法盖住（系统默认 pan/unspecified 在部分设备不压缩视口，visualViewport 兜底拿不到键盘高度）。
$mfPath = Join-Path $androidDir "app\src\main\AndroidManifest.xml"
if (Test-Path $mfPath) {
    $mf = Get-Content $mfPath -Raw
    if ($mf -notmatch 'android:windowSoftInputMode="adjustResize"') {
        $mf = $mf.Replace(
            'android:name=".MainActivity"',
            'android:windowSoftInputMode="adjustResize"' + "`r`n" + '            android:name=".MainActivity"'
        )
        [System.IO.File]::WriteAllText($mfPath, $mf, (New-Object System.Text.UTF8Encoding($false)))
        Write-Output "[build-mobile] AndroidManifest 已注入 windowSoftInputMode=adjustResize"
    }
} else {
    Write-Warning "[build-mobile] 未找到 AndroidManifest：$mfPath（android init 未执行？）"
}

# ---------- 生成 gen/android/keystore.properties（gitignore） ----------
$storeFileEscaped = $keystorePath -replace "\\", "/"
$kp = "storeFile=$storeFileEscaped`nstorePassword=$storePassword`nkeyAlias=$keyAlias`nkeyPassword=$keyPassword`n"
[System.IO.File]::WriteAllText((Join-Path $androidDir "keystore.properties"), $kp, (New-Object System.Text.UTF8Encoding($false)))
Write-Output "[build-mobile] 已生成 keystore.properties（alias=$keyAlias）"

# ---------- 确保 app/build.gradle.kts 含签名块（init 重生成后自动补回） ----------
$gradleApp = Join-Path $androidDir "app\build.gradle.kts"
$gradleSrc = Get-Content $gradleApp -Raw
if ($gradleSrc -notmatch "keystoreProperties") {
    Write-Warning "app/build.gradle.kts 缺少签名块（可能重跑过 tauri android init），请从分支历史恢复或手动添加 signingConfigs"
    exit 1
}

# ---------- 构建 ----------
Push-Location (Join-Path $root "mobile-web")
try {
    # 2026-09-17 修（同 build_desktop.ps1 / deploy-web.ps1）：PowerShell 5.1 会把原生命令写往 stderr
    # 的任何输出记成 NativeCommandError，与脚本开头的 $ErrorActionPreference="Stop" 叠加后，
    # 会在 tauri/gradle 刚启动输出时就中断脚本（构建子进程其实仍在跑）。成败以 $LASTEXITCODE 为准。
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    if ($Debug) {
        & $npx tauri android build --apk --target $Target --debug
    } else {
        & $npx tauri android build --apk --target $Target
    }
    $buildExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($buildExit -ne 0) { Write-Error "tauri android build 失败（exit $buildExit）" }
} finally {
    Pop-Location
}
