# 移动端 Web（mobile-web/，Vue + TDesign）部署脚本。
#
# 架构（实际线上形态，cy.thefish.icu）：
#   单个 Cloudflare Worker（mobile-web/worker/wrangler.toml，name = cymy-lsgl）承载全部流量：
#     - Worker 静态资源绑定 mobile-web/dist（run_worker_first = true，SPA 路由与缓存头由 worker.js 处理）
#     - Worker 内处理 /updates/* 反代（Supabase Storage：mobile.json / update.json / APK）
#     - custom_domain = cy.thefish.icu（SSL 证书由 CF 自动签发）
#   注意：不走 CF Pages（mold-mobile-web Pages 项目未绑定该域名，勿按旧文档绑 Pages）。
#
# 部署前需：
#   1. wrangler 已登录（npx wrangler login）
#   2. mobile-web/.env.web 已配置（模板见 mobile-web/.env.web.example，不进 git）
#
# 用法：powershell -ExecutionPolicy Bypass -File scripts\deploy-mobile-web.ps1
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$mobileWeb = Join-Path $root "mobile-web"
$workerDir = Join-Path $mobileWeb "worker"

if (-not (Test-Path $mobileWeb)) {
  Write-Error "未找到 mobile-web/ 目录，请确认分支 feat/mobile-web-vue"
  exit 1
}

# 2026-09-17 修（同 deploy-web.ps1 / build_desktop.ps1）：PowerShell 5.1 会把原生命令写往 stderr
# 的任何输出记成 NativeCommandError，与 $ErrorActionPreference="Stop" 叠加后会在 npm/wrangler
# 刚开始输出时就把脚本打断（现象：exit 1，日志停在构建中途，部署其实没跑）。
# 处理：调用原生命令期间放宽错误策略，成败一律以 $LASTEXITCODE 为准。
$ErrorActionPreference = "Continue"

# 1. 构建 mobile-web（vite --mode web 读取 .env.web 注入 Supabase URL + publishable key）
Write-Output "[deploy-mobile-web] 构建 mobile-web（注入 .env.web 中的 Supabase env）..."
Set-Location $mobileWeb
# 必须显式用 npm.cmd：PATH 里的 npm 会命中 npm 自带的 npm.ps1，当前执行策略禁止运行脚本时
# 会静默失败或长时间无输出（实测表现为构建假死）。
$npmCmd = (Get-Command npm.cmd -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $npmCmd) { $npmCmd = "npm.cmd" }
& $npmCmd run build
if ($LASTEXITCODE -ne 0) { Write-Error "build 失败"; exit 1 }

$distDir = Join-Path $mobileWeb "dist"
if (-not (Test-Path $distDir)) { Write-Error "未找到构建产物 $distDir"; exit 1 }

# 2. 部署 Worker（静态资源 + 自定义域 cy.thefish.icu + /updates/* 反代，见 worker/wrangler.toml）
Write-Output "[deploy-mobile-web] 部署 Worker（cymy-lsgl → cy.thefish.icu）..."
Set-Location $workerDir
# 必须显式 --config 指定 worker/wrangler.toml：本目录位于 mobile-web 之下，
# 若让 wrangler 自动向上查找配置会命中 mobile-web/wrangler.jsonc（mold-mobile-web 项目）导致发错 worker
# 优先复用本地已装 wrangler：裸 npx 在依赖未声明时会走 registry 现场下载（实测曾阻塞数十分钟）。
$wranglerCmd = Join-Path $mobileWeb "node_modules\.bin\wrangler.cmd"
if (Test-Path $wranglerCmd) {
  Write-Output "[deploy-mobile-web] 使用本地 wrangler：$wranglerCmd"
  & $wranglerCmd deploy --config wrangler.toml 2>&1 | ForEach-Object { "$_" }
} else {
  Write-Warning "[deploy-mobile-web] 未找到本地 wrangler，回退 npx（需联网下载，可能较慢）"
  npx wrangler deploy --config wrangler.toml 2>&1 | ForEach-Object { "$_" }
}
if ($LASTEXITCODE -ne 0) {
  Write-Error "wrangler deploy 失败（请先 npx wrangler login）"
  exit 1
}

Write-Output "[deploy-mobile-web] 完成：https://cy.thefish.icu"
