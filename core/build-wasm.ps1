# 编译 Rust 核心计算库（core/）为 WASM，供 Web 版浏览器调用。
# 产物输出到 src/web-core/pkg（含 JS glue + .wasm），供 vite 集成。
# Tauri 桌面端仍直接 crate 依赖（rlib），不受影响。
#
# 用法：powershell -ExecutionPolicy Bypass -File core\build-wasm.ps1
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$wasmPack = Join-Path $root ".tools\wasm-pack\wasm-pack-v0.15.0-x86_64-pc-windows-msvc\wasm-pack.exe"

if (-not (Test-Path $wasmPack)) {
    Write-Error "未找到 wasm-pack：$wasmPack（请先运行 .tools 下载脚本或手动安装 wasm-pack）"
    exit 1
}

# 确认 wasm32 target 已装
$targets = rustup target list --installed
if ($targets -notmatch "wasm32-unknown-unknown") {
    Write-Output "[wasm] 安装 wasm32-unknown-unknown target..."
    rustup target add wasm32-unknown-unknown
}

Set-Location $PSScriptRoot

# --target web：生成 ES module glue，可直接 import 进 vite/web 应用。
# 输出到 ./pkg（wasm-pack 默认），配合 vite-plugin-wasm / async init 使用。
& $wasmPack build --target web --out-dir pkg --release

if ($LASTEXITCODE -ne 0) {
    Write-Error "wasm-pack build 失败（exit $LASTEXITCODE）"
    exit 1
}

Write-Output "[wasm] 构建完成：core/pkg/"
Get-ChildItem pkg | Select-Object Name, Length
