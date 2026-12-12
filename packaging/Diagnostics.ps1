$ErrorActionPreference = "Continue"
$root = $PSScriptRoot
$reportPath = Join-Path $root "诊断报告.txt"
$lines = New-Object System.Collections.Generic.List[string]
function Add-Line($text) {
    $lines.Add([string]$text)
    Write-Host $text
}

Add-Line "图像生成器诊断报告"
Add-Line ("生成时间：{0}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"))
Add-Line ("程序目录：{0}" -f $root)
Add-Line ("PowerShell：{0}" -f $PSVersionTable.PSVersion)
Add-Line ("系统：{0}" -f [Environment]::OSVersion.VersionString)
$drive = [System.IO.DriveInfo]::new([System.IO.Path]::GetPathRoot($root))
Add-Line ("可用磁盘：{0:N1} GB" -f ($drive.AvailableFreeSpace / 1GB))

try {
    $gpu = & nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader 2>$null
    Add-Line ("GPU：{0}" -f (($gpu -join " | ") -replace "`0", ""))
} catch {
    Add-Line "GPU：未检测到 nvidia-smi"
}

$runtime = $null
$runtimeFile = Join-Path $root "runtime.json"
if (Test-Path $runtimeFile) {
    try { $runtime = Get-Content -LiteralPath $runtimeFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
}
$comfyRoot = if ($runtime -and $runtime.ComfyRoot) { [string]$runtime.ComfyRoot } else { Join-Path $root "ComfyUI_windows_portable" }
Add-Line ("ComfyUI 根目录：{0}" -f $comfyRoot)
Add-Line ("ComfyUI 主程序：{0}" -f (Test-Path (Join-Path $comfyRoot "ComfyUI\main.py")))
Add-Line ("ComfyUI Python：{0}" -f (Test-Path (Join-Path $comfyRoot "python_embeded\python.exe")))
Add-Line ("调用日志：{0}" -f (Test-Path (Join-Path $root "bootstrap.log")))

$requiredModels = @(
    "ComfyUI\models\checkpoints\Juggernaut-XL-v9.safetensors",
    "ComfyUI\models\controlnet\openpose-sdxl.safetensors",
    "ComfyUI\models\ipadapter\ip-adapter-plus-face_sdxl_vit-h.safetensors",
    "ComfyUI\models\clip_vision\CLIP-ViT-H-14-laion2B-s32B-b79K.safetensors",
    "ComfyUI\models\ultralytics\bbox\face_yolov8m.pt",
    "ComfyUI\models\insightface\inswapper_128.onnx"
)
foreach ($relative in $requiredModels) {
    $path = Join-Path $comfyRoot $relative
    $exists = Test-Path $path
    $size = if ($exists) { "{0:N1} MB" -f ((Get-Item -LiteralPath $path).Length / 1MB) } else { "缺失" }
    Add-Line ("模型 {0}：{1}" -f $relative, $size)
}

foreach ($appFile in @("ImageGen.ps1", "WorkflowOptimizer.ps1", "TemplateUI.ps1", "RepairUI.ps1", "SwapUI.ps1")) {
    $path = Join-Path $root $appFile
    if (-not (Test-Path $path)) { Add-Line ("程序文件缺失：{0}" -f $appFile); continue }
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
    Add-Line ("语法 {0}：{1}" -f $appFile, $(if ($errors.Count) { $errors[0].Message } else { "正常" }))
}

$lines | Set-Content -LiteralPath $reportPath -Encoding UTF8
Start-Process notepad.exe $reportPath
