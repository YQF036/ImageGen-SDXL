function New-SquareFaceReference($sourcePath, $outputDir) {
    if (-not $sourcePath -or -not (Test-Path $sourcePath)) { return "" }
    Add-Type -AssemblyName System.Drawing
    $image = [System.Drawing.Image]::FromFile($sourcePath)
    try {
        $side = [Math]::Min($image.Width, $image.Height)
        $x = [int](($image.Width - $side) / 2)
        $y = [int](($image.Height - $side) / 2)
        $bitmap = New-Object System.Drawing.Bitmap $side, $side
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.DrawImage($image, (New-Object System.Drawing.Rectangle(0, 0, $side, $side)), (New-Object System.Drawing.Rectangle($x, $y, $side, $side)), [System.Drawing.GraphicsUnit]::Pixel)
        $graphics.Dispose()
        $path = Join-Path $outputDir ("face_square_{0}.png" -f (Get-Date -Format "yyyyMMdd_HHmmss_fff"))
        $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
        $bitmap.Dispose()
        return $path
    } finally {
        $image.Dispose()
    }
}

function New-PaddedReference($sourcePath, $targetWidth, $targetHeight, $outputDir) {
    if (-not $sourcePath -or -not (Test-Path $sourcePath)) { return "" }
    Add-Type -AssemblyName System.Drawing
    $image = [System.Drawing.Image]::FromFile($sourcePath)
    try {
        $canvas = New-Object System.Drawing.Bitmap $targetWidth, $targetHeight
        $graphics = [System.Drawing.Graphics]::FromImage($canvas)
        $sample = $image.GetPixel(0, 0)
        $background = [System.Drawing.Color]::FromArgb(255, [int](($sample.R + $image.GetPixel($image.Width - 1, $image.Height - 1).R) / 2), [int](($sample.G + $image.GetPixel($image.Width - 1, $image.Height - 1).G) / 2), [int](($sample.B + $image.GetPixel($image.Width - 1, $image.Height - 1).B) / 2))
        $graphics.Clear($background)
        $scale = [Math]::Min($targetWidth / $image.Width, $targetHeight / $image.Height)
        $drawWidth = [Math]::Max(1, [int]($image.Width * $scale))
        $drawHeight = [Math]::Max(1, [int]($image.Height * $scale))
        $drawX = [int](($targetWidth - $drawWidth) / 2)
        $drawY = [int](($targetHeight - $drawHeight) / 2)
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.DrawImage($image, $drawX, $drawY, $drawWidth, $drawHeight)
        $graphics.Dispose()
        $path = Join-Path $outputDir ("ref_padded_{0}.png" -f (Get-Date -Format "yyyyMMdd_HHmmss_fff"))
        $canvas.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
        $canvas.Dispose()
        return $path
    } finally {
        $image.Dispose()
    }
}

function Align-GenerationSize($width, $height) {
    $alignedWidth = [int]([Math]::Round(([double]$width / 64)) * 64)
    $alignedHeight = [int]([Math]::Round(([double]$height / 64)) * 64)
    $alignedWidth = [Math]::Max(256, [Math]::Min(2048, $alignedWidth))
    $alignedHeight = [Math]::Max(256, [Math]::Min(2048, $alignedHeight))
    return @($alignedWidth, $alignedHeight)
}

function Set-HighResolutionDecode($workflow, $width, $height) {
    $pixels = [double]$width * [double]$height
    if ($pixels -le (1024 * 1536) -or -not $workflow) { return $workflow }
    foreach ($nodeKey in @($workflow.Keys)) {
        $node = $workflow[$nodeKey]
        if ($node -and $node.class_type -eq "VAEDecode") {
            $node.class_type = "VAEDecodeTiled"
            $node.inputs.tile_size = 512
            $node.inputs.overlap = 64
            $node.inputs.temporal_size = 64
            $node.inputs.temporal_overlap = 8
        }
    }
    return $workflow
}

function Test-GenerationPrerequisites($checkpoint, $usePose, $useFace, $useRef, $useFaceDetail) {
    $problems = @()
    $checkpointPath = Join-Path (Join-Path (Join-Path $script:ComfyRoot "ComfyUI\models") "checkpoints") $checkpoint
    if (-not (Test-Path $checkpointPath)) { $problems += "缺少模型：$checkpoint" }
    if (-not (Test-Path $script:ComfyPython)) { $problems += "缺少 ComfyUI Python：$script:ComfyPython" }
    $modelRoot = Join-Path $script:ComfyRoot "ComfyUI\models"
    $nodeRoot = Join-Path $script:ComfyRoot "ComfyUI\custom_nodes"
    if ($usePose) {
        if (-not (Test-Path (Join-Path $nodeRoot "comfyui_controlnet_aux"))) { $problems += "缺少 ControlNet Aux 插件" }
        foreach ($file in @(
            (Join-Path $modelRoot "controlnet\openpose-sdxl.safetensors"),
            (Join-Path $modelRoot "ultralytics\bbox\face_yolov8m.pt")
        )) {
            if (-not (Test-Path $file)) { $problems += "缺少姿势工作流模型：$file" }
        }
    }
    if ($useFace -or $useFaceDetail) {
        if ($useFace -and -not (Test-Path (Join-Path $nodeRoot "ComfyUI_IPAdapter_plus"))) { $problems += "缺少 IPAdapter 插件" }
        if ($useFaceDetail -and -not (Test-Path (Join-Path $nodeRoot "ComfyUI-Impact-Pack"))) { $problems += "缺少 Impact Pack 插件" }
        foreach ($file in @(
            (Join-Path $modelRoot "ipadapter\ip-adapter-plus-face_sdxl_vit-h.safetensors"),
            (Join-Path $modelRoot "clip_vision\CLIP-ViT-H-14-laion2B-s32B-b79K.safetensors"),
            (Join-Path $modelRoot "ultralytics\bbox\face_yolov8m.pt")
        )) {
            if (-not (Test-Path $file)) { $problems += "缺少面部工作流模型：$file" }
        }
    }
    if ($useRef -and $script:RefPath -and -not (Test-Path $script:RefPath)) { $problems += "构图参考图不存在" }
    if ($usePose -and $script:PosePath -and -not (Test-Path $script:PosePath)) { $problems += "姿势参考图不存在" }
    if ($useFace -and $script:FacePath -and -not (Test-Path $script:FacePath)) { $problems += "面部参考图不存在" }
    return $problems
}

function Build-PostHiresWorkflow($imageName, $prompt, $negative, $seed, $steps, $cfg, $factor = 1.25) {
    return @{
        "1" = @{ class_type = "CheckpointLoaderSimple"; inputs = @{ ckpt_name = $script:Checkpoint } }
        "2" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $prompt; clip = @("1", 1) } }
        "3" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $negative; clip = @("1", 1) } }
        "4" = @{ class_type = "LoadImage"; inputs = @{ image = $imageName } }
        "5" = @{ class_type = "ImageScaleBy"; inputs = @{ image = @("4", 0); upscale_method = "lanczos"; scale_by = [double]$factor } }
        "6" = @{ class_type = "VAEEncode"; inputs = @{ pixels = @("5", 0); vae = @("1", 2) } }
        "7" = @{ class_type = "KSampler"; inputs = @{ seed = $seed; steps = [Math]::Max(12, [int]($steps * 0.6)); cfg = $cfg; sampler_name = "dpmpp_2m"; scheduler = "karras"; denoise = 0.28; model = @("1", 0); positive = @("2", 0); negative = @("3", 0); latent_image = @("6", 0) } }
        "8" = @{ class_type = "VAEDecode"; inputs = @{ samples = @("7", 0); vae = @("1", 2) } }
        "9" = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "post_hires"; images = @("8", 0) } }
    }
}

function Build-PostFaceDetailWorkflow($imageName, $prompt, $negative, $seed, $steps, $cfg) {
    return @{
        "1" = @{ class_type = "CheckpointLoaderSimple"; inputs = @{ ckpt_name = $script:Checkpoint } }
        "2" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $prompt; clip = @("1", 1) } }
        "3" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $negative; clip = @("1", 1) } }
        "4" = @{ class_type = "LoadImage"; inputs = @{ image = $imageName } }
        "5" = @{ class_type = "UltralyticsDetectorProvider"; inputs = @{ model_name = "bbox/face_yolov8m.pt" } }
        "6" = @{ class_type = "FaceDetailer"; inputs = @{
            image = @("4", 0); model = @("1", 0); clip = @("1", 1); vae = @("1", 2)
            positive = @("2", 0); negative = @("3", 0); bbox_detector = @("5", 0)
            guide_size = 768; guide_size_for = $true; max_size = 1024
            seed = $seed; steps = [Math]::Max(12, [int]($steps * 0.8)); cfg = $cfg
            sampler_name = "dpmpp_2m"; scheduler = "karras"; denoise = 0.30
            feather = 8; noise_mask = $false; force_inpaint = $true
            bbox_threshold = 0.5; bbox_dilation = 10; bbox_crop_factor = 3.0
            sam_detection_hint = "none"; sam_dilation = 0; sam_threshold = 0.93
            sam_bbox_expansion = 0; sam_mask_hint_threshold = 0.7
            sam_mask_hint_use_negative = "False"; drop_size = 10; wildcard = ""; cycle = 1
        } }
        "7" = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "post_face"; images = @("6", 0) } }
    }
}

function Test-PoseCoverage($path) {
    try {
        if (-not $path -or -not (Test-Path $path)) {
            return [pscustomobject]@{ Valid = $false; Message = "姿势结果文件不存在"; HeightCoverage = 0.0 }
        }
        $image = [System.Drawing.Image]::FromFile($path)
        $bitmap = New-Object System.Drawing.Bitmap $image
        $image.Dispose()
        try {
            $step = [Math]::Max(1, [int]([Math]::Min($bitmap.Width, $bitmap.Height) / 256))
            $colored = 0
            $minX = $bitmap.Width; $maxX = -1
            $minY = $bitmap.Height; $maxY = -1
            for ($y = 0; $y -lt $bitmap.Height; $y += $step) {
                for ($x = 0; $x -lt $bitmap.Width; $x += $step) {
                    $pixel = $bitmap.GetPixel($x, $y)
                    $maxChannel = [Math]::Max($pixel.R, [Math]::Max($pixel.G, $pixel.B))
                    $minChannel = [Math]::Min($pixel.R, [Math]::Min($pixel.G, $pixel.B))
                    if ($maxChannel -gt 45 -and ($maxChannel - $minChannel) -gt 15) {
                        $colored++
                        if ($x -lt $minX) { $minX = $x }
                        if ($x -gt $maxX) { $maxX = $x }
                        if ($y -lt $minY) { $minY = $y }
                        if ($y -gt $maxY) { $maxY = $y }
                    }
                }
            }
            $heightCoverage = if ($colored -gt 0) { ($maxY - $minY + 1) / [double]$bitmap.Height } else { 0.0 }
            $widthCoverage = if ($colored -gt 0) { ($maxX - $minX + 1) / [double]$bitmap.Width } else { 0.0 }
            $valid = $colored -ge 40 -and $heightCoverage -ge 0.5 -and $widthCoverage -ge 0.12
            $message = if ($valid) {
                "关键点覆盖正常"
            } else {
                ("只检测到局部关键点（高度覆盖 {0}%，宽度覆盖 {1}%）" -f [int]($heightCoverage * 100), [int]($widthCoverage * 100))
            }
            return [pscustomobject]@{
                Valid = $valid
                Message = $message
                ColoredPixels = $colored
                HeightCoverage = [Math]::Round($heightCoverage, 3)
                WidthCoverage = [Math]::Round($widthCoverage, 3)
            }
        } finally {
            $bitmap.Dispose()
        }
    } catch {
        return [pscustomobject]@{ Valid = $false; Message = ("姿势结果分析失败：" + $_.Exception.Message); HeightCoverage = 0.0 }
    }
}

function Test-PoseReference($poseName) {
    $workflow = @{
        "1" = @{ class_type = "LoadImage"; inputs = @{ image = $poseName } }
        "2" = @{ class_type = "DWPreprocessor"; inputs = @{
            image = @("1", 0); detect_hand = "enable"; detect_body = "enable"; detect_face = "enable"
            resolution = 768; bbox_detector = "yolox_l.onnx"; pose_estimator = "dw-ll_ucoco_384.onnx"
            scale_stick_for_xinsir_cn = $true
        } }
        "3" = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "posecheck"; images = @("2", 0) } }
    }
    $result = Submit-AndFetch $workflow "3" "posecheck" 0
    if ($result.Error) {
        $script:LastPoseQuality = [pscustomobject]@{ Valid = $false; Message = $result.Error }
        return $false
    }
    if (Test-BlackImage $result.Path) {
        $script:LastPoseQuality = [pscustomobject]@{ Valid = $false; Message = "没有检测到人体姿势" }
        return $false
    }
    $quality = Test-PoseCoverage $result.Path
    $script:LastPoseQuality = $quality
    return [bool]$quality.Valid
}
