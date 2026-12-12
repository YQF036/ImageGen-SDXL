function Invoke-AppCleanup($config) {
    $report = [pscustomobject]@{
        RemovedInput = 0
        RemovedZeroOutput = 0
        RemovedExpiredOutput = 0
        RemovedTemp = 0
        Errors = @()
    }
    try {
        $limit = (Get-Date).AddDays(-[int]$config.InputRetentionDays)
        $inputDir = Join-Path $script:ComfyRoot "ComfyUI\input"
        if (Test-Path $inputDir) {
            $files = Get-ChildItem -LiteralPath $inputDir -File -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt $limit -and $_.Name -match '^(ref_|pose_|face_|swap_|swapui_|repairui_|post_|opt_)' }
            foreach ($file in $files) {
                try { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop; $report.RemovedInput++ }
                catch { $report.Errors += $_.Exception.Message }
            }
        }
    } catch { $report.Errors += $_.Exception.Message }

    try {
        if (Test-Path $config.OutputDir) {
            $zeroLimit = (Get-Date).AddDays(-1)
            $zeroFiles = Get-ChildItem -LiteralPath $config.OutputDir -Recurse -File -Filter "*.png" -ErrorAction SilentlyContinue |
                Where-Object { $_.Length -eq 0 -and $_.LastWriteTime -lt $zeroLimit }
            foreach ($file in $zeroFiles) {
                try { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop; $report.RemovedZeroOutput++ }
                catch { $report.Errors += $_.Exception.Message }
            }

            if ($config.OutputRetentionDays -gt 0) {
                $outputLimit = (Get-Date).AddDays(-[int]$config.OutputRetentionDays)
                $all = @(Get-ChildItem -LiteralPath $config.OutputDir -Recurse -File -Include "*.png","*.jpg","*.jpeg","*.webp" -ErrorAction SilentlyContinue |
                    Sort-Object LastWriteTime -Descending)
                $expired = @($all | Select-Object -Skip ([int]$config.OutputKeepMinimum) | Where-Object { $_.LastWriteTime -lt $outputLimit })
                foreach ($file in $expired) {
                    try { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop; $report.RemovedExpiredOutput++ }
                    catch { $report.Errors += $_.Exception.Message }
                }
            }
        }
    } catch { $report.Errors += $_.Exception.Message }

    try {
        if (Test-Path $config.TempDir) {
            $tempLimit = (Get-Date).AddDays(-[int]$config.TempRetentionDays)
            $keepNames = @("settings.json","custom_templates.json","timings.csv","window.json","tplwin.json","editor.json","prompt_history.json","generation_history.json")
            $files = Get-ChildItem -LiteralPath $config.TempDir -File -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt $tempLimit -and $keepNames -notcontains $_.Name }
            foreach ($file in $files) {
                try { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop; $report.RemovedTemp++ }
                catch { $report.Errors += $_.Exception.Message }
            }
        }
    } catch { $report.Errors += $_.Exception.Message }

    try {
        New-Item -ItemType Directory -Force -Path $config.TempDir | Out-Null
        @{
            time = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            removedInput = $report.RemovedInput
            removedZeroOutput = $report.RemovedZeroOutput
            removedExpiredOutput = $report.RemovedExpiredOutput
            removedTemp = $report.RemovedTemp
            errors = @($report.Errors)
        } | ConvertTo-Json -Depth 3 | Set-Content (Join-Path $config.TempDir "cleanup.log") -Encoding UTF8
    } catch {}
    return $report
}
