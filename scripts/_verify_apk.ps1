# 验证新 APK：secret key 应 NOT-FOUND，publishable key 应 FOUND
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
$apk = "C:\Users\Administrator\mold-management\mold_mobile\build\app\outputs\flutter-apk\app-release.apk"
(Get-Item $apk) | Select-Object Name, @{N='SizeMB';E={[math]::Round($_.Length/1MB,1)}}, LastWriteTime | Format-List
Write-Output "apk 0.2.0: SECRET=$(Search-Bytes $apk $secret)  PUBLISHABLE=$(Search-Bytes $apk $pub)"
