param(
    [switch]$Force,
    [switch]$SkipModels,
    [string]$ComfyRoot = ""
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$logFile = Join-Path $root "bootstrap.log"
$runtimeFile = Join-Path $root "runtime.json"
$toolsDir = Join-Path $root "tools"
New-Item -ItemType Directory -Force -Path $toolsDir, (Join-Path $root "tmp"), (Join-Path $root "output") | Out-Null

function Log($message) {
    $line = "{0} {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $message
    Write-Host $line
    Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8
}

function Download-File($urls, $destination, [long]$minimumBytes = 1MB) {
    $parent = Split-Path -Parent $destination
    New-Item -ItemType Directory -Force -Path $parent | Out-Null
    if ((Test-Path $destination) -and (Get-Item -LiteralPath $destination).Length -ge $minimumBytes) {
        Log ("已存在：{0}" -f (Split-Path -Leaf $destination))
        return
    }
    $urlList = @($urls)
    foreach ($url in $urlList) {
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            Log ("下载 {0}（第 {1} 次）" -f (Split-Path -Leaf $destination), $attempt)
            & curl.exe -L -f --retry 3 --retry-delay 5 --retry-all-errors -C - --connect-timeout 30 -o $destination $url
            if ($LASTEXITCODE -eq 0 -and (Test-Path $destination) -and (Get-Item -LiteralPath $destination).Length -ge $minimumBytes) { return }
            Start-Sleep -Seconds 3
        }
        Log ("地址失败，尝试备用地址：{0}" -f $url)
    }
    throw ("下载失败：{0}" -f $destination)
}

function Write-RuntimeConfig($selectedRoot) {
    [ordered]@{
        ComfyRoot = $selectedRoot
        Checkpoint = "Juggernaut-XL-v9.safetensors"
        ComfyUrl = "http://127.0.0.1:8188"
    } | ConvertTo-Json | Set-Content -LiteralPath $runtimeFile -Encoding UTF8
}

function Install-ArchiveNode($name, $urls, $targetName) {
    $nodesRoot = Join-Path $comfyFolder "custom_nodes"
    $target = Join-Path $nodesRoot $targetName
    if (Test-Path (Join-Path $target "__init__.py")) {
        Log ("节点已存在：{0}" -f $name)
        return
    }
    $zip = Join-Path $root ("tmp\" + $targetName + ".zip")
    $extract = Join-Path $root ("tmp\" + $targetName + "_extract")
    Download-File $urls $zip 100KB
    Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $extract | Out-Null
    Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force
    $source = Get-ChildItem -LiteralPath $extract -Directory | Select-Object -First 1
    if (-not $source) { throw ("节点压缩包结构异常：" + $name) }
    Move-Item -LiteralPath $source.FullName -Destination $target -Force
    Remove-Item -LiteralPath $extract, $zip -Recurse -Force -ErrorAction SilentlyContinue
    $requirements = Join-Path $target "requirements.txt"
    if (Test-Path $requirements) {
        Log ("安装 Python 依赖：{0}" -f $name)
        & $python -m pip install --disable-pip-version-check --no-warn-script-location -r $requirements
        if ($LASTEXITCODE -ne 0) { throw ("依赖安装失败：" + $name) }
    }
}

try {
    Log "=== 图像生成器依赖初始化 ==="
    $existingRuntime = $null
    if (Test-Path $runtimeFile) {
        try { $existingRuntime = Get-Content -LiteralPath $runtimeFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
    }
    $selectedRoot = if ($ComfyRoot) {
        [System.IO.Path]::GetFullPath($ComfyRoot)
    } elseif ($env:IMAGEGEN_COMFYUI_ROOT) {
        [System.IO.Path]::GetFullPath($env:IMAGEGEN_COMFYUI_ROOT)
    } elseif ($existingRuntime -and $existingRuntime.ComfyRoot) {
        [System.IO.Path]::GetFullPath([string]$existingRuntime.ComfyRoot)
    } else {
        Join-Path $root "ComfyUI_windows_portable"
    }

    $drive = [System.IO.DriveInfo]::new(([System.IO.Path]::GetPathRoot($selectedRoot)))
    $freeGB = [Math]::Round($drive.AvailableFreeSpace / 1GB, 1)
    if ($freeGB -lt 25) { Log ("警告：可用磁盘空间只有 {0} GB，建议至少预留 25 GB" -f $freeGB) }

    if (-not (Test-Path (Join-Path $selectedRoot "ComfyUI\main.py"))) {
        $sevenZip = Join-Path $toolsDir "7zr.exe"
        Download-File @("https://www.7-zip.org/a/7zr.exe") $sevenZip 100KB
        $archive = Join-Path $root "ComfyUI_windows_portable_nvidia.7z"
        $comfyUrls = @(
            "https://gh-proxy.com/https://github.com/Comfy-Org/ComfyUI/releases/download/v0.7.0/ComfyUI_windows_portable_nvidia.7z",
            "https://ghproxy.net/https://github.com/Comfy-Org/ComfyUI/releases/download/v0.7.0/ComfyUI_windows_portable_nvidia.7z",
            "https://github.com/Comfy-Org/ComfyUI/releases/latest/download/ComfyUI_windows_portable_nvidia.7z"
        )
        Download-File $comfyUrls $archive 500MB
        Log "解压 ComfyUI 便携版..."
        if (Test-Path $selectedRoot) {
            $resolved = [System.IO.Path]::GetFullPath($selectedRoot)
            $rootResolved = [System.IO.Path]::GetFullPath($root)
            if (-not $resolved.StartsWith($rootResolved, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw "自动解压只支持安装目录内部；已有 ComfyUI 请通过 [配置ComfyUI路径.cmd] 指定。"
            }
        }
        & $sevenZip x $archive "-o$root" -y | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "ComfyUI 解压失败" }
        Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue
    } else {
        Log ("使用 ComfyUI：{0}" -f $selectedRoot)
    }

    if (-not (Test-Path (Join-Path $selectedRoot "ComfyUI\main.py"))) { throw "未找到 ComfyUI\main.py" }
    $comfyFolder = Join-Path $selectedRoot "ComfyUI"
    $python = Join-Path $selectedRoot "python_embeded\python.exe"
    if (-not (Test-Path $python)) {
        $pythonCommand = Get-Command python.exe -ErrorAction SilentlyContinue
        if ($pythonCommand) { $python = $pythonCommand.Source } else { throw "未找到 ComfyUI Python 环境" }
    }
    $env:IMAGEGEN_COMFYUI_ROOT = $selectedRoot
    Write-RuntimeConfig $selectedRoot

    $gpuBat = Join-Path $selectedRoot "run_nvidia_gpu.bat"
    if (Test-Path $gpuBat) {
        $content = Get-Content -LiteralPath $gpuBat -Raw -Encoding UTF8
        if ($content -notmatch "--lowvram") {
            $content = $content -replace "--windows-standalone-build", "--windows-standalone-build --lowvram"
            [System.IO.File]::WriteAllText($gpuBat, $content, (New-Object System.Text.UTF8Encoding($false)))
        }
    }

    Install-ArchiveNode "Impact Pack" @(
        "https://github.com/ltdrdata/ComfyUI-Impact-Pack/archive/refs/heads/Main.zip",
        "https://gh-proxy.com/https://github.com/ltdrdata/ComfyUI-Impact-Pack/archive/refs/heads/Main.zip"
    ) "ComfyUI-Impact-Pack"
    Install-ArchiveNode "Impact Subpack" @(
        "https://github.com/ltdrdata/ComfyUI-Impact-Subpack/archive/refs/heads/main.zip",
        "https://gh-proxy.com/https://github.com/ltdrdata/ComfyUI-Impact-Subpack/archive/refs/heads/main.zip"
    ) "ComfyUI-Impact-Subpack"
    Install-ArchiveNode "ControlNet Aux" @(
        "https://github.com/Fannovel16/comfyui_controlnet_aux/archive/refs/heads/main.zip",
        "https://gh-proxy.com/https://github.com/Fannovel16/comfyui_controlnet_aux/archive/refs/heads/main.zip"
    ) "comfyui_controlnet_aux"
    Install-ArchiveNode "IPAdapter Plus" @(
        "https://github.com/cubiq/ComfyUI_IPAdapter_plus/archive/refs/heads/main.zip",
        "https://gh-proxy.com/https://github.com/cubiq/ComfyUI_IPAdapter_plus/archive/refs/heads/main.zip"
    ) "ComfyUI_IPAdapter_plus"
    Install-ArchiveNode "ReActor" @(
        "https://github.com/Gourieff/ComfyUI-ReActor/archive/refs/heads/main.zip",
        "https://gh-proxy.com/https://github.com/Gourieff/ComfyUI-ReActor/archive/refs/heads/main.zip"
    ) "ComfyUI-ReActor"

    if (-not $SkipModels) {
        $models = @(
            @{ Path = "ComfyUI\models\checkpoints\Juggernaut-XL-v9.safetensors"; Min = 6GB; Urls = @(
                "https://hf-mirror.com/RunDiffusion/Juggernaut-XL-v9/resolve/main/Juggernaut-XL_v9_RunDiffusionPhoto_v2.safetensors",
                "https://huggingface.co/RunDiffusion/Juggernaut-XL-v9/resolve/main/Juggernaut-XL_v9_RunDiffusionPhoto_v2.safetensors"
            ) },
            @{ Path = "ComfyUI\models\controlnet\openpose-sdxl.safetensors"; Min = 1GB; Urls = @(
                "https://hf-mirror.com/xinsir/controlnet-openpose-sdxl-1.0/resolve/main/diffusion_pytorch_model.safetensors"
            ) },
            @{ Path = "ComfyUI\models\ipadapter\ip-adapter-plus-face_sdxl_vit-h.safetensors"; Min = 500MB; Urls = @(
                "https://hf-mirror.com/h94/IP-Adapter/resolve/main/sdxl_models/ip-adapter-plus-face_sdxl_vit-h.safetensors"
            ) },
            @{ Path = "ComfyUI\models\clip_vision\CLIP-ViT-H-14-laion2B-s32B-b79K.safetensors"; Min = 1GB; Urls = @(
                "https://hf-mirror.com/h94/IP-Adapter/resolve/main/models/image_encoder/model.safetensors"
            ) },
            @{ Path = "ComfyUI\models\ultralytics\bbox\hand_yolov8s.pt"; Min = 10MB; Urls = @(
                "https://hf-mirror.com/Bingsu/adetailer/resolve/main/hand_yolov8s.pt"
            ) },
            @{ Path = "ComfyUI\models\ultralytics\bbox\face_yolov8m.pt"; Min = 30MB; Urls = @(
                "https://hf-mirror.com/Bingsu/adetailer/resolve/main/face_yolov8m.pt"
            ) },
            @{ Path = "ComfyUI\models\ultralytics\bbox\foot_yolov8x_v2.pt"; Min = 80MB; Urls = @(
                "https://hf-mirror.com/MonetEinsley/ADetailer_CM/resolve/main/foot_yolov8x_v2.pt"
            ) },
            @{ Path = "ComfyUI\custom_nodes\comfyui_controlnet_aux\ckpts\yzd-v\DWPose\yolox_l.onnx"; Min = 100MB; Urls = @(
                "https://hf-mirror.com/yzd-v/DWPose/resolve/main/yolox_l.onnx"
            ) },
            @{ Path = "ComfyUI\custom_nodes\comfyui_controlnet_aux\ckpts\yzd-v\DWPose\dw-ll_ucoco_384.onnx"; Min = 100MB; Urls = @(
                "https://hf-mirror.com/yzd-v/DWPose/resolve/main/dw-ll_ucoco_384.onnx"
            ) },
            @{ Path = "ComfyUI\models\insightface\inswapper_128.onnx"; Min = 400MB; Urls = @(
                "https://hf-mirror.com/ezioruan/inswapper_128.onnx/resolve/main/inswapper_128.onnx"
            ) },
            @{ Path = "ComfyUI\models\facerestore_models\GFPGANv1.3.pth"; Min = 250MB; Urls = @(
                "https://github.com/TencentARC/GFPGAN/releases/download/v1.3.0/GFPGANv1.3.pth",
                "https://gh-proxy.com/https://github.com/TencentARC/GFPGAN/releases/download/v1.3.0/GFPGANv1.3.pth"
            ) }
        )
        foreach ($model in $models) {
            Download-File $model.Urls (Join-Path $selectedRoot $model.Path) $model.Min
        }

        $buffaloZip = Join-Path $root "tmp\buffalo_l.zip"
        $buffaloDir = Join-Path $selectedRoot "ComfyUI\models\insightface\models\buffalo_l"
        if (-not (Test-Path (Join-Path $buffaloDir "w600k_r50.onnx"))) {
            Download-File @("https://github.com/deepinsight/insightface/releases/download/v0.7/buffalo_l.zip") $buffaloZip 10MB
            Expand-Archive -LiteralPath $buffaloZip -DestinationPath $buffaloDir -Force
        }
    }

    Date | Set-Content -LiteralPath (Join-Path $root ".bootstrap-complete") -Encoding UTF8
    Log "=== 初始化完成 ==="
    exit 0
} catch {
    Log ("错误：" + $_.Exception.Message)
    Log ("错误位置：" + $_.InvocationInfo.PositionMessage)
    exit 1
}
