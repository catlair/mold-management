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
            if ($k -eq "SUPABASE_URL" -or $k -eq "SUPABASE_SECRET_KEY") {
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
