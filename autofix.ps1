param(
    [string]$Prompt = "close-up of a young man's hands holding a ceramic coffee cup, detailed fingers, natural skin, soft window light",
    [string]$Negative = "blurry, low quality, extra fingers, fused fingers, deformed hands, deformed feet, bad anatomy, watermark, text",
    [int]$Width = 1024,
    [int]$Height = 1024,
    [int]$Steps = 25,
    [double]$Cfg = 6.5,
    [long]$Seed = -1,
    [double]$Scale = 1.5,
    [string]$OutDir = "",
    [string]$Workflow = ""
)

$ErrorActionPreference = "Continue"
$base = "http://127.0.0.1:8188"
$projectRoot = $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $projectRoot "output" }
if (-not $Workflow) { $Workflow = Join-Path $projectRoot "workflows\autofix.json" }
$comfyRoot = if ($env:IMAGEGEN_COMFYUI_ROOT) { $env:IMAGEGEN_COMFYUI_ROOT } else { Join-Path $projectRoot "ComfyUI_windows_portable" }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

function Ensure-Server {
    try {
        $r = Invoke-WebRequest -Uri "$base/" -TimeoutSec 2 -UseBasicParsing
        if ($r.StatusCode -eq 200) { return }
    } catch {}
    Start-Process -FilePath (Join-Path $comfyRoot "run_nvidia_gpu.bat") -WorkingDirectory $comfyRoot
    for ($i = 0; $i -lt 45; $i++) {
        Start-Sleep -Seconds 2
        try {
            $r = Invoke-WebRequest -Uri "$base/" -TimeoutSec 2 -UseBasicParsing
            if ($r.StatusCode -eq 200) { return }
        } catch {}
    }
    throw "ComfyUI 启动失败"
}

Ensure-Server

if (-not (Test-Path $Workflow)) { throw "找不到工作流: $Workflow" }
$raw = Get-Content $Workflow -Raw -Encoding UTF8
$obj = $raw | ConvertFrom-Json
$p = $obj.prompt

$s = if ($Seed -ge 0) { $Seed } else { Get-Random -Minimum 1 -Maximum 2147483000 }

$p."2".inputs.text = $Prompt
$p."3".inputs.text = $Negative
$p."4".inputs.width = $Width
$p."4".inputs.height = $Height
$p."5".inputs.seed = $s
$p."5".inputs.steps = $Steps
$p."5".inputs.cfg = $Cfg
$p."7".inputs.scale_by = $Scale
$p."9".inputs.seed = $s
$p."9".inputs.steps = [Math]::Max(15, [int]($Steps * 0.8))
$p."9".inputs.cfg = $Cfg
$p."12".inputs.seed = $s
$p."12".inputs.steps = [Math]::Max(15, [int]($Steps * 0.8))
$p."12".inputs.cfg = $Cfg
$p."14".inputs.seed = $s
$p."14".inputs.steps = [Math]::Max(15, [int]($Steps * 0.8))
$p."14".inputs.cfg = $Cfg
$p."16".inputs.seed = $s
$p."16".inputs.steps = [Math]::Max(15, [int]($Steps * 0.8))
$p."16".inputs.cfg = $Cfg

$json = $obj | ConvertTo-Json -Depth 30
$bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
$resp = Invoke-RestMethod -Uri "$base/prompt" -Method Post -Body $bytes -ContentType "application/json; charset=utf-8"
$promptId = $resp.prompt_id
Write-Host "已提交，seed=$s prompt_id=$promptId，等待生成..."
$deadline = (Get-Date).AddMinutes(20)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 8
    try { $h = Invoke-RestMethod -Uri "$base/history/$promptId" -TimeoutSec 5 } catch { continue }
    if ($null -eq $h -or -not ($h.PSObject.Properties.Name -contains $promptId)) { continue }
    $rec = $h.$promptId
    if ($rec.status.status_str -eq "error") {
        $m = ($rec.status.messages | Where-Object { $_[0] -eq "execution_error" } | Select-Object -First 1)
        Write-Host "失败: $($m[1].exception_message)" -ForegroundColor Red
        exit 1
    }
    if ($rec.outputs -and $rec.outputs."15".images) {
        $img = $rec.outputs."15".images[0]
        $name = "{0:yyyyMMdd_HHmmss}_fix_{1}.png" -f (Get-Date), $s
        $path = Join-Path $OutDir $name
        $url = "$base/view?filename=$([uri]::EscapeDataString($img.filename))&subfolder=$([uri]::EscapeDataString($img.subfolder))&type=$($img.type)"
        Invoke-WebRequest -Uri $url -OutFile $path -TimeoutSec 120 | Out-Null
        Write-Host "完成: $path" -ForegroundColor Green
        exit 0
    }
}
Write-Host "超时" -ForegroundColor Yellow
exit 1
