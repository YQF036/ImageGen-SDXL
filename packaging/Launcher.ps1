param([switch]$SetupOnly)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms
$root = $PSScriptRoot
$runtimeFile = Join-Path $root "runtime.json"
$bootstrap = Join-Path $root "bootstrap.ps1"
$app = Join-Path $root "ImageGen.ps1"

function Read-RuntimeConfig {
    if (-not (Test-Path $runtimeFile)) { return $null }
    try { return Get-Content -LiteralPath $runtimeFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
}

function Resolve-ComfyRoot($runtime) {
    if ($env:IMAGEGEN_COMFYUI_ROOT) { return $env:IMAGEGEN_COMFYUI_ROOT }
    if ($runtime -and $runtime.ComfyRoot) { return [string]$runtime.ComfyRoot }
    return Join-Path $root "ComfyUI_windows_portable"
}

$runtime = Read-RuntimeConfig
$comfyRoot = Resolve-ComfyRoot $runtime
$comfyEntry = Join-Path $comfyRoot "ComfyUI\main.py"

if (-not (Test-Path $comfyEntry)) {
    $message = "这是首次启动。生成器需要 ComfyUI、SDXL 模型和自定义节点，首次下载约 20 GB。`r`n`r`n是否现在自动安装？安装过程会显示进度窗口，支持断点续传。"
    $answer = [System.Windows.Forms.MessageBox]::Show($message, "初始化图像生成器", "YesNo", "Question")
    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { exit 0 }
    $powershell = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $process = Start-Process -FilePath $powershell `
        -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $bootstrap) `
        -WorkingDirectory $root `
        -PassThru `
        -Wait
    if ($process.ExitCode -ne 0) {
        [System.Windows.Forms.MessageBox]::Show(
            ("依赖安装失败。请打开以下日志检查：`r`n" + (Join-Path $root "bootstrap.log")),
            "安装失败", "OK", "Error"
        ) | Out-Null
        exit 1
    }
    $runtime = Read-RuntimeConfig
    $comfyRoot = Resolve-ComfyRoot $runtime
}

if ($SetupOnly) { exit 0 }
if (-not (Test-Path $app)) {
    [System.Windows.Forms.MessageBox]::Show("程序文件 ImageGen.ps1 不存在，请重新安装。", "无法启动", "OK", "Error") | Out-Null
    exit 1
}

$env:IMAGEGEN_COMFYUI_ROOT = $comfyRoot
if ($runtime) {
    if ($runtime.Checkpoint) { $env:IMAGEGEN_CHECKPOINT = [string]$runtime.Checkpoint }
    if ($runtime.ComfyUrl) { $env:IMAGEGEN_COMFYUI_URL = [string]$runtime.ComfyUrl }
}

$powershell = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
Start-Process -FilePath $powershell `
    -ArgumentList @("-STA", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $app) `
    -WorkingDirectory $root `
    -WindowStyle Hidden
