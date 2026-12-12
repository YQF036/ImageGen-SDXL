function Show-TemplateFormModern {
    $storeFile = Join-Path $script:TempDir "custom_templates.json"
    $script:CustomTplFile = $storeFile
    $favoriteCategory = "__favorites__"
    $recentCategory = "__recent__"

    $script:CustomCats = [ordered]@{}
    $script:HiddenCats = @{}
    $script:HiddenCatsList = @()
    $script:CatOrder = @()
    $script:TplOrder = @{}
    $script:FavoriteTplKeys = @()
    $script:RecentTplKeys = @()

    if (Test-Path $storeFile) {
        try {
            $o = Get-Content $storeFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o.PSObject.Properties.Name -contains "categories") {
                foreach ($cat in $o.categories.PSObject.Properties) {
                    $inner = [ordered]@{}
                    foreach ($t in $cat.Value.PSObject.Properties) { $inner[$t.Name] = [string]$t.Value }
                    $script:CustomCats[$cat.Name] = $inner
                }
            }
            if ($o.PSObject.Properties.Name -contains "hidden") {
                foreach ($cat in $o.hidden.PSObject.Properties) {
                    $inner = @{}
                    foreach ($name in @($cat.Value)) { $inner[[string]$name] = $true }
                    $script:HiddenCats[$cat.Name] = $inner
                }
            }
            if ($o.PSObject.Properties.Name -contains "hiddenCats") { $script:HiddenCatsList = @($o.hiddenCats | ForEach-Object { [string]$_ }) }
            if ($o.PSObject.Properties.Name -contains "catOrder") { $script:CatOrder = @($o.catOrder | ForEach-Object { [string]$_ }) }
            if ($o.PSObject.Properties.Name -contains "tplOrder") {
                foreach ($cat in $o.tplOrder.PSObject.Properties) { $script:TplOrder[$cat.Name] = @($cat.Value | ForEach-Object { [string]$_ }) }
            }
            if ($o.PSObject.Properties.Name -contains "favorites") { $script:FavoriteTplKeys = @($o.favorites | ForEach-Object { [string]$_ }) }
            if ($o.PSObject.Properties.Name -contains "recent") { $script:RecentTplKeys = @($o.recent | ForEach-Object { [string]$_ }) }
        } catch {}
    }
    $script:FavoriteTplKeys = @($script:FavoriteTplKeys | Where-Object { $_ } | Select-Object -Unique)
    $script:RecentTplKeys = @($script:RecentTplKeys | Where-Object { $_ } | Select-Object -Unique)

    $makeKey = { param($cat, $name) return ([string]$cat + "|" + [string]$name) }
    $splitKey = {
        param($key)
        $parts = [string]$key -split '\|', 2
        if ($parts.Count -ne 2) { return $null }
        return [pscustomobject]@{ Category = $parts[0]; Name = $parts[1] }
    }
    $isBuiltinTemplate = {
        param($cat, $name)
        return ($script:PromptTemplates.Contains($cat) -and $script:PromptTemplates[$cat].Contains($name))
    }
    $isVisibleTemplate = {
        param($cat, $name)
        if (-not (& $isBuiltinTemplate $cat $name) -and -not ($script:CustomCats.Contains($cat) -and $script:CustomCats[$cat].Contains($name))) { return $false }
        return -not ($script:HiddenCats.ContainsKey($cat) -and $script:HiddenCats[$cat].ContainsKey($name))
    }
    $getTemplateText = {
        param($cat, $name)
        if ($script:CustomCats.Contains($cat) -and $script:CustomCats[$cat].Contains($name)) { return [string]$script:CustomCats[$cat][$name] }
        if ($script:PromptTemplates.Contains($cat) -and $script:PromptTemplates[$cat].Contains($name)) { return [string]$script:PromptTemplates[$cat][$name] }
        return ""
    }
    $getTemplateBadge = {
        param($cat, $name)
        $custom = ($script:CustomCats.Contains($cat) -and $script:CustomCats[$cat].Contains($name))
        $builtin = (& $isBuiltinTemplate $cat $name)
        if ($custom -and $builtin) {
            $customText = ([string]$script:CustomCats[$cat][$name]).Trim()
            $builtinText = ([string]$script:PromptTemplates[$cat][$name]).Trim()
            if ($customText -ceq $builtinText) { return "内置" }
            return "覆盖"
        }
        if ($custom) { return "自定义" }
        if ($builtin) { return "内置" }
        return ""
    }
    $getCategoryNames = {
        param($cat)
        $names = @()
        if ($script:PromptTemplates.Contains($cat)) {
            foreach ($name in $script:PromptTemplates[$cat].Keys) {
                if (& $isVisibleTemplate $cat $name) { $names += $name }
            }
        }
        if ($script:CustomCats.Contains($cat)) {
            foreach ($name in $script:CustomCats[$cat].Keys) {
                if ((& $isVisibleTemplate $cat $name) -and -not ($names -contains $name)) { $names += $name }
            }
        }
        $ordered = @()
        if ($script:TplOrder.ContainsKey($cat)) {
            foreach ($name in $script:TplOrder[$cat]) {
                if (($names -contains $name) -and -not ($ordered -contains $name)) { $ordered += $name }
            }
        }
        foreach ($name in $names) { if (-not ($ordered -contains $name)) { $ordered += $name } }
        return $ordered
    }
    $getVisibleCategories = {
        $all = @()
        foreach ($cat in $script:PromptTemplates.Keys) {
            if ($script:HiddenCatsList -notcontains $cat) { $all += $cat }
        }
        foreach ($cat in $script:CustomCats.Keys) {
            if (-not $script:PromptTemplates.Contains($cat) -and $script:HiddenCatsList -notcontains $cat) { $all += $cat }
        }
        $ordered = @()
        foreach ($cat in $script:CatOrder) {
            if (($all -contains $cat) -and -not ($ordered -contains $cat)) { $ordered += $cat }
        }
        foreach ($cat in $all) { if (-not ($ordered -contains $cat)) { $ordered += $cat } }
        return $ordered
    }
    $matchesSearch = {
        param($cat, $name, $query)
        if (-not $query) { return $true }
        if ($cat.ToLowerInvariant().Contains($query)) { return $true }
        if ($name.ToLowerInvariant().Contains($query)) { return $true }
        $text = & $getTemplateText $cat $name
        return $text.ToLowerInvariant().Contains($query)
    }
    $splitPromptParts = {
        param($text)
        return @(([string]$text -split '[,，、;；\r\n]+') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }
    $normalizePromptPart = {
        param($text)
        $value = ([string]$text).Trim().TrimEnd('.', '。', ',', '，', '、', ';', '；').ToLowerInvariant()
        return ($value -replace '\s+', ' ')
    }
    $replaceKeyReferences = {
        param($oldKey, $newKey)
        $script:FavoriteTplKeys = @($script:FavoriteTplKeys | ForEach-Object { if ($_ -eq $oldKey) { $newKey } else { $_ } })
        $script:RecentTplKeys = @($script:RecentTplKeys | ForEach-Object { if ($_ -eq $oldKey) { $newKey } else { $_ } })
    }
    $saveStore = {
        try {
            $obj = [ordered]@{
                schemaVersion = 2
                categories = [ordered]@{}
                hidden = [ordered]@{}
                hiddenCats = @($script:HiddenCatsList)
                catOrder = @($script:CatOrder)
                tplOrder = [ordered]@{}
                favorites = @($script:FavoriteTplKeys)
                recent = @($script:RecentTplKeys)
            }
            foreach ($cat in $script:CustomCats.Keys) {
                $inner = [ordered]@{}
                foreach ($name in $script:CustomCats[$cat].Keys) { $inner[$name] = $script:CustomCats[$cat][$name] }
                $obj.categories[$cat] = $inner
            }
            foreach ($cat in $script:HiddenCats.Keys) {
                $obj.hidden[$cat] = @($script:HiddenCats[$cat].Keys)
            }
            foreach ($cat in $script:TplOrder.Keys) { $obj.tplOrder[$cat] = @($script:TplOrder[$cat]) }
            $obj | ConvertTo-Json -Depth 8 | Set-Content $storeFile -Encoding UTF8
            return $true
        } catch {
            return $false
        }
    }

    $f = New-Object System.Windows.Forms.Form
    $f.Text = "提示词模板"
    $f.Size = New-Object System.Drawing.Size(1400, 900)
    $f.MinimumSize = New-Object System.Drawing.Size(1000, 650)
    $f.StartPosition = "CenterParent"
    $f.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $f.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
    $f.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 249)
    $f.KeyPreview = $true

    $root = New-Object System.Windows.Forms.TableLayoutPanel
    $root.Dock = "Fill"
    $root.Padding = New-Object System.Windows.Forms.Padding(10)
    $root.ColumnCount = 1
    $root.RowCount = 4
    $root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 42))) | Out-Null
    $root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 92))) | Out-Null
    $root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 28))) | Out-Null
    $f.Controls.Add($root)

    $searchRow = New-Object System.Windows.Forms.TableLayoutPanel
    $searchRow.Dock = "Fill"
    $searchRow.ColumnCount = 3
    $searchRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 55))) | Out-Null
    $searchRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $searchRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 86))) | Out-Null
    $searchRow.Controls.Add((New-Object System.Windows.Forms.Label -Property @{ Text = "搜索"; Dock = "Fill"; TextAlign = "MiddleLeft" }), 0, 0)
    $txtSearch = New-Object System.Windows.Forms.TextBox
    $txtSearch.Dock = "Fill"
    $txtSearch.Margin = New-Object System.Windows.Forms.Padding(0, 5, 6, 5)
    $searchRow.Controls.Add($txtSearch, 1, 0)
    $btnClearSearch = New-Object System.Windows.Forms.Button
    $btnClearSearch.Text = "清除"
    $btnClearSearch.Dock = "Fill"
    $btnClearSearch.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 4)
    $searchRow.Controls.Add($btnClearSearch, 2, 0)
    $root.Controls.Add($searchRow, 0, 0)

    $content = New-Object System.Windows.Forms.TableLayoutPanel
    $content.Dock = "Fill"
    $content.ColumnCount = 3
    $content.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 190))) | Out-Null
    $content.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 330))) | Out-Null
    $content.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $content.RowCount = 1
    $root.Controls.Add($content, 0, 1)

    $categoryPanel = New-Object System.Windows.Forms.TableLayoutPanel
    $categoryPanel.Dock = "Fill"
    $categoryPanel.RowCount = 2
    $categoryPanel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 30))) | Out-Null
    $categoryPanel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $categoryPanel.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
    $lblCategoryTitle = New-Object System.Windows.Forms.Label
    $lblCategoryTitle.Text = "分类"
    $lblCategoryTitle.Dock = "Fill"
    $lblCategoryTitle.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $lblCategoryTitle.TextAlign = "MiddleLeft"
    $categoryPanel.Controls.Add($lblCategoryTitle, 0, 0)
    $lstCat = New-Object System.Windows.Forms.ListView
    $lstCat.Dock = "Fill"
    $lstCat.View = "Details"
    $lstCat.FullRowSelect = $true
    $lstCat.HideSelection = $false
    $lstCat.MultiSelect = $false
    $lstCat.HeaderStyle = "None"
    $lstCat.AllowDrop = $true
    $lstCat.BorderStyle = "FixedSingle"
    [void]$lstCat.Columns.Add("分类", 170)
    $categoryPanel.Controls.Add($lstCat, 0, 1)
    $content.Controls.Add($categoryPanel, 0, 0)

    $templatePanel = New-Object System.Windows.Forms.TableLayoutPanel
    $templatePanel.Dock = "Fill"
    $templatePanel.RowCount = 2
    $templatePanel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 30))) | Out-Null
    $templatePanel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $templatePanel.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
    $lblTemplateTitle = New-Object System.Windows.Forms.Label
    $lblTemplateTitle.Dock = "Fill"
    $lblTemplateTitle.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $lblTemplateTitle.TextAlign = "MiddleLeft"
    $templatePanel.Controls.Add($lblTemplateTitle, 0, 0)
    $lstItem = New-Object System.Windows.Forms.ListView
    $lstItem.Dock = "Fill"
    $lstItem.View = "Details"
    $lstItem.FullRowSelect = $true
    $lstItem.HideSelection = $false
    $lstItem.MultiSelect = $true
    $lstItem.AllowDrop = $true
    $lstItem.BorderStyle = "FixedSingle"
    [void]$lstItem.Columns.Add("模板", 230)
    [void]$lstItem.Columns.Add("类型", 72)
    $templatePanel.Controls.Add($lstItem, 0, 1)
    $content.Controls.Add($templatePanel, 0, 0)
    $content.SetCellPosition($templatePanel, (New-Object System.Windows.Forms.TableLayoutPanelCellPosition(1, 0)))

    $editor = New-Object System.Windows.Forms.TableLayoutPanel
    $editor.Dock = "Fill"
    $editor.RowCount = 7
    $editor.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 30))) | Out-Null
    $editor.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 32))) | Out-Null
    $editor.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 44))) | Out-Null
    $editor.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 30))) | Out-Null
    $editor.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 27))) | Out-Null
    $editor.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 30))) | Out-Null
    $editor.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 41))) | Out-Null
    $content.Controls.Add($editor, 0, 0)
    $content.SetCellPosition($editor, (New-Object System.Windows.Forms.TableLayoutPanelCellPosition(2, 0)))

    $templateHeader = New-Object System.Windows.Forms.TableLayoutPanel
    $templateHeader.Dock = "Fill"
    $templateHeader.ColumnCount = 2
    $templateHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $templateHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 120))) | Out-Null
    $lblTemplateType = New-Object System.Windows.Forms.Label
    $lblTemplateType.Text = "模板内容"
    $lblTemplateType.Dock = "Fill"
    $lblTemplateType.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $lblTemplateType.TextAlign = "MiddleLeft"
    $templateHeader.Controls.Add($lblTemplateType, 0, 0)
    $lblCharCount = New-Object System.Windows.Forms.Label
    $lblCharCount.Dock = "Fill"
    $lblCharCount.TextAlign = "MiddleRight"
    $lblCharCount.ForeColor = [System.Drawing.Color]::FromArgb(100, 105, 115)
    $templateHeader.Controls.Add($lblCharCount, 1, 0)
    $editor.Controls.Add($templateHeader, 0, 0)

    $txtTmpl = New-Object System.Windows.Forms.TextBox
    $txtTmpl.Multiline = $true
    $txtTmpl.ScrollBars = "Vertical"
    $txtTmpl.Dock = "Fill"
    $txtTmpl.AcceptsReturn = $true
    $editor.Controls.Add($txtTmpl, 0, 1)

    $templateActions = New-Object System.Windows.Forms.FlowLayoutPanel
    $templateActions.Dock = "Fill"
    $templateActions.FlowDirection = "LeftToRight"
    $templateActions.WrapContents = $true
    $templateActions.Padding = New-Object System.Windows.Forms.Padding(0, 5, 0, 4)
    $btnSaveEdit = New-Object System.Windows.Forms.Button
    $btnSaveEdit.Text = "保存模板"
    $btnSaveEdit.Size = New-Object System.Drawing.Size(96, 30)
    $btnSaveTpl = New-Object System.Windows.Forms.Button
    $btnSaveTpl.Text = "新建模板"
    $btnSaveTpl.Size = New-Object System.Drawing.Size(96, 30)
    $btnRenameTpl = New-Object System.Windows.Forms.Button
    $btnRenameTpl.Text = "重命名"
    $btnRenameTpl.Size = New-Object System.Drawing.Size(82, 30)
    $btnDelTpl = New-Object System.Windows.Forms.Button
    $btnDelTpl.Text = "删除"
    $btnDelTpl.Size = New-Object System.Drawing.Size(70, 30)
    $btnFavorite = New-Object System.Windows.Forms.Button
    $btnFavorite.Text = "收藏"
    $btnFavorite.Size = New-Object System.Drawing.Size(70, 30)
    $templateActions.Controls.AddRange(@($btnSaveEdit, $btnSaveTpl, $btnRenameTpl, $btnDelTpl, $btnFavorite))
    $editor.Controls.Add($templateActions, 0, 2)

    $btnInsertPos = New-Object System.Windows.Forms.Button
    $btnInsertPos.Text = "插入所选到正向"
    $btnInsertPos.Dock = "Fill"
    $btnInsertPos.Margin = New-Object System.Windows.Forms.Padding(2, 2, 0, 2)
    $btnInsertNeg = New-Object System.Windows.Forms.Button
    $btnInsertNeg.Text = "插入所选到反向"
    $btnInsertNeg.Dock = "Fill"
    $btnInsertNeg.Margin = New-Object System.Windows.Forms.Padding(2, 2, 0, 2)

    $positiveHeader = New-Object System.Windows.Forms.TableLayoutPanel
    $positiveHeader.Dock = "Fill"
    $positiveHeader.ColumnCount = 4
    $positiveHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $positiveHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 90))) | Out-Null
    $positiveHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 110))) | Out-Null
    $positiveHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 110))) | Out-Null
    $lblPos = New-Object System.Windows.Forms.Label
    $lblPos.Text = "当前提示词"
    $lblPos.Dock = "Fill"
    $lblPos.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $lblPos.TextAlign = "MiddleLeft"
    $positiveHeader.Controls.Add($lblPos, 0, 0)
    $lblPosCount = New-Object System.Windows.Forms.Label
    $lblPosCount.Dock = "Fill"
    $lblPosCount.TextAlign = "MiddleRight"
    $lblPosCount.ForeColor = [System.Drawing.Color]::FromArgb(100, 105, 115)
    $positiveHeader.Controls.Add($lblPosCount, 1, 0)
    $btnEditPos = New-Object System.Windows.Forms.Button
    $btnEditPos.Text = "编辑或调整"
    $btnEditPos.Dock = "Fill"
    $btnEditPos.Margin = New-Object System.Windows.Forms.Padding(2, 2, 0, 2)
    $positiveHeader.Controls.Add($btnInsertPos, 2, 0)
    $positiveHeader.Controls.Add($btnEditPos, 3, 0)
    $editor.Controls.Add($positiveHeader, 0, 3)

    $txtPos = New-Object System.Windows.Forms.TextBox
    $txtPos.Multiline = $true
    $txtPos.ScrollBars = "Vertical"
    $txtPos.Dock = "Fill"
    $editor.Controls.Add($txtPos, 0, 4)

    $negativeHeader = New-Object System.Windows.Forms.TableLayoutPanel
    $negativeHeader.Dock = "Fill"
    $negativeHeader.ColumnCount = 4
    $negativeHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $negativeHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 90))) | Out-Null
    $negativeHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 110))) | Out-Null
    $negativeHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 110))) | Out-Null
    $lblNeg = New-Object System.Windows.Forms.Label
    $lblNeg.Text = "当前反向提示词"
    $lblNeg.Dock = "Fill"
    $lblNeg.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $lblNeg.TextAlign = "MiddleLeft"
    $negativeHeader.Controls.Add($lblNeg, 0, 0)
    $lblNegCount = New-Object System.Windows.Forms.Label
    $lblNegCount.Dock = "Fill"
    $lblNegCount.TextAlign = "MiddleRight"
    $lblNegCount.ForeColor = [System.Drawing.Color]::FromArgb(100, 105, 115)
    $negativeHeader.Controls.Add($lblNegCount, 1, 0)
    $btnEditNeg = New-Object System.Windows.Forms.Button
    $btnEditNeg.Text = "编辑或调整"
    $btnEditNeg.Dock = "Fill"
    $btnEditNeg.Margin = New-Object System.Windows.Forms.Padding(2, 2, 0, 2)
    $negativeHeader.Controls.Add($btnInsertNeg, 2, 0)
    $negativeHeader.Controls.Add($btnEditNeg, 3, 0)
    $editor.Controls.Add($negativeHeader, 0, 5)

    $txtNegView = New-Object System.Windows.Forms.TextBox
    $txtNegView.Multiline = $true
    $txtNegView.ScrollBars = "Vertical"
    $txtNegView.Dock = "Fill"
    $editor.Controls.Add($txtNegView, 0, 6)

    $actionBar = New-Object System.Windows.Forms.TableLayoutPanel
    $actionBar.Dock = "Fill"
    $actionBar.ColumnCount = 2
    $actionBar.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
    $actionBar.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 310))) | Out-Null
    $root.Controls.Add($actionBar, 0, 2)

    $actionFlow = New-Object System.Windows.Forms.FlowLayoutPanel
    $actionFlow.Dock = "Fill"
    $actionFlow.FlowDirection = "LeftToRight"
    $actionFlow.WrapContents = $true
    $actionFlow.Padding = New-Object System.Windows.Forms.Padding(0, 4, 0, 4)
    $btnNewCat = New-Object System.Windows.Forms.Button
    $btnNewCat.Text = "新建分类"
    $btnNewCat.Size = New-Object System.Drawing.Size(86, 32)
    $btnRenameCat = New-Object System.Windows.Forms.Button
    $btnRenameCat.Text = "重命名分类"
    $btnRenameCat.Size = New-Object System.Drawing.Size(96, 32)
    $btnDelCat = New-Object System.Windows.Forms.Button
    $btnDelCat.Text = "删除分类"
    $btnDelCat.Size = New-Object System.Drawing.Size(82, 32)
    $btnMore = New-Object System.Windows.Forms.Button
    $btnMore.Text = "更多操作"
    $btnMore.Size = New-Object System.Drawing.Size(86, 32)
    $btnUndoInsert = New-Object System.Windows.Forms.Button
    $btnUndoInsert.Text = "撤销插入"
    $btnUndoInsert.Size = New-Object System.Drawing.Size(82, 32)
    $btnUndoInsert.Enabled = $false
    $actionFlow.Controls.AddRange(@($btnNewCat, $btnRenameCat, $btnDelCat, $btnMore, $btnUndoInsert))
    $actionBar.Controls.Add($actionFlow, 0, 0)

    $saveFlow = New-Object System.Windows.Forms.FlowLayoutPanel
    $saveFlow.Dock = "Fill"
    $saveFlow.FlowDirection = "RightToLeft"
    $saveFlow.WrapContents = $false
    $saveFlow.Padding = New-Object System.Windows.Forms.Padding(0, 4, 0, 4)
    $btnSaveExit = New-Object System.Windows.Forms.Button
    $btnSaveExit.Text = "保存并退出"
    $btnSaveExit.Size = New-Object System.Drawing.Size(130, 36)
    $btnSaveExit.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = "取消"
    $btnCancel.Size = New-Object System.Drawing.Size(90, 36)
    $saveFlow.Controls.AddRange(@($btnSaveExit, $btnCancel))
    $actionBar.Controls.Add($saveFlow, 1, 0)

    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.Dock = "Fill"
    $lblStatus.TextAlign = "MiddleLeft"
    $lblStatus.ForeColor = [System.Drawing.Color]::FromArgb(85, 90, 100)
    $root.Controls.Add($lblStatus, 0, 3)

    $txtSearch.Name = "TemplateSearch"
    $lstCat.Name = "TemplateCategoryList"
    $lstItem.Name = "TemplateListView"
    $txtTmpl.Name = "TemplateContent"
    $txtPos.Name = "CurrentPositive"
    $txtNegView.Name = "CurrentNegative"
    $lblStatus.Name = "TemplateStatus"
    $btnSaveEdit.Name = "SaveTemplate"
    $btnSaveTpl.Name = "NewTemplate"
    $btnRenameTpl.Name = "RenameTemplate"
    $btnDelTpl.Name = "DeleteTemplate"
    $btnFavorite.Name = "FavoriteTemplate"
    $btnInsertPos.Name = "InsertPositive"
    $btnInsertNeg.Name = "InsertNegative"
    $btnUndoInsert.Name = "UndoInsert"
    $btnSaveExit.Name = "SaveAndExit"
    $btnCancel.Name = "CancelTemplate"

    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $menuRestoreCat = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuRestoreCat.Text = "恢复当前分类的内置模板"
    $menuRestoreAll = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuRestoreAll.Text = "恢复全部内置分类与模板"
    $menuSeparator = New-Object System.Windows.Forms.ToolStripSeparator
    $menuImport = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuImport.Text = "导入模板包..."
    $menuExport = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuExport.Text = "导出模板包..."
    [void]$menu.Items.AddRange(@($menuRestoreCat, $menuRestoreAll, $menuSeparator, $menuImport, $menuExport))
    $btnMore.Add_Click({ $menu.Show($btnMore, (New-Object System.Drawing.Point(0, $btnMore.Height))) })

    $originalPos = $txtPrompt.Text
    $originalNeg = $txtNeg.Text
    $txtPos.Text = $originalPos
    $txtNegView.Text = $originalNeg
    $state = [pscustomobject]@{ SelectionSync = $false; LoadingTemplate = $false; Dirty = $false; LastKey = ""; Commit = $false; CancelRequested = $false }
    $undoStack = New-Object System.Collections.Stack

    $updateCounts = {
        $lblCharCount.Text = ("{0} 字" -f $txtTmpl.Text.Length)
        $lblPosCount.Text = ("{0} 字" -f $txtPos.Text.Length)
        $lblNegCount.Text = ("{0} 字" -f $txtNegView.Text.Length)
    }
    $setStatus = {
        param($message)
        $lblStatus.Text = [string]$message
    }
    $getSelectedCategory = {
        if ($lstCat.SelectedItems.Count -eq 0) { return "" }
        return [string]$lstCat.SelectedItems[0].Tag
    }
    $getSelectedTemplateKeys = {
        $keys = @()
        foreach ($item in $lstItem.SelectedItems) { if ($item.Tag) { $keys += [string]$item.Tag } }
        return $keys
    }
    $selectTemplateKey = {
        param($key)
        $state.SelectionSync = $true
        for ($i = 0; $i -lt $lstItem.Items.Count; $i++) {
            if ([string]$lstItem.Items[$i].Tag -eq $key) {
                $lstItem.Items[$i].Selected = $true
                $lstItem.Items[$i].Focused = $true
                $lstItem.EnsureVisible($i)
                break
            }
        }
        $state.SelectionSync = $false
    }
    $loadSelectedTemplate = {
        param($requestedKey = "")
        $key = [string]$requestedKey
        if (-not $key) {
            $keys = @(& $getSelectedTemplateKeys)
            if ($keys.Count -gt 0) { $key = [string]$keys[0] }
        }
        if (-not $key) {
            $state.LoadingTemplate = $true
            $txtTmpl.Text = ""
            $lblTemplateType.Text = "模板内容"
            $state.LoadingTemplate = $false
            $state.Dirty = $false
            $state.LastKey = ""
            & $updateCounts
            return
        }
        $info = & $splitKey $key
        if (-not $info) { return }
        $state.LoadingTemplate = $true
        $txtTmpl.Text = & $getTemplateText $info.Category $info.Name
        $badge = & $getTemplateBadge $info.Category $info.Name
        $lblTemplateType.Text = ("模板内容 · {0} · {1}" -f $info.Name, $badge)
        $state.LoadingTemplate = $false
        $state.Dirty = $false
        $state.LastKey = $key
        & $updateCounts
    }
    $saveCurrentTemplate = {
        $keys = @(& $getSelectedTemplateKeys)
        if ($keys.Count -eq 0) {
            [void][System.Windows.Forms.MessageBox]::Show("请先选择一个模板。", "未选择模板")
            return $false
        }
        $info = & $splitKey ([string]$keys[0])
        if (-not $info) { return $false }
        $text = $txtTmpl.Text.Trim()
        if (-not $text) {
            [void][System.Windows.Forms.MessageBox]::Show("模板内容不能为空。", "内容为空")
            return $false
        }
        $builtin = (& $isBuiltinTemplate $info.Category $info.Name)
        $builtinText = if ($builtin) { ([string]$script:PromptTemplates[$info.Category][$info.Name]).Trim() } else { "" }
        $kind = "自定义"
        if ($builtin -and $text -ceq $builtinText) {
            if ($script:CustomCats.Contains($info.Category) -and $script:CustomCats[$info.Category].Contains($info.Name)) {
                $script:CustomCats[$info.Category].Remove($info.Name)
                if ($script:CustomCats[$info.Category].Count -eq 0) { $script:CustomCats.Remove($info.Category) }
            }
            $kind = "内置"
        } else {
            if (-not $script:CustomCats.Contains($info.Category)) { $script:CustomCats[$info.Category] = [ordered]@{} }
            $script:CustomCats[$info.Category][$info.Name] = $text
            if ($builtin) { $kind = "覆盖" }
        }
        if (-not (& $saveStore)) {
            [void][System.Windows.Forms.MessageBox]::Show("模板文件保存失败。", "保存失败")
            return $false
        }
        $state.Dirty = $false
        & $setStatus ("已保存模板 {0} · {1}" -f $info.Name, $kind)
        return $true
    }
    $handleDirtyBeforeChange = {
        if (-not $state.Dirty) { return $true }
        $choice = [System.Windows.Forms.MessageBox]::Show("当前模板有未保存修改。是否保存？", "未保存修改", "YesNoCancel")
        if ($choice -eq [System.Windows.Forms.DialogResult]::Cancel) { return $false }
        if ($choice -eq [System.Windows.Forms.DialogResult]::Yes) { return (& $saveCurrentTemplate) }
        $state.Dirty = $false
        return $true
    }
    $refreshCategories = {
        param($keepCategory = "")
        $state.SelectionSync = $true
        $lstCat.Items.Clear()
        $query = $txtSearch.Text.Trim().ToLowerInvariant()
        $favoriteReady = @()
        foreach ($key in $script:FavoriteTplKeys) {
            $info = & $splitKey $key
            if ($info -and (& $isVisibleTemplate $info.Category $info.Name) -and (& $matchesSearch $info.Category $info.Name $query)) { $favoriteReady += $key }
        }
        $recentReady = @()
        foreach ($key in $script:RecentTplKeys) {
            $info = & $splitKey $key
            if ($info -and (& $isVisibleTemplate $info.Category $info.Name) -and (& $matchesSearch $info.Category $info.Name $query)) { $recentReady += $key }
        }
        $favoriteItem = New-Object System.Windows.Forms.ListViewItem(("收藏 ({0})" -f $favoriteReady.Count))
        $favoriteItem.Tag = $favoriteCategory
        [void]$lstCat.Items.Add($favoriteItem)
        $recentItem = New-Object System.Windows.Forms.ListViewItem(("最近使用 ({0})" -f $recentReady.Count))
        $recentItem.Tag = $recentCategory
        [void]$lstCat.Items.Add($recentItem)

        $totalVisible = 0
        foreach ($cat in (& $getVisibleCategories)) {
            $matching = 0
            foreach ($name in (& $getCategoryNames $cat)) {
                if (& $matchesSearch $cat $name $query) { $matching++ }
            }
            $totalVisible += $matching
            if ($query -and $matching -eq 0 -and -not $cat.ToLowerInvariant().Contains($query)) { continue }
            $item = New-Object System.Windows.Forms.ListViewItem(("{0} ({1})" -f $cat, $matching))
            $item.Tag = $cat
            [void]$lstCat.Items.Add($item)
        }
        $targetIndex = if (-not $keepCategory -and $lstCat.Items.Count -gt 2) { 2 } else { 0 }
        if ($keepCategory) {
            $keepFound = $false
            for ($i = 0; $i -lt $lstCat.Items.Count; $i++) {
                if ([string]$lstCat.Items[$i].Tag -eq $keepCategory) {
                    $targetIndex = $i
                    $keepFound = $true
                    break
                }
            }
            if (-not $keepFound -and $lstCat.Items.Count -gt 2) { $targetIndex = 2 }
        }
        if ($lstCat.Items.Count -gt 0) {
            $lstCat.Items[$targetIndex].Selected = $true
            $lstCat.Items[$targetIndex].Focused = $true
        }
        $state.SelectionSync = $false
        & $refreshTemplates
        $catKey = & $getSelectedCategory
        $virtual = ($catKey -eq $favoriteCategory -or $catKey -eq $recentCategory)
        $btnRenameCat.Enabled = -not $virtual -and ($script:CustomCats.Contains($catKey))
        $btnDelCat.Enabled = -not $virtual
        & $setStatus ("搜索：{0} 条匹配 · 共 {1} 条可见模板" -f $totalVisible, $totalVisible)
    }
    $refreshTemplates = {
        if ($state.SelectionSync) { return }
        $catKey = & $getSelectedCategory
        $state.SelectionSync = $true
        $lstItem.Items.Clear()
        $query = $txtSearch.Text.Trim().ToLowerInvariant()
        $keys = @()
        if ($catKey -eq $favoriteCategory) {
            foreach ($key in $script:FavoriteTplKeys) {
                $info = & $splitKey $key
                if ($info -and (& $isVisibleTemplate $info.Category $info.Name) -and (& $matchesSearch $info.Category $info.Name $query)) { $keys += $key }
            }
        } elseif ($catKey -eq $recentCategory) {
            foreach ($key in $script:RecentTplKeys) {
                $info = & $splitKey $key
                if ($info -and (& $isVisibleTemplate $info.Category $info.Name) -and (& $matchesSearch $info.Category $info.Name $query)) { $keys += $key }
            }
        } elseif ($catKey) {
            foreach ($name in (& $getCategoryNames $catKey)) {
                if (& $matchesSearch $catKey $name $query) { $keys += (& $makeKey $catKey $name) }
            }
        }
        foreach ($key in $keys) {
            $info = & $splitKey $key
            if (-not $info) { continue }
            $favorite = ($script:FavoriteTplKeys -contains $key)
            $displayName = if ($favorite) { "★ " + $info.Name } else { $info.Name }
            $row = New-Object System.Windows.Forms.ListViewItem($displayName)
            [void]$row.SubItems.Add((& $getTemplateBadge $info.Category $info.Name))
            $row.Tag = $key
            [void]$lstItem.Items.Add($row)
        }
        $selectedIndex = -1
        for ($i = 0; $i -lt $lstItem.Items.Count; $i++) {
            if ([string]$lstItem.Items[$i].Tag -eq $state.LastKey) { $selectedIndex = $i; break }
        }
        if ($selectedIndex -lt 0 -and -not $state.Dirty -and $lstItem.Items.Count -gt 0) { $selectedIndex = 0 }
        if ($selectedIndex -ge 0) {
            $lstItem.Items[$selectedIndex].Selected = $true
            $lstItem.Items[$selectedIndex].Focused = $true
        }
        $state.SelectionSync = $false
        $lblTemplateTitle.Text = if ($catKey -eq $favoriteCategory) { "收藏的模板" } elseif ($catKey -eq $recentCategory) { "最近使用" } else { "模板" }
        if (-not $state.Dirty) {
            if ($selectedIndex -ge 0) {
                & $loadSelectedTemplate ([string]$lstItem.Items[$selectedIndex].Tag)
            } else {
                & $loadSelectedTemplate ""
            }
        }
        $lblTemplateTitle.Text += (" ({0})" -f $lstItem.Items.Count)
    }
    $refreshAll = {
        $cat = & $getSelectedCategory
        & $refreshCategories $cat
    }
    $insertSelectedTemplates = {
        param($positive)
        $keys = @(& $getSelectedTemplateKeys)
        if ($keys.Count -eq 0) {
            & $setStatus "请先选择一个或多个模板"
            return
        }
        $target = if ($positive) { $txtPos } else { $txtNegView }
        $before = $target.Text
        $existing = @{}
        foreach ($part in (& $splitPromptParts $target.Text)) { $existing[(& $normalizePromptPart $part)] = $true }
        $partsToAdd = @()
        $skipped = 0
        foreach ($key in $keys) {
            $info = & $splitKey $key
            if (-not $info) { continue }
            foreach ($part in (& $splitPromptParts (& $getTemplateText $info.Category $info.Name))) {
                $normalized = & $normalizePromptPart $part
                if ($normalized -and -not $existing.ContainsKey($normalized)) {
                    $existing[$normalized] = $true
                    $partsToAdd += $part.Trim()
                } else {
                    $skipped++
                }
            }
            $script:RecentTplKeys = @($key) + @($script:RecentTplKeys | Where-Object { $_ -ne $key })
        }
        $script:RecentTplKeys = @($script:RecentTplKeys | Select-Object -First 20)
        if ($partsToAdd.Count -eq 0) {
            & $setStatus "所选模板内容已经存在，未重复插入"
            return
        }
        $newText = if ($target.Text.Trim()) { $target.Text.TrimEnd(", ") + ", " + ($partsToAdd -join ", ") } else { $partsToAdd -join ", " }
        $undoStack.Push([pscustomobject]@{ Positive = $positive; Text = $before })
        $btnUndoInsert.Enabled = $true
        $target.Text = $newText
        & $saveStore | Out-Null
        & $setStatus ("已插入 {0} 个短语；跳过 {1} 个重复短语" -f $partsToAdd.Count, $skipped)
        & $updateCounts
    }
    $promptSignature = { return ([string]$txtPos.Text + [char]1 + [string]$txtNegView.Text) }
    $originalSignature = & $promptSignature

    $btnClearSearch.Add_Click({ $txtSearch.Clear(); $txtSearch.Focus() })
    $txtSearch.Add_TextChanged({
        $keep = & $getSelectedCategory
        & $refreshCategories $keep
    })
    $lstCat.Add_SelectedIndexChanged({
        if ($state.SelectionSync) { return }
        if (-not (& $handleDirtyBeforeChange)) {
            $state.SelectionSync = $true
            if ($state.LastKey) {
                $oldInfo = & $splitKey $state.LastKey
                if ($oldInfo) {
                    for ($i = 0; $i -lt $lstCat.Items.Count; $i++) {
                        if ([string]$lstCat.Items[$i].Tag -eq $oldInfo.Category) { $lstCat.Items[$i].Selected = $true; break }
                    }
                }
            }
            $state.SelectionSync = $false
            return
        }
        & $refreshTemplates
        $catKey = & $getSelectedCategory
        $virtual = ($catKey -eq $favoriteCategory -or $catKey -eq $recentCategory)
        $btnRenameCat.Enabled = -not $virtual -and ($script:CustomCats.Contains($catKey))
        $btnDelCat.Enabled = -not $virtual
    })
    $syncSelectedTemplatePreview = {
        if ($state.SelectionSync) { return }
        $newKeys = @(& $getSelectedTemplateKeys)
        $newKey = if ($newKeys.Count -gt 0) { [string]$newKeys[0] } else { "" }
        if ($newKey -eq $state.LastKey) { return }
        if (-not (& $handleDirtyBeforeChange)) {
            & $selectTemplateKey $state.LastKey
            return
        }
        & $loadSelectedTemplate $newKey
    }
    $lstItem.Add_ItemSelectionChanged({
        if ($state.SelectionSync) { return }
        try { [void]$f.BeginInvoke([Action]{ & $syncSelectedTemplatePreview }) } catch {}
    })
    $lstItem.Add_SelectedIndexChanged({
        if ($state.SelectionSync) { return }
        try { [void]$f.BeginInvoke([Action]{ & $syncSelectedTemplatePreview }) } catch {}
    })
    $lstItem.Add_MouseUp({
        $item = $lstItem.GetItemAt($_.X, $_.Y)
        if ($item -and $item.Tag) { & $loadSelectedTemplate ([string]$item.Tag) }
    })
    $txtTmpl.Add_TextChanged({
        if (-not $state.LoadingTemplate) { $state.Dirty = $true }
        & $updateCounts
    })
    $txtPos.Add_TextChanged({ & $updateCounts })
    $txtNegView.Add_TextChanged({ & $updateCounts })

    foreach ($button in @($btnSaveEdit, $btnSaveTpl, $btnRenameTpl, $btnDelTpl, $btnFavorite, $btnNewCat, $btnRenameCat, $btnDelCat, $btnMore, $btnUndoInsert, $btnSaveExit, $btnCancel)) {
        $button.FlatStyle = "Flat"
        $button.BackColor = [System.Drawing.Color]::White
        $button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(205, 210, 218)
    }

    $btnSaveEdit.Add_Click({ [void](& $saveCurrentTemplate); & $refreshTemplates })
    $btnSaveTpl.Add_Click({
        $cat = & $getSelectedCategory
        if (-not $cat -or $cat -eq $favoriteCategory -or $cat -eq $recentCategory) {
            [void][System.Windows.Forms.MessageBox]::Show("请先选择一个实际分类。", "无法新建模板")
            return
        }
        $text = $txtTmpl.Text.Trim()
        if (-not $text) { $text = $txtPos.Text.Trim() }
        if (-not $text) {
            [void][System.Windows.Forms.MessageBox]::Show("模板内容为空。", "无法保存")
            return
        }
        $name = Show-NamePrompt "新建模板名称" "新模板" $f
        if (-not $name) { return }
        if ($script:PromptTemplates.Contains($cat) -and $script:PromptTemplates[$cat].Contains($name)) {
            [void][System.Windows.Forms.MessageBox]::Show("该名称与内置模板重复。", "名称重复")
            return
        }
        if (-not $script:CustomCats.Contains($cat)) { $script:CustomCats[$cat] = [ordered]@{} }
        if ($script:CustomCats[$cat].Contains($name)) {
            if ([System.Windows.Forms.MessageBox]::Show("模板已存在，是否覆盖？", "覆盖模板", "YesNo") -ne "Yes") { return }
        }
        $script:CustomCats[$cat][$name] = $text
        & $saveStore | Out-Null
        & $refreshTemplates
        & $selectTemplateKey (& $makeKey $cat $name)
        & $loadSelectedTemplate
        & $setStatus ("已新建模板 {0}" -f $name)
    })
    $btnRenameTpl.Add_Click({
        $keys = @(& $getSelectedTemplateKeys)
        if ($keys.Count -ne 1) { return }
        $oldKey = [string]$keys[0]
        $info = & $splitKey $oldKey
        if (-not $info) { return }
        $newName = Show-NamePrompt "新的模板名称" $info.Name $f
        if (-not $newName -or $newName -eq $info.Name) { return }
        $newKey = & $makeKey $info.Category $newName
        if (& $isVisibleTemplate $info.Category $newName) {
            [void][System.Windows.Forms.MessageBox]::Show("已经存在同名模板。", "名称重复")
            return
        }
        $oldText = & $getTemplateText $info.Category $info.Name
        if (-not $script:CustomCats.Contains($info.Category)) { $script:CustomCats[$info.Category] = [ordered]@{} }
        $script:CustomCats[$info.Category][$newName] = $oldText
        if (& $isBuiltinTemplate $info.Category $info.Name) {
            if (-not $script:HiddenCats.ContainsKey($info.Category)) { $script:HiddenCats[$info.Category] = @{} }
            $script:HiddenCats[$info.Category][$info.Name] = $true
        } else {
            $script:CustomCats[$info.Category].Remove($info.Name)
        }
        & $replaceKeyReferences $oldKey $newKey
        & $saveStore | Out-Null
        & $refreshTemplates
        & $selectTemplateKey $newKey
        & $loadSelectedTemplate
    })
    $btnDelTpl.Add_Click({
        $keys = @(& $getSelectedTemplateKeys)
        if ($keys.Count -eq 0) { return }
        if ([System.Windows.Forms.MessageBox]::Show(("确定删除选中的 {0} 个模板吗？内置模板会记录为隐藏。" -f $keys.Count), "删除模板", "YesNo") -ne "Yes") { return }
        foreach ($key in $keys) {
            $info = & $splitKey $key
            if (-not $info) { continue }
            $hadCustom = ($script:CustomCats.Contains($info.Category) -and $script:CustomCats[$info.Category].Contains($info.Name))
            if ($hadCustom) { $script:CustomCats[$info.Category].Remove($info.Name) }
            if (-not $hadCustom -and (& $isBuiltinTemplate $info.Category $info.Name)) {
                if (-not $script:HiddenCats.ContainsKey($info.Category)) { $script:HiddenCats[$info.Category] = @{} }
                $script:HiddenCats[$info.Category][$info.Name] = $true
            }
        }
        & $saveStore | Out-Null
        & $refreshAll
    })
    $btnFavorite.Add_Click({
        $keys = @(& $getSelectedTemplateKeys)
        if ($keys.Count -eq 0) { return }
        $allFavorite = $true
        foreach ($key in $keys) { if ($script:FavoriteTplKeys -notcontains $key) { $allFavorite = $false; break } }
        if ($allFavorite) {
            $script:FavoriteTplKeys = @($script:FavoriteTplKeys | Where-Object { $keys -notcontains $_ })
        } else {
            foreach ($key in $keys) { if ($script:FavoriteTplKeys -notcontains $key) { $script:FavoriteTplKeys += $key } }
        }
        $script:FavoriteTplKeys = @($script:FavoriteTplKeys | Select-Object -Unique)
        & $saveStore | Out-Null
        & $refreshAll
    })
    $btnInsertPos.Add_Click({ & $insertSelectedTemplates $true })
    $btnInsertNeg.Add_Click({ & $insertSelectedTemplates $false })
    $btnUndoInsert.Add_Click({
        if ($undoStack.Count -eq 0) { return }
        $last = $undoStack.Pop()
        if ($last.Positive) { $txtPos.Text = $last.Text } else { $txtNegView.Text = $last.Text }
        $btnUndoInsert.Enabled = ($undoStack.Count -gt 0)
        & $setStatus "已撤销上次插入"
    })
    $btnNewCat.Add_Click({
        $name = Show-NamePrompt "新建分类" "我的分类" $f
        if (-not $name) { return }
        if ($script:PromptTemplates.Contains($name) -or $script:CustomCats.Contains($name)) {
            [void][System.Windows.Forms.MessageBox]::Show("分类名称已经存在。", "名称重复")
            return
        }
        $script:CustomCats[$name] = [ordered]@{}
        $script:CatOrder += $name
        & $saveStore | Out-Null
        & $refreshCategories $name
    })
    $btnRenameCat.Add_Click({
        $cat = & $getSelectedCategory
        if ($cat -eq $favoriteCategory -or $cat -eq $recentCategory) { return }
        if ($script:PromptTemplates.Contains($cat)) {
            [void][System.Windows.Forms.MessageBox]::Show("内置分类不能重命名。", "内置分类")
            return
        }
        if (-not $script:CustomCats.Contains($cat)) { return }
        $name = Show-NamePrompt "新的分类名称" $cat $f
        if (-not $name -or $name -eq $cat) { return }
        if ($script:PromptTemplates.Contains($name) -or $script:CustomCats.Contains($name)) {
            [void][System.Windows.Forms.MessageBox]::Show("分类名称已经存在。", "名称重复")
            return
        }
        $script:CustomCats[$name] = $script:CustomCats[$cat]
        $script:CustomCats.Remove($cat)
        $script:CatOrder = @($script:CatOrder | ForEach-Object { if ($_ -eq $cat) { $name } else { $_ } })
        if ($script:TplOrder.ContainsKey($cat)) {
            $script:TplOrder[$name] = @($script:TplOrder[$cat])
            $script:TplOrder.Remove($cat)
        }
        & $saveStore | Out-Null
        & $refreshCategories $name
    })
    $btnDelCat.Add_Click({
        $cat = & $getSelectedCategory
        if (-not $cat -or $cat -eq $favoriteCategory -or $cat -eq $recentCategory) { return }
        if ($script:PromptTemplates.Contains($cat)) {
            if ([System.Windows.Forms.MessageBox]::Show("隐藏这个内置分类及其全部模板？可通过「恢复全部」还原。", "隐藏分类", "YesNo") -ne "Yes") { return }
            if ($script:HiddenCatsList -notcontains $cat) { $script:HiddenCatsList += $cat }
        } else {
            if (-not $script:CustomCats.Contains($cat)) { return }
            if ([System.Windows.Forms.MessageBox]::Show("彻底删除这个自定义分类及其全部模板？", "删除分类", "YesNo") -ne "Yes") { return }
            $script:CustomCats.Remove($cat)
            $script:CatOrder = @($script:CatOrder | Where-Object { $_ -ne $cat })
            if ($script:TplOrder.ContainsKey($cat)) { $script:TplOrder.Remove($cat) }
        }
        & $saveStore | Out-Null
        & $refreshAll
    })
    $menuRestoreCat.Add_Click({
        $cat = & $getSelectedCategory
        if (-not $cat -or $cat -eq $favoriteCategory -or $cat -eq $recentCategory) { return }
        if ($script:HiddenCats.ContainsKey($cat)) { $script:HiddenCats.Remove($cat) }
        $script:HiddenCatsList = @($script:HiddenCatsList | Where-Object { $_ -ne $cat })
        & $saveStore | Out-Null
        & $refreshAll
        & $setStatus "已恢复当前分类的内置模板"
    })
    $menuRestoreAll.Add_Click({
        if ([System.Windows.Forms.MessageBox]::Show("恢复全部内置分类和模板？不会删除自定义模板。", "恢复全部", "YesNo") -ne "Yes") { return }
        $script:HiddenCats = @{}
        $script:HiddenCatsList = @()
        & $saveStore | Out-Null
        & $refreshAll
        & $setStatus "已恢复全部内置分类与模板"
    })
    $menuExport.Add_Click({
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Filter = "模板包 (*.json)|*.json"
        $dlg.FileName = "prompt-templates.json"
        if ($dlg.ShowDialog($f) -ne "OK") { return }
        try {
            $obj = [ordered]@{
                schemaVersion = 2
                categories = [ordered]@{}
                hidden = [ordered]@{}
                hiddenCats = @($script:HiddenCatsList)
                catOrder = @($script:CatOrder)
                tplOrder = [ordered]@{}
                favorites = @($script:FavoriteTplKeys)
                recent = @($script:RecentTplKeys)
            }
            foreach ($cat in $script:CustomCats.Keys) {
                $inner = [ordered]@{}
                foreach ($name in $script:CustomCats[$cat].Keys) { $inner[$name] = $script:CustomCats[$cat][$name] }
                $obj.categories[$cat] = $inner
            }
            foreach ($cat in $script:HiddenCats.Keys) { $obj.hidden[$cat] = @($script:HiddenCats[$cat].Keys) }
            foreach ($cat in $script:TplOrder.Keys) { $obj.tplOrder[$cat] = @($script:TplOrder[$cat]) }
            $obj | ConvertTo-Json -Depth 8 | Set-Content $dlg.FileName -Encoding UTF8
            & $setStatus ("已导出到 {0}" -f $dlg.FileName)
        } catch {
            [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "导出失败")
        }
    })
    $menuImport.Add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = "模板包 (*.json)|*.json"
        if ($dlg.ShowDialog($f) -ne "OK") { return }
        try {
            $o = Get-Content $dlg.FileName -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o.PSObject.Properties.Name -notcontains "categories") { throw "文件中没有 categories 数据。" }
            $overwrite = [System.Windows.Forms.MessageBox]::Show("遇到同名模板时覆盖吗？选择「否」将保留现有模板。", "导入模板", "YesNoCancel")
            if ($overwrite -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
            foreach ($cat in $o.categories.PSObject.Properties) {
                if (-not $script:CustomCats.Contains($cat.Name)) { $script:CustomCats[$cat.Name] = [ordered]@{} }
                foreach ($tpl in $cat.Value.PSObject.Properties) {
                    if ($overwrite -eq [System.Windows.Forms.DialogResult]::No -and $script:CustomCats[$cat.Name].Contains($tpl.Name)) { continue }
                    $script:CustomCats[$cat.Name][$tpl.Name] = [string]$tpl.Value
                }
            }
            if ($o.PSObject.Properties.Name -contains "favorites") {
                $script:FavoriteTplKeys = @($script:FavoriteTplKeys + @($o.favorites | ForEach-Object { [string]$_ }) | Select-Object -Unique)
            }
            if ($o.PSObject.Properties.Name -contains "recent") {
                $script:RecentTplKeys = @(@($o.recent | ForEach-Object { [string]$_ }) + $script:RecentTplKeys | Select-Object -Unique | Select-Object -First 20)
            }
            & $saveStore | Out-Null
            & $refreshAll
            & $setStatus ("已导入 {0}" -f $dlg.FileName)
        } catch {
            [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "导入失败")
        }
    })

    $btnEditPos.Add_Click({
        $value = Show-TextEditor "编辑当前提示词" $txtPos.Text
        if ($null -ne $value) { $txtPos.Text = $value }
    })
    $btnEditNeg.Add_Click({
        $value = Show-TextEditor "编辑当前反向提示词" $txtNegView.Text
        if ($null -ne $value) { $txtNegView.Text = $value }
    })
    $btnSaveExit.Add_Click({
        if ($state.Dirty) {
            if (-not (& $saveCurrentTemplate)) { return }
        }
        $state.Commit = $true
        $f.Close()
    })
    $btnCancel.Add_Click({
        $state.Commit = $false
        $state.CancelRequested = $true
        $f.Close()
    })

    $lstCat.Add_ItemDrag({
        param($sender, $args)
        if ($txtSearch.Text.Trim()) { return }
        $item = $args.Item
        if ($item.Tag -eq $favoriteCategory -or $item.Tag -eq $recentCategory) { return }
        [void]$sender.DoDragDrop([string]$item.Tag, [System.Windows.Forms.DragDropEffects]::Move)
    })
    $lstCat.Add_DragEnter({ param($sender, $args) $args.Effect = [System.Windows.Forms.DragDropEffects]::Move })
    $lstCat.Add_DragDrop({
        param($sender, $args)
        $sourceCat = [string]$args.Data.GetData([string])
        $point = $sender.PointToClient([System.Windows.Forms.Cursor]::Position)
        $targetItem = $sender.GetItemAt($point.X, $point.Y)
        if (-not $targetItem -or $targetItem.Tag -eq $favoriteCategory -or $targetItem.Tag -eq $recentCategory) { return }
        $targetCat = [string]$targetItem.Tag
        if (-not $sourceCat -or $sourceCat -eq $targetCat) { return }
        $visible = @((& $getVisibleCategories) | ForEach-Object { [string]$_ })
        $sourceIndex = [array]::IndexOf($visible, $sourceCat)
        $targetIndex = [array]::IndexOf($visible, $targetCat)
        if ($sourceIndex -lt 0 -or $targetIndex -lt 0) { return }
        $list = New-Object System.Collections.ArrayList
        foreach ($item in $visible) { [void]$list.Add($item) }
        $moving = $list[$sourceIndex]
        $list.RemoveAt($sourceIndex)
        $list.Insert($targetIndex, $moving)
        $script:CatOrder = @($list)
        & $saveStore | Out-Null
        & $refreshCategories $sourceCat
    })

    $lstItem.Add_ItemDrag({
        param($sender, $args)
        $cat = & $getSelectedCategory
        if ($txtSearch.Text.Trim() -or $cat -eq $favoriteCategory -or $cat -eq $recentCategory) { return }
        if ($args.Item.Tag) { [void]$sender.DoDragDrop([string]$args.Item.Tag, [System.Windows.Forms.DragDropEffects]::Move) }
    })
    $lstItem.Add_DragEnter({ param($sender, $args) $args.Effect = [System.Windows.Forms.DragDropEffects]::Move })
    $lstItem.Add_DragDrop({
        param($sender, $args)
        $cat = & $getSelectedCategory
        if ($txtSearch.Text.Trim() -or $cat -eq $favoriteCategory -or $cat -eq $recentCategory) { return }
        $sourceKey = [string]$args.Data.GetData([string])
        $sourceInfo = & $splitKey $sourceKey
        $point = $sender.PointToClient([System.Windows.Forms.Cursor]::Position)
        $targetItem = $sender.GetItemAt($point.X, $point.Y)
        if (-not $sourceInfo -or -not $targetItem) { return }
        $targetInfo = & $splitKey ([string]$targetItem.Tag)
        if (-not $targetInfo -or $targetInfo.Category -ne $cat -or $sourceInfo.Name -eq $targetInfo.Name) { return }
        $names = @(& $getCategoryNames $cat)
        $sourceIndex = [array]::IndexOf($names, $sourceInfo.Name)
        $targetIndex = [array]::IndexOf($names, $targetInfo.Name)
        if ($sourceIndex -lt 0 -or $targetIndex -lt 0) { return }
        $list = New-Object System.Collections.ArrayList
        foreach ($name in $names) { [void]$list.Add($name) }
        $moving = $list[$sourceIndex]
        $list.RemoveAt($sourceIndex)
        $list.Insert($targetIndex, $moving)
        $script:TplOrder[$cat] = @($list)
        & $saveStore | Out-Null
        & $refreshTemplates
        & $selectTemplateKey $sourceKey
        & $loadSelectedTemplate
    })

    $f.Add_KeyDown({
        param($sender, $args)
        if ($args.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
            $f.Close()
            $args.SuppressKeyPress = $true
            return
        }
        if ($args.Control -and $args.KeyCode -eq [System.Windows.Forms.Keys]::F) {
            $txtSearch.Focus()
            $txtSearch.SelectAll()
            $args.SuppressKeyPress = $true
            return
        }
        if ($args.Control -and $args.KeyCode -eq [System.Windows.Forms.Keys]::N) {
            $btnSaveTpl.PerformClick()
            $args.SuppressKeyPress = $true
            return
        }
        if ($args.Control -and $args.KeyCode -eq [System.Windows.Forms.Keys]::S) {
            $btnSaveEdit.PerformClick()
            $args.SuppressKeyPress = $true
            return
        }
        if ($args.Control -and $args.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
            $btnSaveExit.PerformClick()
            $args.SuppressKeyPress = $true
            return
        }
        if ($args.Control -and $args.KeyCode -eq [System.Windows.Forms.Keys]::I) {
            if ($args.Shift) { $btnInsertNeg.PerformClick() } else { $btnInsertPos.PerformClick() }
            $args.SuppressKeyPress = $true
            return
        }
        if ($f.ActiveControl -is [System.Windows.Forms.TextBox]) { return }
        if ($args.KeyCode -eq [System.Windows.Forms.Keys]::Delete) {
            $btnDelTpl.PerformClick()
            $args.SuppressKeyPress = $true
        } elseif ($args.KeyCode -eq [System.Windows.Forms.Keys]::F2) {
            $btnRenameTpl.PerformClick()
            $args.SuppressKeyPress = $true
        }
    })

    $f.Add_FormClosing({
        param($sender, $eventArgs)
        if (-not $state.Commit -and -not $state.CancelRequested -and $state.Dirty) {
            $choice = [System.Windows.Forms.MessageBox]::Show("当前模板内容尚未保存。是否保存？", "未保存模板", "YesNoCancel")
            if ($choice -eq [System.Windows.Forms.DialogResult]::Cancel) { $eventArgs.Cancel = $true; return }
            if ($choice -eq [System.Windows.Forms.DialogResult]::Yes -and -not (& $saveCurrentTemplate)) {
                $eventArgs.Cancel = $true
                return
            }
        }
        if (-not $state.Commit -and -not $state.CancelRequested -and (& $promptSignature) -ne $originalSignature) {
            $choice = [System.Windows.Forms.MessageBox]::Show("主界面的提示词修改尚未保存。确定放弃并关闭吗？", "放弃修改", "YesNo")
            if ($choice -ne [System.Windows.Forms.DialogResult]::Yes) { $eventArgs.Cancel = $true }
        }
    })
    $f.Add_Shown({
        $working = [System.Windows.Forms.Screen]::FromControl($f).WorkingArea
        $targetWidth = [Math]::Max(1000, [Math]::Min($f.Width, $working.Width - 40))
        $targetHeight = [Math]::Max(650, [Math]::Min($f.Height, $working.Height - 40))
        $f.Size = New-Object System.Drawing.Size($targetWidth, $targetHeight)
        $f.Location = New-Object System.Drawing.Point(
            [int]($working.Left + ($working.Width - $f.Width) / 2),
            [int]($working.Top + ($working.Height - $f.Height) / 2)
        )
        $txtSearch.Focus()
    })
    $originalTemplateSize = Join-Path $script:TempDir "tplwin.json"
    if (Test-Path $originalTemplateSize) {
        try {
            $ts = Get-Content $originalTemplateSize -Raw -Encoding UTF8 | ConvertFrom-Json
            if ([int]$ts.width -ge 1000 -and [int]$ts.height -ge 650) {
                $f.Size = New-Object System.Drawing.Size([int]$ts.width, [int]$ts.height)
            }
        } catch {}
    }
    $f.Add_FormClosing({
        try {
            if ($f.WindowState -eq [System.Windows.Forms.FormWindowState]::Normal) {
                @{ width = $f.Width; height = $f.Height } | ConvertTo-Json | Set-Content $originalTemplateSize -Encoding UTF8
            }
        } catch {}
    })

    $lblTemplateTitle.Text = "模板"
    $lblTemplateType.Text = "模板内容"
    & $updateCounts
    & $refreshCategories
    if ($form -and $form.Visible) { [void]$f.ShowDialog($form) } else { [void]$f.ShowDialog() }
    if ($state.Commit) {
        $txtPrompt.Text = $txtPos.Text
        $txtNeg.Text = $txtNegView.Text
    }
}
