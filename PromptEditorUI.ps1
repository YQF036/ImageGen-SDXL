function Show-TextEditorModern($title, $text) {
    $customFile = Join-Path $script:TempDir "custom_templates.json"
    $customCats = [ordered]@{}
    $hiddenCats = @{}
    $hiddenTemplates = @{}
    if (Test-Path $customFile) {
        try {
            $store = Get-Content $customFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($store.PSObject.Properties.Name -contains "categories") {
                foreach ($cat in $store.categories.PSObject.Properties) {
                    $inner = [ordered]@{}
                    foreach ($tpl in $cat.Value.PSObject.Properties) { $inner[$tpl.Name] = [string]$tpl.Value }
                    $customCats[$cat.Name] = $inner
                }
            }
            if ($store.PSObject.Properties.Name -contains "hidden") {
                foreach ($cat in $store.hidden.PSObject.Properties) {
                    $inner = @{}
                    foreach ($name in @($cat.Value)) { $inner[[string]$name] = $true }
                    $hiddenTemplates[$cat.Name] = $inner
                }
            }
            if ($store.PSObject.Properties.Name -contains "hiddenCats") {
                foreach ($cat in @($store.hiddenCats)) { $hiddenCats[[string]$cat] = $true }
            }
        } catch {}
    }

    $f = New-Object System.Windows.Forms.Form
    $f.Text = $title
    $f.Size = New-Object System.Drawing.Size(1320, 820)
    $f.MinimumSize = New-Object System.Drawing.Size(1000, 680)
    $f.StartPosition = "CenterParent"
    $f.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $f.BackColor = [System.Drawing.Color]::FromArgb(243, 245, 248)
    $f.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
    $f.KeyPreview = $true

    $root = New-Object System.Windows.Forms.TableLayoutPanel
    $root.Dock = "Fill"
    $root.Padding = New-Object System.Windows.Forms.Padding(10)
    $root.ColumnCount = 1
    $root.RowCount = 3
    $root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 42))) | Out-Null
    $root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 112))) | Out-Null
    $f.Controls.Add($root)

    $top = New-Object System.Windows.Forms.TableLayoutPanel
    $top.Dock = "Fill"
    $top.ColumnCount = 4
    $top.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 270))) | Out-Null
    $top.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 46))) | Out-Null
    $top.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $top.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 80))) | Out-Null
    $lblStats = New-Object System.Windows.Forms.Label
    $lblStats.Text = "0 字 · 0 短语 · 0 模板"
    $lblStats.Dock = "Fill"
    $lblStats.TextAlign = "MiddleLeft"
    $lblStats.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9, [System.Drawing.FontStyle]::Bold)
    $top.Controls.Add($lblStats, 0, 0)
    $lblSearch = New-Object System.Windows.Forms.Label
    $lblSearch.Text = "搜索"
    $lblSearch.Dock = "Fill"
    $lblSearch.TextAlign = "MiddleLeft"
    $top.Controls.Add($lblSearch, 1, 0)
    $txtSearch = New-Object System.Windows.Forms.TextBox
    $txtSearch.Dock = "Fill"
    $txtSearch.Margin = New-Object System.Windows.Forms.Padding(4, 6, 6, 6)
    $top.Controls.Add($txtSearch, 2, 0)
    $btnClearSearch = New-Object System.Windows.Forms.Button
    $btnClearSearch.Text = "清除"
    $btnClearSearch.Dock = "Fill"
    $btnClearSearch.Margin = New-Object System.Windows.Forms.Padding(0, 5, 0, 5)
    $top.Controls.Add($btnClearSearch, 3, 0)
    $root.Controls.Add($top, 0, 0)

    $main = New-Object System.Windows.Forms.TableLayoutPanel
    $main.Dock = "Fill"
    $main.ColumnCount = 2
    $main.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 58))) | Out-Null
    $main.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 42))) | Out-Null
    $main.RowCount = 1
    $root.Controls.Add($main, 0, 1)

    $editorPanel = New-Object System.Windows.Forms.Panel
    $editorPanel.Dock = "Fill"
    $editorPanel.BackColor = [System.Drawing.Color]::White
    $editorPanel.BorderStyle = "FixedSingle"
    $editorPanel.Padding = New-Object System.Windows.Forms.Padding(10)
    $editorPanel.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
    $lblEditor = New-Object System.Windows.Forms.Label
    $lblEditor.Text = "提示词内容"
    $lblEditor.Dock = "Top"
    $lblEditor.Height = 28
    $lblEditor.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $editorPanel.Controls.Add($lblEditor)
    $editor = New-Object System.Windows.Forms.RichTextBox
    $editor.Dock = "Fill"
    $editor.BorderStyle = "None"
    $editor.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 11)
    $editor.AcceptsTab = $false
    $editor.HideSelection = $false
    $editor.DetectUrls = $false
    $editorPanel.Controls.Add($editor)
    $editor.BringToFront()
    $main.Controls.Add($editorPanel, 0, 0)

    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Dock = "Fill"
    $tabs.Margin = New-Object System.Windows.Forms.Padding(0)
    $main.Controls.Add($tabs, 1, 0)

    $phrasePage = New-Object System.Windows.Forms.TabPage
    $phrasePage.Text = "短语"
    $phrasePage.BackColor = [System.Drawing.Color]::White
    $phrasePage.Padding = New-Object System.Windows.Forms.Padding(8)
    $tabs.TabPages.Add($phrasePage)
    $lstPhrases = New-Object System.Windows.Forms.ListView
    $lstPhrases.Dock = "Fill"
    $lstPhrases.View = "Details"
    $lstPhrases.FullRowSelect = $true
    $lstPhrases.MultiSelect = $true
    $lstPhrases.HideSelection = $false
    $lstPhrases.BorderStyle = "FixedSingle"
    [void]$lstPhrases.Columns.Add("短语", 360)
    [void]$lstPhrases.Columns.Add("权重", 80)
    $phrasePage.Controls.Add($lstPhrases)

    $templatePage = New-Object System.Windows.Forms.TabPage
    $templatePage.Text = "模板"
    $templatePage.BackColor = [System.Drawing.Color]::White
    $templatePage.Padding = New-Object System.Windows.Forms.Padding(8)
    $tabs.TabPages.Add($templatePage)
    $templateLayout = New-Object System.Windows.Forms.TableLayoutPanel
    $templateLayout.Dock = "Fill"
    $templateLayout.ColumnCount = 1
    $templateLayout.RowCount = 2
    $templateLayout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 38))) | Out-Null
    $templateLayout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $templatePage.Controls.Add($templateLayout)
    $templateTools = New-Object System.Windows.Forms.TableLayoutPanel
    $templateTools.Dock = "Fill"
    $templateTools.ColumnCount = 3
    $templateTools.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 220))) | Out-Null
    $templateTools.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $templateTools.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 60))) | Out-Null
    $cmbCategory = New-Object System.Windows.Forms.ComboBox
    $cmbCategory.DropDownStyle = "DropDownList"
    $cmbCategory.Dock = "Fill"
    $cmbCategory.Margin = New-Object System.Windows.Forms.Padding(0, 4, 6, 4)
    $templateTools.Controls.Add($cmbCategory, 0, 0)
    $chkAutoMatch = New-Object System.Windows.Forms.CheckBox
    $chkAutoMatch.Text = "仅匹配当前提示词"
    $chkAutoMatch.Checked = $true
    $chkAutoMatch.Dock = "Fill"
    $templateTools.Controls.Add($chkAutoMatch, 1, 0)
    $lblMatchCount = New-Object System.Windows.Forms.Label
    $lblMatchCount.Dock = "Fill"
    $lblMatchCount.TextAlign = "MiddleRight"
    $templateTools.Controls.Add($lblMatchCount, 2, 0)
    $templateLayout.Controls.Add($templateTools, 0, 0)
    $templateBody = New-Object System.Windows.Forms.TableLayoutPanel
    $templateBody.Dock = "Fill"
    $templateBody.RowCount = 3
    $templateBody.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 48))) | Out-Null
    $templateBody.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 52))) | Out-Null
    $templateBody.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 40))) | Out-Null
    $templateLayout.Controls.Add($templateBody, 0, 1)
    $lstTemplates = New-Object System.Windows.Forms.ListView
    $lstTemplates.Dock = "Fill"
    $lstTemplates.View = "Details"
    $lstTemplates.FullRowSelect = $true
    $lstTemplates.HideSelection = $false
    $lstTemplates.BorderStyle = "FixedSingle"
    [void]$lstTemplates.Columns.Add("模板", 140)
    [void]$lstTemplates.Columns.Add("分类", 90)
    [void]$lstTemplates.Columns.Add("类型", 60)
    $templateBody.Controls.Add($lstTemplates, 0, 0)
    $txtTemplatePreview = New-Object System.Windows.Forms.RichTextBox
    $txtTemplatePreview.Dock = "Fill"
    $txtTemplatePreview.ReadOnly = $true
    $txtTemplatePreview.BorderStyle = "FixedSingle"
    $txtTemplatePreview.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 6)
    $templateBody.Controls.Add($txtTemplatePreview, 0, 1)
    $templateActions = New-Object System.Windows.Forms.FlowLayoutPanel
    $templateActions.Dock = "Fill"
    $templateActions.FlowDirection = "LeftToRight"
    $btnSelectRelated = New-Object System.Windows.Forms.Button
    $btnSelectRelated.Text = "选中关联短语"
    $btnSelectRelated.Size = New-Object System.Drawing.Size(116, 32)
    $btnInsertTemplate = New-Object System.Windows.Forms.Button
    $btnInsertTemplate.Text = "插入模板"
    $btnInsertTemplate.Size = New-Object System.Drawing.Size(90, 32)
    $templateActions.Controls.AddRange(@($btnSelectRelated, $btnInsertTemplate))
    $templateBody.Controls.Add($templateActions, 0, 2)

    $bottom = New-Object System.Windows.Forms.TableLayoutPanel
    $bottom.Dock = "Fill"
    $bottom.ColumnCount = 2
    $bottom.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $bottom.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 220))) | Out-Null
    $root.Controls.Add($bottom, 0, 2)

    $actionArea = New-Object System.Windows.Forms.TableLayoutPanel
    $actionArea.Dock = "Fill"
    $actionArea.RowCount = 2
    $actionArea.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 76))) | Out-Null
    $actionArea.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $bottom.Controls.Add($actionArea, 0, 0)
    $editFlow = New-Object System.Windows.Forms.FlowLayoutPanel
    $editFlow.Dock = "Fill"
    $editFlow.WrapContents = $true
    $editFlow.FlowDirection = "LeftToRight"
    $editFlow.Padding = New-Object System.Windows.Forms.Padding(0, 4, 0, 0)
    $lblWeight = New-Object System.Windows.Forms.Label
    $lblWeight.Text = "权重"
    $lblWeight.Size = New-Object System.Drawing.Size(42, 30)
    $lblWeight.TextAlign = "MiddleLeft"
    $numWeight = New-Object System.Windows.Forms.NumericUpDown
    $numWeight.Minimum = 0.5
    $numWeight.Maximum = 1.6
    $numWeight.Increment = 0.1
    $numWeight.Value = 1.0
    $numWeight.DecimalPlaces = 1
    $numWeight.Size = New-Object System.Drawing.Size(64, 28)
    $btnApplyWeight = New-Object System.Windows.Forms.Button
    $btnApplyWeight.Text = "应用权重"
    $btnApplyWeight.Size = New-Object System.Drawing.Size(82, 32)
    $btnStrong = New-Object System.Windows.Forms.Button
    $btnStrong.Text = "强化 +"
    $btnStrong.Size = New-Object System.Drawing.Size(76, 32)
    $btnWeak = New-Object System.Windows.Forms.Button
    $btnWeak.Text = "弱化 −"
    $btnWeak.Size = New-Object System.Drawing.Size(76, 32)
    $btnDelete = New-Object System.Windows.Forms.Button
    $btnDelete.Text = "删除选中"
    $btnDelete.Size = New-Object System.Drawing.Size(84, 32)
    $btnUndo = New-Object System.Windows.Forms.Button
    $btnUndo.Text = "撤销"
    $btnUndo.Size = New-Object System.Drawing.Size(66, 32)
    $btnRedo = New-Object System.Windows.Forms.Button
    $btnRedo.Text = "重做"
    $btnRedo.Size = New-Object System.Drawing.Size(66, 32)
    $btnDedup = New-Object System.Windows.Forms.Button
    $btnDedup.Text = "去重"
    $btnDedup.Size = New-Object System.Drawing.Size(62, 32)
    $btnCopy = New-Object System.Windows.Forms.Button
    $btnCopy.Text = "复制全部"
    $btnCopy.Size = New-Object System.Drawing.Size(82, 32)
    $btnClear = New-Object System.Windows.Forms.Button
    $btnClear.Text = "清空"
    $btnClear.Size = New-Object System.Drawing.Size(62, 32)
    $editFlow.Controls.AddRange(@($lblWeight, $numWeight, $btnApplyWeight, $btnStrong, $btnWeak, $btnDelete, $btnUndo, $btnRedo, $btnDedup, $btnCopy, $btnClear))
    $actionArea.Controls.Add($editFlow, 0, 0)
    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.Text = "选中短语或多选列表后可调整权重；Ctrl+Z / Ctrl+Y 撤销重做"
    $lblStatus.Dock = "Fill"
    $lblStatus.TextAlign = "MiddleLeft"
    $lblStatus.ForeColor = [System.Drawing.Color]::FromArgb(85, 90, 100)
    $actionArea.Controls.Add($lblStatus, 0, 1)

    $confirmFlow = New-Object System.Windows.Forms.FlowLayoutPanel
    $confirmFlow.Dock = "Fill"
    $confirmFlow.FlowDirection = "RightToLeft"
    $confirmFlow.WrapContents = $false
    $confirmFlow.Padding = New-Object System.Windows.Forms.Padding(0, 6, 0, 0)
    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = "确定"
    $btnOk.Size = New-Object System.Drawing.Size(94, 36)
    $btnOk.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = "取消"
    $btnCancel.Size = New-Object System.Drawing.Size(94, 36)
    $confirmFlow.Controls.AddRange(@($btnOk, $btnCancel))
    $bottom.Controls.Add($confirmFlow, 1, 0)

    $txtSearch.Name = "EditorSearch"
    $tabs.Name = "EditorTabs"
    $editor.Name = "EditorText"
    $lstPhrases.Name = "EditorPhrases"
    $lstTemplates.Name = "EditorTemplates"
    $cmbCategory.Name = "EditorCategory"
    $chkAutoMatch.Name = "EditorAutoMatch"
    $txtTemplatePreview.Name = "EditorTemplatePreview"
    $numWeight.Name = "EditorWeight"
    $btnStrong.Name = "EditorStrong"
    $btnWeak.Name = "EditorWeak"
    $btnDelete.Name = "EditorDelete"
    $btnUndo.Name = "EditorUndo"
    $btnRedo.Name = "EditorRedo"
    $btnDedup.Name = "EditorDedup"
    $btnCopy.Name = "EditorCopy"
    $btnClear.Name = "EditorClear"
    $btnSelectRelated.Name = "EditorSelectRelated"
    $btnInsertTemplate.Name = "EditorInsertTemplate"
    $btnOk.Name = "EditorOK"
    $btnCancel.Name = "EditorCancel"

    $state = [pscustomobject]@{
        Suppress = $true
        LastText = [string]$text
        Undo = New-Object System.Collections.Stack
        Redo = New-Object System.Collections.Stack
        SelectedTemplateText = ""
        PhraseItems = New-Object System.Collections.ArrayList
        TemplateItems = New-Object System.Collections.ArrayList
    }
    $editor.Text = [string]$text

    $parsePhrase = {
        param($raw)
        $value = ([string]$raw).Trim()
        $weight = 1.0
        $inner = $value
        if ($value -match '^\((.+):([0-9]*\.?[0-9]+)\)$') {
            $inner = $Matches[1].Trim()
            [void][double]::TryParse($Matches[2], [ref]$weight)
        }
        return [pscustomobject]@{Text=$inner;Weight=$weight;Raw=$value}
    }
    $getMatches = {
        $items = New-Object System.Collections.ArrayList
        foreach ($match in [regex]::Matches($editor.Text, '[^,，、;；\r\n]+')) {
            $raw = $match.Value
            $trimmed = $raw.Trim()
            if (-not $trimmed) { continue }
            $lead = $raw.Length - $raw.TrimStart().Length
            $parsed = & $parsePhrase $trimmed
            [void]$items.Add([pscustomobject]@{
                Start = $match.Index + $lead
                Length = $trimmed.Length
                Text = $parsed.Text
                Weight = [double]$parsed.Weight
            })
        }
        return ,$items
    }
    $allTemplates = {
        $items = New-Object System.Collections.ArrayList
        foreach ($cat in $script:PromptTemplates.Keys) {
            if ($hiddenCats.ContainsKey($cat)) { continue }
            foreach ($name in $script:PromptTemplates[$cat].Keys) {
                if ($hiddenTemplates.ContainsKey($cat) -and $hiddenTemplates[$cat].ContainsKey($name)) { continue }
                $content = if ($customCats.Contains($cat) -and $customCats[$cat].Contains($name)) { [string]$customCats[$cat][$name] } else { [string]$script:PromptTemplates[$cat][$name] }
                $type = if ($customCats.Contains($cat) -and $customCats[$cat].Contains($name)) { "覆盖" } else { "内置" }
                [void]$items.Add([pscustomobject]@{Category=$cat;Name=$name;Content=$content;Type=$type})
            }
        }
        foreach ($cat in $customCats.Keys) {
            if (-not $script:PromptTemplates.Contains($cat) -and -not $hiddenCats.ContainsKey($cat)) {
                foreach ($name in $customCats[$cat].Keys) {
                    [void]$items.Add([pscustomobject]@{Category=$cat;Name=$name;Content=[string]$customCats[$cat][$name];Type="自定义"})
                }
            }
        }
        return ,$items
    }
    $normalize = {
        param($value)
        $v = ([string]$value).Trim().TrimEnd('.', '。', ',', '，', '、', ';', '；').ToLowerInvariant()
        return ($v -replace '\s+', ' ')
    }
    $highlight = {
        $selectionStart = $editor.SelectionStart
        $selectionLength = $editor.SelectionLength
        $state.Suppress = $true
        $editor.SelectAll()
        $editor.SelectionColor = [System.Drawing.Color]::Black
        foreach ($match in [regex]::Matches($editor.Text, '\((.+?):([0-9]*\.?[0-9]+)\)')) {
            $editor.Select($match.Index, $match.Length)
            $editor.SelectionColor = [System.Drawing.Color]::FromArgb(35, 95, 165)
        }
        $editor.Select($selectionStart, $selectionLength)
        $state.Suppress = $false
    }
    $refreshPhrases = {
        $selectedStarts = @{}
        foreach ($item in $lstPhrases.SelectedItems) { $selectedStarts[[int]$item.Tag.Start] = $true }
        $lstPhrases.Items.Clear()
        $state.PhraseItems.Clear()
        $query = $txtSearch.Text.Trim().ToLowerInvariant()
        foreach ($item in (& $getMatches)) {
            [void]$state.PhraseItems.Add($item)
            if ($query -and -not $item.Text.ToLowerInvariant().Contains($query)) { continue }
            $row = New-Object System.Windows.Forms.ListViewItem($item.Text)
            [void]$row.SubItems.Add(("{0:0.0}×" -f $item.Weight))
            $row.Tag = $item
            if ($selectedStarts.ContainsKey($item.Start)) { $row.Selected = $true }
            [void]$lstPhrases.Items.Add($row)
        }
    }
    $refreshTemplates = {
        $lstTemplates.Items.Clear()
        $state.TemplateItems.Clear()
        $query = $txtSearch.Text.Trim().ToLowerInvariant()
        $category = [string]$cmbCategory.SelectedItem
        $promptParts = @{}
        foreach ($item in (& $getMatches)) { $promptParts[(& $normalize $item.Text)] = $true }
        $count = 0
        foreach ($tpl in (& $allTemplates)) {
            [void]$state.TemplateItems.Add($tpl)
            if ($category -and $category -ne "全部分类" -and $tpl.Category -ne $category) { continue }
            if ($query -and -not ($tpl.Name.ToLowerInvariant().Contains($query) -or $tpl.Category.ToLowerInvariant().Contains($query) -or $tpl.Content.ToLowerInvariant().Contains($query))) { continue }
            if ($chkAutoMatch.Checked) {
                $matched = $false
                foreach ($part in [regex]::Split($tpl.Content, '[,，、;；\r\n]+')) {
                    $normalized = & $normalize $part
                    if ($normalized -and $promptParts.ContainsKey($normalized)) { $matched = $true; break }
                }
                if (-not $matched) { continue }
            }
            $row = New-Object System.Windows.Forms.ListViewItem($tpl.Name)
            [void]$row.SubItems.Add($tpl.Category)
            [void]$row.SubItems.Add($tpl.Type)
            $row.Tag = $tpl
            [void]$lstTemplates.Items.Add($row)
            $count++
        }
        $lblMatchCount.Text = ("{0} 个" -f $count)
    }
    $refreshStats = {
        & $refreshPhrases
        & $refreshTemplates
        $lblStats.Text = ("{0} 字 · {1} 短语 · {2} 模板" -f $editor.Text.Length, $state.PhraseItems.Count, $lstTemplates.Items.Count)
    }
    $pushHistory = {
        param($previous)
        if ($previous -eq $editor.Text) { return }
        $state.Undo.Push([string]$previous)
        while ($state.Undo.Count -gt 100) { [void]$state.Undo.Pop() }
        $state.Redo.Clear()
    }
    $setText = {
        param($value)
        if ($editor.Text -eq $value) { return }
        & $pushHistory $editor.Text
        $state.Suppress = $true
        $editor.Text = [string]$value
        $state.Suppress = $false
        $state.LastText = $editor.Text
        & $highlight
        & $refreshStats
    }
    $updateListStates = {
        $hasPhrase = ($lstPhrases.SelectedItems.Count -gt 0 -or $editor.SelectionLength -gt 0)
        $btnStrong.Enabled = $hasPhrase
        $btnWeak.Enabled = $hasPhrase
        $btnDelete.Enabled = $hasPhrase
        $btnApplyWeight.Enabled = $hasPhrase
        $btnUndo.Enabled = ($state.Undo.Count -gt 0)
        $btnRedo.Enabled = ($state.Redo.Count -gt 0)
        $phrasePage.Text = if ($lstPhrases.SelectedItems.Count -gt 0) { "短语 ($($lstPhrases.SelectedItems.Count))" } else { "短语" }
    }
    $applyWeight = {
        param($mode, $targetWeight)
        $spans = @()
        foreach ($row in $lstPhrases.SelectedItems) { $spans += $row.Tag }
        if ($spans.Count -eq 0 -and $editor.SelectionLength -gt 0) {
            $parsed = & $parsePhrase $editor.SelectedText
            $spans = @([pscustomobject]@{Start=$editor.SelectionStart;Length=$editor.SelectionLength;Text=$parsed.Text;Weight=$parsed.Weight})
        }
        if ($spans.Count -eq 0) {
            & $updateListStates
            return
        }
        $result = $editor.Text
        foreach ($span in @($spans | Sort-Object Start -Descending)) {
            $weight = if ($mode -eq "set") { [double]$targetWeight } elseif ($mode -eq "up") { [double]$span.Weight + 0.1 } else { [double]$span.Weight - 0.1 }
            $weight = [Math]::Max(0.5, [Math]::Min(1.6, [Math]::Round($weight, 1)))
            $replacement = "(" + $span.Text + ":" + $weight.ToString("0.0") + ")"
            $result = $result.Substring(0, $span.Start) + $replacement + $result.Substring($span.Start + $span.Length)
        }
        & $setText $result
    }
    $selectRelatedPhrases = {
        param($content)
        if (-not $content) { return 0 }
        $keys = @{}
        foreach ($part in [regex]::Split([string]$content, '[,，、;；\r\n]+')) {
            $normalized = & $normalize $part
            if ($normalized) { $keys[$normalized] = $true }
        }
        for ($i = 0; $i -lt $lstPhrases.Items.Count; $i++) { $lstPhrases.Items[$i].Selected = $false }
        $selected = 0
        for ($i = 0; $i -lt $lstPhrases.Items.Count; $i++) {
            if ($keys.ContainsKey((& $normalize $lstPhrases.Items[$i].Tag.Text))) {
                $lstPhrases.Items[$i].Selected = $true
                $selected++
            }
        }
        $phrasePage.Text = if ($selected -gt 0) { "短语 ($selected)" } else { "短语" }
        & $updateListStates
        return $selected
    }

    $categories = @("全部分类")
    foreach ($cat in $script:PromptTemplates.Keys) { if (-not $hiddenCats.ContainsKey($cat)) { $categories += $cat } }
    foreach ($cat in $customCats.Keys) { if ($categories -notcontains $cat -and -not $hiddenCats.ContainsKey($cat)) { $categories += $cat } }
    [void]$cmbCategory.Items.AddRange($categories)
    $cmbCategory.SelectedIndex = 0

    $state.Suppress = $false
    & $highlight
    & $refreshStats
    & $updateListStates

    $editor.Add_TextChanged({
        if ($state.Suppress) { return }
        & $pushHistory $state.LastText
        $state.LastText = $editor.Text
        & $highlight
        & $refreshStats
        & $updateListStates
    })
    $editor.Add_SelectionChanged({ & $updateListStates })
    $txtSearch.Add_TextChanged({ & $refreshStats })
    $btnClearSearch.Add_Click({ $txtSearch.Clear(); $txtSearch.Focus() })
    $cmbCategory.Add_SelectedIndexChanged({ & $refreshTemplates })
    $chkAutoMatch.Add_CheckedChanged({ & $refreshTemplates })
    $lstPhrases.Add_SelectedIndexChanged({
        if ($lstPhrases.SelectedItems.Count -gt 0) {
            $item = $lstPhrases.SelectedItems[0].Tag
            $editor.Select($item.Start, $item.Length)
            $editor.ScrollToCaret()
        }
        & $updateListStates
    })
    $lstTemplates.Add_SelectedIndexChanged({
        if ($lstTemplates.SelectedItems.Count -eq 0) {
            $txtTemplatePreview.Text = ""
            $state.SelectedTemplateText = ""
            return
        }
        $tpl = $lstTemplates.SelectedItems[0].Tag
        $state.SelectedTemplateText = [string]$tpl.Content
        $txtTemplatePreview.Text = $tpl.Content
        $selectedCount = & $selectRelatedPhrases $tpl.Content
        if ($selectedCount -gt 0) {
            $lblStatus.Text = ("已自动选中 {0} 个与当前提示词匹配的关联短语" -f $selectedCount)
        } else {
            $lblStatus.Text = "该模板没有与当前提示词匹配的短语"
        }
    })
    $btnApplyWeight.Add_Click({ & $applyWeight "set" $numWeight.Value })
    $btnStrong.Add_Click({ & $applyWeight "up" 0 })
    $btnWeak.Add_Click({ & $applyWeight "down" 0 })
    $btnDelete.Add_Click({
        $spans = @()
        foreach ($row in $lstPhrases.SelectedItems) { $spans += $row.Tag }
        if ($spans.Count -eq 0 -and $editor.SelectionLength -gt 0) {
            $spans = @([pscustomobject]@{Start=$editor.SelectionStart;Length=$editor.SelectionLength})
        }
        if ($spans.Count -eq 0) { return }
        $result = $editor.Text
        foreach ($span in @($spans | Sort-Object Start -Descending)) {
            $start = $span.Start
            $end = $span.Start + $span.Length
            if ($end -lt $result.Length -and $result[$end] -match '[,，、;；]') { $end++ }
            elseif ($start -gt 0 -and $result[$start - 1] -match '[,，、;；]') { $start-- }
            $result = $result.Remove($start, $end - $start)
        }
        & $setText $result
    })
    $btnUndo.Add_Click({
        if ($state.Undo.Count -eq 0) { return }
        $state.Redo.Push($editor.Text)
        $value = [string]$state.Undo.Pop()
        $state.Suppress = $true
        $editor.Text = $value
        $state.Suppress = $false
        $state.LastText = $value
        & $highlight
        & $refreshStats
        & $updateListStates
    })
    $btnRedo.Add_Click({
        if ($state.Redo.Count -eq 0) { return }
        $state.Undo.Push($editor.Text)
        $value = [string]$state.Redo.Pop()
        $state.Suppress = $true
        $editor.Text = $value
        $state.Suppress = $false
        $state.LastText = $value
        & $highlight
        & $refreshStats
        & $updateListStates
    })
    $btnDedup.Add_Click({
        $seen = @{}
        $parts = @()
        foreach ($item in (& $getMatches)) {
            $key = & $normalize $item.Text
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            $parts += $item.Text
        }
        & $setText ($parts -join ", ")
    })
    $btnCopy.Add_Click({
        if ($editor.Text) { [System.Windows.Forms.Clipboard]::SetText($editor.Text) }
        $lblStatus.Text = "已复制全部提示词"
    })
    $btnClear.Add_Click({ & $setText "" })
    $btnSelectRelated.Add_Click({
        if (-not $state.SelectedTemplateText) { return }
        $selectedCount = & $selectRelatedPhrases $state.SelectedTemplateText
        $lblStatus.Text = if ($selectedCount -gt 0) { "已选中 $selectedCount 个关联短语" } else { "没有可选的关联短语" }
    })
    $btnInsertTemplate.Add_Click({
        if (-not $state.SelectedTemplateText) { return }
        $current = $editor.Text.Trim()
        $value = if ($current) { $current.TrimEnd(', ') + ", " + $state.SelectedTemplateText } else { $state.SelectedTemplateText }
        & $setText $value
    })
    $btnOk.Add_Click({ $f.DialogResult = "OK"; $f.Close() })
    $btnCancel.Add_Click({ $f.DialogResult = "Cancel"; $f.Close() })
    $f.Add_KeyDown({
        if ($_.Control -and $_.KeyCode -eq [System.Windows.Forms.Keys]::Z) {
            $btnUndo.PerformClick()
            $_.SuppressKeyPress = $true
        } elseif ($_.Control -and $_.KeyCode -eq [System.Windows.Forms.Keys]::Y) {
            $btnRedo.PerformClick()
            $_.SuppressKeyPress = $true
        } elseif ($_.Control -and $_.KeyCode -eq [System.Windows.Forms.Keys]::Up) {
            $btnStrong.PerformClick()
            $_.SuppressKeyPress = $true
        } elseif ($_.Control -and $_.KeyCode -eq [System.Windows.Forms.Keys]::Down) {
            $btnWeak.PerformClick()
            $_.SuppressKeyPress = $true
        } elseif ($_.Control -and $_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
            $btnOk.PerformClick()
            $_.SuppressKeyPress = $true
        } elseif ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
            $btnCancel.PerformClick()
            $_.SuppressKeyPress = $true
        }
    })
    $f.Add_Shown({
        $work = [System.Windows.Forms.Screen]::FromControl($f).WorkingArea
        $f.Size = New-Object System.Drawing.Size(
            [Math]::Min(1320, $work.Width - 40),
            [Math]::Min(820, $work.Height - 40)
        )
        $f.Location = New-Object System.Drawing.Point(
            [int]($work.Left + ($work.Width - $f.Width) / 2),
            [int]($work.Top + ($work.Height - $f.Height) / 2)
        )
        $editor.Focus()
        $editor.SelectionStart = $editor.Text.Length
    })
    foreach ($button in @($btnClearSearch, $btnApplyWeight, $btnStrong, $btnWeak, $btnDelete, $btnUndo, $btnRedo, $btnDedup, $btnCopy, $btnClear, $btnSelectRelated, $btnInsertTemplate, $btnOk, $btnCancel)) {
        $button.FlatStyle = "Flat"
        $button.BackColor = [System.Drawing.Color]::White
        $button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(205, 210, 218)
    }

    if ($form -and $form.Visible) { $result = $f.ShowDialog($form) } else { $result = $f.ShowDialog() }
    if ($result -eq [System.Windows.Forms.DialogResult]::OK) { return $editor.Text }
    return $null
}
