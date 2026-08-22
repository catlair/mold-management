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
            # 2026-08-22 鉴权迁移后：优先注入 publishable key + Auth 固定账号（authenticated 角色，受 RLS 约束）；
          # SECRET_KEY 仅作旧变量兼容（builtin 配置在 publishable 缺失时回退它）
          $injectKeys = @("SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY", "SUPABASE_AUTH_EMAIL", "SUPABASE_AUTH_PASSWORD", "SUPABASE_SECRET_KEY")
          if ($injectKeys -contains $k) {
                [System.Environment]::SetEnvironmentVariable($k, $v, "Process")
                Write-Output "[build] 注入 $k"
            }
        }
    }
} else {
    Write-Warning ".dev 不存在，内置 Supabase key 将为空（需在设置页手动配置）"
}

Set-Location $PSScriptRoot
npm run build:app
