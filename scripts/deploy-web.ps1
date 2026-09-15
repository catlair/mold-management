# PC 端 Vue Web 版部署脚本（CF Pages + 自定义域名）。
# 流程：构建 PC Web（注入 Supabase URL）→ wrangler pages deploy dist → 自定义域名访问。
#
# 域名（同一 Pages 项目 mold-pc-web 的两个自定义域名）：
#   主链接：pc.cy.thefish.icu
#   备用：  cyweb.thefish.icu
#
# 首次使用需在 Cloudflare Dashboard：
#   1. 创建一个 Pages 项目，名为 mold-pc-web
#   2. 在 Pages 项目 → Settings → Custom domains 添加 pc.cy.thefish.icu 与 cyweb.thefish.icu
#      （CF 自动加 DNS 记录 + 签发 SSL 证书，绑定后立即生效）
#   3. 之后每次发布只需运行本脚本即可（无需再动 Dashboard）
#
# 注意：两个域名均由 Pages 边缘托管，
# 不经过 cy.thefish.icu 的 Worker（该 Worker 只服务移动 Web PWA 与 /updates 更新文件反代）。
#
# 用法：powershell -ExecutionPolicy Bypass -File scripts\deploy-web.ps1
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot

# 1. 构建（注入 .env.web 中的 Supabase URL + publishable key）
Write-Output "[deploy-web] 构建 PC Web（mode=web，注入 Supabase env）..."
Set-Location $root
npm run build:web
if ($LASTEXITCODE -ne 0) { Write-Error "build:web 失败"; exit 1 }

# 2. 部署到 CF Pages（项目名 mold-pc-web）
$distDir = Join-Path $root "dist"
if (-not (Test-Path $distDir)) { Write-Error "未找到构建产物 $distDir"; exit 1 }

Write-Output "[deploy-web] 部署到 Cloudflare Pages（mold-pc-web）..."
# 必须显式 --branch main：当前 git 分支非 main 时，缺省会被部署成分支预览而非生产
# wrangler 解析顺序：根 node_modules → mobile-web node_modules → npx 现场下载。
# 注意：根项目默认不含 wrangler 依赖，直接 `npx wrangler` 会走 registry 现场下载
# （实测本机网络下曾阻塞 30+ 分钟），故优先复用已安装的本地副本（mobile-web 装过）。
$wranglerCmd = Join-Path $root "node_modules\.bin\wrangler.cmd"
if (-not (Test-Path $wranglerCmd)) {
  $wranglerCmd = Join-Path $root "mobile-web\node_modules\.bin\wrangler.cmd"
}
if (Test-Path $wranglerCmd) {
  Write-Output "[deploy-web] 使用本地 wrangler：$wranglerCmd"
  & $wranglerCmd pages deploy $distDir --project-name mold-pc-web --branch main --commit-dirty=true
} else {
  Write-Warning "[deploy-web] 未找到本地 wrangler，回退 npx（需联网下载，可能较慢）"
  npx wrangler pages deploy $distDir --project-name mold-pc-web --branch main --commit-dirty=true
}
if ($LASTEXITCODE -ne 0) { Write-Error "wrangler pages deploy 失败（请先在 CF Dashboard 创建 mold-pc-web Pages 项目）"; exit 1 }

Write-Output "[deploy-web] 完成。访问：https://pc.cy.thefish.icu（备用：https://cyweb.thefish.icu）"
Write-Output "[deploy-web] 若首次使用：请在 CF Dashboard → Pages → mold-pc-web → Custom domains 绑定 pc.cy.thefish.icu / cyweb.thefish.icu"
