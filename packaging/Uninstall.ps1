$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms
$root = $PSScriptRoot
$marker = Join-Path $root "install.json"

if (-not (Test-Path $marker)) {
    [System.Windows.Forms.MessageBox]::Show("未找到安装标记，已取消卸载。", "卸载图像生成器", "OK", "Warning") | Out-Null
    exit 1
}

$answer = [System.Windows.Forms.MessageBox]::Show(
    "将彻底删除图像生成器、ComfyUI、模型、输出图片和本地设置。`r`n`r`n是否继续？",
    "卸载图像生成器", "YesNo", "Warning"
)
if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { exit 0 }

$core = Join-Path $root "Uninstall-Core.ps1"
if (-not (Test-Path $core)) { throw "缺少 Uninstall-Core.ps1" }
$tempScript = Join-Path $env:TEMP ("ImageGen-Uninstall-{0}.ps1" -f [guid]::NewGuid())
Copy-Item -LiteralPath $core -Destination $tempScript -Force
$powershell = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
Start-Process -FilePath $powershell `
    -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $tempScript, "-Target", $root) `
    -WindowStyle Hidden
exit 0
