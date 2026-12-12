function Get-GenerationHistory($config) {
    if (-not (Test-Path $config.HistoryFile)) { return @() }
    try {
        $raw = @(Get-Content $config.HistoryFile -Raw -Encoding UTF8 | ConvertFrom-Json)
        $result = New-Object System.Collections.ArrayList
        foreach ($item in $raw) { Expand-GenerationHistoryItem $item $result }
        return $result.ToArray()
    } catch { return @() }
}

function Expand-GenerationHistoryItem($item, $target) {
    if ($null -eq $item) { return }
    if ($item -is [System.Array]) {
        foreach ($child in $item) { Expand-GenerationHistoryItem $child $target }
        return
    }
    $propertyNames = @($item.PSObject.Properties.Name)
    if ($propertyNames -contains "value" -and $propertyNames -notcontains "id") {
        Expand-GenerationHistoryItem $item.value $target
        return
    }
    if ($propertyNames -contains "id") { [void]$target.Add($item) }
}

function Add-GenerationHistory($config, $state) {
    try {
        $items = @(Get-GenerationHistory $config)
        $entry = [ordered]@{
            id = $state.Id
            time = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            mode = $state.ModeLabel
            prompt = $state.Prompt
            negative = $state.Negative
            width = $state.Width
            height = $state.Height
            steps = $state.Steps
            cfg = $state.Cfg
            seed = $state.Seed
            reference = $state.Reference
            face = $state.Face
            pose = $state.Pose
            twoStage = $state.TwoStage
            postStages = @($state.PostStages)
            baseImage = $state.BaseImage
            path = $state.FinalImage
            status = $state.Status
            error = $state.Error
        }
        $result = @($entry) + @($items | Select-Object -First 199)
        New-Item -ItemType Directory -Force -Path $config.TempDir | Out-Null
        ConvertTo-Json -InputObject ([object[]]$result) -Depth 6 | Set-Content $config.HistoryFile -Encoding UTF8
    } catch {}
}

function Show-GenerationHistoryForm($config) {
    $items = @(Get-GenerationHistory $config)
    $form = New-Object System.Windows.Forms.Form
    $form.Text = "生成历史"
    $form.Size = New-Object System.Drawing.Size(1050, 720)
    $form.MinimumSize = New-Object System.Drawing.Size(850, 560)
    $form.StartPosition = "CenterParent"
    $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $form.BackColor = [System.Drawing.Color]::FromArgb(243, 245, 248)
    $root = New-Object System.Windows.Forms.TableLayoutPanel
    $root.Dock = "Fill"
    $root.Padding = New-Object System.Windows.Forms.Padding(10)
    $root.ColumnCount = 2
    $root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 46))) | Out-Null
    $root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 54))) | Out-Null
    $form.Controls.Add($root)
    $list = New-Object System.Windows.Forms.ListView
    $list.Dock = "Fill"
    $list.View = "Details"
    $list.FullRowSelect = $true
    $list.MultiSelect = $false
    $list.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
    [void]$list.Columns.Add("时间", 135)
    [void]$list.Columns.Add("模式", 110)
    [void]$list.Columns.Add("种子", 95)
    [void]$list.Columns.Add("状态", 80)
    $root.Controls.Add($list, 0, 0)
    $right = New-Object System.Windows.Forms.TableLayoutPanel
    $right.Dock = "Fill"
    $right.RowCount = 3
    $right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 65))) | Out-Null
    $right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 35))) | Out-Null
    $right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 42))) | Out-Null
    $root.Controls.Add($right, 1, 0)
    $preview = New-Object System.Windows.Forms.PictureBox
    $preview.Dock = "Fill"
    $preview.SizeMode = "Zoom"
    $preview.BackColor = [System.Drawing.Color]::FromArgb(28, 30, 34)
    $right.Controls.Add($preview, 0, 0)
    $details = New-Object System.Windows.Forms.TextBox
    $details.Dock = "Fill"
    $details.Multiline = $true
    $details.ReadOnly = $true
    $details.ScrollBars = "Vertical"
    $right.Controls.Add($details, 0, 1)
    $actions = New-Object System.Windows.Forms.FlowLayoutPanel
    $actions.Dock = "Fill"
    $actions.FlowDirection = "RightToLeft"
    $btnOpen = New-Object System.Windows.Forms.Button
    $btnOpen.Text = "打开图片"
    $btnOpen.Size = New-Object System.Drawing.Size(86, 32)
    $btnLocate = New-Object System.Windows.Forms.Button
    $btnLocate.Text = "所在目录"
    $btnLocate.Size = New-Object System.Drawing.Size(86, 32)
    $btnLogs = New-Object System.Windows.Forms.Button
    $btnLogs.Text = "打开日志"
    $btnLogs.Size = New-Object System.Drawing.Size(86, 32)
    $actions.Controls.AddRange(@($btnOpen, $btnLocate, $btnLogs))
    $right.Controls.Add($actions, 0, 2)
    foreach ($item in $items) {
        $row = New-Object System.Windows.Forms.ListViewItem([string]$item.time)
        [void]$row.SubItems.Add([string]$item.mode)
        [void]$row.SubItems.Add([string]$item.seed)
        [void]$row.SubItems.Add([string]$item.status)
        $row.Tag = $item
        [void]$list.Items.Add($row)
    }
    $selected = $null
    $list.Add_SelectedIndexChanged({
        if ($list.SelectedItems.Count -eq 0) { return }
        $selected = $list.SelectedItems[0].Tag
        if ($preview.Image) { $preview.Image.Dispose(); $preview.Image = $null }
        if ($selected.path -and (Test-Path $selected.path)) {
            try { $preview.Image = [System.Drawing.Image]::FromFile($selected.path) } catch {}
        }
        $details.Text = @(
            "模式：$($selected.mode)"
            "时间：$($selected.time)"
            "尺寸：$($selected.width)×$($selected.height)"
            "步数 / CFG：$($selected.steps) / $($selected.cfg)"
            "种子：$($selected.seed)"
            "后期：$(@($selected.postStages) -join ' → ')"
            "图片：$($selected.path)"
            "提示词：$($selected.prompt)"
            "反向：$($selected.negative)"
            if ($selected.error) { "错误：$($selected.error)" }
        ) -join "`r`n"
    })
    $btnOpen.Add_Click({ if ($selected -and $selected.path -and (Test-Path $selected.path)) { Start-Process $selected.path } })
    $btnLocate.Add_Click({ if ($selected -and $selected.path -and (Test-Path $selected.path)) { Start-Process explorer.exe (Split-Path -Parent $selected.path) } })
    $btnLogs.Add_Click({ $log = Join-Path $config.TempDir "comfyui-server.err.log"; if (Test-Path $log) { Start-Process notepad.exe $log } })
    if ($list.Items.Count -gt 0) { $list.Items[0].Selected = $true; $list.Items[0].Focused = $true }
    $owner = Get-Variable -Name form -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($owner -and $owner.Visible) { [void]$form.ShowDialog($owner) } else { [void]$form.ShowDialog() }
    if ($preview.Image) { $preview.Image.Dispose() }
}
