$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$root = Split-Path -Parent $PSScriptRoot
$fixture = Join-Path ([System.IO.Path]::GetTempPath()) ("imagegen-ui-{0}" -f [guid]::NewGuid())
New-Item -ItemType Directory -Force -Path $fixture | Out-Null

function New-SmokeImage {
    param([string]$Path, [System.Drawing.Color]$Color)
    $bitmap = New-Object System.Drawing.Bitmap 160, 100
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.Clear($Color)
    $graphics.Dispose()
    $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()
}

function Close-OpenFormsAfterShown {
    param([scriptblock]$Show)
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 650
    $timer.Add_Tick({
        foreach ($open in @([System.Windows.Forms.Application]::OpenForms)) {
            $open.Close()
        }
        $timer.Stop()
    })
    $timer.Start()
    try { & $Show } finally { $timer.Stop(); $timer.Dispose() }
}

try {
    $target = Join-Path $fixture "target.png"
    $source = Join-Path $fixture "source.png"
    New-SmokeImage $target ([System.Drawing.Color]::FromArgb(70, 120, 180))
    New-SmokeImage $source ([System.Drawing.Color]::FromArgb(180, 110, 80))

    $script:Root = $root
    $script:TempDir = Join-Path $root "tmp"
    $script:OutDir = Join-Path $root "output"
    $script:ComfyInput = Join-Path $root "ComfyUI_windows_portable\ComfyUI\input"
    $script:Base = "http://127.0.0.1:8188"
    $script:LastImage = $target
    $script:FacePath = $source
    $script:Checkpoint = "Juggernaut-XL-v9.safetensors"
    $script:WorkerCode = "param(`$Base,`$Payloads,`$OutNode,`$OutDir,`$Tag,`$PhaseFile)"

    . (Join-Path $root "SwapUI.ps1")
    . (Join-Path $root "RepairUI.ps1")

    Close-OpenFormsAfterShown { Show-SwapFormModern }
    Write-Output "SWAP UI OK"
    Close-OpenFormsAfterShown { Show-RepairFormModern -InitialImage $target }
    Write-Output "REPAIR UI OK"
} finally {
    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
    for ($i = 0; $i -lt 5 -and (Test-Path $fixture); $i++) {
        Remove-Item -LiteralPath $fixture -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path $fixture) { Start-Sleep -Milliseconds 200 }
    }
}
