$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms
$root = $PSScriptRoot
$runtimeFile = Join-Path $root "runtime.json"

$dialog = New-Object System.Windows.Forms.FolderBrowserDialog
$dialog.Description = "请选择包含 ComfyUI 文件夹的根目录，例如 D:\ComfyUI_windows_portable"
$dialog.ShowNewFolderButton = $false
if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { exit 0 }

$selected = $dialog.SelectedPath
$main = Join-Path $selected "ComfyUI\main.py"
if (-not (Test-Path $main)) {
    [System.Windows.Forms.MessageBox]::Show(
        "所选目录下没有 ComfyUI\main.py，请选择 ComfyUI 便携包的根目录。",
        "路径无效", "OK", "Error"
    ) | Out-Null
    exit 1
}

$runtime = [ordered]@{
    ComfyRoot = $selected
    Checkpoint = "Juggernaut-XL-v9.safetensors"
    ComfyUrl = "http://127.0.0.1:8188"
}
$runtime | ConvertTo-Json | Set-Content -LiteralPath $runtimeFile -Encoding UTF8
[System.Windows.Forms.MessageBox]::Show("ComfyUI 路径已保存。", "配置完成", "OK", "Information") | Out-Null
