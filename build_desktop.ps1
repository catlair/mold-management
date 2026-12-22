# 打包桌面版（Tauri Windows），纯本地单机版：无需任何云端/签名环境变量。
# 用法：powershell -ExecutionPolicy Bypass -File build_desktop.ps1
$ErrorActionPreference = "Stop"

Set-Location $PSScriptRoot

# PowerShell 5.1 会把原生命令写到 stderr 的输出记录成 NativeCommandError，
# 与 $ErrorActionPreference = "Stop" 叠加会在 tauri build 刚启动时就中断脚本。
# 处理：调用构建命令期间放宽错误策略，并以真实退出码为准。
$ErrorActionPreference = 'Continue'
npm run build:app
$buildExit = $LASTEXITCODE
if ($buildExit -ne 0) {
    Write-Error "[build] tauri build 退出码 $buildExit"
    exit $buildExit
}
Write-Output "[build] 完成。安装包见 src-tauri\target\release\bundle\nsis"
