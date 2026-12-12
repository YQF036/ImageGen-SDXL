function New-GenerationState {
    return [pscustomobject]@{
        Id = [guid]::NewGuid().ToString()
        StartedAt = Get-Date
        CompletedAt = $null
        Mode = "txt"
        ModeLabel = "文生图"
        Prompt = ""
        Negative = ""
        Width = 0
        Height = 0
        Steps = 0
        Cfg = 0.0
        Seed = 0
        Count = 1
        Reference = $false
        Face = $false
        Pose = $false
        TwoStage = $false
        PostStages = @()
        BaseImage = ""
        FinalImage = ""
        Status = "starting"
        Error = ""
    }
}
