param(
    [string]$SourceRoot = "",
    [string]$Version = "1.0.1"
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing
$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $SourceRoot) { $SourceRoot = $repoRoot }
$releaseSource = $PSScriptRoot
$installerSource = $PSScriptRoot
$stage = Join-Path $repoRoot "temp\release-stage"
$outputRoot = Join-Path $repoRoot "release\ImageGen-Distribution-$Version"
$setupBuild = Join-Path $repoRoot "temp\setup-build"
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"

function Assert-ChildPath($path, $parent) {
    $fullPath = [System.IO.Path]::GetFullPath($path)
    $fullParent = [System.IO.Path]::GetFullPath($parent).TrimEnd("\") + "\"
    if (-not $fullPath.StartsWith($fullParent, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "拒绝操作工作目录之外的路径：$fullPath"
    }
}

function Normalize-Script($path) {
    $text = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) -replace "`r?`n", "`r`n"
    [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($true)))
}

$tempRoot = Join-Path $repoRoot "temp"
$releaseRoot = Join-Path $repoRoot "release"
Assert-ChildPath $stage $tempRoot
Assert-ChildPath $setupBuild $tempRoot
Assert-ChildPath $outputRoot $releaseRoot
foreach ($path in @($stage, $setupBuild)) {
    Assert-ChildPath $path $tempRoot
    if (Test-Path $path) { Remove-Item -LiteralPath $path -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $path | Out-Null
}
if (Test-Path $outputRoot) { Remove-Item -LiteralPath $outputRoot -Recurse -Force }
New-Item -ItemType Directory -Force -Path $outputRoot | Out-Null

$appFiles = @(
    "ImageGen.ps1",
    "AppConfig.ps1",
    "CleanupManager.ps1",
    "GenerationState.ps1",
    "GenerationHistory.ps1",
    "PromptEditorUI.ps1",
    "RepairUI.ps1",
    "SwapUI.ps1",
    "TemplateUI.ps1",
    "WorkflowOptimizer.ps1",
    "templates.json"
)
foreach ($file in $appFiles) {
    $source = Join-Path $SourceRoot $file
    if (-not (Test-Path $source)) { throw "缺少程序文件：$source" }
    Copy-Item -LiteralPath $source -Destination (Join-Path $stage $file) -Force
}

Copy-Item -LiteralPath (Join-Path $SourceRoot "workflows") -Destination (Join-Path $stage "workflows") -Recurse -Force
New-Item -ItemType Directory -Force -Path (Join-Path $stage "tests"), (Join-Path $stage "output"), (Join-Path $stage "tmp") | Out-Null
Get-ChildItem -LiteralPath (Join-Path $SourceRoot "tests") -File | Where-Object { $_.Extension -in ".ps1", ".md" } |
    Copy-Item -Destination (Join-Path $stage "tests") -Force

foreach ($file in @(
    "Launcher.ps1",
    "bootstrap.ps1",
    "Configure-ComfyUI.ps1",
    "Uninstall.ps1",
    "Uninstall-Core.ps1",
    "Diagnostics.ps1",
    "启动.cmd",
    "启动.vbs",
    "首次安装依赖.cmd",
    "配置ComfyUI路径.cmd",
    "运行诊断.cmd",
    "打开安装目录.cmd",
    "README.md",
    "第三方组件与许可.txt"
)) {
    Copy-Item -LiteralPath (Join-Path $releaseSource $file) -Destination (Join-Path $stage $file) -Force
}
Set-Content -LiteralPath (Join-Path $stage "VERSION.txt") -Value $Version -Encoding UTF8

Get-ChildItem -LiteralPath $stage -Filter "*.ps1" -File -Recurse | ForEach-Object { Normalize-Script $_.FullName }
Get-ChildItem -LiteralPath $stage -File -Recurse | Where-Object { $_.Extension -in ".cmd", ".vbs" } | ForEach-Object {
    $text = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8) -replace "`r?`n", "`r`n"
    [IO.File]::WriteAllText($_.FullName, $text, (New-Object Text.ASCIIEncoding))
}

# Generate a simple multi-purpose application icon.
$iconPng = Join-Path $setupBuild "imagegen-icon.png"
$iconFile = Join-Path $stage "imagegen.ico"
$bitmap = New-Object System.Drawing.Bitmap 256, 256
$graphics = [System.Drawing.Graphics]::FromImage($bitmap)
$graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$graphics.Clear([System.Drawing.Color]::Transparent)
$blueBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(35, 126, 190))
$graphics.FillEllipse($blueBrush, 8, 8, 240, 240)
$whitePen = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), 12
$whitePen.StartCap = "Round"
$whitePen.EndCap = "Round"
$graphics.DrawLine($whitePen, 126, 50, 126, 162)
$graphics.DrawArc($whitePen, 70, 112, 112, 76, 0, 180)
$graphics.DrawLine($whitePen, 70, 150, 70, 190)
$graphics.DrawLine($whitePen, 182, 150, 182, 190)
$sparkBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(210, 255, 255, 255))
$graphics.FillEllipse($sparkBrush, 186, 48, 18, 18)
$bitmap.Save($iconPng, [System.Drawing.Imaging.ImageFormat]::Png)
$icon = [System.Drawing.Icon]::FromHandle($bitmap.GetHicon())
$iconStream = [System.IO.File]::Create($iconFile)
$icon.Save($iconStream)
$iconStream.Dispose()
$icon.Dispose()
$sparkBrush.Dispose()
$whitePen.Dispose()
$blueBrush.Dispose()
$graphics.Dispose()
$bitmap.Dispose()

$buildInfo = [ordered]@{
    Product = "ImageGen"
    Version = $Version
    BuildTime = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    Packaged = "Lightweight online installer; ComfyUI and models are downloaded on first run."
}
$buildInfo | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stage "build-info.json") -Encoding UTF8

$payload = Join-Path $setupBuild "ImageGen.Payload.zip"
Compress-Archive -Path (Join-Path $stage "*") -DestinationPath $payload -CompressionLevel Optimal -Force

$setupExe = Join-Path $outputRoot "ImageGen-Setup-$Version.exe"
$installerCode = Join-Path $installerSource "ImageGenInstaller.cs"
$resourceArg = "/resource:$payload,ImageGen.Payload.zip"
& $csc /nologo /target:winexe /optimize+ /platform:anycpu `
    "/out:$setupExe" `
    "/win32icon:$iconFile" `
    $resourceArg `
    /reference:System.dll `
    /reference:System.Core.dll `
    /reference:System.Drawing.dll `
    /reference:System.Windows.Forms.dll `
    /reference:System.IO.Compression.dll `
    /reference:System.IO.Compression.FileSystem.dll `
    /reference:Microsoft.CSharp.dll `
    $installerCode
if ($LASTEXITCODE -ne 0) { throw "安装器编译失败" }

$portableZip = Join-Path $outputRoot "ImageGen-Portable-$Version.zip"
Copy-Item -LiteralPath $payload -Destination $portableZip -Force
Copy-Item -LiteralPath (Join-Path $releaseSource "README.md") -Destination $outputRoot -Force
Copy-Item -LiteralPath (Join-Path $releaseSource "第三方组件与许可.txt") -Destination $outputRoot -Force

$checksums = @()
foreach ($file in @($setupExe, $portableZip)) {
    $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    $checksums += ("{0}  {1}" -f $hash, (Split-Path -Leaf $file))
}
$checksums | Set-Content -LiteralPath (Join-Path $outputRoot "SHA256SUMS.txt") -Encoding UTF8

[ordered]@{
    Version = $Version
    SetupExe = $setupExe
    PortableZip = $portableZip
    SetupSizeMB = [Math]::Round((Get-Item $setupExe).Length / 1MB, 2)
    PortableSizeMB = [Math]::Round((Get-Item $portableZip).Length / 1MB, 2)
    Files = (Get-ChildItem -LiteralPath $stage -Recurse -File).Count
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $outputRoot "release.json") -Encoding UTF8

Get-ChildItem -LiteralPath $outputRoot -File | Select-Object Name, Length, LastWriteTime
