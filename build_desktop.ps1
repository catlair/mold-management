# 打包桌面版（Tauri），并从项目根 .dev 读取 Supabase 配置注入环境变量，
# 使内置云端 key 在 release 编译时生效（内部版本开箱即用，key 不提交 GitHub）。
# 用法：powershell -ExecutionPolicy Bypass -File build_desktop.ps1
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$devFile = Join-Path $root ".dev"
if (-not (Test-Path $devFile)) {
    $devFile = Join-Path $PSScriptRoot ".dev"
}
if (Test-Path $devFile) {
    Get-Content $devFile | ForEach-Object {
        if ($_ -match '^\s*([A-Z_]+)=(.*)\s*$') {
            $k = $Matches[1]
            $v = $Matches[2]
            # 2026-08-22 鉴权迁移 + 2026-08-23 安全加固：
          # 只注入 publishable key（员工账号登录，authenticated 角色受 RLS 约束）。
          # 安全：绝不注入 SUPABASE_SECRET_KEY（service_role）——避免 secret key 编入二进制，
          # 防止软件泄露后有人提取 key 绕过 RLS 完全操作云端数据库。
          $injectKeys = @("SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY", "SUPABASE_AUTH_EMAIL", "SUPABASE_AUTH_PASSWORD")
          if ($injectKeys -contains $k) {
                [System.Environment]::SetEnvironmentVariable($k, $v, "Process")
                Write-Output "[build] 注入 $k"
            }
        }
    }
} else {
    Write-Warning ".dev 不存在，内置 Supabase key 将为空（需在设置页手动配置）"
}

# Tauri updater 签名私钥：只从本地 src-tauri/updater.key 读取并注入构建环境变量
# （不落源码/命令历史；该文件已 gitignore，泄露私钥将导致更新校验失效）。
$updaterKey = Join-Path $PSScriptRoot "src-tauri\updater.key"
if (Test-Path $updaterKey) {
    [System.Environment]::SetEnvironmentVariable(
        "TAURI_SIGNING_PRIVATE_KEY",
        [System.IO.File]::ReadAllText($updaterKey).Trim(),
        "Process"
    )
    Write-Output "[build] 注入 TAURI_SIGNING_PRIVATE_KEY（updater 签名）"
} else {
    Write-Warning "未找到 src-tauri/updater.key，安装包将不带 updater 签名（自动更新不可用）"
}

Set-Location $PSScriptRoot
npm run build:app
