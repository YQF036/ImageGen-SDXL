function Show-RepairFormModern {
    param([string]$InitialImage = "")
    if (-not ("ImageGen.MaskTools" -as [type])) {
        $drawingAssembly = [System.Drawing.Bitmap].Assembly.Location
        Add-Type -ReferencedAssemblies $drawingAssembly -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace ImageGen {
    public static class MaskTools {
        private static int[] BlurPass(int[] source, int width, int height, int radius) {
            int[] horizontal = new int[source.Length];
            int[] result = new int[source.Length];
            int window = radius * 2 + 1;
            for (int y = 0; y < height; y++) {
                int row = y * width;
                int sum = 0;
                for (int x = -radius; x <= radius; x++) {
                    int px = Math.Max(0, Math.Min(width - 1, x));
                    sum += source[row + px];
                }
                for (int x = 0; x < width; x++) {
                    horizontal[row + x] = sum / window;
                    int removeX = Math.Max(0, Math.Min(width - 1, x - radius));
                    int addX = Math.Max(0, Math.Min(width - 1, x + radius + 1));
                    sum += source[row + addX] - source[row + removeX];
                }
            }
            for (int x = 0; x < width; x++) {
                int sum = 0;
                for (int y = -radius; y <= radius; y++) {
                    int py = Math.Max(0, Math.Min(height - 1, y));
                    sum += horizontal[py * width + x];
                }
                for (int y = 0; y < height; y++) {
                    result[y * width + x] = sum / window;
                    int removeY = Math.Max(0, Math.Min(height - 1, y - radius));
                    int addY = Math.Max(0, Math.Min(height - 1, y + radius + 1));
                    sum += horizontal[addY * width + x] - horizontal[removeY * width + x];
                }
            }
            return result;
        }

        public static void Feather(Bitmap bitmap, int radius) {
            if (bitmap == null || radius <= 0) return;
            Rectangle bounds = new Rectangle(0, 0, bitmap.Width, bitmap.Height);
            BitmapData data = bitmap.LockBits(bounds, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            try {
                int stride = Math.Abs(data.Stride);
                byte[] bytes = new byte[stride * bitmap.Height];
                Marshal.Copy(data.Scan0, bytes, 0, bytes.Length);
                int[] red = new int[bitmap.Width * bitmap.Height];
                for (int y = 0; y < bitmap.Height; y++) {
                    int row = y * stride;
                    for (int x = 0; x < bitmap.Width; x++) {
                        red[y * bitmap.Width + x] = bytes[row + x * 4 + 2];
                    }
                }
                red = BlurPass(red, bitmap.Width, bitmap.Height, radius);
                red = BlurPass(red, bitmap.Width, bitmap.Height, radius);
                for (int y = 0; y < bitmap.Height; y++) {
                    int row = y * stride;
                    for (int x = 0; x < bitmap.Width; x++) {
                        byte value = (byte)Math.Max(0, Math.Min(255, red[y * bitmap.Width + x]));
                        int offset = row + x * 4;
                        bytes[offset] = value;
                        bytes[offset + 1] = value;
                        bytes[offset + 2] = value;
                        bytes[offset + 3] = 255;
                    }
                }
                Marshal.Copy(bytes, 0, data.Scan0, bytes.Length);
            } finally {
                bitmap.UnlockBits(data);
            }
        }
    }
}
'@
    }
    $state = [pscustomobject]@{
        SourcePath = ""
        ResultPath = ""
        SourceImage = $null
        ResultImage = $null
        MaskBitmap = $null
        DisplayBitmap = $null
        Strokes = New-Object System.Collections.ArrayList
        Redo = New-Object System.Collections.Stack
        Brush = 24
        Zoom = 1.0
        Drawing = $false
        CurrentStroke = $null
        EraseMode = $false
        Pointer = $null
        MouseInside = $false
        ShowResult = $false
        Running = $false
        Worker = $null
        Handle = $null
        Timer = $null
        StartTime = $null
    }

    $f = New-Object System.Windows.Forms.Form
    $f.Text = "手动修复肢体（涂抹重绘）"
    $f.Size = New-Object System.Drawing.Size(1200, 780)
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
    $root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 440))) | Out-Null
    $root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $f.Controls.Add($root)

    $left = New-Object System.Windows.Forms.TableLayoutPanel
    $left.Dock = "Fill"
    $left.RowCount = 2
    $left.ColumnCount = 1
    $left.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $left.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 126))) | Out-Null
    $left.Padding = New-Object System.Windows.Forms.Padding(0, 0, 10, 0)
    $root.Controls.Add($left, 0, 0)

    $scroll = New-Object System.Windows.Forms.Panel
    $scroll.Dock = "Fill"
    $scroll.AutoScroll = $true
    $scroll.BackColor = [System.Drawing.Color]::FromArgb(243, 245, 248)
    $left.Controls.Add($scroll, 0, 0)
    $stack = New-Object System.Windows.Forms.FlowLayoutPanel
    $stack.Dock = "Top"
    $stack.FlowDirection = "TopDown"
    $stack.WrapContents = $false
    $stack.AutoSize = $true
    $stack.AutoSizeMode = "GrowAndShrink"
    $stack.BackColor = [System.Drawing.Color]::FromArgb(243, 245, 248)
    $scroll.Controls.Add($stack)

    function New-RepairCard($title, $height) {
        $card = New-Object System.Windows.Forms.Panel
        $card.Width = 390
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

    $imageCard = New-RepairCard "图片" 92
    $maskCard = New-RepairCard "蒙版与笔刷" 126
    $promptCard = New-RepairCard "修复提示词" 216
    $paramCard = New-RepairCard "修复参数" 120
    $actionCard = New-RepairCard "执行" 118
    $stack.Controls.AddRange(@($imageCard, $maskCard, $promptCard, $paramCard))
    $actionHost = New-Object System.Windows.Forms.Panel
    $actionHost.Dock = "Fill"
    $actionHost.Padding = New-Object System.Windows.Forms.Padding(0, 6, 0, 0)
    $actionHost.Controls.Add($actionCard)
    $left.Controls.Add($actionHost, 0, 1)

    $thumb = New-Object System.Windows.Forms.PictureBox
    $thumb.Location = New-Object System.Drawing.Point(10, 34)
    $thumb.Size = New-Object System.Drawing.Size(62, 48)
    $thumb.SizeMode = "Zoom"
    $thumb.BorderStyle = "FixedSingle"
    $thumb.BackColor = [System.Drawing.Color]::FromArgb(32, 34, 38)
    $btnPick = New-Object System.Windows.Forms.Button
    $btnPick.Text = "选择图片..."
    $btnPick.Location = New-Object System.Drawing.Point(82, 36)
    $btnPick.Size = New-Object System.Drawing.Size(112, 30)
    $lblFile = New-Object System.Windows.Forms.Label
    $lblFile.Text = "未选择图片"
    $lblFile.Location = New-Object System.Drawing.Point(202, 36)
    $lblFile.Size = New-Object System.Drawing.Size(175, 22)
    $lblFile.AutoEllipsis = $true
    $lblDimensions = New-Object System.Windows.Forms.Label
    $lblDimensions.Text = ""
    $lblDimensions.Location = New-Object System.Drawing.Point(82, 66)
    $lblDimensions.AutoSize = $true
    $lblDimensions.ForeColor = [System.Drawing.Color]::FromArgb(100, 105, 115)
    $imageCard.Controls.AddRange(@($thumb, $btnPick, $lblFile, $lblDimensions))

    $lblBrush = New-Object System.Windows.Forms.Label
    $lblBrush.Text = "笔刷"
    $lblBrush.Location = New-Object System.Drawing.Point(10, 37)
    $lblBrush.AutoSize = $true
    $tbBrush = New-Object System.Windows.Forms.TrackBar
    $tbBrush.Minimum = 4
    $tbBrush.Maximum = 100
    $tbBrush.Value = 24
    $tbBrush.TickFrequency = 8
    $tbBrush.Location = New-Object System.Drawing.Point(55, 30)
    $tbBrush.Size = New-Object System.Drawing.Size(230, 36)
    $lblBrushValue = New-Object System.Windows.Forms.Label
    $lblBrushValue.Text = "24 px"
    $lblBrushValue.Location = New-Object System.Drawing.Point(290, 37)
    $lblBrushValue.AutoSize = $true
    $brushPreview = New-Object System.Windows.Forms.Panel
    $brushPreview.Location = New-Object System.Drawing.Point(348, 30)
    $brushPreview.Size = New-Object System.Drawing.Size(28, 28)
    $brushPreview.BackColor = [System.Drawing.Color]::White
    $brushPreview.Add_Paint({
        $radius = [Math]::Max(2, [int]($state.Brush / 4))
        $e = $_.Graphics
        $color = if ($state.EraseMode) { [System.Drawing.Color]::FromArgb(180, 35, 110, 220) } else { [System.Drawing.Color]::FromArgb(190, 255, 45, 45) }
        $brush = New-Object System.Drawing.SolidBrush $color
        $e.FillEllipse($brush, 14 - $radius, 14 - $radius, $radius * 2, $radius * 2)
        $brush.Dispose()
    })
    $btnUndo = New-Object System.Windows.Forms.Button
    $btnUndo.Text = "撤销"
    $btnUndo.Location = New-Object System.Drawing.Point(10, 74)
    $btnUndo.Size = New-Object System.Drawing.Size(52, 30)
    $btnUndo.Enabled = $false
    $btnRedo = New-Object System.Windows.Forms.Button
    $btnRedo.Text = "重做"
    $btnRedo.Location = New-Object System.Drawing.Point(66, 74)
    $btnRedo.Size = New-Object System.Drawing.Size(52, 30)
    $btnRedo.Enabled = $false
    $btnClearMask = New-Object System.Windows.Forms.Button
    $btnClearMask.Text = "清空蒙版"
    $btnClearMask.Location = New-Object System.Drawing.Point(122, 74)
    $btnClearMask.Size = New-Object System.Drawing.Size(72, 30)
    $chkEraser = New-Object System.Windows.Forms.CheckBox
    $chkEraser.Text = "橡皮擦"
    $chkEraser.Location = New-Object System.Drawing.Point(198, 76)
    $chkEraser.AutoSize = $true
    $lblFeather = New-Object System.Windows.Forms.Label
    $lblFeather.Text = "羽化"
    $lblFeather.Location = New-Object System.Drawing.Point(264, 79)
    $lblFeather.AutoSize = $true
    $numFeather = New-Object System.Windows.Forms.NumericUpDown
    $numFeather.Location = New-Object System.Drawing.Point(300, 74)
    $numFeather.Size = New-Object System.Drawing.Size(46, 26)
    $numFeather.Minimum = 0
    $numFeather.Maximum = 24
    $numFeather.Value = 4
    $lblFeatherUnit = New-Object System.Windows.Forms.Label
    $lblFeatherUnit.Text = "px"
    $lblFeatherUnit.Location = New-Object System.Drawing.Point(350, 79)
    $lblFeatherUnit.AutoSize = $true
    $maskCard.Controls.AddRange(@($lblBrush, $tbBrush, $lblBrushValue, $brushPreview, $btnUndo, $btnRedo, $btnClearMask, $chkEraser, $lblFeather, $numFeather, $lblFeatherUnit))

    $lblPositive = New-Object System.Windows.Forms.Label
    $lblPositive.Text = "正向提示词"
    $lblPositive.Location = New-Object System.Drawing.Point(10, 34)
    $lblPositive.AutoSize = $true
    $lblPositive.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9, [System.Drawing.FontStyle]::Bold)
    $lblPositiveCount = New-Object System.Windows.Forms.Label
    $lblPositiveCount.Text = "0 字"
$lblPositiveCount.Location = New-Object System.Drawing.Point(300, 34)
    $lblPositiveCount.Size = New-Object System.Drawing.Size(55, 20)
    $lblPositiveCount.TextAlign = "MiddleRight"
    $btnHand = New-Object System.Windows.Forms.Button
    $btnHand.Text = "手部预设"
$btnHand.Location = New-Object System.Drawing.Point(220, 5)
$btnHand.Size = New-Object System.Drawing.Size(76, 26)
    $txtPositive = New-Object System.Windows.Forms.TextBox
    $txtPositive.Multiline = $true
    $txtPositive.ScrollBars = "Vertical"
$txtPositive.Location = New-Object System.Drawing.Point(10, 58)
$txtPositive.Size = New-Object System.Drawing.Size(368, 52)
    $txtPositive.Text = "perfect anatomy, natural body shape, five fingers, five toes, detailed skin, coherent contact with objects"
    $lblNegative = New-Object System.Windows.Forms.Label
    $lblNegative.Text = "反向提示词"
$lblNegative.Location = New-Object System.Drawing.Point(10, 120)
    $lblNegative.AutoSize = $true
    $lblNegative.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9, [System.Drawing.FontStyle]::Bold)
    $lblNegativeCount = New-Object System.Windows.Forms.Label
    $lblNegativeCount.Text = "0 字"
$lblNegativeCount.Location = New-Object System.Drawing.Point(300, 120)
    $lblNegativeCount.Size = New-Object System.Drawing.Size(55, 20)
    $lblNegativeCount.TextAlign = "MiddleRight"
    $btnFoot = New-Object System.Windows.Forms.Button
    $btnFoot.Text = "脚部预设"
$btnFoot.Location = New-Object System.Drawing.Point(304, 5)
$btnFoot.Size = New-Object System.Drawing.Size(76, 26)
    $txtNegative = New-Object System.Windows.Forms.TextBox
    $txtNegative.Multiline = $true
    $txtNegative.ScrollBars = "Vertical"
$txtNegative.Location = New-Object System.Drawing.Point(10, 144)
$txtNegative.Size = New-Object System.Drawing.Size(368, 62)
    $txtNegative.Text = "intersecting, clipping, merged limbs, deformed hands, deformed feet, extra fingers, extra toes, blurry, low quality"
    $promptCard.Controls.AddRange(@($lblPositive, $lblPositiveCount, $btnHand, $txtPositive, $lblNegative, $lblNegativeCount, $btnFoot, $txtNegative))

    $lblDenoise = New-Object System.Windows.Forms.Label
    $lblDenoise.Text = "重绘强度"
    $lblDenoise.Location = New-Object System.Drawing.Point(10, 37)
    $lblDenoise.AutoSize = $true
    $tbDenoise = New-Object System.Windows.Forms.TrackBar
    $tbDenoise.Minimum = 20
    $tbDenoise.Maximum = 90
    $tbDenoise.Value = 60
    $tbDenoise.TickFrequency = 10
    $tbDenoise.Location = New-Object System.Drawing.Point(76, 30)
    $tbDenoise.Size = New-Object System.Drawing.Size(220, 36)
    $lblDenoiseValue = New-Object System.Windows.Forms.Label
    $lblDenoiseValue.Text = "0.60"
    $lblDenoiseValue.Location = New-Object System.Drawing.Point(305, 37)
    $lblDenoiseValue.AutoSize = $true
    $btnLight = New-Object System.Windows.Forms.Button
    $btnLight.Text = "轻度"
$btnLight.Location = New-Object System.Drawing.Point(10, 78)
$btnLight.Size = New-Object System.Drawing.Size(74, 30)
    $btnStandard = New-Object System.Windows.Forms.Button
    $btnStandard.Text = "标准"
$btnStandard.Location = New-Object System.Drawing.Point(92, 78)
$btnStandard.Size = New-Object System.Drawing.Size(74, 30)
    $btnStrong = New-Object System.Windows.Forms.Button
    $btnStrong.Text = "强度"
$btnStrong.Location = New-Object System.Drawing.Point(174, 78)
$btnStrong.Size = New-Object System.Drawing.Size(74, 30)
    $paramCard.Controls.AddRange(@($lblDenoise, $tbDenoise, $lblDenoiseValue, $btnLight, $btnStandard, $btnStrong))

    $btnStart = New-Object System.Windows.Forms.Button
    $btnStart.Text = "开始修复"
    $btnStart.Location = New-Object System.Drawing.Point(10, 34)
    $btnStart.Size = New-Object System.Drawing.Size(170, 40)
    $btnStart.Enabled = $false
    $btnStart.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = "取消"
    $btnCancel.Location = New-Object System.Drawing.Point(190, 34)
    $btnCancel.Size = New-Object System.Drawing.Size(90, 40)
    $btnCancel.Enabled = $false
    $prog = New-Object System.Windows.Forms.ProgressBar
    $prog.Location = New-Object System.Drawing.Point(10, 82)
    $prog.Size = New-Object System.Drawing.Size(368, 12)
    $prog.Visible = $false
    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.Text = "请先选择图片并涂抹需要修复的肢体"
    $lblStatus.Location = New-Object System.Drawing.Point(10, 96)
    $lblStatus.Size = New-Object System.Drawing.Size(368, 20)
    $actionCard.Controls.AddRange(@($btnStart, $btnCancel, $prog, $lblStatus))

    $right = New-Object System.Windows.Forms.TableLayoutPanel
    $right.Dock = "Fill"
    $right.RowCount = 3
    $right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 76))) | Out-Null
    $right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 32))) | Out-Null
    $root.Controls.Add($right, 1, 0)

    $toolbar = New-Object System.Windows.Forms.FlowLayoutPanel
    $toolbar.Dock = "Fill"
    $toolbar.WrapContents = $true
    $toolbar.BackColor = [System.Drawing.Color]::White
    $lblPreviewTitle = New-Object System.Windows.Forms.Label
    $lblPreviewTitle.Text = "修复预览"
    $lblPreviewTitle.Size = New-Object System.Drawing.Size(100, 30)
    $lblPreviewTitle.TextAlign = "MiddleLeft"
    $lblPreviewTitle.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $btnZoomOut = New-Object System.Windows.Forms.Button
    $btnZoomOut.Text = "−"
    $btnZoomOut.Size = New-Object System.Drawing.Size(34, 30)
    $lblZoom = New-Object System.Windows.Forms.Label
    $lblZoom.Text = "适应"
    $lblZoom.Size = New-Object System.Drawing.Size(54, 30)
    $lblZoom.TextAlign = "MiddleCenter"
    $btnZoomIn = New-Object System.Windows.Forms.Button
    $btnZoomIn.Text = "+"
    $btnZoomIn.Size = New-Object System.Drawing.Size(34, 30)
    $btnFit = New-Object System.Windows.Forms.Button
    $btnFit.Text = "适应"
    $btnFit.Size = New-Object System.Drawing.Size(56, 30)
    $btnCompare = New-Object System.Windows.Forms.Button
    $btnCompare.Text = "查看结果"
    $btnCompare.Size = New-Object System.Drawing.Size(80, 30)
    $btnCompare.Enabled = $false
    $btnOpen = New-Object System.Windows.Forms.Button
    $btnOpen.Text = "打开图片"
    $btnOpen.Size = New-Object System.Drawing.Size(86, 30)
    $btnOpen.Enabled = $false
    $btnSaveAs = New-Object System.Windows.Forms.Button
    $btnSaveAs.Text = "另存为"
    $btnSaveAs.Size = New-Object System.Drawing.Size(76, 30)
    $btnSaveAs.Enabled = $false
    $btnContinue = New-Object System.Windows.Forms.Button
    $btnContinue.Text = "继续修复结果"
    $btnContinue.Size = New-Object System.Drawing.Size(110, 30)
    $btnContinue.Enabled = $false
    $toolbar.Controls.AddRange(@($lblPreviewTitle, $btnZoomOut, $lblZoom, $btnZoomIn, $btnFit, $btnCompare, $btnOpen, $btnSaveAs, $btnContinue))
    $right.Controls.Add($toolbar, 0, 0)

    $canvas = New-Object System.Windows.Forms.Panel
    $canvas.Dock = "Fill"
    $canvas.AutoScroll = $true
    $canvas.BackColor = [System.Drawing.Color]::FromArgb(28, 30, 34)
    $preview = New-Object System.Windows.Forms.PictureBox
    $preview.SizeMode = "Zoom"
    $preview.BackColor = [System.Drawing.Color]::FromArgb(28, 30, 34)
    $preview.Cursor = [System.Windows.Forms.Cursors]::Cross
    $empty = New-Object System.Windows.Forms.Label
    $empty.Text = "请选择图片，然后涂抹需要修复的肢体"
    $empty.Dock = "Fill"
    $empty.TextAlign = "MiddleCenter"
    $empty.ForeColor = [System.Drawing.Color]::FromArgb(145, 150, 160)
    $empty.BackColor = [System.Drawing.Color]::FromArgb(28, 30, 34)
    $empty.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 13)
    $canvas.Controls.Add($preview)
    $canvas.Controls.Add($empty)
    $right.Controls.Add($canvas, 0, 1)
    $lblResultInfo = New-Object System.Windows.Forms.Label
    $lblResultInfo.Text = "尚未选择图片"
    $lblResultInfo.Dock = "Fill"
    $lblResultInfo.TextAlign = "MiddleLeft"
    $lblResultInfo.AutoEllipsis = $true
    $right.Controls.Add($lblResultInfo, 0, 2)

    $btnPick.Name = "RepairPickImage"
    $tbBrush.Name = "RepairBrush"
    $btnUndo.Name = "RepairUndo"
    $btnRedo.Name = "RepairRedo"
    $btnClearMask.Name = "RepairClearMask"
    $chkEraser.Name = "RepairEraser"
    $numFeather.Name = "RepairMaskFeather"
    $txtPositive.Name = "RepairPositive"
    $txtNegative.Name = "RepairNegative"
    $btnHand.Name = "RepairHandPreset"
    $btnFoot.Name = "RepairFootPreset"
    $tbDenoise.Name = "RepairDenoise"
    $btnStart.Name = "RepairStart"
    $btnCancel.Name = "RepairCancel"
    $lblStatus.Name = "RepairStatus"
    $prog.Name = "RepairProgress"
    $preview.Name = "RepairPreview"
    $btnCompare.Name = "RepairCompare"
    $btnOpen.Name = "RepairOpenResult"
    $btnSaveAs.Name = "RepairSaveAs"
    $btnContinue.Name = "RepairContinue"

    $updateCounts = {
        $lblPositiveCount.Text = ("{0} 字" -f $txtPositive.Text.Length)
        $lblNegativeCount.Text = ("{0} 字" -f $txtNegative.Text.Length)
    }
    $updateBrush = {
        $lblBrushValue.Text = ("{0} px" -f $state.Brush)
        $brushPreview.Invalidate()
    }
    $updateDenoise = {
        $lblDenoiseValue.Text = ($tbDenoise.Value / 100.0).ToString("0.00")
    }
    $updateUndoState = {
        $btnUndo.Enabled = ($state.Strokes.Count -gt 0 -and -not $state.ShowResult)
        $btnRedo.Enabled = ($state.Redo.Count -gt 0 -and -not $state.ShowResult)
        $btnStart.Enabled = ($state.SourceImage -and $state.Strokes.Count -gt 0 -and -not $state.Running -and -not $state.ShowResult)
    }
    $updatePreviewLayout = {
        if (-not $preview.Image) { return }
        $aw = [Math]::Max(100, $canvas.ClientSize.Width - 4)
        $ah = [Math]::Max(100, $canvas.ClientSize.Height - 4)
        $fit = [Math]::Min($aw / $preview.Image.Width, $ah / $preview.Image.Height)
        $w = [Math]::Max(1, [int]($preview.Image.Width * $fit * $state.Zoom))
        $h = [Math]::Max(1, [int]($preview.Image.Height * $fit * $state.Zoom))
        $preview.Size = New-Object System.Drawing.Size($w, $h)
        $preview.Left = [Math]::Max(0, [int](($canvas.ClientSize.Width - $w) / 2))
        $preview.Top = [Math]::Max(0, [int](($canvas.ClientSize.Height - $h) / 2))
        $lblZoom.Text = if ([Math]::Abs($state.Zoom - 1.0) -lt 0.01) { "适应" } else { "{0}%" -f [int]($state.Zoom * 100) }
    }
    $drawStroke = {
        param($stroke)
        if (-not $state.MaskBitmap -or -not $state.DisplayBitmap -or $stroke.Points.Count -eq 0) { return }
        $mg = [System.Drawing.Graphics]::FromImage($state.MaskBitmap)
        $dg = [System.Drawing.Graphics]::FromImage($state.DisplayBitmap)
        $strokeMode = if ($stroke.Mode) { [string]$stroke.Mode } else { "paint" }
        if ($strokeMode -eq "erase") {
            $mg.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
            $mp = New-Object System.Drawing.Pen ([System.Drawing.Color]::Black, [Math]::Max(1, $stroke.Brush * 2))
            $mp.StartCap = "Round"
            $mp.EndCap = "Round"
            $mp.LineJoin = "Round"
            if ($stroke.Points.Count -eq 1) {
                $x = $stroke.Points[0].X
                $y = $stroke.Points[0].Y
                $mg.FillEllipse([System.Drawing.Brushes]::Black, $x - $stroke.Brush, $y - $stroke.Brush, $stroke.Brush * 2, $stroke.Brush * 2)
            } else {
                $mg.DrawLines($mp, $stroke.Points.ToArray())
            }
            $mp.Dispose()
            $path = New-Object System.Drawing.Drawing2D.GraphicsPath
            foreach ($point in $stroke.Points) {
                $path.AddEllipse($point.X - $stroke.Brush, $point.Y - $stroke.Brush, $stroke.Brush * 2, $stroke.Brush * 2)
            }
            $dg.SetClip($path)
            $dg.DrawImage($state.SourceImage, 0, 0, $state.SourceImage.Width, $state.SourceImage.Height)
            $dg.ResetClip()
            $path.Dispose()
        } else {
            $mp = New-Object System.Drawing.Pen ([System.Drawing.Color]::White, [Math]::Max(1, $stroke.Brush * 2))
            $mp.StartCap = "Round"
            $mp.EndCap = "Round"
            $mp.LineJoin = "Round"
            $dp = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(160, 255, 45, 45), [Math]::Max(1, $stroke.Brush * 2))
            $dp.StartCap = "Round"
            $dp.EndCap = "Round"
            $dp.LineJoin = "Round"
            if ($stroke.Points.Count -eq 1) {
                $x = $stroke.Points[0].X
                $y = $stroke.Points[0].Y
                $mg.FillEllipse([System.Drawing.Brushes]::White, $x - $stroke.Brush, $y - $stroke.Brush, $stroke.Brush * 2, $stroke.Brush * 2)
                $overlayBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(160, 255, 45, 45))
                $dg.FillEllipse($overlayBrush, $x - $stroke.Brush, $y - $stroke.Brush, $stroke.Brush * 2, $stroke.Brush * 2)
                $overlayBrush.Dispose()
            } else {
                $points = $stroke.Points.ToArray()
                $mg.DrawLines($mp, $points)
                $dg.DrawLines($dp, $points)
            }
            $mp.Dispose()
            $dp.Dispose()
        }
        $mg.Dispose()
        $dg.Dispose()
        $preview.Invalidate()
    }
    $redrawMask = {
        if (-not $state.SourceImage -or -not $state.MaskBitmap -or -not $state.DisplayBitmap) { return }
        $mg = [System.Drawing.Graphics]::FromImage($state.MaskBitmap)
        $mg.Clear([System.Drawing.Color]::Black)
        $mg.Dispose()
        $dg = [System.Drawing.Graphics]::FromImage($state.DisplayBitmap)
        $dg.DrawImage($state.SourceImage, 0, 0, $state.SourceImage.Width, $state.SourceImage.Height)
        $dg.Dispose()
        foreach ($stroke in $state.Strokes) { & $drawStroke $stroke }
        & $updateUndoState
    }
    $loadSource = {
        param($path)
        try {
            $newImage = [System.Drawing.Image]::FromFile($path)
            if ($preview.Image) { $preview.Image = $null }
            if ($state.DisplayBitmap) { $state.DisplayBitmap.Dispose() }
            if ($state.MaskBitmap) { $state.MaskBitmap.Dispose() }
            if ($state.SourceImage) { $state.SourceImage.Dispose() }
            $state.SourceImage = $newImage
            $state.SourcePath = $path
            $state.ResultPath = ""
            if ($state.ResultImage) { $state.ResultImage.Dispose(); $state.ResultImage = $null }
            $state.MaskBitmap = New-Object System.Drawing.Bitmap $newImage.Width, $newImage.Height
            $mg = [System.Drawing.Graphics]::FromImage($state.MaskBitmap)
            $mg.Clear([System.Drawing.Color]::Black)
            $mg.Dispose()
            $state.DisplayBitmap = New-Object System.Drawing.Bitmap $newImage.Width, $newImage.Height
            $dg = [System.Drawing.Graphics]::FromImage($state.DisplayBitmap)
            $dg.DrawImage($newImage, 0, 0, $newImage.Width, $newImage.Height)
            $dg.Dispose()
            $state.Strokes.Clear()
            $state.Redo.Clear()
            $state.Zoom = 1.0
            $state.ShowResult = $false
            $preview.Image = $state.DisplayBitmap
            $empty.Visible = $false
            $lblFile.Text = [System.IO.Path]::GetFileName($path)
            $lblDimensions.Text = ("{0} × {1}" -f $newImage.Width, $newImage.Height)
            $lblResultInfo.Text = ("原图：{0}" -f $path)
            $btnCompare.Enabled = $false
            $btnCompare.Text = "查看结果"
            $btnOpen.Enabled = $false
            $btnSaveAs.Enabled = $false
            $btnContinue.Enabled = $false
            $lblStatus.Text = "已加载图片，请涂抹需要修复的肢体"
            if ($thumb.Image) { $thumb.Image.Dispose() }
            $thumb.Image = [System.Drawing.Image]::FromFile($path)
            & $updatePreviewLayout
            & $updateUndoState
        } catch {
            $lblStatus.Text = "图片加载失败：" + $_.Exception.Message
        }
    }
    $clientToImage = {
        param($x, $y)
        if (-not $state.SourceImage -or -not $preview.Width -or -not $preview.Height) { return $null }
        $ix = [int]($x * $state.SourceImage.Width / $preview.Width)
        $iy = [int]($y * $state.SourceImage.Height / $preview.Height)
        if ($ix -lt 0 -or $iy -lt 0 -or $ix -ge $state.SourceImage.Width -or $iy -ge $state.SourceImage.Height) { return $null }
        return New-Object System.Drawing.PointF($ix, $iy)
    }

    $defaultImage = if ($InitialImage -and (Test-Path $InitialImage)) {
        [string]$InitialImage
    } elseif ($script:LastImage -and (Test-Path $script:LastImage)) {
        [string]$script:LastImage
    } else {
        ""
    }
    if ($defaultImage) { & $loadSource $defaultImage }

    $btnPick.Add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = "图片|*.png;*.jpg;*.jpeg;*.webp;*.bmp"
        if ($dlg.ShowDialog($f) -eq "OK") { & $loadSource $dlg.FileName }
    })
    $tbBrush.Add_Scroll({
        $state.Brush = $tbBrush.Value
        & $updateBrush
    })
    $chkEraser.Add_CheckedChanged({
        $state.EraseMode = $chkEraser.Checked
        $brushPreview.Invalidate()
        $preview.Invalidate()
    })
    $tbDenoise.Add_Scroll({ & $updateDenoise })
    $txtPositive.Add_TextChanged({ & $updateCounts })
    $txtNegative.Add_TextChanged({ & $updateCounts })
    $btnHand.Add_Click({
        $txtPositive.Text = "perfect hands, five fingers, natural finger joints, detailed knuckles and nails, realistic skin, coherent wrist anatomy"
        $txtNegative.Text = "deformed hands, extra fingers, missing fingers, fused fingers, six fingers, blurry, low quality"
    })
    $btnFoot.Add_Click({
        $txtPositive.Text = "perfect feet, five toes, natural toe joints, detailed toenails, realistic skin, coherent ankle anatomy"
        $txtNegative.Text = "deformed feet, extra toes, missing toes, fused toes, six toes, blurry, low quality"
    })
    $btnLight.Add_Click({ $tbDenoise.Value = 40; & $updateDenoise })
    $btnStandard.Add_Click({ $tbDenoise.Value = 60; & $updateDenoise })
    $btnStrong.Add_Click({ $tbDenoise.Value = 75; & $updateDenoise })
    $preview.Add_MouseDown({
        if ($state.ShowResult) { return }
        $pt = & $clientToImage $_.X $_.Y
        if (-not $pt) { return }
        $points = New-Object 'System.Collections.Generic.List[System.Drawing.PointF]'
        [void]$points.Add($pt)
        $state.CurrentStroke = [pscustomobject]@{
            Brush = $state.Brush
            Points = $points
            Mode = if ($state.EraseMode) { "erase" } else { "paint" }
        }
        [void]$state.Strokes.Add($state.CurrentStroke)
        $state.Redo.Clear()
        $state.Drawing = $true
        & $drawStroke $state.CurrentStroke
        & $updateUndoState
    })
    $preview.Add_MouseMove({
        $state.Pointer = New-Object System.Drawing.Point($_.X, $_.Y)
        $state.MouseInside = $true
        $preview.Invalidate()
        if (-not $state.Drawing -or -not $state.CurrentStroke) { return }
        $pt = & $clientToImage $_.X $_.Y
        if (-not $pt) { return }
        $last = $state.CurrentStroke.Points[$state.CurrentStroke.Points.Count - 1]
        if ([Math]::Abs($pt.X - $last.X) -lt 0.5 -and [Math]::Abs($pt.Y - $last.Y) -lt 0.5) { return }
        $tinyPoints = New-Object 'System.Collections.Generic.List[System.Drawing.PointF]'
        [void]$tinyPoints.Add($last)
        [void]$tinyPoints.Add($pt)
        $tinyStroke = [pscustomobject]@{
            Brush = $state.CurrentStroke.Brush
            Points = $tinyPoints
            Mode = $state.CurrentStroke.Mode
        }
        [void]$state.CurrentStroke.Points.Add($pt)
        & $drawStroke $tinyStroke
    })
    $preview.Add_MouseUp({ $state.Drawing = $false; $state.CurrentStroke = $null })
    $preview.Add_MouseEnter({ $state.MouseInside = $true; $preview.Invalidate() })
    $preview.Add_MouseLeave({ $state.MouseInside = $false; $preview.Invalidate() })
    $preview.Add_Paint({
        if (-not $state.MouseInside -or -not $state.Pointer -or -not $state.SourceImage -or $state.ShowResult -or -not $preview.Visible) { return }
        $scale = $preview.Width / [double]$state.SourceImage.Width
        $radius = [Math]::Max(1.0, [double]$state.Brush * $scale)
        $color = if ($state.EraseMode) { [System.Drawing.Color]::FromArgb(235, 45, 120, 235) } else { [System.Drawing.Color]::FromArgb(235, 255, 55, 55) }
        $pen = New-Object System.Drawing.Pen $color, 1.5
        $e = $_.Graphics
        $e.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $e.DrawEllipse($pen, $state.Pointer.X - $radius, $state.Pointer.Y - $radius, $radius * 2, $radius * 2)
        $pen.Dispose()
    })
    $btnUndo.Add_Click({
        if ($state.Strokes.Count -eq 0 -or $state.ShowResult) { return }
        $last = $state.Strokes[$state.Strokes.Count - 1]
        $state.Strokes.RemoveAt($state.Strokes.Count - 1)
        $state.Redo.Push($last)
        & $redrawMask
    })
    $btnRedo.Add_Click({
        if ($state.Redo.Count -eq 0 -or $state.ShowResult) { return }
        $stroke = $state.Redo.Pop()
        [void]$state.Strokes.Add($stroke)
        & $redrawMask
    })
    $btnClearMask.Add_Click({
        $state.Strokes.Clear()
        $state.Redo.Clear()
        & $redrawMask
    })
    $canvas.Add_SizeChanged({ & $updatePreviewLayout })
    $btnZoomOut.Add_Click({ $state.Zoom = [Math]::Max(0.25, $state.Zoom - 0.25); & $updatePreviewLayout })
    $btnZoomIn.Add_Click({ $state.Zoom = [Math]::Min(3.0, $state.Zoom + 0.25); & $updatePreviewLayout })
    $btnFit.Add_Click({ $state.Zoom = 1.0; & $updatePreviewLayout })
    $btnCompare.Add_Click({
        if (-not $state.ResultPath) { return }
        $state.ShowResult = -not $state.ShowResult
        if ($state.ShowResult) {
            if (-not $state.ResultImage) { $state.ResultImage = [System.Drawing.Image]::FromFile($state.ResultPath) }
            $preview.Image = $state.ResultImage
            $btnCompare.Text = "查看原图"
            $lblResultInfo.Text = "结果：" + $state.ResultPath
        } else {
            $preview.Image = $state.DisplayBitmap
            $btnCompare.Text = "查看结果"
            $lblResultInfo.Text = "原图：" + $state.SourcePath
        }
        & $updatePreviewLayout
        & $updateUndoState
    })
    $btnOpen.Add_Click({ if ($state.ResultPath -and (Test-Path $state.ResultPath)) { Start-Process $state.ResultPath } })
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
    $btnContinue.Add_Click({
        if (-not $state.ResultPath -or -not (Test-Path $state.ResultPath)) { return }
        $path = $state.ResultPath
        & $loadSource $path
        $state.ResultPath = $path
        $lblStatus.Text = "已加载修复结果，可以继续涂抹修复"
    })

    $startRepair = {
        if ($state.Running) { return }
        if (-not $state.SourceImage -or -not $state.SourcePath) {
            $lblStatus.Text = "请先选择图片"
            return
        }
        if ($state.Strokes.Count -eq 0) {
            $lblStatus.Text = "请先在图片上涂抹需要修复的肢体"
            return
        }
        $state.Running = $true
        $btnStart.Enabled = $false
        $btnCancel.Enabled = $true
        $prog.Visible = $true
        $prog.Style = "Marquee"
        $lblStatus.Text = "检查 ComfyUI 服务..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            if (-not (Ensure-Server)) { throw "ComfyUI 启动失败" }
            $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
            $srcName = "repairui_src_$stamp" + [System.IO.Path]::GetExtension($state.SourcePath)
            $maskName = "repairui_mask_$stamp.png"
            Copy-Item $state.SourcePath (Join-Path $script:ComfyInput $srcName) -Force
            $featherRadius = [int]$numFeather.Value
            if ($featherRadius -gt 0) {
                $maskToSave = New-Object System.Drawing.Bitmap $state.MaskBitmap.Width, $state.MaskBitmap.Height, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
                $maskGraphics = [System.Drawing.Graphics]::FromImage($maskToSave)
                $maskGraphics.DrawImage($state.MaskBitmap, 0, 0, $state.MaskBitmap.Width, $state.MaskBitmap.Height)
                $maskGraphics.Dispose()
                try {
                    [ImageGen.MaskTools]::Feather($maskToSave, $featherRadius)
                    $maskToSave.Save((Join-Path $script:ComfyInput $maskName), [System.Drawing.Imaging.ImageFormat]::Png)
                } finally {
                    $maskToSave.Dispose()
                }
            } else {
                $state.MaskBitmap.Save((Join-Path $script:ComfyInput $maskName), [System.Drawing.Imaging.ImageFormat]::Png)
            }
            $workflow = @{
                "1" = @{ class_type = "CheckpointLoaderSimple"; inputs = @{ ckpt_name = $script:Checkpoint } }
                "2" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $txtPositive.Text; clip = @("1", 1) } }
                "3" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $txtNegative.Text; clip = @("1", 1) } }
                "4" = @{ class_type = "LoadImage"; inputs = @{ image = $srcName } }
                "5" = @{ class_type = "LoadImageMask"; inputs = @{ image = $maskName; channel = "red" } }
                "6" = @{ class_type = "VAEEncode"; inputs = @{ pixels = @("4", 0); vae = @("1", 2) } }
                "10" = @{ class_type = "SetLatentNoiseMask"; inputs = @{ samples = @("6", 0); mask = @("5", 0) } }
                "7" = @{ class_type = "KSampler"; inputs = @{ seed = (Get-Random -Minimum 1 -Maximum 2147483000); steps = 25; cfg = 6.5; sampler_name = "dpmpp_2m"; scheduler = "karras"; denoise = ([double]$tbDenoise.Value / 100.0); model = @("1", 0); positive = @("2", 0); negative = @("3", 0); latent_image = @("10", 0) } }
                "8" = @{ class_type = "VAEDecode"; inputs = @{ samples = @("7", 0); vae = @("1", 2) } }
                "9" = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "repairui"; images = @("8", 0) } }
            }
            $json = @{ prompt = $workflow; client_id = "repair-ui" } | ConvertTo-Json -Depth 30
            $phase = Join-Path $script:TempDir "repairui_phase.txt"
            [System.IO.File]::WriteAllText($phase, "准备中", [System.Text.Encoding]::UTF8)
            $state.StartTime = Get-Date
            $state.Worker = [powershell]::Create()
            $null = $state.Worker.AddScript($script:WorkerCode)
            $null = $state.Worker.AddArgument($script:Base)
            $null = $state.Worker.AddArgument(@($json))
            $null = $state.Worker.AddArgument("9")
            $null = $state.Worker.AddArgument($script:OutDir)
            $null = $state.Worker.AddArgument("repairui")
            $null = $state.Worker.AddArgument($phase)
            $state.Handle = $state.Worker.BeginInvoke()
            $state.Timer.Start()
            $lblStatus.Text = "已提交，正在修复..."
        } catch {
            $state.Running = $false
            $prog.Visible = $false
            $btnCancel.Enabled = $false
            $lblStatus.Text = "修复失败：" + $_.Exception.Message
            & $updateUndoState
        }
    }

    $state.Timer = New-Object System.Windows.Forms.Timer
    $state.Timer.Interval = 500
    $state.Timer.Add_Tick({
        if (-not $state.Worker) { $state.Timer.Stop(); return }
        $workerState = $state.Worker.InvocationStateInfo.State
        if ($workerState -eq "Running") {
            $elapsed = [math]::Round(((Get-Date) - $state.StartTime).TotalSeconds)
            try {
                $phase = Join-Path $script:TempDir "repairui_phase.txt"
                if (Test-Path $phase) {
                    $raw = (Get-Content $phase -Raw -ErrorAction SilentlyContinue).Trim()
                    $parts = @($raw -split '\|')
                    if ($parts.Count -ge 3 -and $parts[0] -eq "生成中") {
                        $value = [int]$parts[1]
                        $maximum = [int]$parts[2]
                        if ($maximum -gt 0) {
                            $prog.Style = "Continuous"
                            $prog.Value = [math]::Min(99, [int](100 * $value / $maximum))
                            $lblStatus.Text = "修复中 $value/$maximum，已用 $elapsed 秒"
                        }
                    } else {
                        $label = if ($parts.Count -ge 2 -and $parts[0] -eq "阶段") { $parts[1] } else { $parts[0] }
                        $prog.Style = "Marquee"
                        $lblStatus.Text = "$label，已用 $elapsed 秒"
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
                if ($paths.Count -eq 0) { throw "没有返回修复结果" }
                $path = [string]$paths[$paths.Count - 1]
                if (Test-BlackImage $path) { throw "修复结果为空或全黑" }
                $state.ResultPath = $path
                if ($state.ResultImage) { $state.ResultImage.Dispose() }
                $state.ResultImage = [System.Drawing.Image]::FromFile($path)
                $state.ShowResult = $true
                $preview.Image = $state.ResultImage
                $btnCompare.Text = "查看原图"
                $btnCompare.Enabled = $true
                $btnOpen.Enabled = $true
                $btnSaveAs.Enabled = $true
                $btnContinue.Enabled = $true
                $lblResultInfo.Text = ("结果：{0} × {1}  ·  {2}" -f $state.ResultImage.Width, $state.ResultImage.Height, $path)
                $lblStatus.Text = "修复完成"
                & $updatePreviewLayout
            } catch {
                $lblStatus.Text = "修复失败：" + $_.Exception.Message
            }
        } else {
            $err = ($state.Worker.Streams.Error | Select-Object -First 1)
            $lblStatus.Text = "修复失败：" + $(if ($err) { $err.ToString() } else { "后台任务失败" })
        }
        $state.Worker.Dispose()
        $state.Worker = $null
        $state.Handle = $null
        $state.Running = $false
        $btnCancel.Enabled = $false
        & $updateUndoState
    })

    $btnStart.Add_Click({ & $startRepair })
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
        & $updateUndoState
    })
    $f.Add_KeyDown({
        if ($_.Control -and $_.KeyCode -eq [System.Windows.Forms.Keys]::Z) {
            if ($_.Shift) { $btnRedo.PerformClick() } else { $btnUndo.PerformClick() }
            $_.SuppressKeyPress = $true
        } elseif ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
            $f.Close()
            $_.SuppressKeyPress = $true
        }
    })
    $f.Add_FormClosing({
        param($sender, $eventArgs)
        if ($state.Running) {
            $answer = [System.Windows.Forms.MessageBox]::Show("修复仍在进行，确定停止并关闭吗？", "正在修复", "YesNo")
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
            [Math]::Min(1200, $work.Width - 40),
            [Math]::Min(780, $work.Height - 40)
        )
        $f.Location = New-Object System.Drawing.Point(
            [int]($work.Left + ($work.Width - $f.Width) / 2),
            [int]($work.Top + ($work.Height - $f.Height) / 2)
        )
        $scroll.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
    })

    $resizeCards = {
        $cardWidth = [Math]::Max(360, $left.ClientSize.Width - 50)
        foreach ($card in @($imageCard, $maskCard, $promptCard, $paramCard)) { $card.Width = $cardWidth }
        $actionCard.Width = [Math]::Max(360, $left.ClientSize.Width - 46)
        $stack.Width = [Math]::Max(370, $left.ClientSize.Width - 34)
    }
    $left.Add_SizeChanged($resizeCards)
    & $updateCounts
    & $updateBrush
    & $updateDenoise
    & $updateUndoState

    if ($form -and $form.Visible) { [void]$f.ShowDialog($form) } else { [void]$f.ShowDialog() }
}
