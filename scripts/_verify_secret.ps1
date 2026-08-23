# 验证 0.2.0 产物：secret key 应 NOT-FOUND，publishable key 应 FOUND
$ErrorActionPreference = "Stop"
$dev = "C:\Users\Administrator\mold-management\.dev"
$envMap = @{}
Get-Content $dev | ForEach-Object {
    if ($_ -match '^([A-Z_]+)=(.*)$') { $envMap[$Matches[1]] = $Matches[2] }
}

function Search-Bytes([string]$path, [string]$needle) {
    if (-not (Test-Path $path)) { return "MISSING" }
    if ([string]::IsNullOrEmpty($needle)) { return "EMPTY-NEEDLE" }
    try {
        $text = [System.Text.Encoding]::UTF8.GetString([System.IO.File]::ReadAllBytes($path))
        if ($text.Contains($needle)) { return "FOUND" } else { return "NOT-FOUND" }
    } catch { return "READ-ERROR" }
}

$secret = $envMap["SUPABASE_SECRET_KEY"]
$pub = $envMap["SUPABASE_PUBLISHABLE_KEY"]

$exe = "C:\Users\Administrator\mold-management\src-tauri\target\release\mold-management.exe"
$setup = "C:\Users\Administrator\mold-management\src-tauri\target\release\bundle\nsis\螺丝管理_0.2.0_x64-setup.exe"

Write-Output "版本信息:"
(Get-Item $exe) | Select-Object Name, @{N='SizeMB';E={[math]::Round($_.Length/1MB,1)}}, LastWriteTime | Format-List
Write-Output "exe 0.2.0:  SECRET=$(Search-Bytes $exe $secret)  PUBLISHABLE=$(Search-Bytes $exe $pub)"
Write-Output "setup 0.2.0: SECRET=$(Search-Bytes $setup $secret)  PUBLISHABLE=$(Search-Bytes $setup $pub)  (NSIS 压缩格式，可能 MISSING)"
