param([switch]$Full)

$ErrorActionPreference = "Stop"
$SkipUi = $env:IMAGEGEN_SKIP_UI -eq "1"
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$root = Split-Path -Parent $PSScriptRoot
$results = New-Object System.Collections.ArrayList

function Assert-True {
    param($Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Invoke-TestCase {
    param([string]$Name, [scriptblock]$Body)
    $started = Get-Date
    try {
        & $Body
        [void]$results.Add([pscustomobject]@{
            Test = $Name
            Success = $true
            Seconds = [Math]::Round(((Get-Date) - $started).TotalSeconds, 2)
            Error = ""
        })
        Write-Host ("PASS  {0}" -f $Name) -ForegroundColor Green
    } catch {
        [void]$results.Add([pscustomobject]@{
            Test = $Name
            Success = $false
            Seconds = [Math]::Round(((Get-Date) - $started).TotalSeconds, 2)
            Error = $_.Exception.Message
        })
        Write-Host ("FAIL  {0}: {1}" -f $Name, $_.Exception.Message) -ForegroundColor Red
    }
}

function Import-FunctionDefinition {
    param([string]$Path, [string]$Name)
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) { throw ("语法错误：{0}" -f $errors[0].Message) }
    $node = $ast.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst]
    }, $true) | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if (-not $node) { throw ("未找到函数：{0}" -f $Name) }
    $definition = $node.Extent.Text -replace ("^function\s+" + [regex]::Escape($Name)), ("function global:" + $Name)
    Invoke-Expression $definition
}

function New-TestImage {
    param([string]$Path, [int]$Width, [int]$Height)
    $bitmap = New-Object System.Drawing.Bitmap $Width, $Height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.Clear([System.Drawing.Color]::FromArgb(90, 130, 180))
    $graphics.Dispose()
    $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()
}

function Test-PortOpen {
    param([string]$HostName, [int]$Port)
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $task = $client.ConnectAsync($HostName, $Port)
        return ($task.Wait(500) -and $client.Connected)
    } catch {
        return $false
    } finally {
        if ($client) { $client.Close() }
    }
}

Invoke-TestCase "PowerShell 语法" {
    $files = @(Get-ChildItem -LiteralPath $root -Filter "*.ps1" -File |
        Where-Object { $_.FullName -notmatch "\\tests\\" })
    $packagingDir = Join-Path $root "packaging"
    if (Test-Path $packagingDir) {
        $files += @(Get-ChildItem -LiteralPath $packagingDir -Filter "*.ps1" -File)
    }
    Assert-True ($files.Count -ge 9) "脚本文件数量异常"
    foreach ($file in $files) {
        $tokens = $null
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
        Assert-True ($errors.Count -eq 0) ("{0}: {1}" -f $file.Name, $(if ($errors.Count) { $errors[0].Message } else { "" }))
    }
}

if (-not $SkipUi) {
Invoke-TestCase "主界面初始化" {
    $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root "ImageGen.ps1") -SelfTest 2>&1
    Assert-True ($LASTEXITCODE -eq 0) ("SelfTest 退出码：{0}" -f $LASTEXITCODE)
    Assert-True (($output -join "`n") -match "UI OK") "SelfTest 未返回 UI OK"
}

Invoke-TestCase "换脸与修复子窗口初始化" {
    $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "Smoke-ProductUi.ps1") 2>&1
    Assert-True ($LASTEXITCODE -eq 0) ("子窗口冒烟测试退出码：{0}" -f $LASTEXITCODE)
    $text = $output -join "`n"
    Assert-True ($text -match "SWAP UI OK") "换脸窗口初始化失败"
    Assert-True ($text -match "REPAIR UI OK") "修复窗口初始化失败"
}
}

. (Join-Path $root "AppConfig.ps1")
. (Join-Path $root "GenerationState.ps1")
. (Join-Path $root "CleanupManager.ps1")
. (Join-Path $root "GenerationHistory.ps1")
. (Join-Path $root "WorkflowOptimizer.ps1")

Invoke-TestCase "应用配置与生成状态" {
    $config = Get-AppConfig $root
    Assert-True ($config.Root -eq $root) "配置根目录错误"
    Assert-True ($config.OutputRetentionDays -ge 0) "输出保留天数无效"
    $state = New-GenerationState
    Assert-True ($state.Id -and $state.Status -eq "starting") "生成状态初始化失败"
    Assert-True ($state.PostStages.Count -eq 0) "生成状态后期阶段默认值错误"
}

Invoke-TestCase "尺寸对齐与参考图变换" {
    $aligned = @(Align-GenerationSize 513 777)
    Assert-True ($aligned[0] -eq 512 -and $aligned[1] -eq 768) "64 像素对齐错误"
    $minimum = @(Align-GenerationSize 1 9999)
    Assert-True ($minimum[0] -eq 256 -and $minimum[1] -eq 2048) "尺寸边界限制错误"

    $fixture = Join-Path ([System.IO.Path]::GetTempPath()) ("imagegen-image-{0}" -f [guid]::NewGuid())
    New-Item -ItemType Directory -Force -Path $fixture | Out-Null
    try {
        $source = Join-Path $fixture "source.png"
        New-TestImage $source 80 40
        $square = New-SquareFaceReference $source $fixture
        $squareImage = [System.Drawing.Image]::FromFile($square)
        Assert-True ($squareImage.Width -eq 40 -and $squareImage.Height -eq 40) "方形面部裁剪尺寸错误"
        $squareImage.Dispose()
        $padded = New-PaddedReference $source 128 96 $fixture
        $paddedImage = [System.Drawing.Image]::FromFile($padded)
        Assert-True ($paddedImage.Width -eq 128 -and $paddedImage.Height -eq 96) "参考图补边尺寸错误"
        $paddedImage.Dispose()

        $goodPose = Join-Path $fixture "good-pose.png"
        $badPose = Join-Path $fixture "bad-pose.png"
        $poseBitmap = New-Object System.Drawing.Bitmap 256, 512
        $poseGraphics = [System.Drawing.Graphics]::FromImage($poseBitmap)
        $poseGraphics.Clear([System.Drawing.Color]::Black)
        $posePen = New-Object System.Drawing.Pen ([System.Drawing.Color]::Lime), 4
        $poseGraphics.DrawLine($posePen, 128, 16, 128, 496)
        $poseGraphics.DrawLine($posePen, 64, 128, 192, 128)
        $poseGraphics.DrawLine($posePen, 64, 480, 192, 480)
        $poseGraphics.Dispose()
        $posePen.Dispose()
        $poseBitmap.Save($goodPose, [System.Drawing.Imaging.ImageFormat]::Png)
        $poseGraphics = [System.Drawing.Graphics]::FromImage($poseBitmap)
        $poseGraphics.Clear([System.Drawing.Color]::Black)
        $posePen = New-Object System.Drawing.Pen ([System.Drawing.Color]::Lime), 4
        $poseGraphics.DrawLine($posePen, 128, 210, 128, 300)
        $poseGraphics.Dispose()
        $posePen.Dispose()
        $poseBitmap.Save($badPose, [System.Drawing.Imaging.ImageFormat]::Png)
        $poseBitmap.Dispose()
        Assert-True ((Test-PoseCoverage $goodPose).Valid) "完整姿势骨架未通过覆盖检查"
        Assert-True (-not (Test-PoseCoverage $badPose).Valid) "局部姿势骨架错误通过覆盖检查"
    } finally {
        if (Test-Path $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
    }
}

Invoke-TestCase "清理与生成历史" {
    $fixture = Join-Path ([System.IO.Path]::GetTempPath()) ("imagegen-clean-{0}" -f [guid]::NewGuid())
    $comfyRoot = Join-Path $fixture "comfy"
    $outputDir = Join-Path $fixture "output"
    $tempDir = Join-Path $fixture "tmp"
    $inputDir = Join-Path $comfyRoot "ComfyUI\input"
    New-Item -ItemType Directory -Force -Path $inputDir, $outputDir, $tempDir | Out-Null
    $old = (Get-Date).AddDays(-40)
    $oldInput = Join-Path $inputDir "ref_old.png"
    $zeroOutput = Join-Path $outputDir "zero.png"
    $expiredOutput = Join-Path $outputDir "old.png"
    $oldTemp = Join-Path $tempDir "old-phase.txt"
    New-TestImage $oldInput 8 8
    [System.IO.File]::WriteAllBytes($zeroOutput, [byte[]]@())
    New-TestImage $expiredOutput 8 8
    Set-Content -LiteralPath $oldTemp -Value "old" -Encoding UTF8
    foreach ($file in @($oldInput, $zeroOutput, $expiredOutput, $oldTemp)) {
        [System.IO.File]::SetLastWriteTime($file, $old)
    }
    $previousComfyRoot = $script:ComfyRoot
    $script:ComfyRoot = $comfyRoot
    try {
        $config = [pscustomobject]@{
            OutputDir = $outputDir
            TempDir = $tempDir
            HistoryFile = Join-Path $tempDir "generation_history.json"
            OutputRetentionDays = 7
            OutputKeepMinimum = 0
            InputRetentionDays = 7
            TempRetentionDays = 7
        }
        $report = Invoke-AppCleanup $config
        Assert-True ($report.RemovedInput -eq 1) "过期输入未清理"
        Assert-True ($report.RemovedZeroOutput -eq 1) "零字节输出未清理"
        Assert-True ($report.RemovedExpiredOutput -eq 1) "过期输出未清理"
        Assert-True ($report.RemovedTemp -eq 1) "过期临时文件未清理"
        Assert-True (-not (Test-Path $oldInput)) "过期输入仍存在"

        $state = New-GenerationState
        $state.ModeLabel = "测试模式"
        $state.Prompt = "测试提示词"
        $state.Seed = 123
        $state.Status = "success"
        $state.FinalImage = $expiredOutput
        Add-GenerationHistory $config $state
        $history = @(Get-GenerationHistory $config)
        Assert-True ($history.Count -eq 1) "生成历史写入失败"
        Assert-True ($history[0].prompt -eq "测试提示词") "生成历史读取内容错误"
        $state2 = New-GenerationState
        $state2.ModeLabel = "测试模式"
        $state2.Prompt = "第二条历史"
        $state2.Status = "success"
        Add-GenerationHistory $config $state2
        $history = @(Get-GenerationHistory $config)
        Assert-True ($history.Count -eq 2) "生成历史追加失败"
        Assert-True ($history[0].prompt -eq "第二条历史" -and $history[1].prompt -eq "测试提示词") "生成历史顺序错误"
    } finally {
        $script:ComfyRoot = $previousComfyRoot
        if (Test-Path $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
    }
}

Invoke-TestCase "工作流节点与换脸参数" {
    $script:Checkpoint = "test-checkpoint.safetensors"
    Import-FunctionDefinition (Join-Path $root "ImageGen.ps1") "Build-RefWorkflow"
    Import-FunctionDefinition (Join-Path $root "ImageGen.ps1") "Build-SwapWorkflow"
    $ref = Build-RefWorkflow "p" "n" 1 512 768 20 6.5 "pose.png" "face.png" 0.8 "ref.png" 0.55 0.9 $true
    Assert-True ($ref.ContainsKey("33")) "两阶段工作流缺少输出节点 33"
    Assert-True ($ref["31"].class_type -eq "KSampler") "两阶段工作流缺少第二次采样"
    Assert-True ($ref["9"].inputs.model[0] -eq "15") "两阶段第一阶段未使用面部 IPAdapter"
    Assert-True ($ref["31"].inputs.model[0] -eq "1") "两阶段第二阶段未改回基础模型清洁收尾"
    Assert-True ($ref["31"].inputs.denoise -eq 0.25) "两阶段第二阶段清洁强度错误"
    Assert-True ($ref["15"].inputs.weight_type -eq "linear") "面部 IPAdapter 未使用低噪点线性权重"
    $swap = Build-SwapWorkflow "target.png" "source.png" 1 "retinaface_resnet50" 1024 1024 2 1 "GFPGANv1.3.pth"
    Assert-True ($swap["3"].inputs.input_faces_index -eq "2") "目标脸索引未写入工作流"
    Assert-True ($swap["3"].inputs.source_faces_index -eq "1") "源脸索引未写入工作流"
    Assert-True ($swap["3"].inputs.face_restore_model -eq "GFPGANv1.3.pth") "GFPGAN 未写入工作流"
    $hires = Build-PostHiresWorkflow "image.png" "p" "n" 1 20 6.5 1.25
    $face = Build-PostFaceDetailWorkflow "image.png" "p" "n" 1 20 6.5
    Assert-True ($hires["5"].class_type -eq "ImageScaleBy") "高分辨率细化节点错误"
    Assert-True ($face["6"].class_type -eq "FaceDetailer") "面部细化节点错误"
    Assert-True ($face["6"].inputs.denoise -eq 0.30) "人脸细化重绘强度过高"
    Assert-True ($face["6"].inputs.noise_mask -eq $false) "人脸细化仍启用噪点蒙版"
    $decodeFixture = @{
        "1" = @{ class_type = "VAEDecode"; inputs = @{ samples = @("0", 0); vae = @("2", 2) } }
    }
    [void](Set-HighResolutionDecode $decodeFixture 2048 1024)
    Assert-True ($decodeFixture["1"].class_type -eq "VAEDecodeTiled") "高分辨率未启用分块 VAE 解码"
    Assert-True ($decodeFixture["1"].inputs.tile_size -eq 512) "分块 VAE 参数错误"
    $normalDecode = @{
        "1" = @{ class_type = "VAEDecode"; inputs = @{ samples = @("0", 0); vae = @("2", 2) } }
    }
    [void](Set-HighResolutionDecode $normalDecode 1024 1024)
    Assert-True ($normalDecode["1"].class_type -eq "VAEDecode") "普通分辨率不应启用分块解码"
}

Invoke-TestCase "依赖预检查" {
    $fixture = Join-Path ([System.IO.Path]::GetTempPath()) ("imagegen-preflight-{0}" -f [guid]::NewGuid())
    $comfyRoot = Join-Path $fixture "comfy"
    $modelRoot = Join-Path $comfyRoot "ComfyUI\models"
    $nodeRoot = Join-Path $comfyRoot "ComfyUI\custom_nodes"
    New-Item -ItemType Directory -Force -Path `
        (Join-Path $modelRoot "checkpoints"), `
        (Join-Path $modelRoot "controlnet"), `
        (Join-Path $modelRoot "ultralytics\bbox"), `
        (Join-Path $modelRoot "ipadapter"), `
        (Join-Path $modelRoot "clip_vision"), `
        (Join-Path $nodeRoot "comfyui_controlnet_aux"), `
        (Join-Path $nodeRoot "ComfyUI_IPAdapter_plus"), `
        (Join-Path $nodeRoot "ComfyUI-Impact-Pack") | Out-Null
    $python = Join-Path $comfyRoot "python_embeded\python.exe"
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $python) | Out-Null
    Set-Content -LiteralPath $python -Value "" -Encoding ASCII
    foreach ($file in @(
        (Join-Path $modelRoot "checkpoints\test.safetensors"),
        (Join-Path $modelRoot "controlnet\openpose-sdxl.safetensors"),
        (Join-Path $modelRoot "ultralytics\bbox\face_yolov8m.pt"),
        (Join-Path $modelRoot "ipadapter\ip-adapter-plus-face_sdxl_vit-h.safetensors"),
        (Join-Path $modelRoot "clip_vision\CLIP-ViT-H-14-laion2B-s32B-b79K.safetensors")
    )) { Set-Content -LiteralPath $file -Value "" -Encoding ASCII }
    $script:ComfyRoot = $comfyRoot
    $script:ComfyPython = $python
    $script:RefPath = Join-Path $fixture "ref.png"
    $script:PosePath = Join-Path $fixture "pose.png"
    $script:FacePath = Join-Path $fixture "face.png"
    New-TestImage $script:RefPath 16 16
    New-TestImage $script:PosePath 16 16
    New-TestImage $script:FacePath 16 16
    try {
        $problems = @(Test-GenerationPrerequisites "test.safetensors" $true $true $true $true)
        Assert-True ($problems.Count -eq 0) ("完整环境仍报告问题：{0}" -f ($problems -join "; "))
        Remove-Item -LiteralPath (Join-Path $modelRoot "checkpoints\test.safetensors") -Force
        $missing = @(Test-GenerationPrerequisites "test.safetensors" $false $false $false $false)
        Assert-True ($missing.Count -eq 1 -and $missing[0] -match "缺少模型") "未正确识别缺失模型"
    } finally {
        if (Test-Path $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
    }
}

Invoke-TestCase "蒙版羽化图像处理" {
    $repairSource = Get-Content -LiteralPath (Join-Path $root "RepairUI.ps1") -Raw -Encoding UTF8
    $match = [regex]::Match($repairSource, "Add-Type -ReferencedAssemblies \`$drawingAssembly -TypeDefinition @'`r?`n(?<code>.*?)`r?`n'@", [System.Text.RegularExpressions.RegexOptions]::Singleline)
    Assert-True $match.Success "未找到蒙版羽化代码"
    $drawingAssembly = [System.Drawing.Bitmap].Assembly.Location
    Add-Type -ReferencedAssemblies $drawingAssembly -TypeDefinition $match.Groups["code"].Value
    $bitmap = New-Object System.Drawing.Bitmap 64, 64, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.Clear([System.Drawing.Color]::Black)
    $graphics.FillRectangle([System.Drawing.Brushes]::White, 16, 16, 32, 32)
    $graphics.Dispose()
    [ImageGen.MaskTools]::Feather($bitmap, 4)
    $center = $bitmap.GetPixel(32, 32).R
    $edge = $bitmap.GetPixel(15, 32).R
    Assert-True ($center -gt 200 -and $edge -gt 0 -and $edge -lt 255) "羽化未产生平滑边缘"
    $bitmap.Dispose()
}

Invoke-TestCase "主界面历史与日志入口" {
    $source = Get-Content -LiteralPath (Join-Path $root "ImageGen.ps1") -Raw -Encoding UTF8
    $templateSource = Get-Content -LiteralPath (Join-Path $root "TemplateUI.ps1") -Raw -Encoding UTF8
    Assert-True ($source -match 'MainGenerationHistory') "缺少生成历史按钮"
    Assert-True ($source -match 'MainLogs') "缺少日志按钮"
    Assert-True ($source -match '\$chkTwoStage\.Enabled') "两阶段控件未动态启用"
    Assert-True ($source -match '超清方形 2048×2048') "缺少 2048 超清分辨率预设"
    Assert-True ($source -match '\$numW\.Maximum = 2048' -and $source -match '\$numH\.Maximum = 2048') "分辨率输入上限未提升到 2048"
    Assert-True ($source -match '\$tbFaceWeight\.Value = 80') "面部权重默认值未降噪"
    $mainButtonLine = ($source -split "`r?`n" | Where-Object { $_ -match '^\$mainButtons\s*=' } | Select-Object -First 1)
    Assert-True ($mainButtonLine -notmatch 'btnPromptHistory|btnClearPrompt|btnTpl\b|btnNegHistory|btnClearNeg|btnTplNeg') "提示词操作按钮仍被强制为 Flat 样式"
    $templateButtonLine = ($templateSource -split "`r?`n" | Where-Object { $_ -match 'foreach \(\$button in' } | Select-Object -First 1)
    Assert-True ($templateButtonLine -notmatch 'btnInsertPos|btnInsertNeg') "模板插入按钮仍被强制为 Flat 样式"
}

if ($Full) {
    Invoke-TestCase "GPU 生成冒烟测试" {
        $base = if ($env:IMAGEGEN_COMFYUI_URL) { $env:IMAGEGEN_COMFYUI_URL.TrimEnd("/") } else { "http://127.0.0.1:8188" }
        $uri = [uri]$base
        $startedProcess = $null
        $artifactDir = Join-Path $PSScriptRoot "artifacts"
        New-Item -ItemType Directory -Force -Path $artifactDir | Out-Null
        if (-not (Test-PortOpen $uri.Host $uri.Port)) {
            $comfyRoot = if ($env:IMAGEGEN_COMFYUI_ROOT) { $env:IMAGEGEN_COMFYUI_ROOT } else { Join-Path $root "ComfyUI_windows_portable" }
            $python = Join-Path $comfyRoot "python_embeded\python.exe"
            Assert-True (Test-Path $python) "ComfyUI Python 不存在，无法运行 GPU 冒烟测试"
            $startedProcess = Start-Process -FilePath $python `
                -ArgumentList @("-s", "ComfyUI\main.py", "--windows-standalone-build", "--disable-auto-launch", "--lowvram") `
                -WorkingDirectory $comfyRoot `
                -WindowStyle Hidden `
                -RedirectStandardOutput (Join-Path $artifactDir "comfyui-test.out.log") `
                -RedirectStandardError (Join-Path $artifactDir "comfyui-test.err.log") `
                -PassThru
            $deadline = (Get-Date).AddSeconds(120)
            while ((Get-Date) -lt $deadline -and -not (Test-PortOpen $uri.Host $uri.Port)) {
                Start-Sleep -Milliseconds 500
            }
        }
        try {
            Assert-True (Test-PortOpen $uri.Host $uri.Port) "ComfyUI 在 120 秒内未就绪"
            $checkpoint = if ($env:IMAGEGEN_CHECKPOINT) { $env:IMAGEGEN_CHECKPOINT } else { "Juggernaut-XL-v9.safetensors" }
            $workflow = @{
                "1" = @{ class_type = "CheckpointLoaderSimple"; inputs = @{ ckpt_name = $checkpoint } }
                "2" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = "smoke test"; clip = @("1", 1) } }
                "3" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = "blurry"; clip = @("1", 1) } }
                "4" = @{ class_type = "EmptyLatentImage"; inputs = @{ width = 256; height = 256; batch_size = 1 } }
                "5" = @{ class_type = "KSampler"; inputs = @{ seed = 42; steps = 4; cfg = 4.0; sampler_name = "dpmpp_2m"; scheduler = "karras"; denoise = 1.0; model = @("1", 0); positive = @("2", 0); negative = @("3", 0); latent_image = @("4", 0) } }
                "6" = @{ class_type = "VAEDecode"; inputs = @{ samples = @("5", 0); vae = @("1", 2) } }
                "7" = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "gpu_smoke"; images = @("6", 0) } }
            }
            $payload = @{ prompt = $workflow; client_id = "test-suite" } | ConvertTo-Json -Depth 30
            $reply = Invoke-RestMethod -Uri "$base/prompt" -Method Post -Body ([System.Text.Encoding]::UTF8.GetBytes($payload)) -ContentType "application/json"
            $id = [string]$reply.prompt_id
            Assert-True $id "ComfyUI 未返回 prompt_id"
            $deadline = (Get-Date).AddMinutes(5)
            $record = $null
            while ((Get-Date) -lt $deadline) {
                Start-Sleep -Seconds 1
                try { $history = Invoke-RestMethod -Uri "$base/history/$id" -TimeoutSec 5 } catch { continue }
                if ($history.PSObject.Properties.Name -contains $id) {
                    $record = $history.$id
                    break
                }
            }
            Assert-True $record "GPU 冒烟测试超时"
            Assert-True ($record.status.status_str -ne "error") "GPU 工作流返回错误"
            $image = $record.outputs."7".images[0]
            Assert-True $image "GPU 工作流没有输出图片"
            $outPath = Join-Path $artifactDir "gpu_smoke.png"
            $url = "$base/view?filename=$([uri]::EscapeDataString($image.filename))&subfolder=$([uri]::EscapeDataString($image.subfolder))&type=$($image.type)"
            Invoke-WebRequest -Uri $url -OutFile $outPath -UseBasicParsing -TimeoutSec 120 | Out-Null
            Assert-True ((Get-Item -LiteralPath $outPath).Length -gt 0) "GPU 输出图片为空"
        } finally {
            if ($startedProcess -and -not $startedProcess.HasExited) {
                Stop-Process -Id $startedProcess.Id -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

$failed = @($results | Where-Object { -not $_.Success })
$results | Format-Table Test, Success, Seconds, Error -AutoSize | Out-Host
Write-Host ("测试完成：{0} 通过，{1} 失败" -f ($results.Count - $failed.Count), $failed.Count)
if ($failed.Count -gt 0) { exit 1 }
exit 0
