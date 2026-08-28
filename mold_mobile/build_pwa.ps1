# PWA 打包脚本：从 .dev 读取 Supabase 配置，通过 --dart-define 注入构建 Web。
# 与 build_apk.ps1 同构，但注入 PWA 专用的 anon key（publishable key）+ 登录。
# 用法：powershell -ExecutionPolicy Bypass -File build_pwa.ps1 [--release]
param(
    [switch]$Release = $false
)

$ErrorActionPreference = "Stop"
# 切换到脚本所在目录（mold_mobile），确保 flutter 在项目根执行。
Set-Location $PSScriptRoot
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
# PWA 用 anon key（publishable key）：即使打进 JS bundle 也无超级权限，配合 RLS + 登录鉴权。
$anonKey = $env["SUPABASE_PUBLISHABLE_KEY"]
if (-not $url -or -not $anonKey) {
    Write-Error ".dev 中缺少 SUPABASE_URL / SUPABASE_PUBLISHABLE_KEY"
    exit 1
}

Write-Host "从 .dev 注入 PWA 配置（anon key 不落源码/命令历史）..."

# Flutter SDK 路径：优先 PATH 中的 flutter，否则回退到旧硬编码路径
$flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
if ($flutterCmd) {
    $flutter = $flutterCmd.Source
} elseif (Test-Path "E:\devtools\flutter-sdk4\flutter\bin\flutter.bat") {
    $flutter = "E:\devtools\flutter-sdk4\flutter\bin\flutter.bat"
} else {
    $flutter = "C:\Users\Administrator\flutter-sdk3\flutter\bin\flutter.bat"
}
$mode = if ($Release) { "release" } else { "debug" }
$args = @("build", "web", "--$mode",
          "--dart-define=SUPABASE_URL=$url",
          "--dart-define=SUPABASE_ANON_KEY=$anonKey")

$vLine = Select-String -Path (Join-Path $PSScriptRoot "pubspec.yaml") -Pattern "^version:\s*([0-9]+\.[0-9]+\.[0-9]+)" | Select-Object -First 1
if ($vLine) {
    $appVer = $vLine.Matches[0].Groups[1].Value
    # 追加 git 短哈希，便于「关于」页区分构建来源（建议打包前先 commit，哈希才准确对应改动）。
    $gitHash = (& git rev-parse --short HEAD 2>$null)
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

# 脱敏打印（不泄露 key 值）
$masked = $args | ForEach-Object {
    if ($_ -match '^--dart-define=([^=]+)=(.+)$') {
        "--dart-define=$($matches[1])=***"
    } else { $_ }
}
Write-Host "flutter $($masked -join ' ')"
& $flutter @args
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

# 离线环境补丁：把 Flutter SDK 自带的 CanvasKit 复制到 build/web/canvaskit/，
# 并修改 flutter_bootstrap.js 让引擎使用本地路径而非 gstatic CDN，
# 避免内网/受限网络下渲染引擎加载失败导致白屏。
# 统一用绝对路径，避免依赖当前工作目录。
$webAbs = Join-Path $PSScriptRoot "build\web"
$canvaskitDst = Join-Path $webAbs "canvaskit"

# 从多个候选路径探测 Flutter SDK 自带的 canvaskit 源码目录。
# 注意：必须用 flutter_web_sdk/canvaskit（与 engine revision 严格匹配），
# dart-sdk/bin/resources/devtools/canvaskit 是 DevTools 用的，版本不匹配会导致白屏。
$canvaskitCandidates = @(
    "E:\devtools\flutter-sdk4\flutter\bin\cache\flutter_web_sdk\canvaskit",
    "C:\flutter-sdk\flutter\bin\cache\flutter_web_sdk\canvaskit",
    "C:\Users\Administrator\flutter-sdk3\flutter\bin\cache\flutter_web_sdk\canvaskit"
)
$canvaskitSrc = $canvaskitCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($canvaskitSrc) {
    if (-not (Test-Path $canvaskitDst)) {
        New-Item -ItemType Directory -Path $canvaskitDst -Force | Out-Null
    }
    Copy-Item -Path (Join-Path $canvaskitSrc "*") -Destination $canvaskitDst -Recurse -Force
    Write-Host "copied local canvaskit to $canvaskitDst"
} else {
    Write-Warning "canvaskit source not found under candidates (using gstatic CDN)"
}

$bootstrap = Join-Path $webAbs "flutter_bootstrap.js"
if (Test-Path $bootstrap) {
    $bytes = [System.IO.File]::ReadAllText($bootstrap)
    if ($bytes -notmatch 'canvasKitBaseUrl') {
        $bytes = $bytes -replace '_flutter\.loader\.load\(\{', "_flutter.loader.load({`r`n  config: { canvasKitBaseUrl: `"canvaskit/`" },"
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($bootstrap, $bytes, $utf8NoBom)
        Write-Host "patched flutter_bootstrap.js with local canvasKitBaseUrl"
    }

    # 把默认的 _flutter.loader.load({...}) 调用注释掉。
    # 仅保留 _flutter.buildConfig 注入（由 web/index.html 中先加载的 flutter_bootstrap.js 完成），
    # 实际启动交由 custom_bootstrap.js（显式 onEntrypointLoaded 调 runApp），
    # 避免默认 bootstrap 内部 await loadServiceWorker 在 CF Workers + 自定义域下卡住。
    $bytes = [System.IO.File]::ReadAllText($bootstrap)
    $pattern = '(_flutter\.loader\.load\(\{[\s\S]*?\}\s*\)\s*;)'
    $newBytes = [regex]::Replace($bytes, $pattern, '/* default _flutter.loader.load() skipped by build_pwa.ps1; see custom_bootstrap.js */', 1)
    if ($newBytes -ne $bytes) {
        [System.IO.File]::WriteAllText($bootstrap, $newBytes, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "neutralized default flutter_bootstrap.js load() — handoff to custom_bootstrap.js"
    }
}

# 缓存破冰：给入口脚本加版本时间戳。
#   1) index.html 里 <script src="main.dart.js"> 等改为带 ?v=<ts>，使 URL 每次构建都不同，
#      浏览器自然不会命中旧的破损/缓存入口 JS。
#   2) worker.js 里的 CACHE_BUST 值替换为同一时间戳（正则匹配整行，无论当前是占位符还是旧时间戳都能更新，
#      避免「占位符被上一次构建替换掉后，下次构建找不到占位符导致时间戳冻结」的问题）；worker 会对
#      「未带版本参数」的入口 JS 请求做 302 重定向到 ?v=<ts> 变体，从而连「缓存了旧 index.html」的用户
#      也能被强制拉取正确版本，无需手动清缓存即可解卡。
$ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString()
$idxHtml = Join-Path $webAbs "index.html"
if (Test-Path $idxHtml) {
    $html = [System.IO.File]::ReadAllText($idxHtml)
    $html = [regex]::Replace($html, 'src="(main\.dart\.js|flutter\.js|flutter_bootstrap\.js|custom_bootstrap\.js|pdf\.min\.js|pdfjs_helper\.js)"', 'src="$1?v=' + $ts + '"')
    [System.IO.File]::WriteAllText($idxHtml, $html, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("cache-busted entry scripts in index.html with ?v=" + $ts)
}
$worker = Join-Path $PSScriptRoot "worker.js"
if (Test-Path $worker) {
    $w = [System.IO.File]::ReadAllText($worker)
    # 正则替换整行，不依赖 __CACHE_BUST__ 占位符是否存在（已被上次构建替换为时间戳也无妨）。
    $newW = [regex]::Replace($w, 'const CACHE_BUST = "[^"]*"', 'const CACHE_BUST = "' + $ts + '"')
    if ($newW -ne $w) {
        [System.IO.File]::WriteAllText($worker, $newW, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host ("injected CACHE_BUST=" + $ts + " into worker.js")
    } else {
        Write-Host ("WARN: worker.js 未找到 CACHE_BUST 行，跳过注入")
    }
}

# ---------------------------------------------------------------------------
# 预压缩已禁用：交由 Cloudflare 自身压缩（它能正确设置 Content-Encoding）。
# 自行在 Worker 中做 .br/.gz 协商会被 CF 的 Automatic Compression 剥离
# Content-Encoding 头，导致浏览器把压缩字节当作 JS 解析而白屏 / 加载卡 0%。
# 若以后想自定义压缩，请先在 CF Dashboard 关闭 Automatic Compression，
# 再恢复此处的 Compress-Gzip / Compress-Brotli 并让 worker.js 重新协商。
# ---------------------------------------------------------------------------

# 清理历史遗留的压缩变体，避免被误引用 / 占用空间。
$pwaWeb = Join-Path $PSScriptRoot "build/web"
Get-ChildItem -Path $pwaWeb -Recurse -Include "*.br", "*.gz" -File -ErrorAction SilentlyContinue |
    Remove-Item -Force -ErrorAction SilentlyContinue
Write-Host "precompression disabled (CF handles compression); cleaned stale .br/.gz variants"

exit 0
