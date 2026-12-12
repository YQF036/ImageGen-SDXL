function Show-SwapFormModern {
    $state = [pscustomobject]@{
        TargetPath = if ($script:LastImage -and (Test-Path $script:LastImage)) { [string]$script:LastImage } else { "" }
        SourcePath = if ($script:FacePath -and (Test-Path $script:FacePath)) { [string]$script:FacePath } else { "" }
        Running = $false
        Worker = $null
        Handle = $null
        Timer = $null
        Attempt = 1
        RetryStarted = $false
        TargetInput = ""
        SourceInput = ""
        ResultPath = ""
        Applied = $false
        ShowOriginal = $false
        LogOffset = 0
    }

    $f = New-Object System.Windows.Forms.Form
    $f.Text = "换脸"
    $f.Size = New-Object System.Drawing.Size(1180, 780)
    $f.MinimumSize = New-Object System.Drawing.Size(900, 620)
    $f.StartPosition = "CenterParent"
    $f.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $f.BackColor = [System.Drawing.Color]::FromArgb(243, 245, 248)
    $f.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
    $f.KeyPreview = $true

    $root = New-Object System.Windows.Forms.TableLayoutPanel
    $root.Dock = "Fill"
    $root.Padding = New-Object System.Windows.Forms.Padding(12)
    $root.ColumnCount = 2
    $root.RowCount = 1
    $root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 460))) | Out-Null
    $root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $f.Controls.Add($root)

    $left = New-Object System.Windows.Forms.TableLayoutPanel
    $left.Dock = "Fill"
    $left.RowCount = 4
    $left.ColumnCount = 1
    $left.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 180))) | Out-Null
    $left.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 180))) | Out-Null
    $left.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 150))) | Out-Null
    $left.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $left.Padding = New-Object System.Windows.Forms.Padding(0, 0, 10, 0)
    $root.Controls.Add($left, 0, 0)

    function New-SwapCard($title, $height) {
        $card = New-Object System.Windows.Forms.Panel
        $card.Dock = "Top"
        $card.Height = $height
        $card.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
        $card.BackColor = [System.Drawing.Color]::White
        $card.BorderStyle = "FixedSingle"
        $caption = New-Object System.Windows.Forms.Label
        $caption.Text = $title
        $caption.Location = New-Object System.Drawing.Point(10, 8)
        $caption.AutoSize = $true
        $caption.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
        $card.Controls.Add($caption)
        return $card
    }

    $targetCard = New-SwapCard "目标图片" 172
    $sourceCard = New-SwapCard "源脸图片" 172
    $optionCard = New-SwapCard "换脸选项" 142
    $actionCard = New-SwapCard "执行" 178
    $left.Controls.Add($targetCard, 0, 0)
    $left.Controls.Add($sourceCard, 0, 1)
    $left.Controls.Add($optionCard, 0, 2)
    $left.Controls.Add($actionCard, 0, 3)

    $picTarget = New-Object System.Windows.Forms.PictureBox
    $picTarget.Location = New-Object System.Drawing.Point(10, 38)
    $picTarget.Size = New-Object System.Drawing.Size(120, 110)
    $picTarget.SizeMode = "Zoom"
    $picTarget.BorderStyle = "FixedSingle"
    $picTarget.BackColor = [System.Drawing.Color]::FromArgb(32, 34, 38)
    $btnPickTarget = New-Object System.Windows.Forms.Button
    $btnPickTarget.Text = "选择目标图片..."
    $btnPickTarget.Location = New-Object System.Drawing.Point(145, 42)
    $btnPickTarget.Size = New-Object System.Drawing.Size(280, 30)
    $lblTarget = New-Object System.Windows.Forms.Label
    $lblTarget.Text = "未选择"
    $lblTarget.Location = New-Object System.Drawing.Point(145, 82)
    $lblTarget.Size = New-Object System.Drawing.Size(280, 42)
    $lblTarget.AutoEllipsis = $true
    $lblTarget.ForeColor = [System.Drawing.Color]::FromArgb(85, 90, 100)
    $targetCard.Controls.AddRange(@($picTarget, $btnPickTarget, $lblTarget))

    $picSource = New-Object System.Windows.Forms.PictureBox
    $picSource.Location = New-Object System.Drawing.Point(10, 38)
    $picSource.Size = New-Object System.Drawing.Size(120, 110)
    $picSource.SizeMode = "Zoom"
    $picSource.BorderStyle = "FixedSingle"
    $picSource.BackColor = [System.Drawing.Color]::FromArgb(32, 34, 38)
    $btnPickSource = New-Object System.Windows.Forms.Button
    $btnPickSource.Text = "选择源脸图片..."
    $btnPickSource.Location = New-Object System.Drawing.Point(145, 42)
    $btnPickSource.Size = New-Object System.Drawing.Size(280, 30)
    $lblSource = New-Object System.Windows.Forms.Label
    $lblSource.Text = "未选择"
    $lblSource.Location = New-Object System.Drawing.Point(145, 82)
    $lblSource.Size = New-Object System.Drawing.Size(280, 42)
    $lblSource.AutoEllipsis = $true
    $lblSource.ForeColor = [System.Drawing.Color]::FromArgb(85, 90, 100)
    $sourceCard.Controls.AddRange(@($picSource, $btnPickSource, $lblSource))

    $lblDetector = New-Object System.Windows.Forms.Label
    $lblDetector.Text = "人脸检测"
    $lblDetector.Location = New-Object System.Drawing.Point(10, 38)
    $lblDetector.AutoSize = $true
    $cmbDetector = New-Object System.Windows.Forms.ComboBox
    $cmbDetector.DropDownStyle = "DropDownList"
    $cmbDetector.Location = New-Object System.Drawing.Point(80, 34)
    $cmbDetector.Size = New-Object System.Drawing.Size(345, 26)
    [void]$cmbDetector.Items.AddRange(@("自动（RetinaFace → YOLOv5l）", "RetinaFace", "YOLOv5l"))
    $cmbDetector.SelectedIndex = 0
    $lblTargetFace = New-Object System.Windows.Forms.Label
    $lblTargetFace.Text = "目标脸"
    $lblTargetFace.Location = New-Object System.Drawing.Point(10, 74)
    $lblTargetFace.AutoSize = $true
    $numTargetFace = New-Object System.Windows.Forms.NumericUpDown
    $numTargetFace.Location = New-Object System.Drawing.Point(74, 70)
    $numTargetFace.Size = New-Object System.Drawing.Size(48, 26)
    $numTargetFace.Minimum = 0
    $numTargetFace.Maximum = 20
    $numTargetFace.Value = 0
    $lblSourceFace = New-Object System.Windows.Forms.Label
    $lblSourceFace.Text = "源脸"
    $lblSourceFace.Location = New-Object System.Drawing.Point(132, 74)
    $lblSourceFace.AutoSize = $true
    $numSourceFace = New-Object System.Windows.Forms.NumericUpDown
    $numSourceFace.Location = New-Object System.Drawing.Point(180, 70)
    $numSourceFace.Size = New-Object System.Drawing.Size(48, 26)
    $numSourceFace.Minimum = 0
    $numSourceFace.Maximum = 20
    $numSourceFace.Value = 0
    $chkRestore = New-Object System.Windows.Forms.CheckBox
    $chkRestore.Text = "GFPGAN 修复"
    $chkRestore.Location = New-Object System.Drawing.Point(244, 69)
    $chkRestore.AutoSize = $true
    $chkRetry = New-Object System.Windows.Forms.CheckBox
    $chkRetry.Text = "失败时自动放大重试"
    $chkRetry.Checked = $true
    $chkRetry.Location = New-Object System.Drawing.Point(10, 106)
    $chkRetry.AutoSize = $true
    $optionCard.Controls.AddRange(@($lblDetector, $cmbDetector, $lblTargetFace, $numTargetFace, $lblSourceFace, $numSourceFace, $chkRestore, $chkRetry))

    $btnStart = New-Object System.Windows.Forms.Button
    $btnStart.Text = "开始换脸"
    $btnStart.Location = New-Object System.Drawing.Point(10, 36)
    $btnStart.Size = New-Object System.Drawing.Size(160, 42)
    $btnStart.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = "取消"
    $btnCancel.Location = New-Object System.Drawing.Point(180, 36)
    $btnCancel.Size = New-Object System.Drawing.Size(90, 42)
    $btnCancel.Enabled = $false
    $prog = New-Object System.Windows.Forms.ProgressBar
    $prog.Location = New-Object System.Drawing.Point(10, 90)
    $prog.Size = New-Object System.Drawing.Size(410, 14)
    $prog.Style = "Continuous"
    $prog.Maximum = 100
    $prog.Visible = $false
    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.Text = "请选择目标图片和源脸图片"
    $lblStatus.Location = New-Object System.Drawing.Point(10, 112)
    $lblStatus.Size = New-Object System.Drawing.Size(410, 50)
    $actionCard.Controls.AddRange(@($btnStart, $btnCancel, $prog, $lblStatus))

    $right = New-Object System.Windows.Forms.TableLayoutPanel
    $right.Dock = "Fill"
    $right.RowCount = 3
    $right.ColumnCount = 1
    $right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 42))) | Out-Null
    $right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 44))) | Out-Null
    $root.Controls.Add($right, 1, 0)

    $previewHeader = New-Object System.Windows.Forms.FlowLayoutPanel
    $previewHeader.Dock = "Fill"
    $previewHeader.BackColor = [System.Drawing.Color]::White
    $previewHeader.FlowDirection = "LeftToRight"
    $previewHeader.WrapContents = $false
    $lblPreviewTitle = New-Object System.Windows.Forms.Label
    $lblPreviewTitle.Text = "换脸结果"
    $lblPreviewTitle.Size = New-Object System.Drawing.Size(130, 32)
    $lblPreviewTitle.TextAlign = "MiddleLeft"
    $lblPreviewTitle.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $btnOpen = New-Object System.Windows.Forms.Button
    $btnOpen.Text = "打开图片"
    $btnOpen.Size = New-Object System.Drawing.Size(86, 30)
    $btnOpen.Enabled = $false
    $btnCompare = New-Object System.Windows.Forms.Button
    $btnCompare.Text = "查看原图"
    $btnCompare.Size = New-Object System.Drawing.Size(86, 30)
    $btnCompare.Enabled = $false
    $btnSaveAs = New-Object System.Windows.Forms.Button
    $btnSaveAs.Text = "另存为"
    $btnSaveAs.Size = New-Object System.Drawing.Size(76, 30)
    $btnSaveAs.Enabled = $false
    $previewHeader.Controls.AddRange(@($lblPreviewTitle, $btnCompare, $btnOpen, $btnSaveAs))
    $right.Controls.Add($previewHeader, 0, 0)

    $previewPanel = New-Object System.Windows.Forms.Panel
    $previewPanel.Dock = "Fill"
    $previewPanel.BackColor = [System.Drawing.Color]::FromArgb(28, 30, 34)
    $preview = New-Object System.Windows.Forms.PictureBox
    $preview.Dock = "Fill"
    $preview.SizeMode = "Zoom"
    $preview.BackColor = [System.Drawing.Color]::FromArgb(28, 30, 34)
    $lblEmpty = New-Object System.Windows.Forms.Label
    $lblEmpty.Text = "换脸结果显示在这里"
    $lblEmpty.Dock = "Fill"
    $lblEmpty.TextAlign = "MiddleCenter"
    $lblEmpty.ForeColor = [System.Drawing.Color]::FromArgb(145, 150, 160)
    $lblEmpty.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 13)
    $previewPanel.Controls.Add($preview)
    $previewPanel.Controls.Add($lblEmpty)
    $right.Controls.Add($previewPanel, 0, 1)

    $footer = New-Object System.Windows.Forms.TableLayoutPanel
    $footer.Dock = "Fill"
    $footer.ColumnCount = 2
    $footer.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $footer.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 230))) | Out-Null
    $lblResultInfo = New-Object System.Windows.Forms.Label
    $lblResultInfo.Text = "尚未生成换脸结果"
    $lblResultInfo.Dock = "Fill"
    $lblResultInfo.TextAlign = "MiddleLeft"
    $lblResultInfo.AutoEllipsis = $true
    $footer.Controls.Add($lblResultInfo, 0, 0)
    $resultFlow = New-Object System.Windows.Forms.FlowLayoutPanel
    $resultFlow.Dock = "Fill"
    $resultFlow.FlowDirection = "RightToLeft"
    $btnApply = New-Object System.Windows.Forms.Button
    $btnApply.Text = "应用并返回"
    $btnApply.Size = New-Object System.Drawing.Size(112, 34)
    $btnApply.Enabled = $false
    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = "关闭"
    $btnClose.Size = New-Object System.Drawing.Size(86, 34)
    $resultFlow.Controls.AddRange(@($btnApply, $btnClose))
    $footer.Controls.Add($resultFlow, 1, 0)
    $right.Controls.Add($footer, 0, 2)

    $btnPickTarget.Name = "SwapPickTarget"
    $btnPickSource.Name = "SwapPickSource"
    $cmbDetector.Name = "SwapDetector"
    $numTargetFace.Name = "SwapTargetFaceIndex"
    $numSourceFace.Name = "SwapSourceFaceIndex"
    $chkRestore.Name = "SwapFaceRestore"
    $chkRetry.Name = "SwapRetry"
    $btnStart.Name = "SwapStart"
    $btnCancel.Name = "SwapCancel"
    $prog.Name = "SwapProgress"
    $lblStatus.Name = "SwapStatus"
    $preview.Name = "SwapPreview"
    $lblEmpty.Name = "SwapPreviewEmpty"
    $lblResultInfo.Name = "SwapResultInfo"
    $btnApply.Name = "SwapApply"
    $btnCompare.Name = "SwapCompare"
    $btnOpen.Name = "SwapOpen"
    $btnSaveAs.Name = "SwapSaveAs"
    $btnClose.Name = "SwapClose"

    $loadThumbnail = {
        param($picture, $path)
        try {
            if ($picture.Image) { $picture.Image.Dispose() }
            $picture.Image = [System.Drawing.Image]::FromFile($path)
        } catch {}
    }
    $refreshReady = {
        $ready = $state.TargetPath -and $state.SourcePath -and (Test-Path $state.TargetPath) -and (Test-Path $state.SourcePath)
        $btnStart.Enabled = $ready -and -not $state.Running
    }
    $resetResult = {
        $state.ResultPath = ""
        $state.ShowOriginal = $false
        if ($preview.Image) { $preview.Image.Dispose(); $preview.Image = $null }
        $preview.Visible = $false
        $lblEmpty.Visible = $true
        $lblPreviewTitle.Text = "换脸结果"
        $lblResultInfo.Text = "尚未生成换脸结果"
        $btnCompare.Enabled = $false
        $btnCompare.Text = "查看原图"
        $btnApply.Enabled = $false
        $btnOpen.Enabled = $false
        $btnSaveAs.Enabled = $false
    }
    $readNewLogTail = {
        $logPath = Join-Path $script:TempDir "comfyui-server.err.log"
        if (-not (Test-Path $logPath)) { return "" }
        try {
            $stream = [System.IO.File]::Open($logPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $offset = [Math]::Min([long]$state.LogOffset, $stream.Length)
                [void]$stream.Seek($offset, [System.IO.SeekOrigin]::Begin)
                $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
                try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
            } finally { $stream.Dispose() }
        } catch { return "" }
    }
    if ($state.TargetPath) {
        $lblTarget.Text = $state.TargetPath
        & $loadThumbnail $picTarget $state.TargetPath
    }
    if ($state.SourcePath) {
        $lblSource.Text = $state.SourcePath
        & $loadThumbnail $picSource $state.SourcePath
    }
    if ($state.TargetPath -and $state.SourcePath -and (Test-Path $state.TargetPath) -and (Test-Path $state.SourcePath)) {
        $lblStatus.Text = "已选择目标图片和源脸图片，可以开始换脸"
    }
    & $refreshReady

    $btnPickTarget.Add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = "图片|*.png;*.jpg;*.jpeg;*.webp;*.bmp"
        if ($dlg.ShowDialog($f) -eq "OK") {
            & $resetResult
            $state.TargetPath = $dlg.FileName
            $lblTarget.Text = $state.TargetPath
            & $loadThumbnail $picTarget $state.TargetPath
            & $refreshReady
        }
    })
    $btnPickSource.Add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = "图片|*.png;*.jpg;*.jpeg;*.webp;*.bmp"
        if ($dlg.ShowDialog($f) -eq "OK") {
            & $resetResult
            $state.SourcePath = $dlg.FileName
            $lblSource.Text = $state.SourcePath
            & $loadThumbnail $picSource $state.SourcePath
            $script:FacePath = $state.SourcePath
            & $refreshReady
        }
    })

    $startWorker = {
        param([int]$attempt)
        if ($attempt -eq 1 -and $state.Running) { return }
        if ($attempt -lt 1 -or $attempt -gt 2) {
            $lblStatus.Text = "换脸任务已停止：超过最大重试次数"
            return
        }
        if (-not $state.TargetPath -or -not (Test-Path $state.TargetPath) -or -not $state.SourcePath -or -not (Test-Path $state.SourcePath)) {
            $lblStatus.Text = "请先选择有效的目标图片和源脸图片"
            return
        }
        try {
            if ($attempt -eq 1) {
                $state.Running = $true
                $btnStart.Enabled = $false
                $btnCancel.Enabled = $true
            }
            $lblStatus.Text = "检查 ComfyUI 服务..."
            [System.Windows.Forms.Application]::DoEvents()
            if (-not (Ensure-Server)) { throw "ComfyUI 启动失败" }
            $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
            if (-not $state.TargetInput -or -not $state.SourceInput) {
                $state.TargetInput = "swapui_t_$stamp" + [System.IO.Path]::GetExtension($state.TargetPath)
                $state.SourceInput = "swapui_s_$stamp" + [System.IO.Path]::GetExtension($state.SourcePath)
                Copy-Item $state.TargetPath (Join-Path $script:ComfyInput $state.TargetInput) -Force
                Copy-Item $state.SourcePath (Join-Path $script:ComfyInput $state.SourceInput) -Force
            }
            $detectorChoice = [string]$cmbDetector.SelectedItem
            if ($attempt -eq 1) {
                $detector = if ($detectorChoice -eq "YOLOv5l") { "YOLOv5l" } else { "retinaface_resnet50" }
                $scale = 1
            } else {
                $detector = if ($detectorChoice -eq "RetinaFace") { "retinaface_resnet50" } else { "YOLOv5l" }
                $scale = 2
            }
            $image = [System.Drawing.Image]::FromFile($state.TargetPath)
            $width = $image.Width
            $height = $image.Height
            $image.Dispose()
            $restoreModel = if ($chkRestore.Checked) { "GFPGANv1.3.pth" } else { "none" }
            $workflow = Build-SwapWorkflow $state.TargetInput $state.SourceInput $scale $detector $width $height ([int]$numTargetFace.Value) ([int]$numSourceFace.Value) $restoreModel
            $json = @{ prompt = $workflow; client_id = "swap-ui" } | ConvertTo-Json -Depth 30
            $swapPhaseFile = Join-Path $script:TempDir "swapui_phase.txt"
            [System.IO.File]::WriteAllText($swapPhaseFile, "准备中", [System.Text.Encoding]::UTF8)
            $state.Attempt = $attempt
            $state.Running = $true
            $state.ResultPath = ""
            $btnStart.Enabled = $false
            $btnCancel.Enabled = $true
            $btnApply.Enabled = $false
            $btnOpen.Enabled = $false
            $btnSaveAs.Enabled = $false
            $prog.Visible = $true
            $prog.Style = "Marquee"
            $lblStatus.Text = if ($attempt -eq 1) { "正在换脸..." } else { "正在放大并重试..." }
            $state.Worker = [powershell]::Create()
            $logPath = Join-Path $script:TempDir "comfyui-server.err.log"
            $state.LogOffset = if (Test-Path $logPath) { (Get-Item -LiteralPath $logPath).Length } else { 0 }
            $null = $state.Worker.AddScript($script:WorkerCode)
            $null = $state.Worker.AddArgument($script:Base)
            $null = $state.Worker.AddArgument(@($json))
            $null = $state.Worker.AddArgument("4")
            $null = $state.Worker.AddArgument($script:OutDir)
            $null = $state.Worker.AddArgument("swapui")
            $null = $state.Worker.AddArgument($swapPhaseFile)
            $state.Handle = $state.Worker.BeginInvoke()
            $state.Timer.Start()
        } catch {
            $state.Running = $false
            $prog.Visible = $false
            $lblStatus.Text = "换脸失败：" + $_.Exception.Message
            & $refreshReady
        }
    }

    $state.Timer = New-Object System.Windows.Forms.Timer
    $state.Timer.Interval = 500
    $state.Timer.Add_Tick({
        if (-not $state.Worker) { $state.Timer.Stop(); return }
        $workerState = $state.Worker.InvocationStateInfo.State
        if ($workerState -eq "Running") {
            $elapsed = [math]::Round(((Get-Date) - $script:SwapStartTime).TotalSeconds)
            try {
                $phase = Join-Path $script:TempDir "swapui_phase.txt"
                if (Test-Path $phase) {
                    $raw = (Get-Content $phase -Raw -ErrorAction SilentlyContinue).Trim()
                    $parts = @($raw -split '\|')
                    if ($parts.Count -ge 3 -and $parts[0] -eq "生成中") {
                        $value = [int]$parts[1]
                        $maximum = [int]$parts[2]
                        if ($maximum -gt 0) {
                            $prog.Style = "Continuous"
                            $prog.Value = [math]::Min(99, [int](100 * $value / $maximum))
                            $lblStatus.Text = "换脸中 $value/$maximum，已用 $elapsed 秒"
                        }
                    } elseif ($parts.Count -ge 2 -and $parts[0] -eq "阶段") {
                        $prog.Style = "Marquee"
                        $lblStatus.Text = "$($parts[1])，已用 $elapsed 秒"
                    } elseif ($parts.Count -ge 1) {
                        $prog.Style = "Marquee"
                        $lblStatus.Text = "$($parts[0])，已用 $elapsed 秒"
                    }
                }
            } catch {}
            return
        }

        $state.Timer.Stop()
        $prog.Visible = $false
        if ($workerState -eq "Completed") {
            try {
                $result = $state.Worker.EndInvoke($state.Handle)
                $paths = @($result | Where-Object { $_ })
                if ($paths.Count -eq 0) { throw "没有返回换脸结果" }
                $path = [string]$paths[$paths.Count - 1]
                if (Test-BlackImage $path) {
                    Remove-Item $path -Force -ErrorAction SilentlyContinue
                    if ($state.Attempt -eq 1 -and $chkRetry.Checked -and -not $state.RetryStarted) {
                        $state.RetryStarted = $true
                        $state.Worker.Dispose()
                        $state.Worker = $null
                        $state.Handle = $null
                        $script:SwapStartTime = Get-Date
                        & $startWorker 2
                        return
                    }
                    $recentLog = [string](& $readNewLogTail)
                    if ($recentLog -match '(?i)(nsfw|not safe for work|safety filter|sensitive content)') {
                        throw "ReActor 安全过滤拦截了本次结果。请更换目标图或源脸图后重试"
                    }
                    throw "未检测到可用人脸。请换用正脸清晰、无遮挡的源脸图，或调整目标脸/源脸索引"
                }
                $state.ResultPath = $path
                $state.ShowOriginal = $false
                if ($preview.Image) { $preview.Image.Dispose() }
                $preview.Image = [System.Drawing.Image]::FromFile($path)
                $preview.Visible = $true
                $lblEmpty.Visible = $false
                $lblPreviewTitle.Text = "换脸结果"
                $image = [System.Drawing.Image]::FromFile($path)
                $lblResultInfo.Text = ("{0} × {1}  ·  {2}" -f $image.Width, $image.Height, $path)
                $image.Dispose()
                $btnApply.Enabled = $true
                $btnCompare.Enabled = $true
                $btnCompare.Text = "查看原图"
                $btnOpen.Enabled = $true
                $btnSaveAs.Enabled = $true
                $lblStatus.Text = "换脸完成"
            } catch {
                $lblStatus.Text = "换脸失败：" + $_.Exception.Message
            }
        } else {
            $err = ($state.Worker.Streams.Error | Select-Object -First 1)
            $lblStatus.Text = "换脸失败：" + $(if ($err) { $err.ToString() } else { "后台任务失败" })
        }
        $state.Worker.Dispose()
        $state.Worker = $null
        $state.Handle = $null
        $state.Running = $false
        $btnCancel.Enabled = $false
        & $refreshReady
    })

    $btnStart.Add_Click({
        if ($state.Running) { return }
        $state.RetryStarted = $false
        $state.TargetInput = ""
        $state.SourceInput = ""
        & $resetResult
        $script:SwapStartTime = Get-Date
        & $startWorker 1
    })
    $btnCancel.Add_Click({
        if ($state.Worker) { try { $state.Worker.Stop() } catch {} }
        try { Invoke-RestMethod -Uri "$($script:Base)/interrupt" -Method Post -TimeoutSec 5 | Out-Null } catch {}
        $state.Timer.Stop()
        if ($state.Worker) { $state.Worker.Dispose(); $state.Worker = $null }
        $state.Handle = $null
        $state.Running = $false
        $prog.Visible = $false
        $btnCancel.Enabled = $false
        $lblStatus.Text = "已取消"
        & $refreshReady
    })
    $btnOpen.Add_Click({
        if ($state.ResultPath -and (Test-Path $state.ResultPath)) { Start-Process $state.ResultPath }
    })
    $btnCompare.Add_Click({
        if (-not $state.ResultPath -or -not (Test-Path $state.ResultPath)) { return }
        if ($state.ShowOriginal) {
            if ($preview.Image) { $preview.Image.Dispose() }
            $preview.Image = [System.Drawing.Image]::FromFile($state.ResultPath)
            $state.ShowOriginal = $false
            $btnCompare.Text = "查看原图"
            $lblPreviewTitle.Text = "换脸结果"
            $lblResultInfo.Text = ("结果：{0}" -f $state.ResultPath)
        } elseif ($state.TargetPath -and (Test-Path $state.TargetPath)) {
            if ($preview.Image) { $preview.Image.Dispose() }
            $preview.Image = [System.Drawing.Image]::FromFile($state.TargetPath)
            $state.ShowOriginal = $true
            $btnCompare.Text = "查看结果"
            $lblPreviewTitle.Text = "目标原图"
            $lblResultInfo.Text = ("原图：{0}" -f $state.TargetPath)
        }
    })
    $btnSaveAs.Add_Click({
        if (-not $state.ResultPath -or -not (Test-Path $state.ResultPath)) { return }
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Filter = "PNG 图片|*.png"
        $dlg.FileName = [System.IO.Path]::GetFileName($state.ResultPath)
        if ($dlg.ShowDialog($f) -eq "OK") {
            Copy-Item $state.ResultPath $dlg.FileName -Force
            $lblResultInfo.Text = "已另存为：" + $dlg.FileName
        }
    })
    $btnApply.Add_Click({
        if ($state.ResultPath -and (Test-Path $state.ResultPath)) {
            $state.Applied = $true
            $f.Close()
        }
    })
    $btnClose.Add_Click({ $f.Close() })

    $f.Add_KeyDown({
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
            $f.Close()
            $_.SuppressKeyPress = $true
        }
    })
    $f.Add_FormClosing({
        param($sender, $eventArgs)
        if ($state.Running) {
            $answer = [System.Windows.Forms.MessageBox]::Show("换脸仍在进行，确定停止并关闭吗？", "正在换脸", "YesNo")
            if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) {
                $eventArgs.Cancel = $true
                return
            }
            if ($state.Worker) { try { $state.Worker.Stop() } catch {} }
            try { Invoke-RestMethod -Uri "$($script:Base)/interrupt" -Method Post -TimeoutSec 3 | Out-Null } catch {}
        }
    })
    $f.Add_Shown({
        $work = [System.Windows.Forms.Screen]::FromControl($f).WorkingArea
        $f.Size = New-Object System.Drawing.Size(
            [Math]::Min(1180, $work.Width - 40),
            [Math]::Min(780, $work.Height - 40)
        )
        $f.Location = New-Object System.Drawing.Point(
            [int]($work.Left + ($work.Width - $f.Width) / 2),
            [int]($work.Top + ($work.Height - $f.Height) / 2)
        )
    })

    $script:SwapStartTime = Get-Date
    if ($form -and $form.Visible) { [void]$f.ShowDialog($form) } else { [void]$f.ShowDialog() }
    if ($state.Applied -and $state.ResultPath) { return $state.ResultPath }
    return $null
}
