param([Parameter(Mandatory = $true)][string]$Target)

$ErrorActionPreference = "Stop"
Start-Sleep -Seconds 2
$targetPath = [System.IO.Path]::GetFullPath($Target).TrimEnd("\")
$marker = Join-Path $targetPath "install.json"
if (-not (Test-Path $marker)) { exit 1 }
if ($targetPath.Length -lt 12 -or $targetPath -match '^[A-Za-z]:\\?$') { exit 1 }

$desktop = [Environment]::GetFolderPath("DesktopDirectory")
$startMenu = [Environment]::GetFolderPath("Programs")
foreach ($shortcut in @(
    (Join-Path $desktop "图像生成器.lnk"),
    (Join-Path $startMenu "图像生成器.lnk"),
    (Join-Path $startMenu "图像生成器\卸载图像生成器.lnk")
)) {
    Remove-Item -LiteralPath $shortcut -Force -ErrorAction SilentlyContinue
}
Remove-Item -LiteralPath (Join-Path $startMenu "图像生成器") -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ImageGen" -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $targetPath -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue
