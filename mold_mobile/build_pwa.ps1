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

$flutter = "C:\Users\Administrator\flutter-sdk3\flutter\bin\flutter.bat"
$mode = if ($Release) { "release" } else { "debug" }
$args = @("build", "web", "--$mode",
          "--dart-define=SUPABASE_URL=$url",
          "--dart-define=SUPABASE_ANON_KEY=$anonKey")

$vLine = Select-String -Path "C:/Users/Administrator/mold-management/mold_mobile/pubspec.yaml" -Pattern "^version:\s*([0-9]+\.[0-9]+\.[0-9]+)" | Select-Object -First 1
if ($vLine) {
    $appVer = $vLine.Matches[0].Groups[1].Value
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

# ---------------------------------------------------------------------------
# 预压缩大文件（gzip + brotli），供 worker.js 内容协商直接返回，
# 避免 14.5MB 的 main.dart.js / 6.8MB 的 canvaskit.wasm 以明文传输。
# 需要 Prioritized: gzip (系统自带)；brotli 用 .NET 自带 API（Win10+）。
# ---------------------------------------------------------------------------
function Compress-Gzip {
    param([string]$Src, [string]$Dst)
    try {
        $in = [System.IO.File]::OpenRead($Src)
        $out = [System.IO.File]::Create($Dst)
        $gz = New-Object System.IO.Compression.GZipStream($out, [System.IO.Compression.CompressionMode]::Compress)
        $in.CopyTo($gz)
        $gz.Dispose(); $out.Dispose(); $in.Dispose()
        return $true
    } catch { return $false }
}
function Compress-Brotli {
    param([string]$Src, [string]$Dst)
    try {
        $in = [System.IO.File]::OpenRead($Src)
        $out = [System.IO.File]::Create($Dst)
        # SmallestSize = .NET 最高压缩级别（一次性构建产物，体积优先）。
        # 注意：必须先把枚举赋给强类型变量再传入 New-Object，否则 PowerShell 会把
        # 枚举表达式当成字符串参数导致 BrotliStream 构造失败。
        $lvl = [System.IO.Compression.CompressionLevel]::SmallestSize
        $br = New-Object System.IO.Compression.BrotliStream($out, $lvl)
        $in.CopyTo($br)
        # 仅 Dispose BrotliStream（它会一并释放底层 out）；不要再 Dispose $out，避免 ObjectDisposedException。
        $br.Dispose()
        $in.Dispose()
        # 防御：空输出视为失败，删除残文件。
        if (([System.IO.File]::Exists($Dst)) -and ((Get-Item $Dst).Length -eq 0)) {
            Remove-Item $Dst -Force
            return $false
        }
        return $true
    } catch {
        if ([System.IO.File]::Exists($Dst)) { Remove-Item $Dst -Force -ErrorAction SilentlyContinue }
        return $false
    }
}

$pwaWeb = Join-Path $PSScriptRoot "build/web"
# 需要预压缩的候选文件（入口 JS、引擎 JS、canvaskit wasm、assets 下所有 .js/.wasm）
$candidates = @(
    (Join-Path $pwaWeb "main.dart.js"),
    (Join-Path $pwaWeb "flutter.js")
)
$candidates += Get-ChildItem -Path (Join-Path $pwaWeb "canvaskit") -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in @('.wasm', '.js') } | ForEach-Object { $_.FullName }
$candidates += Get-ChildItem -Path (Join-Path $pwaWeb "assets") -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in @('.js', '.wasm', '.json', '.bin') } | ForEach-Object { $_.FullName }

$compressedCount = 0
foreach ($f in $candidates) {
    if (-not (Test-Path $f)) { continue }
    $gz = $f + '.gz'
    $br = $f + '.br'
    if (Compress-Gzip $f $gz) { $compressedCount++; Write-Host ("gzip  -> " + [System.IO.Path]::GetFileName($gz) + " (" + [math]::Round((Get-Item $gz).Length/1MB, 2) + "MB)") }
    if (Compress-Brotli $f $br) { $compressedCount++; Write-Host ("brotli-> " + [System.IO.Path]::GetFileName($br) + " (" + [math]::Round((Get-Item $br).Length/1MB, 2) + "MB)") }
}
Write-Host "precompressed $compressedCount variant(s) for content negotiation"

exit 0
