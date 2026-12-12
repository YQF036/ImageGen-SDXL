param(
    [string]$Prompt = "a quiet street at dawn, warm sunlight through trees, cinematic lighting, 35mm photography, detailed",
    [string]$Negative = "blurry, low quality, watermark, text, deformed hands, extra limbs",
    [int]$Width = 1024,
    [int]$Height = 1024,
    [int]$Steps = 25,
    [double]$Cfg = 6.5,
    [int]$Count = 1,
    [long]$Seed = -1,
    [string]$PromptsFile = "",
    [string]$OutDir = "",
    [string]$Checkpoint = "Juggernaut-XL-v9.safetensors"
)

$ErrorActionPreference = "Continue"
$base = "http://127.0.0.1:8188"
$projectRoot = $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $projectRoot "output" }
$comfyRoot = if ($env:IMAGEGEN_COMFYUI_ROOT) { $env:IMAGEGEN_COMFYUI_ROOT } else { Join-Path $projectRoot "ComfyUI_windows_portable" }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

function Ensure-Server {
    $ok = $false
    try {
        $r = Invoke-WebRequest -Uri "$base/" -TimeoutSec 3 -UseBasicParsing
        $ok = ($r.StatusCode -eq 200)
    } catch { $ok = $false }
    if (-not $ok) {
        Write-Host "ComfyUI 未运行，正在启动..."
        Start-Process -FilePath (Join-Path $comfyRoot "run_nvidia_gpu.bat") -WorkingDirectory $comfyRoot
        for ($i = 0; $i -lt 90; $i++) {
            Start-Sleep -Seconds 2
            try {
                $r = Invoke-WebRequest -Uri "$base/" -TimeoutSec 2 -UseBasicParsing
                if ($r.StatusCode -eq 200) { $ok = $true; break }
            } catch {}
        }
    }
    if (-not $ok) { throw "ComfyUI 启动失败，请手动运行 run_nvidia_gpu.bat" }
}

function Build-Workflow($prompt, $negative, $seed) {
    return @{
        prompt = @{
            "1" = @{ class_type = "CheckpointLoaderSimple"; inputs = @{ ckpt_name = $Checkpoint } }
            "2" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $prompt; clip = @("1", 1) } }
            "3" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $negative; clip = @("1", 1) } }
            "4" = @{ class_type = "EmptyLatentImage"; inputs = @{ width = $Width; height = $Height; batch_size = 1 } }
            "5" = @{ class_type = "KSampler"; inputs = @{ seed = $seed; steps = $Steps; cfg = $Cfg; sampler_name = "dpmpp_2m"; scheduler = "karras"; denoise = 1.0; model = @("1", 0); positive = @("2", 0); negative = @("3", 0); latent_image = @("4", 0) } }
            "6" = @{ class_type = "VAEDecode"; inputs = @{ samples = @("5", 0); vae = @("1", 2) } }
            "7" = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "gen"; images = @("6", 0) } }
        }
        client_id = "dsh-script"
    }
}

function Invoke-One($prompt, $negative, $seed, $index, $total) {
    $wf = Build-Workflow $prompt $negative $seed
    $json = $wf | ConvertTo-Json -Depth 10
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $resp = Invoke-RestMethod -Uri "$base/prompt" -Method Post -Body $bytes -ContentType "application/json; charset=utf-8"
    $promptId = $resp.prompt_id
    Write-Host "[$index/$total] seed=$seed prompt_id=$promptId"
    $deadline = (Get-Date).AddMinutes(10)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 3
        try { $h = Invoke-RestMethod -Uri "$base/history/$promptId" -TimeoutSec 5 } catch { continue }
        if ($null -eq $h) { continue }
        if (-not ($h.PSObject.Properties.Name -contains $promptId)) { continue }
        $rec = $h.$promptId
        if ($rec.status.status_str -eq "error") {
            $msg = ($rec.status.messages | Where-Object { $_[0] -eq "execution_error" } | Select-Object -First 1)
            Write-Host "生成失败: $($msg[1].exception_message)" -ForegroundColor Red
            return $null
        }
        if ($rec.outputs -and $rec.outputs."7".images) {
            $img = $rec.outputs."7".images[0]
            $name = "{0:yyyyMMdd_HHmmss}_{1}_{2}.png" -f (Get-Date), $index, $seed
            $path = Join-Path $OutDir $name
            $url = "$base/view?filename=$([uri]::EscapeDataString($img.filename))&subfolder=$([uri]::EscapeDataString($img.subfolder))&type=$($img.type)"
            Invoke-WebRequest -Uri $url -OutFile $path -TimeoutSec 120 | Out-Null
            Write-Host "  -> $path" -ForegroundColor Green
            return $path
        }
    }
    Write-Host "超时: $promptId" -ForegroundColor Yellow
    return $null
}

Ensure-Server

$prompts = @()
if ($PromptsFile -and (Test-Path $PromptsFile)) {
    $prompts = Get-Content $PromptsFile -Encoding UTF8 | Where-Object { $_.Trim() -ne "" } | ForEach-Object { $_.Trim() }
} else {
    $prompts = @($Prompt)
}

$total = $prompts.Count * $Count
$idx = 0
$made = @()
foreach ($p in $prompts) {
    for ($i = 0; $i -lt $Count; $i++) {
        $idx++
        $s = if ($Seed -ge 0) { $Seed + $idx - 1 } else { Get-Random -Minimum 1 -Maximum 2147483646 }
        $r = Invoke-One $p $Negative $s $idx $total
        if ($r) { $made += $r }
    }
}

Write-Host ""
Write-Host ("完成: {0}/{1} 张，输出目录 {2}" -f $made.Count, $total, $OutDir)
