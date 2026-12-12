function Get-AppConfig($root) {
    $readInt = {
        param($name, $default)
        $value = 0
        $raw = [Environment]::GetEnvironmentVariable($name)
        if ($raw -and [int]::TryParse([string]$raw, [ref]$value) -and $value -ge 0) { return $value }
        return $default
    }
    return [pscustomobject]@{
        Root = $root
        OutputDir = Join-Path $root "output"
        TempDir = Join-Path $root "tmp"
        HistoryFile = Join-Path (Join-Path $root "tmp") "generation_history.json"
        OutputRetentionDays = & $readInt "IMAGEGEN_OUTPUT_RETENTION_DAYS" 365
        OutputKeepMinimum = & $readInt "IMAGEGEN_OUTPUT_KEEP_MINIMUM" 200
        InputRetentionDays = & $readInt "IMAGEGEN_INPUT_RETENTION_DAYS" 7
        TempRetentionDays = & $readInt "IMAGEGEN_TEMP_RETENTION_DAYS" 30
    }
}
