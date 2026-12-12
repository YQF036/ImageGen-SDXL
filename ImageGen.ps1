param([switch]$SelfTest, [switch]$RepairOnly)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

if (-not $SelfTest -and $env:IMAGEGEN_KEEP_CONSOLE -ne "1") {
    try {
        if (-not ("ImageGen.NativeConsole" -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace ImageGen {
    public static class NativeConsole {
        [DllImport("kernel32.dll")]
        public static extern bool FreeConsole();
    }
}
'@
        }
        [ImageGen.NativeConsole]::FreeConsole() | Out-Null
    } catch {}
}

$ProgressPreference = "SilentlyContinue"

if (-not ("ImageGen.NativeWindow" -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace ImageGen {
    public static class NativeWindow {
        [StructLayout(LayoutKind.Sequential)]
        public struct RECT {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int command);

        [DllImport("user32.dll")]
        private static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);

        [DllImport("user32.dll")]
        private static extern bool SystemParametersInfo(uint action, uint param, out RECT rect, uint update);

        [DllImport("user32.dll")]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr insertAfter, int x, int y, int width, int height, uint flags);

        public static void CenterWindow(IntPtr hWnd) {
            RECT window;
            RECT work;
            if (!GetWindowRect(hWnd, out window) || !SystemParametersInfo(0x0030, 0, out work, 0)) return;
            int width = window.Right - window.Left;
            int height = window.Bottom - window.Top;
            int x = work.Left + Math.Max(0, ((work.Right - work.Left) - width) / 2);
            int y = work.Top + Math.Max(0, ((work.Bottom - work.Top) - height) / 2);
            SetWindowPos(hWnd, IntPtr.Zero, x, y, 0, 0, 0x0015);
        }
    }
}
'@
}

if (-not ("ImageGen.PortWatcher" -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Net.Sockets;
using System.Threading.Tasks;

namespace ImageGen {
    public static class PortWatcher {
        public static Task<bool> WaitAsync(int port, int timeoutMilliseconds) {
            return Task.Run(() => {
                Stopwatch watch = Stopwatch.StartNew();
                while (watch.ElapsedMilliseconds < timeoutMilliseconds) {
                    TcpClient client = null;
                    try {
                        client = new TcpClient();
                        var task = client.ConnectAsync("127.0.0.1", port);
                        if (task.Wait(500) && client.Connected) return true;
                    } catch {
                    } finally {
                        if (client != null) client.Close();
                    }
                    System.Threading.Thread.Sleep(300);
                }
                return false;
            });
        }
    }
}
'@
}

if (-not ("ImageGen.ServerStarter" -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.IO;
using System.Net.Sockets;
using System.Threading.Tasks;

namespace ImageGen {
    public sealed class ServerStartupResult {
        public bool Ready { get; set; }
        public int StartedPid { get; set; }
        public string Error { get; set; }
    }

    public static class ServerStarter {
        private static bool CanConnect(int port) {
            TcpClient client = null;
            try {
                client = new TcpClient();
                var connect = client.ConnectAsync("127.0.0.1", port);
                return connect.Wait(500) && client.Connected;
            } catch {
                return false;
            } finally {
                if (client != null) client.Close();
            }
        }

        public static Task<ServerStartupResult> StartAndWaitAsync(
            string python,
            string launcher,
            string root,
            string stdoutPath,
            string stderrPath,
            int port,
            int timeoutMilliseconds) {
            return Task.Run(() => {
                if (CanConnect(port)) {
                    return new ServerStartupResult { Ready = true, StartedPid = 0, Error = "" };
                }
                Process process = null;
                StreamWriter stdoutWriter = null;
                StreamWriter stderrWriter = null;
                try {
                    ProcessStartInfo info = new ProcessStartInfo();
                    info.WorkingDirectory = root;
                    info.UseShellExecute = false;
                    info.CreateNoWindow = true;
                    info.RedirectStandardOutput = true;
                    info.RedirectStandardError = true;
                    if (File.Exists(python)) {
                        info.FileName = python;
                        info.Arguments = "-s \"ComfyUI\\main.py\" --windows-standalone-build --disable-auto-launch --lowvram";
                    } else if (File.Exists(launcher)) {
                        info.FileName = launcher;
                    } else {
                        return new ServerStartupResult { Ready = false, Error = "ComfyUI launcher not found", StartedPid = 0 };
                    }

                    stdoutWriter = new StreamWriter(new FileStream(stdoutPath, FileMode.Create, FileAccess.Write, FileShare.ReadWrite));
                    stderrWriter = new StreamWriter(new FileStream(stderrPath, FileMode.Create, FileAccess.Write, FileShare.ReadWrite));
                    stdoutWriter.AutoFlush = true;
                    stderrWriter.AutoFlush = true;

                    process = new Process();
                    process.StartInfo = info;
                    process.OutputDataReceived += (sender, args) => {
                        if (args.Data != null) {
                            try { lock (stdoutWriter) { stdoutWriter.WriteLine(args.Data); } } catch {}
                        }
                    };
                    process.ErrorDataReceived += (sender, args) => {
                        if (args.Data != null) {
                            try { lock (stderrWriter) { stderrWriter.WriteLine(args.Data); } } catch {}
                        }
                    };
                    process.Start();
                    process.BeginOutputReadLine();
                    process.BeginErrorReadLine();

                    var watch = Stopwatch.StartNew();
                    while (watch.ElapsedMilliseconds < timeoutMilliseconds) {
                        TcpClient client = null;
                        try {
                            client = new TcpClient();
                            var connect = client.ConnectAsync("127.0.0.1", port);
                            if (connect.Wait(500) && client.Connected) {
                                return new ServerStartupResult { Ready = true, StartedPid = process.Id, Error = "" };
                            }
                        } catch {
                        } finally {
                            if (client != null) client.Close();
                        }
                        System.Threading.Thread.Sleep(300);
                    }
                    try { if (!process.HasExited) process.Kill(); } catch {}
                    return new ServerStartupResult { Ready = false, StartedPid = process.Id, Error = "timeout" };
                } catch (Exception ex) {
                    try { if (process != null && !process.HasExited) process.Kill(); } catch {}
                    return new ServerStartupResult { Ready = false, StartedPid = 0, Error = ex.Message };
                }
            });
        }
    }
}
'@
}

$script:Root = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $script:Root) { $script:Root = (Get-Location).Path }
$script:WorkflowDir = Join-Path $script:Root "workflows"
$script:TempDir = Join-Path $script:Root "tmp"
$script:OutDir = Join-Path $script:Root "output"
$script:ComfyRoot = if (-not [string]::IsNullOrWhiteSpace($env:IMAGEGEN_COMFYUI_ROOT)) {
    [System.IO.Path]::GetFullPath($env:IMAGEGEN_COMFYUI_ROOT)
} else {
    Join-Path $script:Root "ComfyUI_windows_portable"
}
$script:ComfyInput = Join-Path $script:ComfyRoot "ComfyUI\input"
$script:ComfyLauncher = Join-Path $script:ComfyRoot "run_nvidia_gpu.bat"
$script:ComfyPython = Join-Path $script:ComfyRoot "python_embeded\python.exe"
$script:ComfyStdoutLog = Join-Path (Join-Path $script:Root "tmp") "comfyui-server.out.log"
$script:ComfyStderrLog = Join-Path (Join-Path $script:Root "tmp") "comfyui-server.err.log"
$script:Base = if (-not [string]::IsNullOrWhiteSpace($env:IMAGEGEN_COMFYUI_URL)) {
    ([string]$env:IMAGEGEN_COMFYUI_URL).TrimEnd("/")
} else {
    "http://127.0.0.1:8188"
}
$script:OllamaBase = if (-not [string]::IsNullOrWhiteSpace($env:IMAGEGEN_OLLAMA_URL)) {
    ([string]$env:IMAGEGEN_OLLAMA_URL).TrimEnd("/")
} else {
    "http://127.0.0.1:11434"
}
$script:OllamaExe = if (-not [string]::IsNullOrWhiteSpace($env:IMAGEGEN_OLLAMA_EXE)) {
    $env:IMAGEGEN_OLLAMA_EXE
} elseif ($env:LOCALAPPDATA) {
    Join-Path $env:LOCALAPPDATA "Programs\Ollama\ollama.exe"
} else {
    "ollama.exe"
}
$script:Checkpoint = if (-not [string]::IsNullOrWhiteSpace($env:IMAGEGEN_CHECKPOINT)) {
    $env:IMAGEGEN_CHECKPOINT
} else {
    "Juggernaut-XL-v9.safetensors"
}
$script:TimingFile = Join-Path $script:TempDir "timings.csv"
$script:SettingsFile = Join-Path $script:TempDir "settings.json"
$script:PromptHistoryFile = Join-Path $script:TempDir "prompt_history.json"
$script:PhaseFile = Join-Path $script:TempDir "phase.txt"
$script:RefPath = ""
$script:LastImage = ""
$script:ShowProgress = $false
$script:PosePath = ""
$script:FacePath = ""
$script:Busy = $false
$script:SpeedFactor = 1.0
$script:BaseEstimate = 0
$script:ComfyServerPid = 0
$script:ComfyLauncherPid = 0
$script:Closing = $false
$script:SkipServerCheck = $false
$script:ServerStartupTimer = $null
$script:ServerStartupStart = $null
$script:ServerStartupTask = $null
$script:PostStage = ""
$script:GeneratedBeforePost = ""
$script:CurrentBaseSeed = 0
$script:ActivePhaseFile = ""
New-Item -ItemType Directory -Force -Path $script:OutDir | Out-Null
New-Item -ItemType Directory -Force -Path $script:ComfyInput | Out-Null
New-Item -ItemType Directory -Force -Path $script:TempDir | Out-Null

$script:TemplateUiPath = Join-Path $script:Root "TemplateUI.ps1"
if (Test-Path $script:TemplateUiPath) { . $script:TemplateUiPath }

$script:SwapUiPath = Join-Path $script:Root "SwapUI.ps1"
if (Test-Path $script:SwapUiPath) { . $script:SwapUiPath }

$script:RepairUiPath = Join-Path $script:Root "RepairUI.ps1"
if (Test-Path $script:RepairUiPath) { . $script:RepairUiPath }

$script:PromptEditorUiPath = Join-Path $script:Root "PromptEditorUI.ps1"
if (Test-Path $script:PromptEditorUiPath) { . $script:PromptEditorUiPath }

$script:WorkflowOptimizerPath = Join-Path $script:Root "WorkflowOptimizer.ps1"
if (Test-Path $script:WorkflowOptimizerPath) { . $script:WorkflowOptimizerPath }

foreach ($moduleName in @("AppConfig.ps1", "CleanupManager.ps1", "GenerationState.ps1", "GenerationHistory.ps1")) {
    $modulePath = Join-Path $script:Root $moduleName
    if (Test-Path $modulePath) { . $modulePath }
}
$script:AppConfig = Get-AppConfig $script:Root
$script:CurrentGeneration = New-GenerationState
$script:CleanupReport = Invoke-AppCleanup $script:AppConfig

function Show-TextEditor($title, $text) {
    if (Get-Command Show-TextEditorModern -ErrorAction SilentlyContinue) {
        return (Show-TextEditorModern $title $text)
    }
    return (Show-TextEditorLegacy $title $text)
}

function Estimate-Seconds($w, $h, $steps, $count, $mode) {
    $px = [double]$w * [double]$h
    $base = 1.0e-6 * $px * [double]$steps
    switch ($mode) {
        "ref" { $base = $base * 1.2 }
        "fix" { $base = $base * 3.2 }
    }
    $t = $base * [double]$count
    if ($t -lt 10) { $t = 10 }
    return [int][math]::Round($t)
}

function Get-TimingEstimate($key, $fallback) {
    $file = $script:TimingFile
    if (Test-Path $file) {
        $vals = @()
        Get-Content $file -Encoding UTF8 -ErrorAction SilentlyContinue | ForEach-Object {
            $parts = $_ -split ','
            if ($parts.Count -eq 2 -and $parts[0] -eq $key) {
                $v = 0.0
                if ([double]::TryParse($parts[1], [ref]$v)) { $vals += $v }
            }
        }
        if ($vals.Count -gt 0) {
            $take = $vals | Select-Object -Last 5
            return [int][math]::Round(($take | Measure-Object -Average).Average)
        }
    }
    return [int]$fallback
}

function Save-Timing($key, $seconds) {
    $file = $script:TimingFile
    New-Item -ItemType Directory -Force -Path $script:TempDir | Out-Null
    Add-Content -Path $file -Value ("{0},{1}" -f $key, [math]::Round($seconds, 1)) -Encoding UTF8
}

function Get-PromptHistory {
    if (-not (Test-Path $script:PromptHistoryFile)) { return @() }
    try {
        $items = @(Get-Content $script:PromptHistoryFile -Raw -Encoding UTF8 | ConvertFrom-Json)
        return @($items | Where-Object { $_.positive -or $_.negative } | Select-Object -First 15)
    } catch {
        return @()
    }
}

function Save-PromptHistory($positive, $negative) {
    if (-not $positive -and -not $negative) { return }
    try {
        $items = @(Get-PromptHistory)
        $items = @($items | Where-Object { $_.positive -ne $positive -or $_.negative -ne $negative })
        $entry = [ordered]@{
            time = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
            positive = [string]$positive
            negative = [string]$negative
        }
        $result = @($entry) + @($items | Select-Object -First 14)
        $result | ConvertTo-Json -Depth 4 | Set-Content $script:PromptHistoryFile -Encoding UTF8
    } catch {}
}

function Clear-OllamaModels {
    try {
        $ps = Invoke-RestMethod -Uri "$($script:OllamaBase)/api/ps" -TimeoutSec 3
        if (-not $ps.models -or @($ps.models).Count -eq 0) { return $false }
        $exe = $script:OllamaExe
        if (-not (Test-Path $exe)) {
            $cmd = Get-Command ollama.exe -ErrorAction SilentlyContinue
            if ($cmd) { $exe = $cmd.Source }
        }
        if (-not (Test-Path $exe)) { return $false }
        foreach ($m in $ps.models) {
            try { & $exe stop $m.name 2>$null | Out-Null } catch {}
        }
        return $true
    } catch { return $false }
}

function Test-ComfyPort {
    $client = $null
    try {
        $uri = [uri]$script:Base
        $port = if ($uri.IsDefaultPort) {
            if ($uri.Scheme -eq "https") { 443 } else { 80 }
        } else {
            $uri.Port
        }
        $client = New-Object System.Net.Sockets.TcpClient
        $task = $client.ConnectAsync($uri.Host, $port)
        if (-not $task.Wait(500)) { return $false }
        return $client.Connected
    } catch {
        return $false
    } finally {
        if ($client) { $client.Close() }
    }
}

function Get-ComfyPortOwner {
    try {
        $uri = [uri]$script:Base
        if (-not $uri.IsLoopback) { return 0 }
        $port = if ($uri.IsDefaultPort) {
            if ($uri.Scheme -eq "https") { 443 } else { 80 }
        } else {
            $uri.Port
        }
        $listener = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction Stop |
            Select-Object -First 1
        if ($listener) { return [int]$listener.OwningProcess }
    } catch {}
    return 0
}

function Stop-ComfyServer {
    $targetPid = [int]$script:ComfyServerPid
    if ($targetPid -le 0) { $targetPid = Get-ComfyPortOwner }
    if ($targetPid -gt 0) {
        $process = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
        if ($process -and $process.ProcessName -match '^(python|pythonw)$') {
            try { Stop-Process -Id $targetPid -Force -ErrorAction Stop } catch {}
            for ($i = 0; $i -lt 20; $i++) {
                Start-Sleep -Milliseconds 200
                if (-not (Get-Process -Id $targetPid -ErrorAction SilentlyContinue)) { break }
            }
        }
    }
    if ($script:ComfyLauncherPid -gt 0) {
        try { Stop-Process -Id $script:ComfyLauncherPid -Force -ErrorAction SilentlyContinue } catch {}
    }
    $script:ComfyServerPid = 0
    $script:ComfyLauncherPid = 0
}

function Ensure-Server {
    if (Test-ComfyPort) {
        $script:ComfyServerPid = Get-ComfyPortOwner
        return $true
    }
    [System.Windows.Forms.Application]::DoEvents()

    try {
        if (Test-Path $script:ComfyPython) {
            $started = Start-Process -FilePath $script:ComfyPython `
                -ArgumentList @("-s", "ComfyUI\main.py", "--windows-standalone-build", "--disable-auto-launch", "--lowvram") `
                -WorkingDirectory $script:ComfyRoot `
                -WindowStyle Hidden `
                -RedirectStandardOutput $script:ComfyStdoutLog `
                -RedirectStandardError $script:ComfyStderrLog `
                -PassThru
            $script:ComfyServerPid = $started.Id
        } elseif (Test-Path $script:ComfyLauncher) {
            $started = Start-Process -FilePath $script:ComfyLauncher -WorkingDirectory $script:ComfyRoot -WindowStyle Hidden -PassThru
            $script:ComfyLauncherPid = $started.Id
        } else {
            return $false
        }
    } catch {
        return $false
    }

    $deadline = (Get-Date).AddSeconds(120)
    $started = Get-Date
    while ((Get-Date) -lt $deadline) {
        if ($script:Closing) { return $false }
        Start-Sleep -Milliseconds 500
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $elapsed = [int]((Get-Date) - $started).TotalSeconds
            $script:lblStatus.Text = "正在启动 ComfyUI 服务... $elapsed 秒"
        } catch {}
        if (Test-ComfyPort) {
            $script:ComfyServerPid = Get-ComfyPortOwner
            return $true
        }
    }
    return $false
}

function Start-ComfyServerAsyncLegacy {
    if (Test-ComfyPort) {
        $script:ComfyServerPid = Get-ComfyPortOwner
        return "ready"
    }
    $script:ServerStartupStart = Get-Date
    $startupScript = @'
param($Python, $Launcher, $Root, $Stdout, $Stderr)
$ProgressPreference = "SilentlyContinue"
try {
    if (Test-Path $Python) {
        $started = Start-Process -FilePath $Python `
            -ArgumentList @("-s", "ComfyUI\main.py", "--windows-standalone-build", "--disable-auto-launch", "--lowvram") `
            -WorkingDirectory $Root `
            -WindowStyle Hidden `
            -RedirectStandardOutput $Stdout `
            -RedirectStandardError $Stderr `
            -PassThru
        $startedPid = $started.Id
    } elseif (Test-Path $Launcher) {
        $started = Start-Process -FilePath $Launcher -WorkingDirectory $Root -WindowStyle Hidden -PassThru
        $startedPid = $started.Id
    } else {
        return [pscustomobject]@{ Ready = $false; Error = "ComfyUI launcher not found"; StartedPid = 0 }
    }
} catch {
    return [pscustomobject]@{ Ready = $false; Error = $_.Exception.Message; StartedPid = 0 }
}

for ($i = 0; $i -lt 240; $i++) {
    Start-Sleep -Milliseconds 500
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $task = $client.ConnectAsync("127.0.0.1", 8188)
        if ($task.Wait(500) -and $client.Connected) {
            return [pscustomobject]@{ Ready = $true; Error = ""; StartedPid = $startedPid }
        }
    } catch {
    } finally {
        if ($client) { $client.Close() }
    }
}
return [pscustomobject]@{ Ready = $false; Error = "timeout"; StartedPid = $startedPid }
'@

    if ($script:ServerStartupWorker) {
        try { $script:ServerStartupWorker.Stop() } catch {}
        try { $script:ServerStartupWorker.Dispose() } catch {}
    }
    $script:ServerStartupWorker = [powershell]::Create()
    $null = $script:ServerStartupWorker.AddScript($startupScript)
    $null = $script:ServerStartupWorker.AddArgument($script:ComfyPython)
    $null = $script:ServerStartupWorker.AddArgument($script:ComfyLauncher)
    $null = $script:ServerStartupWorker.AddArgument($script:ComfyRoot)
    $null = $script:ServerStartupWorker.AddArgument($script:ComfyStdoutLog)
    $null = $script:ServerStartupWorker.AddArgument($script:ComfyStderrLog)
    $script:ServerStartupHandle = $script:ServerStartupWorker.BeginInvoke()

    if ($script:ServerStartupTimer) {
        $script:ServerStartupTimer.Stop()
        $script:ServerStartupTimer.Dispose()
    }
    $script:ServerStartupTimer = New-Object System.Windows.Forms.Timer
    $script:ServerStartupTimer.Interval = 500
    $script:ServerStartupTimer.Add_Tick({
        if ($script:Closing) {
            $script:ServerStartupTimer.Stop()
            $script:Busy = $false
            $btnGen.Enabled = $true
            $btnCancel.Enabled = $false
            $progress.Visible = $false
            return
        }
        $elapsed = [int]((Get-Date) - $script:ServerStartupStart).TotalSeconds
        $script:lblStatus.Text = "ComfyUI 正在后台启动... $elapsed 秒"
        $workerState = $script:ServerStartupWorker.InvocationStateInfo.State
        if ($workerState -eq "Running") { return }
        $startupResult = $null
        try {
            $startupResult = $script:ServerStartupWorker.EndInvoke($script:ServerStartupHandle) | Select-Object -Last 1
        } catch {
            $startupResult = [pscustomobject]@{ Ready = $false; Error = $_.Exception.Message; StartedPid = 0 }
        }
        $script:ServerStartupWorker.Dispose()
        $script:ServerStartupWorker = $null
        $script:ServerStartupHandle = $null
        if ($startupResult -and $startupResult.Ready) {
            $script:ServerStartupTimer.Stop()
            $script:ComfyServerPid = Get-ComfyPortOwner
            $script:SkipServerCheck = $true
            $script:Busy = $false
            $progress.Visible = $false
            $btnCancel.Enabled = $false
            $btnGen.Enabled = $true
            $script:lblStatus.Text = "ComfyUI 已就绪，开始生成..."
            $btnGen.PerformClick()
            return
        }
        $script:ServerStartupTimer.Stop()
        $script:Busy = $false
        $progress.Visible = $false
        $btnGen.Enabled = $true
        $btnCancel.Enabled = $false
        $message = if ($startupResult -and $startupResult.Error) { $startupResult.Error } else { "未知错误" }
        $script:lblStatus.Text = "ComfyUI 启动失败：$message"
    })
    $script:ServerStartupTimer.Start()
    return "pending"
}

function Start-ComfyServerAsync {
    $script:ServerStartupStart = Get-Date
    $startMethod = [ImageGen.ServerStarter].GetMethod("StartAndWaitAsync")
    $startArguments = New-Object object[] 7
    $startArguments[0] = [string]$script:ComfyPython
    $startArguments[1] = [string]$script:ComfyLauncher
    $startArguments[2] = [string]$script:ComfyRoot
    $startArguments[3] = [string]$script:ComfyStdoutLog
    $startArguments[4] = [string]$script:ComfyStderrLog
    $startArguments[5] = [int]8188
    $startArguments[6] = [int]120000
    $script:ServerStartupTask = $startMethod.Invoke($null, $startArguments)
    if ($script:ServerStartupTimer) {
        $script:ServerStartupTimer.Stop()
        $script:ServerStartupTimer.Dispose()
    }
    $script:ServerStartupTimer = New-Object System.Windows.Forms.Timer
    $script:ServerStartupTimer.Interval = 250
    $script:ServerStartupTimer.Add_Tick({
        if ($script:Closing) {
            $script:ServerStartupTimer.Stop()
            $script:Busy = $false
            $btnGen.Enabled = $true
            $btnCancel.Enabled = $false
            $progress.Visible = $false
            return
        }
        $elapsed = [int]((Get-Date) - $script:ServerStartupStart).TotalSeconds
        $script:lblStatus.Text = "ComfyUI 正在后台启动... $elapsed 秒"
        if (-not $script:ServerStartupTask -or -not $script:ServerStartupTask.IsCompleted) { return }
        $startupResult = $null
        try { $startupResult = $script:ServerStartupTask.Result } catch {}
        $script:ServerStartupTimer.Stop()
        $script:ServerStartupTask = $null
        if ($startupResult -and $startupResult.Ready) {
            $script:ComfyServerPid = [int]$startupResult.StartedPid
            $script:SkipServerCheck = $true
            $script:Busy = $false
            $progress.Visible = $false
            $btnCancel.Enabled = $false
            $btnGen.Enabled = $true
            $script:lblStatus.Text = "ComfyUI 已就绪，开始生成..."
            $btnGen.PerformClick()
            return
        }
        $script:Busy = $false
        $progress.Visible = $false
        $btnGen.Enabled = $true
        $btnCancel.Enabled = $false
        $message = if ($startupResult -and $startupResult.Error) { $startupResult.Error } else { "启动失败" }
        $script:lblStatus.Text = "ComfyUI 启动失败：$message"
    })
    $script:ServerStartupTimer.Start()
    return "pending"
}

function Submit-AndFetch($wf, $outNode, $tag, $seed) {
    $payload = if ($wf.PSObject.Properties.Name -contains "prompt") { $wf } else { @{ prompt = $wf; client_id = "dsh-app" } }
    $json = $payload | ConvertTo-Json -Depth 30
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    try {
        $resp = Invoke-RestMethod -Uri "$($script:Base)/prompt" -Method Post -Body $bytes -ContentType "application/json; charset=utf-8"
    } catch {
        $body = $_.ErrorDetails.Message
        if (-not $body) { $body = $_.Exception.Message }
        return @{ Error = "提交失败: $body" }
    }
    $id = $resp.prompt_id
    $t0 = Get-Date
    $deadline = (Get-Date).AddMinutes(25)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 2000
        [System.Windows.Forms.Application]::DoEvents()
        if ($script:ShowProgress) {
            $el = [int]((Get-Date) - $t0).TotalSeconds
            $lblStatus.Text = "生成中… 已用 $el 秒"
            [System.Windows.Forms.Application]::DoEvents()
        }
        try { $hist = Invoke-RestMethod -Uri "$($script:Base)/history/$id" -TimeoutSec 5 } catch { continue }
        if ($null -eq $hist -or -not ($hist.PSObject.Properties.Name -contains $id)) { continue }
        $rec = $hist.$id
        if ($rec.status.status_str -eq "error") {
            $m = ($rec.status.messages | Where-Object { $_[0] -eq "execution_error" } | Select-Object -First 1)
            return @{ Error = $m[1].exception_message }
        }
        $out = $rec.outputs.$outNode
        if ($out -and $out.images) {
            $img = $out.images[0]
            $name = "{0:yyyyMMdd_HHmmss}_{1}_{2}.png" -f (Get-Date), $tag, $seed
            $path = Join-Path $script:OutDir $name
            $url = "$($script:Base)/view?filename=$([uri]::EscapeDataString($img.filename))&subfolder=$([uri]::EscapeDataString($img.subfolder))&type=$($img.type)"
            Invoke-WebRequest -Uri $url -OutFile $path -TimeoutSec 120 | Out-Null
            return @{ Path = $path }
        }
    }
    return @{ Error = "生成超时" }
}

function Build-Txt2Img($prompt, $negative, $seed, $w, $h, $steps, $cfg) {
    return @{
        "1" = @{ class_type = "CheckpointLoaderSimple"; inputs = @{ ckpt_name = $script:Checkpoint } }
        "2" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $prompt; clip = @("1", 1) } }
        "3" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $negative; clip = @("1", 1) } }
        "4" = @{ class_type = "EmptyLatentImage"; inputs = @{ width = $w; height = $h; batch_size = 1 } }
        "5" = @{ class_type = "KSampler"; inputs = @{ seed = $seed; steps = $steps; cfg = $cfg; sampler_name = "dpmpp_2m"; scheduler = "karras"; denoise = 1.0; model = @("1", 0); positive = @("2", 0); negative = @("3", 0); latent_image = @("4", 0) } }
        "6" = @{ class_type = "VAEDecode"; inputs = @{ samples = @("5", 0); vae = @("1", 2) } }
        "7" = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "app"; images = @("6", 0) } }
    }
}

function Build-Img2Img($prompt, $negative, $seed, $w, $h, $steps, $cfg, $denoise, $imageName) {
    return @{
        "1" = @{ class_type = "CheckpointLoaderSimple"; inputs = @{ ckpt_name = $script:Checkpoint } }
        "2" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $prompt; clip = @("1", 1) } }
        "3" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $negative; clip = @("1", 1) } }
        "4" = @{ class_type = "LoadImage"; inputs = @{ image = $imageName } }
        "5" = @{ class_type = "ImageScale"; inputs = @{ image = @("4", 0); upscale_method = "lanczos"; width = $w; height = $h; crop = "center" } }
        "6" = @{ class_type = "VAEEncode"; inputs = @{ pixels = @("5", 0); vae = @("1", 2) } }
        "7" = @{ class_type = "KSampler"; inputs = @{ seed = $seed; steps = $steps; cfg = $cfg; sampler_name = "dpmpp_2m"; scheduler = "karras"; denoise = $denoise; model = @("1", 0); positive = @("2", 0); negative = @("3", 0); latent_image = @("6", 0) } }
        "8" = @{ class_type = "VAEDecode"; inputs = @{ samples = @("7", 0); vae = @("1", 2) } }
        "9" = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "ref"; images = @("8", 0) } }
    }
}

function Build-ControlNetWorkflow($prompt, $negative, $seed, $w, $h, $steps, $cfg, $poseImage, $strength) {
    $p = (Get-Content (Join-Path $script:WorkflowDir "controlnet.json") -Raw -Encoding UTF8 | ConvertFrom-Json).prompt
    $p."2".inputs.text = $prompt
    $p."3".inputs.text = $negative
    $p."4".inputs.image = $poseImage
    $p."8".inputs.width = $w; $p."8".inputs.height = $h
    $p."9".inputs.width = $w; $p."9".inputs.height = $h
    $p."9".inputs.seed = $seed; $p."9".inputs.steps = $steps; $p."9".inputs.cfg = $cfg
    $p."7".inputs.strength = $strength
    return $p
}

function Build-RefWorkflow($prompt, $negative, $seed, $w, $h, $steps, $cfg, $poseName, $faceName, $strength, $refImage, $denoise, $faceWeight = 0.9, $twoStage = $false, $secondDenoise = 0.25) {
    $wf = @{}
    $wf["1"] = @{ class_type = "CheckpointLoaderSimple"; inputs = @{ ckpt_name = $script:Checkpoint } }
    $wf["2"] = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $prompt; clip = @("1", 1) } }
    $wf["3"] = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $negative; clip = @("1", 1) } }
    $pos = @("2", 0); $neg = @("3", 0)
    if ($poseName) {
        $wf["4"] = @{ class_type = "LoadImage"; inputs = @{ image = $poseName } }
        $wf["5"] = @{ class_type = "DWPreprocessor"; inputs = @{ image = @("4", 0); detect_hand = "enable"; detect_body = "enable"; detect_face = "enable"; resolution = 1024; bbox_detector = "yolox_l.onnx"; pose_estimator = "dw-ll_ucoco_384.onnx"; scale_stick_for_xinsir_cn = $true } }
        $wf["18"] = @{ class_type = "ImageScale"; inputs = @{ image = @("5", 0); upscale_method = "lanczos"; width = $w; height = $h; crop = "center" } }
        $wf["6"] = @{ class_type = "ControlNetLoader"; inputs = @{ control_net_name = "openpose-sdxl.safetensors" } }
        $wf["7"] = @{ class_type = "ControlNetApplyAdvanced"; inputs = @{ positive = $pos; negative = $neg; control_net = @("6", 0); image = @("18", 0); strength = $strength; start_percent = 0.0; end_percent = 1.0 } }
        $pos = @("7", 0); $neg = @("7", 1)
    }
    $modelRef = @("1", 0)
    if ($faceName) {
        $wf["12"] = @{ class_type = "LoadImage"; inputs = @{ image = $faceName } }
        $wf["20"] = @{ class_type = "UltralyticsDetectorProvider"; inputs = @{ model_name = "bbox/face_yolov8m.pt" } }
        $wf["21"] = @{ class_type = "BboxDetectorSEGS"; inputs = @{ bbox_detector = @("20", 0); image = @("12", 0); threshold = 0.5; dilation = 10; crop_factor = 3.0; drop_size = 10; labels = "all" } }
        $wf["22"] = @{ class_type = "SEGSToImageList"; inputs = @{ segs = @("21", 0) } }
        $wf["23"] = @{ class_type = "ImageFromBatch"; inputs = @{ image = @("22", 0); batch_index = 0; length = 1 } }
        $wf["13"] = @{ class_type = "IPAdapterModelLoader"; inputs = @{ ipadapter_file = "ip-adapter-plus-face_sdxl_vit-h.safetensors" } }
        $wf["14"] = @{ class_type = "CLIPVisionLoader"; inputs = @{ clip_name = "CLIP-ViT-H-14-laion2B-s32B-b79K.safetensors" } }
        $wf["15"] = @{ class_type = "IPAdapterAdvanced"; inputs = @{ model = $modelRef; ipadapter = @("13", 0); image = @("23", 0); clip_vision = @("14", 0); weight = [double]$faceWeight; weight_type = "linear"; combine_embeds = "concat"; start_at = 0.0; end_at = 0.9; embeds_scaling = "V only" } }
        $modelRef = @("15", 0)
    }
    if ($refImage) {
        $wf["16"] = @{ class_type = "LoadImage"; inputs = @{ image = $refImage } }
        $wf["19"] = @{ class_type = "ImageScale"; inputs = @{ image = @("16", 0); upscale_method = "lanczos"; width = $w; height = $h; crop = "center" } }
        $wf["17"] = @{ class_type = "VAEEncode"; inputs = @{ pixels = @("19", 0); vae = @("1", 2) } }
        $latentRef = @("17", 0)
        $denValue = $denoise
    } else {
        $wf["8"] = @{ class_type = "EmptyLatentImage"; inputs = @{ width = $w; height = $h; batch_size = 1 } }
        $latentRef = @("8", 0)
        $denValue = 1.0
    }
    $wf["9"] = @{ class_type = "KSampler"; inputs = @{ seed = $seed; steps = $steps; cfg = $cfg; sampler_name = "dpmpp_2m"; scheduler = "karras"; denoise = $denValue; model = $modelRef; positive = $pos; negative = $neg; latent_image = $latentRef } }
    $wf["10"] = @{ class_type = "VAEDecode"; inputs = @{ samples = @("9", 0); vae = @("1", 2) } }
    if ($twoStage -and $faceName) {
        $wf["30"] = @{ class_type = "VAEEncode"; inputs = @{ pixels = @("10", 0); vae = @("1", 2) } }
        # 面部身份已在第一阶段注入；第二阶段使用基础模型低强度收尾，避免重复 IPAdapter 放大高频噪点。
        $wf["31"] = @{ class_type = "KSampler"; inputs = @{ seed = $seed; steps = [Math]::Max(12, [int]($steps * 0.65)); cfg = $cfg; sampler_name = "dpmpp_2m"; scheduler = "karras"; denoise = [Math]::Max(0.15, [Math]::Min(0.30, [double]$secondDenoise)); model = @("1", 0); positive = $pos; negative = $neg; latent_image = @("30", 0) } }
        $wf["32"] = @{ class_type = "VAEDecode"; inputs = @{ samples = @("31", 0); vae = @("1", 2) } }
        $wf["33"] = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "ref_face2"; images = @("32", 0) } }
    } else {
        $wf["11"] = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "ref"; images = @("10", 0) } }
    }
    return $wf
}

function Get-AutoFixWorkflow($prompt, $negative, $seed, $w, $h, $steps, $cfg, $refImage, $denoise = 0.55) {
    $wfPath = Join-Path $script:WorkflowDir "autofix.json"
    if (-not (Test-Path $wfPath)) { throw "缺少工作流文件: $wfPath" }
    $obj = Get-Content $wfPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $p = $obj.prompt
    $p."2".inputs.text = $prompt
    $p."3".inputs.text = $negative
    $p."5".inputs.seed = $seed
    $p."5".inputs.steps = $steps
    $p."5".inputs.cfg = $cfg
    $p."5".inputs.denoise = if ($refImage) { [double]$denoise } else { 1.0 }
    $subSteps = [Math]::Max(15, [int]($steps * 0.8))
    $p."9".inputs.seed = $seed; $p."9".inputs.steps = $subSteps; $p."9".inputs.cfg = $cfg
    $p."12".inputs.seed = $seed; $p."12".inputs.steps = $subSteps; $p."12".inputs.cfg = $cfg
    $p."14".inputs.seed = $seed; $p."14".inputs.steps = $subSteps; $p."14".inputs.cfg = $cfg
    if ($p.PSObject.Properties.Name -contains "16") { $p."16".inputs.seed = $seed; $p."16".inputs.steps = $subSteps; $p."16".inputs.cfg = $cfg }
    if ($refImage) {
        $p | Add-Member -NotePropertyName "100" -NotePropertyValue @{ class_type = "LoadImage"; inputs = @{ image = $refImage } }
        $p | Add-Member -NotePropertyName "101" -NotePropertyValue @{ class_type = "ImageScale"; inputs = @{ image = @("100", 0); upscale_method = "lanczos"; width = $w; height = $h; crop = "center" } }
        $p | Add-Member -NotePropertyName "102" -NotePropertyValue @{ class_type = "VAEEncode"; inputs = @{ pixels = @("101", 0); vae = @("1", 2) } }
        $p."5".inputs.latent_image = @("102", 0)
    }
    return $obj
}

function Get-FaceFixWorkflow($prompt, $negative, $seed, $w, $h, $steps, $cfg) {
    $wfPath = Join-Path $script:WorkflowDir "facefix.json"
    if (-not (Test-Path $wfPath)) { throw "缺少工作流文件: $wfPath" }
    $obj = Get-Content $wfPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $p = $obj.prompt
    $p."2".inputs.text = $prompt
    $p."3".inputs.text = $negative
    $p."5".inputs.seed = $seed
    $p."5".inputs.steps = $steps
    $p."5".inputs.cfg = $cfg
    $sub = [Math]::Max(18, [int]($steps * 0.9))
    $p."14".inputs.seed = $seed
    $p."14".inputs.steps = $sub
    $p."14".inputs.cfg = $cfg
    return $obj
}
function Test-BlackImage($path) {
    try {
        if (-not $path -or -not (Test-Path $path)) { return $true }
        $im = [System.Drawing.Image]::FromFile($path)
        $bmp = New-Object System.Drawing.Bitmap $im
        $im.Dispose()
        $sum = 0.0; $sumSq = 0.0; $cnt = 0
        $minLum = 255.0; $maxLum = 0.0
        for ($bx = 0; $bx -lt $bmp.Width; $bx += [Math]::Max(1, [int]($bmp.Width / 20))) {
            for ($by = 0; $by -lt $bmp.Height; $by += [Math]::Max(1, [int]($bmp.Height / 20))) {
                $pp = $bmp.GetPixel($bx, $by)
                $lum = 0.2126 * $pp.R + 0.7152 * $pp.G + 0.0722 * $pp.B
                $sum += $lum
                $sumSq += $lum * $lum
                if ($lum -lt $minLum) { $minLum = $lum }
                if ($lum -gt $maxLum) { $maxLum = $lum }
                $cnt++
            }
        }
        $bmp.Dispose()
        if ($cnt -le 0) { return $true }
        $mean = $sum / $cnt
        $variance = [Math]::Max(0.0, ($sumSq / $cnt) - ($mean * $mean))
        $range = $maxLum - $minLum
        return ($mean -lt 4.0 -and $range -lt 4.0 -and $variance -lt 4.0)
    } catch { return $true }
}

function Build-SwapWorkflow(
    $targetName,
    $sourceName,
    $scale = 1,
    $detector = "retinaface_resnet50",
    $outW = 0,
    $outH = 0,
    $inputFaceIndex = 0,
    $sourceFaceIndex = 0,
    $faceRestoreModel = "none"
) {
    $wf = @{
        "1" = @{ class_type = "LoadImage"; inputs = @{ image = $targetName } }
        "2" = @{ class_type = "LoadImage"; inputs = @{ image = $sourceName } }
        "3" = @{ class_type = "ReActorFaceSwap"; inputs = @{ enabled = $true; input_image = @("1", 0); source_image = @("2", 0); swap_model = "inswapper_128.onnx"; facedetection = $detector; face_restore_model = [string]$faceRestoreModel; face_restore_visibility = 1.0; codeformer_weight = 0.5; detect_gender_input = "no"; detect_gender_source = "no"; input_faces_index = [string]$inputFaceIndex; source_faces_index = [string]$sourceFaceIndex; console_log_level = 1 } }
        "4" = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "swap"; images = @("3", 0) } }
    }
    if ($scale -gt 1) {
        $sw = [int]($outW * $scale); $sh = [int]($outH * $scale)
        if ($sw -lt 256) { $sw = 1024 }
        if ($sh -lt 256) { $sh = 1024 }
        $wf["5"] = @{ class_type = "ImageScale"; inputs = @{ image = @("1", 0); upscale_method = "lanczos"; width = $sw; height = $sh; crop = "center" } }
        $wf["6"] = @{ class_type = "ImageScaleBy"; inputs = @{ image = @("2", 0); upscale_method = "lanczos"; scale_by = [double]$scale } }
        $wf["7"] = @{ class_type = "ImageScale"; inputs = @{ image = @("3", 0); upscale_method = "lanczos"; width = [int]$outW; height = [int]$outH; crop = "center" } }
        $wf["3"].inputs.input_image = @("5", 0)
        $wf["3"].inputs.source_image = @("6", 0)
        $wf["4"].inputs.images = @("7", 0)
    }
    return $wf
}
function RepairMapPoint($x, $y) {
    if (-not $script:RepairImg) { return $null }
    $iw = $script:RepairImg.Width; $ih = $script:RepairImg.Height
    if ($iw -le 0 -or $ih -le 0) { return $null }
    $sc = [Math]::Min($script:RepairPic.Width / $iw, $script:RepairPic.Height / $ih)
    if ($sc -le 0) { return $null }
    $ox = ($script:RepairPic.Width - $iw * $sc) / 2
    $oy = ($script:RepairPic.Height - $ih * $sc) / 2
    $ix = ($x - $ox) / $sc
    $iy = ($y - $oy) / $sc
    if ($ix -lt 0 -or $iy -lt 0 -or $ix -gt $iw -or $iy -gt $ih) { return $null }
    return @([int]$ix, [int]$iy)
}

function RepairPaintMask($x, $y) {
    $pt = RepairMapPoint $x $y
    if (-not $pt) { return }
    $r = $script:RepairBrush
    $g1 = [System.Drawing.Graphics]::FromImage($script:RepairMask)
    $b1 = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
    $g1.FillEllipse($b1, ($pt[0] - $r), ($pt[1] - $r), ($r * 2), ($r * 2))
    $g1.Dispose(); $b1.Dispose()
    $g2 = [System.Drawing.Graphics]::FromImage($script:RepairDisp)
    $b2 = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(150, 255, 40, 40))
    $g2.FillEllipse($b2, ($pt[0] - $r), ($pt[1] - $r), ($r * 2), ($r * 2))
    $g2.Dispose(); $b2.Dispose()
    $script:RepairPic.Refresh()
}

$script:PromptTemplates = [ordered]@{}

function Show-NamePrompt($title, $default, $owner) {
    $nf = New-Object System.Windows.Forms.Form
    $nf.Text = $title
    $nf.Size = New-Object System.Drawing.Size(460, 190)
    $nf.StartPosition = "CenterParent"
    $nf.FormBorderStyle = "FixedDialog"
    $nf.MinimizeBox = $false
    $nf.MaximizeBox = $false
    $nf.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
    $nf.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = "名称"; $lbl.Location = New-Object System.Drawing.Point(14, 16); $lbl.AutoSize = $true
    $nf.Controls.Add($lbl)

    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Location = New-Object System.Drawing.Point(14, 40)
    $tb.Size = New-Object System.Drawing.Size(420, 26)
    $tb.Text = $default
    $nf.Controls.Add($tb)


    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = "确定"; $ok.Size = New-Object System.Drawing.Size(100, 32)
    $ok.Location = New-Object System.Drawing.Point(230, 90)
    $nf.Controls.Add($ok)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = "取消"; $cancel.Size = New-Object System.Drawing.Size(100, 32)
    $cancel.Location = New-Object System.Drawing.Point(340, 90)
    $nf.Controls.Add($cancel)

    $ok.Add_Click({ $nf.DialogResult = "OK"; $nf.Close() })
    $cancel.Add_Click({ $nf.DialogResult = "Cancel"; $nf.Close() })
    $nf.AcceptButton = $ok
    $nf.CancelButton = $cancel
    $nf.Add_Shown({ $tb.SelectAll(); $tb.Focus() })

    if ($owner -and $owner.Visible) { $r = $nf.ShowDialog($owner) } else { $r = $nf.ShowDialog() }
    if ($r -eq "OK") { return $tb.Text.Trim() }
    return ""
}
function Initialize-TemplateStore {
    $seedFile = Join-Path $script:Root "templates.json"
    if (-not (Test-Path $seedFile)) { return }
    try {
        $seed = Get-Content $seedFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($cat in $seed.PSObject.Properties) {
            $h = [ordered]@{}
            foreach ($t in $cat.Value.PSObject.Properties) { $h[$t.Name] = [string]$t.Value }
            $script:PromptTemplates[$cat.Name] = $h
        }
    } catch {}
}
Initialize-TemplateStore

function Ensure-CustomTemplatesLoaded {
    if ($script:CustomCats -and $script:CustomCats.Count -gt 0) { return }
    $script:CustomTplFile = Join-Path $script:TempDir "custom_templates.json"
    $script:CustomCats = [ordered]@{}
    if (-not (Test-Path $script:CustomTplFile)) { return }
    try {
        $o = Get-Content $script:CustomTplFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($o.PSObject.Properties.Name -contains "categories") {
            foreach ($cat in $o.categories.PSObject.Properties) {
                $h = [ordered]@{}
                foreach ($t in $cat.Value.PSObject.Properties) { $h[$t.Name] = [string]$t.Value }
                $script:CustomCats[$cat.Name] = $h
            }
        } else {
            $h = [ordered]@{}
            foreach ($t in $o.PSObject.Properties) { $h[$t.Name] = [string]$t.Value }
            if ($h.Count -gt 0) { $script:CustomCats["自定义"] = $h }
        }
    } catch {}
}
function Show-TemplateFormLegacy {
    $script:CustomTplFile = Join-Path $script:TempDir "custom_templates.json"
    $script:CustomCats = [ordered]@{}
    if (Test-Path $script:CustomTplFile) {
        try {
            $o = Get-Content $script:CustomTplFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o.PSObject.Properties.Name -contains "categories") {
                foreach ($cat in $o.categories.PSObject.Properties) {
                    $h = [ordered]@{}
                    foreach ($t in $cat.Value.PSObject.Properties) { $h[$t.Name] = [string]$t.Value }
                    $script:CustomCats[$cat.Name] = $h
                }
            } else {
                $h = [ordered]@{}
                foreach ($t in $o.PSObject.Properties) { $h[$t.Name] = [string]$t.Value }
                if ($h.Count -gt 0) { $script:CustomCats["自定义"] = $h }
            }
        } catch {}
    }
    $script:HiddenCats = @{}
    if (Test-Path $script:CustomTplFile) {
        try {
            $o2 = Get-Content $script:CustomTplFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o2.PSObject.Properties.Name -contains "hidden") {
                foreach ($cat in $o2.hidden.PSObject.Properties) {
                    $h = @{}
                    foreach ($k in $cat.Value) { $h[[string]$k] = $true }
                    $script:HiddenCats[$cat.Name] = $h
                }
            }
        } catch {}
    }

    $script:HiddenCatsList = @()
    if (Test-Path $script:CustomTplFile) {
        try {
            $o3 = Get-Content $script:CustomTplFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o3.PSObject.Properties.Name -contains "hiddenCats") { $script:HiddenCatsList = @($o3.hiddenCats) }
        } catch {}
    }
    $script:CatOrder = @()
    $script:TplOrder = @{}
    if (Test-Path $script:CustomTplFile) {
        try {
            $o4 = Get-Content $script:CustomTplFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o4.PSObject.Properties.Name -contains "catOrder") { $script:CatOrder = @($o4.catOrder) }
            if ($o4.PSObject.Properties.Name -contains "tplOrder") {
                foreach ($cp in $o4.tplOrder.PSObject.Properties) { $script:TplOrder[$cp.Name] = @($cp.Value) }
            }
        } catch {}
    }
    $SaveCats = {
        try {
            $obj = [ordered]@{ categories = [ordered]@{}; hidden = [ordered]@{} }
            foreach ($k in $script:CustomCats.Keys) {
                $inner = [ordered]@{}
                foreach ($t in $script:CustomCats[$k].Keys) { $inner[$t] = $script:CustomCats[$k][$t] }
                $obj.categories[$k] = $inner
            }
            foreach ($k in $script:HiddenCats.Keys) {
                $arr = @()
                foreach ($h in $script:HiddenCats[$k].Keys) { $arr += $h }
                $obj.hidden[$k] = $arr
            }
            $obj.hiddenCats = @($script:HiddenCatsList)
            $obj.catOrder = @($script:CatOrder)
            $obj.tplOrder = [ordered]@{}
            foreach ($ck in $script:TplOrder.Keys) { $obj.tplOrder[$ck] = @($script:TplOrder[$ck]) }
            $obj | ConvertTo-Json -Depth 6 | Set-Content $script:CustomTplFile -Encoding UTF8
        } catch {}
    }

    $f = New-Object System.Windows.Forms.Form
    $f.Text = "提示词模板"
    $f.Size = New-Object System.Drawing.Size(1400, 940)
    $script:TplSizeFile = Join-Path $script:TempDir "tplwin.json"
    try {
        if (Test-Path $script:TplSizeFile) {
            $ts = Get-Content $script:TplSizeFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ([int]$ts.width -ge 1200 -and [int]$ts.height -ge 780) {
                $f.Size = New-Object System.Drawing.Size([int]$ts.width, [int]$ts.height)
            }
        }
    } catch {}
    $f.MinimumSize = New-Object System.Drawing.Size(1200, 780)
    $f.StartPosition = "CenterParent"
    $f.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
    $f.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $f.MinimumSize = New-Object System.Drawing.Size(1200, 780)

    $lblCat = New-Object System.Windows.Forms.Label
    $lblCat.Text = "分类"; $lblCat.Location = New-Object System.Drawing.Point(12, 10); $lblCat.AutoSize = $true
    $f.Controls.Add($lblCat)
    $lblItem = New-Object System.Windows.Forms.Label
    $lblItem.Text = "模板"; $lblItem.Location = New-Object System.Drawing.Point(150, 10); $lblItem.AutoSize = $true
    $f.Controls.Add($lblItem)

    $lstCat = New-Object System.Windows.Forms.ListBox
    $lstCat.Location = New-Object System.Drawing.Point(12, 34); $lstCat.Size = New-Object System.Drawing.Size(130, 470)
    $f.Controls.Add($lstCat)

    $lstItem = New-Object System.Windows.Forms.ListBox
    $lstItem.Location = New-Object System.Drawing.Point(150, 34); $lstItem.Size = New-Object System.Drawing.Size(230, 470)
    $f.Controls.Add($lstItem)

    $lblTmpl = New-Object System.Windows.Forms.Label
    $lblTmpl.Text = "模板内容（可直接编辑）"; $lblTmpl.Location = New-Object System.Drawing.Point(400, 10); $lblTmpl.AutoSize = $true
    $f.Controls.Add($lblTmpl)
    $txtTmpl = New-Object System.Windows.Forms.TextBox
    $txtTmpl.Multiline = $true; $txtTmpl.ReadOnly = $false; $txtTmpl.ScrollBars = "Vertical"
    $txtTmpl.Location = New-Object System.Drawing.Point(400, 34); $txtTmpl.Size = New-Object System.Drawing.Size(400, 150)
    $f.Controls.Add($txtTmpl)



    $lblPos = New-Object System.Windows.Forms.Label
    $lblPos.Text = "当前提示词（可直接编辑）"; $lblPos.Location = New-Object System.Drawing.Point(400, 196); $lblPos.AutoSize = $true
    $f.Controls.Add($lblPos)
    $txtPos = New-Object System.Windows.Forms.TextBox
    $txtPos.Multiline = $true; $txtPos.ReadOnly = $false; $txtPos.ScrollBars = "Vertical"
    $txtPos.Location = New-Object System.Drawing.Point(400, 220); $txtPos.Size = New-Object System.Drawing.Size(400, 145)
    $f.Controls.Add($txtPos)

    $lblNeg = New-Object System.Windows.Forms.Label
    $lblNeg.Text = "当前反向提示词（可直接编辑）"; $lblNeg.Location = New-Object System.Drawing.Point(400, 376); $lblNeg.AutoSize = $true
    $f.Controls.Add($lblNeg)
    $txtNegView = New-Object System.Windows.Forms.TextBox
    $txtNegView.Multiline = $true; $txtNegView.ReadOnly = $false; $txtNegView.ScrollBars = "Vertical"
    $txtNegView.Location = New-Object System.Drawing.Point(400, 400); $txtNegView.Size = New-Object System.Drawing.Size(400, 145)
    $f.Controls.Add($txtNegView)

    $btnPos = New-Object System.Windows.Forms.Button
    $btnPos.Text = "插入到提示词"; $btnPos.Location = New-Object System.Drawing.Point(812, 72); $btnPos.Size = New-Object System.Drawing.Size(170, 32)
    $f.Controls.Add($btnPos)
    $btnNeg = New-Object System.Windows.Forms.Button
    $btnNeg.Text = "插入到反向提示词"; $btnNeg.Location = New-Object System.Drawing.Point(812, 110); $btnNeg.Size = New-Object System.Drawing.Size(170, 32)
    $f.Controls.Add($btnNeg)

    $btnSaveTpl = New-Object System.Windows.Forms.Button
    $btnSaveTpl.Text = "新建模板"; $btnSaveTpl.Location = New-Object System.Drawing.Point(12, 606); $btnSaveTpl.Size = New-Object System.Drawing.Size(110, 32)
    $f.Controls.Add($btnSaveTpl)
    $btnRenameTpl = New-Object System.Windows.Forms.Button
    $btnRenameTpl.Text = "重命名模板"; $btnRenameTpl.Location = New-Object System.Drawing.Point(130, 606); $btnRenameTpl.Size = New-Object System.Drawing.Size(110, 32)
    $f.Controls.Add($btnRenameTpl)
    $btnDelTpl = New-Object System.Windows.Forms.Button
    $btnDelTpl.Text = "删除模板"; $btnDelTpl.Location = New-Object System.Drawing.Point(248, 606); $btnDelTpl.Size = New-Object System.Drawing.Size(100, 32)
    $f.Controls.Add($btnDelTpl)

    $btnEditPos = New-Object System.Windows.Forms.Button
    $btnEditPos.Text = "编辑或调整"; $btnEditPos.Location = New-Object System.Drawing.Point(690, 194); $btnEditPos.Size = New-Object System.Drawing.Size(110, 24)
    $f.Controls.Add($btnEditPos)
    $btnEditNeg = New-Object System.Windows.Forms.Button
    $btnEditNeg.Text = "编辑或调整"; $btnEditNeg.Location = New-Object System.Drawing.Point(690, 374); $btnEditNeg.Size = New-Object System.Drawing.Size(110, 24)
    $f.Controls.Add($btnEditNeg)

    $btnSaveExit = New-Object System.Windows.Forms.Button
    $btnSaveExit.Text = "保存并退出"; $btnSaveExit.Location = New-Object System.Drawing.Point(782, 644); $btnSaveExit.Size = New-Object System.Drawing.Size(200, 44); $btnSaveExit.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 11, [System.Drawing.FontStyle]::Bold)
    $f.Controls.Add($btnSaveExit)
    $btnSaveEdit = New-Object System.Windows.Forms.Button
    $btnSaveEdit.Text = "保存当前模板内容"; $btnSaveEdit.Location = New-Object System.Drawing.Point(812, 34); $btnSaveEdit.Size = New-Object System.Drawing.Size(170, 32)
    $f.Controls.Add($btnSaveEdit)
    $btnRestore = New-Object System.Windows.Forms.Button
    $btnRestore.Text = "恢复内置分类与模板"; $btnRestore.Location = New-Object System.Drawing.Point(12, 650); $btnRestore.Size = New-Object System.Drawing.Size(170, 32)
    $f.Controls.Add($btnRestore)
    $btnNewCat = New-Object System.Windows.Forms.Button
    $btnNewCat.Text = "新建分类"; $btnNewCat.Location = New-Object System.Drawing.Point(12, 566); $btnNewCat.Size = New-Object System.Drawing.Size(110, 32)
    $f.Controls.Add($btnNewCat)
    $btnRenameCat = New-Object System.Windows.Forms.Button
    $btnRenameCat.Text = "重命名分类"; $btnRenameCat.Location = New-Object System.Drawing.Point(130, 566); $btnRenameCat.Size = New-Object System.Drawing.Size(110, 32)
    $f.Controls.Add($btnRenameCat)
    $btnDelCat = New-Object System.Windows.Forms.Button
    $btnDelCat.Text = "删除分类"; $btnDelCat.Location = New-Object System.Drawing.Point(248, 566); $btnDelCat.Size = New-Object System.Drawing.Size(100, 32)
    $f.Controls.Add($btnDelCat)

    $f.KeyPreview = $true
    $f.Add_KeyDown({ if ($_.KeyCode -eq "Escape") { $f.Close() } })

    $btnCatUp = New-Object System.Windows.Forms.Button
    $btnCatUp.Text = "分类上移"; $btnCatUp.Location = New-Object System.Drawing.Point(356, 566); $btnCatUp.Size = New-Object System.Drawing.Size(80, 32)
    $f.Controls.Add($btnCatUp)
    $btnCatDown = New-Object System.Windows.Forms.Button
    $btnCatDown.Text = "分类下移"; $btnCatDown.Location = New-Object System.Drawing.Point(442, 566); $btnCatDown.Size = New-Object System.Drawing.Size(80, 32)
    $f.Controls.Add($btnCatDown)
    $btnTplUp = New-Object System.Windows.Forms.Button
    $btnTplUp.Text = "模板上移"; $btnTplUp.Location = New-Object System.Drawing.Point(356, 606); $btnTplUp.Size = New-Object System.Drawing.Size(80, 32)
    $f.Controls.Add($btnTplUp)
    $btnTplDown = New-Object System.Windows.Forms.Button
    $btnTplDown.Text = "模板下移"; $btnTplDown.Location = New-Object System.Drawing.Point(442, 606); $btnTplDown.Size = New-Object System.Drawing.Size(80, 32)
    $f.Controls.Add($btnTplDown)
    $lblTip = New-Object System.Windows.Forms.Label
    $lblTip.Text = "内置模板可删除（记录为隐藏），点【恢复内置分类与模板】可还原；数据保存在 tmp\custom_templates.json。"
    $lblTip.Location = New-Object System.Drawing.Point(12, 700); $lblTip.AutoSize = $true
    $f.Controls.Add($lblTip)

    $sync = { $script:TplSync = $true; $txtPos.Text = $txtPrompt.Text; $txtNegView.Text = $txtNeg.Text; $script:TplSync = $false }
    $script:TplSync = $false
    $txtPos.Add_TextChanged({ if (-not $script:TplSync) { $txtPrompt.Text = $txtPos.Text } })
    $txtNegView.Add_TextChanged({ if (-not $script:TplSync) { $txtNeg.Text = $txtNegView.Text } })

    $isBuiltin = { param($cat) $script:PromptTemplates.Contains($cat) }

    $refreshItems = {
        $lstItem.Items.Clear()
        $txtTmpl.Text = ""
        $cat = [string]$lstCat.SelectedItem
        if (-not $cat) { return }
        $names = @()
        if ($script:PromptTemplates.Contains($cat)) {
            foreach ($k in $script:PromptTemplates[$cat].Keys) {
                if ($script:HiddenCats.ContainsKey($cat) -and $script:HiddenCats[$cat].ContainsKey($k)) { continue }
                $names += $k
            }
        }
        if ($script:CustomCats.Contains($cat)) {
            foreach ($k in $script:CustomCats[$cat].Keys) {
                if (-not ($script:PromptTemplates.Contains($cat) -and $script:PromptTemplates[$cat].Contains($k))) { $names += $k }
            }
        }
        $ordered = @()
        if ($script:TplOrder.ContainsKey($cat)) {
            foreach ($n in $script:TplOrder[$cat]) { if (($names -contains $n) -and -not ($ordered -contains $n)) { $ordered += $n } }
        }
        foreach ($n in $names) { if (-not ($ordered -contains $n)) { $ordered += $n } }
        foreach ($n in $ordered) { [void]$lstItem.Items.Add($n) }
        if ($lstItem.Items.Count -gt 0) { $lstItem.SelectedIndex = 0 }
    }
    $refreshCats = {
        $keep = [string]$lstCat.SelectedItem
        $lstCat.Items.Clear()
        $all = @()
        foreach ($k in $script:PromptTemplates.Keys) { if ($script:HiddenCatsList -contains $k) { continue }; $all += $k }
        foreach ($k in $script:CustomCats.Keys) { if (-not $script:PromptTemplates.Contains($k)) { $all += $k } }
        $ordered = @()
        foreach ($n in $script:CatOrder) { if (($all -contains $n) -and -not ($ordered -contains $n)) { $ordered += $n } }
        foreach ($n in $all) { if (-not ($ordered -contains $n)) { $ordered += $n } }
        foreach ($n in $ordered) { [void]$lstCat.Items.Add($n) }
        if ($keep -and $lstCat.Items.Contains($keep)) { $lstCat.SelectedItem = $keep }
        elseif ($lstCat.Items.Count -gt 0) { $lstCat.SelectedIndex = 0 }
    }

    $lstCat.Add_SelectedIndexChanged({ & $refreshItems })
    $lstItem.Add_SelectedIndexChanged({
        $cat = [string]$lstCat.SelectedItem
        $it = [string]$lstItem.SelectedItem
        if (-not $it) { $txtTmpl.Text = ""; return }
        if ($script:CustomCats.Contains($cat) -and $script:CustomCats[$cat].Contains($it)) {
            $txtTmpl.Text = [string]$script:CustomCats[$cat][$it]
        } elseif ($script:PromptTemplates.Contains($cat) -and $script:PromptTemplates[$cat].Contains($it)) {
            $txtTmpl.Text = [string]$script:PromptTemplates[$cat][$it]
        }
    })

    $insert = {
        param($target)
        $t = $txtTmpl.Text.Trim()
        if (-not $t) { return }
        $cur = $target.Text.Trim()
        if ($cur) { $target.Text = $cur.TrimEnd(", ") + ", " + $t } else { $target.Text = $t }
        & $sync
    }
    $btnPos.Add_Click({ & $insert $txtPrompt })
    $btnNeg.Add_Click({ & $insert $txtNeg })

    $askName = {
        param($title, $default)
        return (Show-NamePrompt $title $default $f)
    }

    $btnSaveTpl.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        $t = $txtTmpl.Text.Trim()
        if (-not $t) { $t = $txtPos.Text.Trim() }
        if (-not $t) {
            [void][System.Windows.Forms.MessageBox]::Show("【模板内容】为空，请先输入文字。", "无法保存")
            return
        }
        if (-not $cat) { return }
        $name = & $askName "新建模板名称" "新模板"
        if (-not $name) { return }
        if ($script:PromptTemplates.Contains($cat) -and $script:PromptTemplates[$cat].Contains($name)) {
            [void][System.Windows.Forms.MessageBox]::Show("这个名称和内置模板重复，请换一个名字。", "名称重复")
            return
        }
        if (-not $script:CustomCats.Contains($cat)) { $script:CustomCats[$cat] = [ordered]@{} }
        if ($script:CustomCats[$cat].Contains($name)) {
            if ([System.Windows.Forms.MessageBox]::Show("模板【$name】已存在，要覆盖吗？", "模板已存在", "YesNo") -ne "Yes") { return }
        }
        $script:CustomCats[$cat][$name] = $t
        & $SaveCats
        & $refreshItems
        try { $lstItem.SelectedItem = $name } catch {}
    })

    $btnRenameTpl.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        $it = [string]$lstItem.SelectedItem
        if ($script:PromptTemplates.Contains($cat) -and $script:PromptTemplates[$cat].Contains($it)) {
            $name = & $askName "新的模板名称" $it
            if (-not $name -or $name -eq $it) { return }
            if (-not $script:CustomCats.Contains($cat)) { $script:CustomCats[$cat] = [ordered]@{} }
            if ($script:CustomCats[$cat].Contains($name)) {
                [void][System.Windows.Forms.MessageBox]::Show("已经存在同名模板。", "名称重复")
                return
            }
            $script:CustomCats[$cat][$name] = [string]$script:PromptTemplates[$cat][$it]
            if (-not $script:HiddenCats.ContainsKey($cat)) { $script:HiddenCats[$cat] = @{} }
            $script:HiddenCats[$cat][$it] = $true
            & $SaveCats
            & $refreshItems
            try { $lstItem.SelectedItem = $name } catch {}
            return
        }
        if (-not $cat -or -not $it -or -not $script:CustomCats.Contains($cat) -or -not $script:CustomCats[$cat].Contains($it)) { return }
        $name = & $askName "新的模板名称" $it
        if (-not $name -or $name -eq $it) { return }
        $script:CustomCats[$cat][$name] = $script:CustomCats[$cat][$it]
        $script:CustomCats[$cat].Remove($it)
        & $SaveCats
        & $refreshItems
        try { $lstItem.SelectedItem = $name } catch {}
    })

    $btnDelTpl.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        $it = [string]$lstItem.SelectedItem
        if (-not $cat -or -not $it) { return }
        $res = [System.Windows.Forms.MessageBox]::Show("确定删除模板【$it】吗？", "删除模板", "YesNo")
        if ($res -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        $hadCustom = ($script:CustomCats.Contains($cat) -and $script:CustomCats[$cat].Contains($it))
        if ($hadCustom) {
            $script:CustomCats[$cat].Remove($it)
        }
        if ((-not $hadCustom) -and $script:PromptTemplates.Contains($cat) -and $script:PromptTemplates[$cat].Contains($it)) {
            if (-not $script:HiddenCats.ContainsKey($cat)) { $script:HiddenCats[$cat] = @{} }
            $script:HiddenCats[$cat][$it] = $true
        }
        & $SaveCats
        & $refreshItems
    })

    $btnRestore.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        if (-not $cat) { return }
        if ($script:HiddenCats.ContainsKey($cat)) { $script:HiddenCats.Remove($cat) }
        if ($script:HiddenCatsList.Count -gt 0) { $script:HiddenCatsList = @() }
        & $SaveCats
        & $refreshCats
        & $refreshItems
        [void][System.Windows.Forms.MessageBox]::Show("已恢复该分类下被隐藏的内置模板。", "恢复完成")
    })
    $btnCatUp.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        $idx = $lstCat.SelectedIndex
        if (-not $cat -or $idx -le 0) { return }
        $items = @(); foreach ($x in $lstCat.Items) { $items += [string]$x }
        $tmp = $items[$idx - 1]; $items[$idx - 1] = $items[$idx]; $items[$idx] = $tmp
        $script:CatOrder = @($items)
        & $SaveCats
        & $refreshCats
        try { $lstCat.SelectedItem = $cat } catch {}
    })
    $btnCatDown.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        $idx = $lstCat.SelectedIndex
        if (-not $cat -or $idx -lt 0 -or $idx -ge ($lstCat.Items.Count - 1)) { return }
        $items = @(); foreach ($x in $lstCat.Items) { $items += [string]$x }
        $tmp = $items[$idx + 1]; $items[$idx + 1] = $items[$idx]; $items[$idx] = $tmp
        $script:CatOrder = @($items)
        & $SaveCats
        & $refreshCats
        try { $lstCat.SelectedItem = $cat } catch {}
    })
    $btnTplUp.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        $tpl = [string]$lstItem.SelectedItem
        $idx = $lstItem.SelectedIndex
        if (-not $cat -or -not $tpl -or $idx -le 0) { return }
        $items = @(); foreach ($x in $lstItem.Items) { $items += [string]$x }
        $tmp = $items[$idx - 1]; $items[$idx - 1] = $items[$idx]; $items[$idx] = $tmp
        $script:TplOrder[$cat] = @($items)
        & $SaveCats
        & $refreshItems
        try { $lstItem.SelectedItem = $tpl } catch {}
    })
    $btnTplDown.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        $tpl = [string]$lstItem.SelectedItem
        $idx = $lstItem.SelectedIndex
        if (-not $cat -or -not $tpl -or $idx -lt 0 -or $idx -ge ($lstItem.Items.Count - 1)) { return }
        $items = @(); foreach ($x in $lstItem.Items) { $items += [string]$x }
        $tmp = $items[$idx + 1]; $items[$idx + 1] = $items[$idx]; $items[$idx] = $tmp
        $script:TplOrder[$cat] = @($items)
        & $SaveCats
        & $refreshItems
        try { $lstItem.SelectedItem = $tpl } catch {}
    })
    $btnNewCat.Add_Click({
        $name = & $askName "新建分类" "我的分类"
        if (-not $name) { return }
        if ($script:PromptTemplates.Contains($name)) {
            [void][System.Windows.Forms.MessageBox]::Show("这个名称和内置分类重复了。", "名称重复")
            return
        }
        if (-not $script:CustomCats.Contains($name)) { $script:CustomCats[$name] = [ordered]@{} }
        & $SaveCats
        & $refreshCats
        try { $lstCat.SelectedItem = $name } catch {}
        & $refreshItems
    })

    $btnRenameCat.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        if ($script:PromptTemplates.Contains($cat)) {
            [void][System.Windows.Forms.MessageBox]::Show("内置分类不能重命名。", "内置分类")
            return
        }
        if (-not $cat -or -not $script:CustomCats.Contains($cat)) { return }
        $name = & $askName "新的分类名称" $cat
        if (-not $name -or $name -eq $cat) { return }
        if ($script:PromptTemplates.Contains($name) -or $script:CustomCats.Contains($name)) {
            [void][System.Windows.Forms.MessageBox]::Show("这个名称已经存在。", "名称重复")
            return
        }
        $script:CustomCats[$name] = $script:CustomCats[$cat]
        $script:CustomCats.Remove($cat)
        & $SaveCats
        & $refreshCats
        try { $lstCat.SelectedItem = $name } catch {}
        & $refreshItems
    })

    $btnSaveExit.Add_Click({
        $txtPrompt.Text = $txtPos.Text
        $txtNeg.Text = $txtNegView.Text
        $f.Close()
    })
    $btnEditPos.Add_Click({
        $r = Show-TextEditor "编辑当前提示词" $txtPos.Text
        if ($null -ne $r) { $txtPos.Text = $r }
    })
    $btnEditNeg.Add_Click({
        $r = Show-TextEditor "编辑当前反向提示词" $txtNegView.Text
        if ($null -ne $r) { $txtNegView.Text = $r }
    })

    $btnSaveEdit.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        $it = [string]$lstItem.SelectedItem
        if (-not $cat -or -not $it) {
            [void][System.Windows.Forms.MessageBox]::Show("请先在列表里选择一个模板。", "未选择模板")
            return
        }
        $t = $txtTmpl.Text.Trim()
        if (-not $t) {
            [void][System.Windows.Forms.MessageBox]::Show("模板内容不能为空。", "内容为空")
            return
        }
        if (-not $script:CustomCats.Contains($cat)) { $script:CustomCats[$cat] = [ordered]@{} }
        $script:CustomCats[$cat][$it] = $t
        & $SaveCats
        & $refreshItems
        try { $lstItem.SelectedItem = $it } catch {}
        [void][System.Windows.Forms.MessageBox]::Show("已保存模板【$it】的修改。", "保存成功")
    })
    $btnDelCat.Add_Click({
        $cat = [string]$lstCat.SelectedItem
        if (-not $cat) { return }
        if ($script:PromptTemplates.Contains($cat)) {
            if ([System.Windows.Forms.MessageBox]::Show("确定删除内置分类【$cat】吗？可用【恢复内置】还原。", "删除分类", "YesNo") -ne "Yes") { return }
            if (-not ($script:HiddenCatsList -contains $cat)) { $script:HiddenCatsList += $cat }
            & $SaveCats
            & $refreshCats
            return
        }
        if (-not $script:CustomCats.Contains($cat)) { return }
        if ([System.Windows.Forms.MessageBox]::Show("确定删除分类【$cat】及其全部模板吗？", "删除分类", "YesNo") -ne "Yes") { return }
        $script:CustomCats.Remove($cat)
        & $SaveCats
        & $refreshCats
        & $refreshItems
    })

    & $refreshCats
    if ($lstCat.Items.Count -gt 0) { $lstCat.SelectedIndex = 0 }
    & $sync

    $saveTplSize = { try { if ($f.WindowState -eq [System.Windows.Forms.FormWindowState]::Normal) { @{ width = $f.Width; height = $f.Height } | ConvertTo-Json | Set-Content (Join-Path $script:TempDir "tplwin.json") -Encoding UTF8 } } catch {} }
    $f.Add_Resize({ & $saveTplSize })
    $f.Add_FormClosing({ & $saveTplSize })
    if ($form -and $form.Visible) { [void]$f.ShowDialog($form) } else { [void]$f.ShowDialog() }
    $txtPrompt.Text = $txtPos.Text
    $txtNeg.Text = $txtNegView.Text
}

function Show-TextEditorLegacy($title, $text) {
    Ensure-CustomTemplatesLoaded
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $title
    $f.Size = New-Object System.Drawing.Size(1400, 840)
    $script:EditorSizeFile = Join-Path $script:TempDir "editor.json"
    try {
        if (Test-Path $script:EditorSizeFile) {
            $es = Get-Content $script:EditorSizeFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ([int]$es.width -ge 1300) { $f.Width = [int]$es.width }
            if ([int]$es.height -ge 760) { $f.Height = [int]$es.height }
        }
    } catch {}
    $f.MinimumSize = New-Object System.Drawing.Size(1300, 760)
    $f.MaximumSize = New-Object System.Drawing.Size(3000, 2160)
    $f.FormBorderStyle = "Sizable"
    $f.MaximizeBox = $true
    $f.MinimizeBox = $true
    $f.StartPosition = "CenterParent"
    $f.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10)
    $f.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $f.ShowInTaskbar = $false

    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Multiline = $true
    $tb.ScrollBars = "Vertical"
    $tb.AcceptsReturn = $true
    $tb.ShortcutsEnabled = $true
    $tb.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 11)
    $tb.Location = New-Object System.Drawing.Point(12, 12)
    $tb.Size = New-Object System.Drawing.Size(480, 500)
    $tb.Anchor = "Top,Left"
    $f.Controls.Add($tb)
    $tb.Text = [string]$text

    $lblList = New-Object System.Windows.Forms.Label
    $lblList.Text = "短语（点一下选中）"; $lblList.AutoSize = $true
    $lblList.Location = New-Object System.Drawing.Point(500, 12)
    $f.Controls.Add($lblList)
    $lstPhrases = New-Object System.Windows.Forms.ListBox
    $lstPhrases.Location = New-Object System.Drawing.Point(500, 36)
    $lstPhrases.Size = New-Object System.Drawing.Size(235, 480)
    $lstPhrases.SelectionMode = "MultiExtended"
    $lstPhrases.Anchor = "Top,Left"
    $lblGroup = New-Object System.Windows.Forms.Label
    $lblGroup.Text = "模板（点一下整段选中）"; $lblGroup.AutoSize = $true
    $lblGroup.Location = New-Object System.Drawing.Point(743, 12)
    $f.Controls.Add($lblGroup)
    $lstTplGroup = New-Object System.Windows.Forms.ListBox
    $lstTplGroup.Location = New-Object System.Drawing.Point(743, 36)
    $lstTplGroup.Size = New-Object System.Drawing.Size(235, 480)
    $lstTplGroup.SelectionMode = "MultiExtended"
    $lstTplGroup.Anchor = "Top,Left"
    $f.Controls.Add($lstTplGroup)
    $lblGrpInfo = New-Object System.Windows.Forms.Label
    $lblGrpInfo.AutoSize = $true; $lblGrpInfo.Location = New-Object System.Drawing.Point(743, 520)
    $lblGrpInfo.Text = ""
    $f.Controls.Add($lblGrpInfo)
    $tplInner = { param($s) if ($s -match '^\((.+):([0-9]*\.?[0-9]+)\)$') { $matches[1] } else { $s } }
    $normPhrase = {
        param($s)
        $t = ([string]$s).Trim()
        while ($t -match '^\((.+):([0-9]*\.?[0-9]+)\)$') { $t = $matches[1].Trim() }
        $t = $t.TrimEnd('.', '。', ',', '，', '、', ';', '；')
        $t = ($t -replace '\s+', ' ').ToLower()
        return $t
    }
    $splitPhrases = {
        param($s)
        return @([string]$s -split '[,，、;；\r\n]+')
    }
    $tplTextOf = {
        param($name)
        foreach ($cat in $script:CustomCats.Keys) { if ($script:CustomCats[$cat].Contains($name)) { return [string]$script:CustomCats[$cat][$name] } }
        foreach ($cat in $script:PromptTemplates.Keys) { if ($script:PromptTemplates[$cat].Contains($name)) { return [string]$script:PromptTemplates[$cat][$name] } }
        return ""
    }
    $tplTextAt = {
        param($cat, $name)
        if ($script:CustomCats.Contains($cat) -and $script:CustomCats[$cat].Contains($name)) { return [string]$script:CustomCats[$cat][$name] }
        if ($script:PromptTemplates.Contains($cat) -and $script:PromptTemplates[$cat].Contains($name)) { return [string]$script:PromptTemplates[$cat][$name] }
        return ""
    }
    $updateWeightLabel = {
        $names = @($lstTplGroup.SelectedItems)
        if ($names.Count -eq 0) { $lblGrpInfo.Text = ""; return }
        $nmShow = if ($names.Count -eq 1) { [string]$names[0] } else { "多个模板" }
        $ws = @()
        foreach ($i in $lstPhrases.SelectedIndices) {
            $it = [string]$lstPhrases.Items[$i]
            if ($it -match '^\((.+):([0-9]*\.?[0-9]+)\)$') { $ws += [double]$matches[2] } else { $ws += 1.0 }
        }
        if ($ws.Count -eq 0) { $lblGrpInfo.Text = $nmShow + " ：未找到"; return }
        $mn = ($ws | Measure-Object -Minimum).Minimum
        $mx = ($ws | Measure-Object -Maximum).Maximum
        if ($mn -eq $mx) { $lblGrpInfo.Text = $nmShow + " ：权重 " + $mn.ToString("0.0") }
        else { $lblGrpInfo.Text = $nmShow + " ：权重 " + $mn.ToString("0.0") + " ~ " + $mx.ToString("0.0") }
    }

    $grpMap = @{}
    $refreshTplGroups = {
        $keepGrp = @($lstTplGroup.SelectedItems)
        $lstTplGroup.Items.Clear()
        $grpMap.Clear()
        $entries = @()
        $seen = @{}
        foreach ($cat in $script:PromptTemplates.Keys) {
            foreach ($n in $script:PromptTemplates[$cat].Keys) {
                if ($script:HiddenCats -and $script:HiddenCats.ContainsKey($cat) -and $script:HiddenCats[$cat].ContainsKey($n)) { continue }
                $k = "$cat|$n"
                if ($seen.ContainsKey($k)) { continue }
                $seen[$k] = $true
                $entries += [pscustomobject]@{ cat = $cat; name = $n }
            }
        }
        foreach ($cat in $script:CustomCats.Keys) {
            foreach ($n in $script:CustomCats[$cat].Keys) {
                $k = "$cat|$n"
                if ($seen.ContainsKey($k)) { continue }
                $seen[$k] = $true
                $entries += [pscustomobject]@{ cat = $cat; name = $n }
            }
        }
        $nameCount = @{}
        foreach ($en in $entries) { $nameCount[$en.name] = 1 + [int]$nameCount[$en.name] }
        $tbInners = @()
        foreach ($part in (& $splitPhrases $tb.Text)) { $tbInners += [string](& $normPhrase $part) }
        foreach ($en in $entries) {
            $txt = & $tplTextAt $en.cat $en.name
            if (-not $txt) { continue }
            $hit = $false
            foreach ($p in (& $splitPhrases $txt)) {
                $pi = [string](& $normPhrase $p)
                if ($pi -and ($tbInners -contains $pi)) { $hit = $true; break }
            }
            if (-not $hit) { continue }
            $label = if ([int]$nameCount[$en.name] -gt 1) { [string]$en.cat + "/" + [string]$en.name } else { [string]$en.name }
            [void]$lstTplGroup.Items.Add($label)
            $grpMap[$label] = $en
        }
        foreach ($k in $keepGrp) {
            $ix = $lstTplGroup.Items.IndexOf($k)
            if ($ix -ge 0) { $lstTplGroup.SetSelected($ix, $true) }
        }
        & $updateWeightLabel
    }
    $lstTplGroup.Add_SelectedIndexChanged({
        $labels = @($lstTplGroup.SelectedItems)
        if ($labels.Count -eq 0) { return }
        for ($i = 0; $i -lt $lstPhrases.Items.Count; $i++) { $lstPhrases.SetSelected($i, $false) }
        $want = @()
        foreach ($lb in $labels) {
            $en = $grpMap[[string]$lb]
            if (-not $en) { continue }
            $txt = & $tplTextAt $en.cat $en.name
            foreach ($p in (& $splitPhrases $txt)) { $want += [string](& $normPhrase $p) }
        }
        for ($i = 0; $i -lt $lstPhrases.Items.Count; $i++) {
            $it = [string]$lstPhrases.Items[$i]
            if ($want -contains [string](& $normPhrase $it)) { $lstPhrases.SetSelected($i, $true) }
        }
        & $updateWeightLabel
    })
    $tb.Add_TextChanged({ & $refreshTplGroups })
    $f.Controls.Add($lstPhrases)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = "确定"
    $ok.Size = New-Object System.Drawing.Size(90, 34)
    $ok.Location = New-Object System.Drawing.Point(790, 545)
    $ok.Anchor = "Top,Left"
    $f.Controls.Add($ok)

    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = "取消"
    $cancel.Size = New-Object System.Drawing.Size(90, 34)
    $cancel.Location = New-Object System.Drawing.Point(890, 545)
    $cancel.Anchor = "Top,Left"
    $f.Controls.Add($cancel)

    $btnStrong = New-Object System.Windows.Forms.Button
    $btnStrong.Text = "强化 +"; $btnStrong.Size = New-Object System.Drawing.Size(90, 34)
    $btnStrong.Location = New-Object System.Drawing.Point(12, 545)
    $btnStrong.Anchor = "Top,Left"
    $f.Controls.Add($btnStrong)
    $btnWeak = New-Object System.Windows.Forms.Button
    $btnWeak.Text = "弱化 −"; $btnWeak.Size = New-Object System.Drawing.Size(90, 34)
    $btnWeak.Location = New-Object System.Drawing.Point(110, 545)
    $btnWeak.Anchor = "Top,Left"
    $f.Controls.Add($btnWeak)
    $lblHint = New-Object System.Windows.Forms.Label
    $lblHint.Text = "选中词语或列表多选（Ctrl/Shift）后可强化/弱化或删除；Ctrl+↑/↓；Ctrl+Enter 确定，Esc 取消"; $lblHint.AutoSize = $true
    $lblHint.Location = New-Object System.Drawing.Point(12, 590)
    $lblHint.Anchor = "Top,Left"
    $f.Controls.Add($lblHint)
    $adjust = {
        param($delta)
        $targets = @()
        foreach ($i in $lstPhrases.SelectedIndices) { $targets += [string]$lstPhrases.Items[$i] }
        if ($targets.Count -gt 0) {
            $text = $tb.Text
            $jobs = @()
            foreach ($t in $targets) {
                $idx = $text.IndexOf($t)
                if ($idx -lt 0) { continue }
                $inner = $t
                $w = 1.0
                if ($t -match '^\((.+):([0-9]*\.?[0-9]+)\)$') {
                    $inner = $matches[1]
                    $parsed = 0.0
                    if ([double]::TryParse($matches[2], [ref]$parsed)) { $w = $parsed }
                }
                $nw = [Math]::Round($w + $delta, 2)
                if ($nw -lt 0.5) { $nw = 0.5 }
                if ($nw -gt 1.6) { $nw = 1.6 }
                $wt = $nw.ToString("0.00").TrimEnd("0").TrimEnd(".")
                $jobs += @{ idx = $idx; len = $t.Length; txt = "(" + $inner + ":" + $wt + ")" }
            }
            $jobs = $jobs | Sort-Object { $_.idx } -Descending
            foreach ($j in $jobs) {
                $text = $text.Substring(0, $j.idx) + $j.txt + $text.Substring($j.idx + $j.len)
            }
            $undo.Push($tb.Text)
            $tb.Text = $text
            & $refreshPhrases
            return
        }
        if ($tb.SelectionLength -le 0) {
            [void][System.Windows.Forms.MessageBox]::Show("请先在文本框中选中词语，或在右侧列表里多选短语（Ctrl/Shift）。", "未选中文字")
            return
        }
        $sel = $tb.SelectedText
        $inner = $sel
        $w = 1.0
        if ($sel -match '^\((.+):([0-9]*\.?[0-9]+)\)$') {
            $inner = $matches[1]
            $parsed = 0.0
            if ([double]::TryParse($matches[2], [ref]$parsed)) { $w = $parsed }
        }
        $nw = [Math]::Round($w + $delta, 2)
        if ($nw -lt 0.5) { $nw = 0.5 }
        if ($nw -gt 1.6) { $nw = 1.6 }
        $wtext = $nw.ToString("0.00").TrimEnd("0").TrimEnd(".")
        $undo.Push($tb.Text)
        $tb.SelectedText = "(" + $inner + ":" + $wtext + ")"
        $tb.SelectionStart = $tb.SelectionStart + $tb.SelectionLength
        $tb.SelectionLength = 0
        & $refreshPhrases
    }
    $btnRefresh = New-Object System.Windows.Forms.Button
    $btnRefresh.Text = "刷新列表"; $btnRefresh.Size = New-Object System.Drawing.Size(90, 34)
    $btnRefresh.Location = New-Object System.Drawing.Point(208, 545)
    $btnRefresh.Anchor = "Top,Left"
    $f.Controls.Add($btnRefresh)
    $btnDelSel = New-Object System.Windows.Forms.Button
    $btnDelSel.Text = "删除选中"; $btnDelSel.Size = New-Object System.Drawing.Size(100, 34)
    $btnDelSel.Location = New-Object System.Drawing.Point(306, 545)
    $btnDelSel.Anchor = "Top,Left"
    $f.Controls.Add($btnDelSel)
    $undo = New-Object System.Collections.Stack
    $btnUndo = New-Object System.Windows.Forms.Button
    $btnUndo.Text = "撤销"; $btnUndo.Size = New-Object System.Drawing.Size(80, 34)
    $btnUndo.Location = New-Object System.Drawing.Point(414, 545)
    $btnUndo.Anchor = "Top,Left"
    $f.Controls.Add($btnUndo)
    $refreshPhrases = {
        $keep = @($lstPhrases.SelectedIndices)
        $lstPhrases.Items.Clear()
        $parts = & $splitPhrases $tb.Text
        foreach ($p in $parts) {
            $t = $p.Trim()
            if ($t.Length -gt 1) { [void]$lstPhrases.Items.Add($t) }
        }
        foreach ($i in $keep) {
            if ($i -ge 0 -and $i -lt $lstPhrases.Items.Count) { $lstPhrases.SetSelected($i, $true) }
        }
        & $updateWeightLabel
    }
    $btnRefresh.Add_Click({ & $refreshPhrases })
    $lstPhrases.Add_SelectedIndexChanged({
        $t = [string]$lstPhrases.SelectedItem
        if (-not $t) { return }
        $idx = $tb.Text.IndexOf($t)
        if ($idx -ge 0) {
            $tb.SelectionStart = $idx
            $tb.SelectionLength = $t.Length
            $tb.ScrollToCaret()
            $tb.Focus()
        }
    })
    $btnDelSel.Add_Click({
        $sel = @()
        foreach ($i in $lstPhrases.SelectedIndices) { $sel += [string](& $normPhrase $lstPhrases.Items[$i]) }
        foreach ($lb in @($lstTplGroup.SelectedItems)) {
            $en = $grpMap[[string]$lb]
            if (-not $en) { continue }
            $txt = & $tplTextAt $en.cat $en.name
            foreach ($p in (& $splitPhrases $txt)) { $sel += [string](& $normPhrase $p) }
        }
        $sel = @($sel | Where-Object { $_ } | Select-Object -Unique)
        if ($sel.Count -eq 0) {
            [void][System.Windows.Forms.MessageBox]::Show("请先在短语或模板列表里多选要删除的内容（Ctrl/Shift）。", "未选中")
            return
        }
        $keep = @()
        foreach ($t in (& $splitPhrases $tb.Text)) {
            $n = [string](& $normPhrase $t)
            if ($n -and ($sel -notcontains $n)) { $keep += $t.Trim() }
        }
        $undo.Push($tb.Text)
        $tb.Text = ($keep -join ", ")
        & $refreshPhrases
        & $refreshTplGroups
    })
    $btnUndo.Add_Click({
        if ($undo.Count -gt 0) {
            $tb.Text = [string]$undo.Pop()
            & $refreshPhrases
            & $refreshTplGroups
        } else {
            [void][System.Windows.Forms.MessageBox]::Show("没有可撤销的操作。", "撤销")
        }
    })
    $btnStrong.Add_Click({ & $adjust 0.1 })
    $btnWeak.Add_Click({ & $adjust -0.1 })
    $tb.Add_KeyDown({
        if ($_.Control -and $_.KeyCode -eq "Up") { & $adjust 0.1; $_.SuppressKeyPress = $true }
        if ($_.Control -and $_.KeyCode -eq "Down") { & $adjust -0.1; $_.SuppressKeyPress = $true }
    })
    $ok.Add_Click({ $f.DialogResult = "OK"; $f.Close() })
    $cancel.Add_Click({ $f.DialogResult = "Cancel"; $f.Close() })
    $tb.Add_KeyDown({
        if ($_.Control -and $_.KeyCode -eq "Enter") { $f.DialogResult = "OK"; $f.Close() }
    })

    $f.Add_Shown({
        & $refreshPhrases
        & $refreshTplGroups
        $tb.SelectionStart = $tb.Text.Length
        $f.Activate()
        $f.BeginInvoke([Action]{
            $tb.Focus()
            $tb.SelectionStart = $tb.Text.Length
        }) | Out-Null
    })
    $layoutEditor = {
        $sc = 1.0
        try {
            $p1 = $tb.PointToScreen((New-Object System.Drawing.Point(0, 0)))
            $p2 = $f.PointToScreen((New-Object System.Drawing.Point(0, 0)))
            $rt = $p1.Y - $p2.Y
            if ($tb.Top -gt 0 -and $rt -gt 0) { $sc = [double]$rt / [double]$tb.Top }
        } catch {}
        $cw = [int]$f.ClientSize.Width
        $ch = [int]$f.ClientSize.Height
        $m = 12; $gap = 10
        $avail = [Math]::Max(600, $cw - 2 * $m - 2 * $gap)
        $w1 = [int]($avail * 0.46)
        $w2 = [int]($avail * 0.27)
        $w3 = $avail - $w1 - $w2
        $tb.Left = $m; $tb.Width = $w1
        $lstPhrases.Left = $m + $w1 + $gap; $lstPhrases.Width = $w2
        $lstTplGroup.Left = $lstPhrases.Left + $w2 + $gap; $lstTplGroup.Width = $w3
        $lblList.Left = $lstPhrases.Left
        $lblGroup.Left = $lstTplGroup.Left
        $lblGrpInfo.Left = $lstTplGroup.Left
        $tb.Height = [Math]::Max(220, $ch - 136)
        $lh = [Math]::Max(160, $ch - 136)
        $lstPhrases.Height = $lh
        $lstTplGroup.Height = $lh
        $by = $ch - 60
        $btnStrong.Top = $by; $btnWeak.Top = $by; $btnRefresh.Top = $by; $btnDelSel.Top = $by; $btnUndo.Top = $by
        $ok.Top = $by; $cancel.Top = $by
        $ok.Left = [Math]::Max(300, $cw - 210)
        $cancel.Left = [Math]::Max(410, $cw - 110)
        $lblGrpInfo.Top = $ch - 96
        $lblHint.Top = [Math]::Max($by + 34, $ch - 18)
    }
    $f.Add_Resize({ if ($f.WindowState -ne [System.Windows.Forms.FormWindowState]::Minimized) { & $layoutEditor } })
    $f.Add_Shown({ & $layoutEditor })
    $f.Add_FormClosing({ try { @{ width = $f.Width; height = $f.Height } | ConvertTo-Json | Set-Content $script:EditorSizeFile -Encoding UTF8 } catch {} })
    $f.AcceptButton = $null
    $f.ActiveControl = $tb

    if ($f.ShowDialog() -eq "OK") { return $tb.Text }
    return $null
}

function Show-RepairFormLegacy {
    $rf = New-Object System.Windows.Forms.Form
    $rf.Text = "手动修复肢体（涂抹重绘）"
    $rf.Size = New-Object System.Drawing.Size(1000, 780)
    $rf.StartPosition = "CenterParent"
    $rf.FormBorderStyle = "Sizable"
    $rf.MinimumSize = New-Object System.Drawing.Size(820, 620)
    $rf.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
    $rf.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None

    $script:RepairImg = $null
    $script:RepairMask = $null
    $script:RepairDisp = $null
    $script:RepairPath = ""
    $script:RepairDrawing = $false
    $script:RepairBrush = 24

    $left = New-Object System.Windows.Forms.Panel
    $left.Dock = "Fill"
    $right = New-Object System.Windows.Forms.Panel
    $right.Dock = "Fill"
    $tbl = New-Object System.Windows.Forms.TableLayoutPanel
    $tbl.Dock = "Fill"
    $tbl.ColumnCount = 2
    $tbl.RowCount = 1
    $csL = New-Object System.Windows.Forms.ColumnStyle
    $csL.SizeType = [System.Windows.Forms.SizeType]::Absolute
    $csL.Width = 380
    $csR = New-Object System.Windows.Forms.ColumnStyle
    $csR.SizeType = [System.Windows.Forms.SizeType]::Percent
    $csR.Width = 100
    $tbl.ColumnStyles.Add($csL)
    $tbl.ColumnStyles.Add($csR)
    $rs = New-Object System.Windows.Forms.RowStyle
    $rs.SizeType = [System.Windows.Forms.SizeType]::Percent
    $rs.Height = 100
    $tbl.RowStyles.Add($rs)
    $tbl.Controls.Add($left, 0, 0)
    $tbl.Controls.Add($right, 1, 0)
    $rf.Controls.Add($tbl)

    $rf.KeyPreview = $true
    $rf.Add_KeyDown({ if ($_.KeyCode -eq "Escape") { $rf.Close() } })

    $btnCatUp = New-Object System.Windows.Forms.Button
    $btnCatUp.Text = "分类上移"; $btnCatUp.Location = New-Object System.Drawing.Point(356, 566); $btnCatUp.Size = New-Object System.Drawing.Size(80, 32)
    $rf.Controls.Add($btnCatUp)
    $btnCatDown = New-Object System.Windows.Forms.Button
    $btnCatDown.Text = "分类下移"; $btnCatDown.Location = New-Object System.Drawing.Point(442, 566); $btnCatDown.Size = New-Object System.Drawing.Size(80, 32)
    $rf.Controls.Add($btnCatDown)
    $btnTplUp = New-Object System.Windows.Forms.Button
    $btnTplUp.Text = "模板上移"; $btnTplUp.Location = New-Object System.Drawing.Point(356, 606); $btnTplUp.Size = New-Object System.Drawing.Size(80, 32)
    $rf.Controls.Add($btnTplUp)
    $btnTplDown = New-Object System.Windows.Forms.Button
    $btnTplDown.Text = "模板下移"; $btnTplDown.Location = New-Object System.Drawing.Point(442, 606); $btnTplDown.Size = New-Object System.Drawing.Size(80, 32)
    $rf.Controls.Add($btnTplDown)
    $lblTip = New-Object System.Windows.Forms.Label
    $lblTip.Text = "① 选择图片   ② 涂抹肢体   ③ 开始修复"
    $lblTip.AutoSize = $true
    $lblTip.Location = New-Object System.Drawing.Point(12, 12)
    $left.Controls.Add($lblTip)

    $btnPick = New-Object System.Windows.Forms.Button
    $btnPick.Text = "选择图片..."; $btnPick.Location = New-Object System.Drawing.Point(12, 40)
    $btnPick.Size = New-Object System.Drawing.Size(110, 30)
    $left.Controls.Add($btnPick)

    $lblFile = New-Object System.Windows.Forms.Label
    $lblFile.Text = "未选择"; $lblFile.AutoEllipsis = $true
    $lblFile.Location = New-Object System.Drawing.Point(130, 46); $lblFile.Size = New-Object System.Drawing.Size(220, 20)
    $left.Controls.Add($lblFile)

    $lblBrush = New-Object System.Windows.Forms.Label
    $lblBrush.Text = "笔刷"; $lblBrush.AutoSize = $true
    $lblBrush.Location = New-Object System.Drawing.Point(12, 84)
    $left.Controls.Add($lblBrush)

    $tbBrush = New-Object System.Windows.Forms.TrackBar
    $tbBrush.Minimum = 4; $tbBrush.Maximum = 100; $tbBrush.Value = 24; $tbBrush.TickFrequency = 8
    $tbBrush.Location = New-Object System.Drawing.Point(60, 80); $tbBrush.Size = New-Object System.Drawing.Size(220, 40)
    $left.Controls.Add($tbBrush)

    $lblBrushVal = New-Object System.Windows.Forms.Label
    $lblBrushVal.Text = "24"; $lblBrushVal.AutoSize = $true
    $lblBrushVal.Location = New-Object System.Drawing.Point(286, 84)
    $left.Controls.Add($lblBrushVal)
    $tbBrush.Add_Scroll({ $script:RepairBrush = $tbBrush.Value; $lblBrushVal.Text = $tbBrush.Value.ToString() })

    $btnClearMask = New-Object System.Windows.Forms.Button
    $btnClearMask.Text = "清除蒙版"; $btnClearMask.Location = New-Object System.Drawing.Point(12, 122)
    $btnClearMask.Size = New-Object System.Drawing.Size(100, 28)
    $left.Controls.Add($btnClearMask)

    $lblP = New-Object System.Windows.Forms.Label
    $lblP.Text = "修复提示词（这里应该是什么）"; $lblP.AutoSize = $true
    $lblP.Location = New-Object System.Drawing.Point(12, 160)
    $left.Controls.Add($lblP)

    $txtP = New-Object System.Windows.Forms.TextBox
    $txtP.Multiline = $true; $txtP.ScrollBars = "Vertical"
    $txtP.Location = New-Object System.Drawing.Point(12, 184)
    $txtP.Size = New-Object System.Drawing.Size(340, 80)
    $txtP.Text = "perfect anatomy, natural body shape, five fingers, five toes, detailed skin, coherent contact with objects"
    $left.Controls.Add($txtP)

    $lblN = New-Object System.Windows.Forms.Label
    $lblN.Text = "反向提示词"; $lblN.AutoSize = $true
    $lblN.Location = New-Object System.Drawing.Point(12, 274)
    $left.Controls.Add($lblN)

    $txtN = New-Object System.Windows.Forms.TextBox
    $txtN.Multiline = $true
    $txtN.Location = New-Object System.Drawing.Point(12, 298)
    $txtN.Size = New-Object System.Drawing.Size(340, 54)
    $txtN.Text = "intersecting, clipping, merged limbs, deformed hands, deformed feet, extra fingers, extra toes, blurry, low quality"
    $left.Controls.Add($txtN)

    $btnHand = New-Object System.Windows.Forms.Button
    $btnHand.Text = "手部"; $btnHand.Font = $font
    $btnHand.Location = New-Object System.Drawing.Point(250, 158); $btnHand.Size = New-Object System.Drawing.Size(52, 24)
    $left.Controls.Add($btnHand)
    $btnHand.Add_Click({
        $txtP.Text = "perfect hands, five fingers, natural finger joints, detailed knuckles and nails, realistic skin, coherent wrist anatomy"
        $txtN.Text = "deformed hands, extra fingers, missing fingers, fused fingers, six fingers, blurry, low quality"
    })

    $btnFoot = New-Object System.Windows.Forms.Button
    $btnFoot.Text = "脚部"; $btnFoot.Font = $font
    $btnFoot.Location = New-Object System.Drawing.Point(306, 158); $btnFoot.Size = New-Object System.Drawing.Size(52, 24)
    $left.Controls.Add($btnFoot)
    $btnFoot.Add_Click({
        $txtP.Text = "perfect feet, five toes, natural toe joints, detailed toenails, realistic skin, coherent ankle anatomy"
        $txtN.Text = "deformed feet, extra toes, missing toes, fused toes, six toes, blurry, low quality"
    })

    $lblD = New-Object System.Windows.Forms.Label
    $lblD.Text = "幅度"; $lblD.AutoSize = $true
    $lblD.Location = New-Object System.Drawing.Point(12, 366)
    $left.Controls.Add($lblD)

    $tbDen = New-Object System.Windows.Forms.TrackBar
    $tbDen.Minimum = 20; $tbDen.Maximum = 90; $tbDen.Value = 60; $tbDen.TickFrequency = 10
    $tbDen.Location = New-Object System.Drawing.Point(60, 362); $tbDen.Size = New-Object System.Drawing.Size(220, 40)
    $left.Controls.Add($tbDen)

    $lblDenVal = New-Object System.Windows.Forms.Label
    $lblDenVal.Text = "0.60"; $lblDenVal.AutoSize = $true
    $lblDenVal.Location = New-Object System.Drawing.Point(286, 366)
    $left.Controls.Add($lblDenVal)
    $tbDen.Add_Scroll({ $lblDenVal.Text = ($tbDen.Value / 100.0).ToString("0.00") })

    $btnDo = New-Object System.Windows.Forms.Button
    $btnDo.Text = "开始修复"; $btnDo.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 11, [System.Drawing.FontStyle]::Bold)
    $btnDo.Location = New-Object System.Drawing.Point(12, 412)
    $btnDo.Size = New-Object System.Drawing.Size(160, 44)
    $btnDo.Enabled = $false
    $left.Controls.Add($btnDo)

    $rpProg = New-Object System.Windows.Forms.ProgressBar
    $rpProg.Location = New-Object System.Drawing.Point(12, 460)
    $rpProg.Size = New-Object System.Drawing.Size(340, 14)
    $rpProg.Style = "Continuous"; $rpProg.Maximum = 100; $rpProg.Value = 0; $rpProg.Visible = $false
    $left.Controls.Add($rpProg)

    $btnRepCancel = New-Object System.Windows.Forms.Button
    $btnRepCancel.Text = "取消"; $btnRepCancel.Font = $font
    $btnRepCancel.Location = New-Object System.Drawing.Point(180, 412)
    $btnRepCancel.Size = New-Object System.Drawing.Size(90, 44)
    $btnRepCancel.Enabled = $false
    $left.Controls.Add($btnRepCancel)

    $lblSt = New-Object System.Windows.Forms.Label
    $lblSt.Text = "请先选择图片"; $lblSt.Location = New-Object System.Drawing.Point(12, 486)
    $lblSt.Size = New-Object System.Drawing.Size(340, 80)
    $left.Controls.Add($lblSt)

    $rpPic = New-Object System.Windows.Forms.PictureBox
    $rpPic.Dock = "Fill"; $rpPic.SizeMode = "Zoom"
    $rpPic.BackColor = [System.Drawing.Color]::FromArgb(30, 30, 30)
    $right.Controls.Add($rpPic)
    $script:RepairPic = $rpPic

    $btnPick.Add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = "图片|*.png;*.jpg;*.jpeg;*.webp;*.bmp"
        if ($dlg.ShowDialog() -ne "OK") { return }
        try { $img = [System.Drawing.Image]::FromFile($dlg.FileName) } catch { return }
        $script:RepairPath = $dlg.FileName
        $script:RepairImg = $img
        $script:RepairMask = New-Object System.Drawing.Bitmap $img.Width, $img.Height
        $gm = [System.Drawing.Graphics]::FromImage($script:RepairMask)
        $gm.Clear([System.Drawing.Color]::Black); $gm.Dispose()
        $script:RepairDisp = New-Object System.Drawing.Bitmap $img
        $rpPic.Image = $script:RepairDisp
        $lblFile.Text = [System.IO.Path]::GetFileName($script:RepairPath)
        $lblSt.Text = "已加载，涂抹要修复的区域后点【开始修复】"
        $btnDo.Enabled = $true
    })

    $btnClearMask.Add_Click({
        if (-not $script:RepairImg) { return }
        if ($script:RepairDisp) { $script:RepairDisp.Dispose() }
        $script:RepairDisp = New-Object System.Drawing.Bitmap $script:RepairImg
        $rpPic.Image = $script:RepairDisp
        $gm = [System.Drawing.Graphics]::FromImage($script:RepairMask)
        $gm.Clear([System.Drawing.Color]::Black); $gm.Dispose()
        $lblSt.Text = "蒙版已清除"
    })

    $rpPic.Add_MouseDown({ $script:RepairDrawing = $true; RepairPaintMask $_.X $_.Y })
    $rpPic.Add_MouseMove({ if ($script:RepairDrawing) { RepairPaintMask $_.X $_.Y } })
    $rpPic.Add_MouseUp({ $script:RepairDrawing = $false })

    $script:RepairWorker = $null
    $script:RepairHandle = $null
    $script:RepairStart = $null
    $script:RepairPhase = Join-Path $script:TempDir "repair_phase.txt"
    New-Item -ItemType Directory -Force -Path $script:TempDir | Out-Null

    $script:RepairTimer = New-Object System.Windows.Forms.Timer
    $script:RepairTimer.Interval = 500
    $script:RepairTimer.Add_Tick({
        if (-not $script:RepairWorker) { $script:RepairTimer.Stop(); return }
        $state = $script:RepairWorker.InvocationStateInfo.State
        if ($state -eq "Running") {
            $elapsed = [math]::Round(((Get-Date) - $script:RepairStart).TotalSeconds)
            $raw = ""
            try {
                if (Test-Path $script:RepairPhase) {
                    $raw = (Get-Content $script:RepairPhase -Raw -ErrorAction SilentlyContinue)
                    if ($raw) { $raw = $raw.Trim() }
                }
            } catch {}
            $parts = @($raw -split '\|')
            if ($parts.Count -ge 3 -and $parts[0] -eq "生成中") {
                $v = 0; $m = 0
                [void][int]::TryParse($parts[1], [ref]$v)
                [void][int]::TryParse($parts[2], [ref]$m)
                if ($m -gt 0) {
                    $pct = [Math]::Min(99, [Math]::Round(100.0 * $v / $m))
                    $rpProg.Style = "Continuous"
                    $rpProg.Value = [int]$pct
                    $lblSt.Text = "修复中 $v/$m（$pct%），已用 $elapsed 秒"
                } else {
                    $rpProg.Style = "Marquee"
                    $lblSt.Text = "修复中... 已用 $elapsed 秒"
                }
            } else {
                $ph = if ($parts.Count -ge 2 -and $parts[0] -eq "阶段") { $parts[1] } else { "准备中" }
                $rpProg.Style = "Marquee"
                $lblSt.Text = "$ph ... 已用 $elapsed 秒"
            }
            return
        }
        $script:RepairTimer.Stop()
        $rpProg.Visible = $false
        if ($state -eq "Completed") {
            try {
                $res = $script:RepairWorker.EndInvoke($script:RepairHandle)
                $paths = @($res | Where-Object { $_ })
                if ($paths.Count -gt 0) {
                    if ($script:RepairDisp) { $script:RepairDisp.Dispose() }
                    $script:RepairDisp = [System.Drawing.Image]::FromFile($paths[$paths.Count - 1])
                    $rpPic.Image = $script:RepairDisp
                    $lblSt.Text = "完成: $($paths[$paths.Count - 1])"
                } else {
                    $lblSt.Text = "完成，但没有返回图片"
                }
            } catch {
                $lblSt.Text = "失败: $($_.Exception.Message)"
            }
        } elseif ($state -eq "Failed") {
            $err = ($script:RepairWorker.Streams.Error | Select-Object -First 1)
            $lblSt.Text = "失败: $err"
        } else {
            $lblSt.Text = "已取消"
        }
        $script:RepairWorker.Dispose()
        $script:RepairWorker = $null
        $script:RepairHandle = $null
        $btnDo.Enabled = $true
        $btnRepCancel.Enabled = $false
    })

    $btnDo.Add_Click({
        if (-not $script:RepairImg -or -not $script:RepairPath) { return }
        $btnDo.Enabled = $false
        $btnRepCancel.Enabled = $true
        try {
            if (-not (Ensure-Server)) { throw "ComfyUI 启动失败" }
            $ts = Get-Date -Format "yyyyMMdd_HHmmss"
            $ext = [System.IO.Path]::GetExtension($script:RepairPath)
            $srcName = "repair_src_$ts$ext"
            $maskName = "repair_mask_$ts.png"
            Copy-Item $script:RepairPath (Join-Path $script:ComfyInput $srcName) -Force
            $script:RepairMask.Save((Join-Path $script:ComfyInput $maskName), [System.Drawing.Imaging.ImageFormat]::Png)

            $wf = @{
                "1" = @{ class_type = "CheckpointLoaderSimple"; inputs = @{ ckpt_name = $script:Checkpoint } }
                "2" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $txtP.Text; clip = @("1", 1) } }
                "3" = @{ class_type = "CLIPTextEncode"; inputs = @{ text = $txtN.Text; clip = @("1", 1) } }
                "4" = @{ class_type = "LoadImage"; inputs = @{ image = $srcName } }
                "5" = @{ class_type = "LoadImageMask"; inputs = @{ image = $maskName; channel = "red" } }
                "6" = @{ class_type = "VAEEncode"; inputs = @{ pixels = @("4", 0); vae = @("1", 2) } }
                "10" = @{ class_type = "SetLatentNoiseMask"; inputs = @{ samples = @("6", 0); mask = @("5", 0) } }
                "7" = @{ class_type = "KSampler"; inputs = @{ seed = (Get-Random -Minimum 1 -Maximum 2147483000); steps = 25; cfg = 6.5; sampler_name = "dpmpp_2m"; scheduler = "karras"; denoise = ([double]$tbDen.Value / 100.0); model = @("1", 0); positive = @("2", 0); negative = @("3", 0); latent_image = @("10", 0) } }
                "8" = @{ class_type = "VAEDecode"; inputs = @{ samples = @("7", 0); vae = @("1", 2) } }
                "9" = @{ class_type = "SaveImage"; inputs = @{ filename_prefix = "repair"; images = @("8", 0) } }
            }
            $json = @{ prompt = $wf; client_id = "dsh-repair" } | ConvertTo-Json -Depth 20
            Set-Content -Path $script:RepairPhase -Value "准备中" -Encoding UTF8
            $script:RepairStart = Get-Date
            $script:RepairWorker = [powershell]::Create()
            $null = $script:RepairWorker.AddScript($script:WorkerCode).AddArgument($script:Base).AddArgument(@($json)).AddArgument("9").AddArgument($script:OutDir).AddArgument("repair").AddArgument($script:RepairPhase)
            $script:RepairHandle = $script:RepairWorker.BeginInvoke()
            $rpProg.Style = "Marquee"
            $rpProg.Visible = $true
            $script:RepairTimer.Start()
            $lblSt.Text = "已提交，修复中..."
        } catch {
            $lblSt.Text = "失败: $($_.Exception.Message)"
            $btnDo.Enabled = $true
            $btnRepCancel.Enabled = $false
        }
    })

    $btnRepCancel.Add_Click({
        if ($script:RepairWorker) { try { $script:RepairWorker.Stop() } catch {} }
        try { Invoke-RestMethod -Uri "$($script:Base)/interrupt" -Method Post -TimeoutSec 5 | Out-Null } catch {}
        $script:RepairTimer.Stop()
        if ($script:RepairWorker) { $script:RepairWorker.Dispose(); $script:RepairWorker = $null }
        $script:RepairHandle = $null
        $rpProg.Visible = $false
        $btnDo.Enabled = $true
        $btnRepCancel.Enabled = $false
        $lblSt.Text = "已取消"
    })

    if ($form -and $form.Visible) { [void]$rf.ShowDialog($form) } else { [void]$rf.ShowDialog() }
}


# ---------------- UI ----------------
$form = New-Object System.Windows.Forms.Form
$form.Text = "本地图像生成器（SDXL）"
$form.Size = New-Object System.Drawing.Size(1300, 1100)
$form.StartPosition = "CenterScreen"
$form.KeyPreview = $true
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi

$font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)

function New-Label($text, $x, $y) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Object System.Drawing.Point($x, $y)
    $l.AutoSize = $true; $l.Font = $font
    return $l
}

$form.Controls.Add((New-Label "提示词（建议英文）" 20 15))
$txtPrompt = New-Object System.Windows.Forms.TextBox
$txtPrompt.Multiline = $true; $txtPrompt.ScrollBars = "Vertical"
$txtPrompt.Location = New-Object System.Drawing.Point(20, 40)
$txtPrompt.Size = New-Object System.Drawing.Size(520, 95)
$txtPrompt.Font = $font
$txtPrompt.Text = "a quiet street at dawn, warm sunlight through trees, cinematic lighting, 35mm photography, detailed"
$form.Controls.Add($txtPrompt)

$form.Controls.Add((New-Label "反向提示词" 20 145))
$txtNeg = New-Object System.Windows.Forms.TextBox
$txtNeg.Multiline = $true
$txtNeg.Location = New-Object System.Drawing.Point(20, 168)
$txtNeg.Size = New-Object System.Drawing.Size(520, 55)
$txtNeg.Font = $font
$txtNeg.Text = "blurry, low quality, watermark, text, deformed hands, extra limbs"
$form.Controls.Add($txtNeg)

$btnEditP = New-Object System.Windows.Forms.Button
$btnEditP.Text = "编辑或调整"; $btnEditP.Font = $font
$btnEditP.Location = New-Object System.Drawing.Point(430, 15); $btnEditP.Size = New-Object System.Drawing.Size(110, 24)
$form.Controls.Add($btnEditP)
$btnEditP.Add_Click({
    $r = Show-TextEditor "编辑提示词" $txtPrompt.Text
    if ($null -ne $r) { $txtPrompt.Text = $r }
})
$btnTpl = New-Object System.Windows.Forms.Button
$btnTpl.Text = "提示词模板"; $btnTpl.Font = $font
$btnTpl.Location = New-Object System.Drawing.Point(310, 15); $btnTpl.Size = New-Object System.Drawing.Size(110, 24)
$form.Controls.Add($btnTpl)
$btnTpl.Add_Click({
    if (Get-Command Show-TemplateFormModern -ErrorAction SilentlyContinue) { Show-TemplateFormModern } else { Show-TemplateFormLegacy }
})
$btnTplNeg = New-Object System.Windows.Forms.Button
$btnTplNeg.Text = "提示词模板"; $btnTplNeg.Font = $font
$btnTplNeg.Location = New-Object System.Drawing.Point(310, 145); $btnTplNeg.Size = New-Object System.Drawing.Size(110, 24)
$form.Controls.Add($btnTplNeg)
$btnTplNeg.Add_Click({
    if (Get-Command Show-TemplateFormModern -ErrorAction SilentlyContinue) { Show-TemplateFormModern } else { Show-TemplateFormLegacy }
})

$btnEditN = New-Object System.Windows.Forms.Button
$btnEditN.Text = "编辑或调整"; $btnEditN.Font = $font
$btnEditN.Location = New-Object System.Drawing.Point(430, 145); $btnEditN.Size = New-Object System.Drawing.Size(110, 24)
$form.Controls.Add($btnEditN)
$btnEditN.Add_Click({
    $r = Show-TextEditor "编辑反向提示词" $txtNeg.Text
    if ($null -ne $r) { $txtNeg.Text = $r }
})

$form.Controls.Add((New-Label "宽度" 20 235))
$numW = New-Object System.Windows.Forms.NumericUpDown
$numW.Minimum = 256; $numW.Maximum = 2048; $numW.Value = 1024; $numW.Increment = 64
$numW.Location = New-Object System.Drawing.Point(70, 232); $numW.Size = New-Object System.Drawing.Size(90, 26); $numW.Font = $font
$form.Controls.Add($numW)
$form.Controls.Add((New-Label "高度" 180 235))
$numH = New-Object System.Windows.Forms.NumericUpDown
$numH.Minimum = 256; $numH.Maximum = 2048; $numH.Value = 1024; $numH.Increment = 64
$numH.Location = New-Object System.Drawing.Point(230, 232); $numH.Size = New-Object System.Drawing.Size(90, 26); $numH.Font = $font
$form.Controls.Add($numH)

$cmbSize = New-Object System.Windows.Forms.ComboBox
$cmbSize.DropDownStyle = "DropDownList"; $cmbSize.Font = $font
$cmbSize.Location = New-Object System.Drawing.Point(330, 232); $cmbSize.Size = New-Object System.Drawing.Size(210, 26)
foreach ($it in @(
    "自定义",
    "全身 832×1216",
    "半身 896×1152",
    "头像 1024×1024",
    "半身横 1216×832",
    "长竖 768×1344",
    "宽幅 1344×768",
    "高清全身 1024×1536",
    "高清竖版 1152×1728",
    "高清人像 1536×1536",
    "高清横版 1728×1152",
    "超清长竖 1152×2048",
    "超清人像 1536×2048",
    "超清方形 2048×2048",
    "超清横版 2048×1152"
)) { [void]$cmbSize.Items.Add($it) }
$cmbSize.SelectedIndex = 0
$form.Controls.Add($cmbSize)
$script:SizeSyncing = $false
$cmbSize.Add_SelectedIndexChanged({
    if ($script:SizeSyncing) { return }
    $t = [string]$cmbSize.SelectedItem
    if ($t -match '(\d+)[×x](\d+)') {
        $script:SizeSyncing = $true
        $numW.Value = [int]$matches[1]; $numH.Value = [int]$matches[2]
        $script:SizeSyncing = $false
    }
})
$syncSizeCombo = {
    $script:SizeSyncing = $true
    $hit = $false
    foreach ($it in $cmbSize.Items) {
        if ($it -match '(\d+)[×x](\d+)' -and [int]$matches[1] -eq [int]$numW.Value -and [int]$matches[2] -eq [int]$numH.Value) {
            $cmbSize.SelectedItem = $it; $hit = $true; break
        }
    }
    if (-not $hit) { $cmbSize.SelectedIndex = 0 }
    $script:SizeSyncing = $false
}
$numW.Add_ValueChanged({ & $syncSizeCombo })
$numH.Add_ValueChanged({ & $syncSizeCombo })

$form.Controls.Add((New-Label "步数" 20 270))
$tbSteps = New-Object System.Windows.Forms.TrackBar
$tbSteps.Minimum = 10; $tbSteps.Maximum = 50; $tbSteps.Value = 25; $tbSteps.TickFrequency = 5
$tbSteps.Location = New-Object System.Drawing.Point(70, 268); $tbSteps.Size = New-Object System.Drawing.Size(250, 30)
$lblSteps = New-Label "25" 330 270
$form.Controls.Add($tbSteps); $form.Controls.Add($lblSteps)
$tbSteps.Add_Scroll({ $lblSteps.Text = $tbSteps.Value.ToString() })

$form.Controls.Add((New-Label "CFG" 20 316))
$tbCfg = New-Object System.Windows.Forms.TrackBar
$tbCfg.Minimum = 10; $tbCfg.Maximum = 150; $tbCfg.Value = 65; $tbCfg.TickFrequency = 10
$tbCfg.Location = New-Object System.Drawing.Point(70, 314); $tbCfg.Size = New-Object System.Drawing.Size(250, 30)
$lblCfg = New-Label "6.5" 330 310
$form.Controls.Add($tbCfg); $form.Controls.Add($lblCfg)
$tbCfg.Add_Scroll({ $lblCfg.Text = ($tbCfg.Value / 10.0).ToString("0.0") })

$form.Controls.Add((New-Label "数量" 20 362))
$numCount = New-Object System.Windows.Forms.NumericUpDown
$numCount.Minimum = 1; $numCount.Maximum = 8; $numCount.Value = 1
$numCount.Location = New-Object System.Drawing.Point(70, 360); $numCount.Size = New-Object System.Drawing.Size(70, 26); $numCount.Font = $font
$form.Controls.Add($numCount)

$form.Controls.Add((New-Label "种子" 20 400))
$txtSeed = New-Object System.Windows.Forms.TextBox
$txtSeed.Location = New-Object System.Drawing.Point(70, 398); $txtSeed.Size = New-Object System.Drawing.Size(160, 26); $txtSeed.Font = $font
$txtSeed.Text = "12345"; $txtSeed.Enabled = $false
$form.Controls.Add($txtSeed)
$chkRandom = New-Object System.Windows.Forms.CheckBox
$chkRandom.Text = "随机种子"; $chkRandom.Checked = $true
$chkRandom.Location = New-Object System.Drawing.Point(238, 399); $chkRandom.Size = New-Object System.Drawing.Size(110, 24); $chkRandom.Font = $font
$form.Controls.Add($chkRandom)
$chkRandom.Add_CheckedChanged({ $txtSeed.Enabled = -not $chkRandom.Checked })

# 参考图
$form.Controls.Add((New-Label "构图参考图" 20 452))
$btnRef = New-Object System.Windows.Forms.Button
$btnRef.Text = "选择图片..."; $btnRef.Font = $font
$btnRef.Location = New-Object System.Drawing.Point(120, 450); $btnRef.Size = New-Object System.Drawing.Size(92, 26)
$form.Controls.Add($btnRef)
$btnClearRef = New-Object System.Windows.Forms.Button
$btnClearRef.Text = "清除"; $btnClearRef.Font = $font
$btnClearRef.Location = New-Object System.Drawing.Point(216, 450); $btnClearRef.Size = New-Object System.Drawing.Size(56, 26)
$form.Controls.Add($btnClearRef)

$lblRef = New-Object System.Windows.Forms.Label
$lblRef.Text = "未选择"; $lblRef.Font = $font; $lblRef.AutoEllipsis = $true
$lblRef.Location = New-Object System.Drawing.Point(278, 454); $lblRef.Size = New-Object System.Drawing.Size(100, 20)
$form.Controls.Add($lblRef)
$picRef = New-Object System.Windows.Forms.PictureBox
$picRef.Location = New-Object System.Drawing.Point(394, 448); $picRef.Size = New-Object System.Drawing.Size(80, 60)
$picRef.SizeMode = "Zoom"; $picRef.BorderStyle = "FixedSingle"; $picRef.BackColor = [System.Drawing.Color]::FromArgb(40, 40, 40)
$form.Controls.Add($picRef)

$picPose = New-Object System.Windows.Forms.PictureBox
$picPose.Location = New-Object System.Drawing.Point(394, 512); $picPose.Size = New-Object System.Drawing.Size(80, 60)
$picPose.SizeMode = "Zoom"; $picPose.BorderStyle = "FixedSingle"; $picPose.BackColor = [System.Drawing.Color]::FromArgb(40, 40, 40)
$form.Controls.Add($picPose)

$picFace = New-Object System.Windows.Forms.PictureBox
$picFace.Location = New-Object System.Drawing.Point(394, 578); $picFace.Size = New-Object System.Drawing.Size(80, 60)
$picFace.SizeMode = "Zoom"; $picFace.BorderStyle = "FixedSingle"; $picFace.BackColor = [System.Drawing.Color]::FromArgb(40, 40, 40)
$form.Controls.Add($picFace)

$chkUseRef = New-Object System.Windows.Forms.CheckBox
$chkUseRef.Text = "使用构图参考图"; $chkUseRef.Checked = $false; $chkUseRef.Enabled = $false
$chkUseRef.Location = New-Object System.Drawing.Point(20, 486); $chkUseRef.Size = New-Object System.Drawing.Size(200, 24); $chkUseRef.Font = $font
$form.Controls.Add($chkUseRef)

$form.Controls.Add((New-Label "重绘幅度" 20 650))
$tbDenoise = New-Object System.Windows.Forms.TrackBar
$tbDenoise.Minimum = 10; $tbDenoise.Maximum = 90; $tbDenoise.Value = 55; $tbDenoise.TickFrequency = 10
$tbDenoise.Location = New-Object System.Drawing.Point(95, 644); $tbDenoise.Size = New-Object System.Drawing.Size(200, 30); $tbDenoise.Enabled = $false
$lblDenoise = New-Label "0.55" 302 646
$form.Controls.Add($tbDenoise); $form.Controls.Add($lblDenoise)
$tbDenoise.Add_Scroll({ $lblDenoise.Text = ($tbDenoise.Value / 100.0).ToString("0.00") })
$chkUseRef.Add_CheckedChanged({ $tbDenoise.Enabled = $chkUseRef.Checked })

$btnRef.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = "图片|*.png;*.jpg;*.jpeg;*.webp;*.bmp"
    if ($dlg.ShowDialog() -eq "OK") {
        $script:RefPath = $dlg.FileName
        $lblRef.Text = [System.IO.Path]::GetFileName($script:RefPath)
        try {
            if ($picRef.Image) { $picRef.Image.Dispose() }
            $picRef.Image = [System.Drawing.Image]::FromFile($script:RefPath)
        } catch {}
        $chkUseRef.Enabled = $true
        $chkUseRef.Checked = $true
    }
})

$btnClearRef.Add_Click({
    $script:RefPath = ""
$script:LastImage = ""
$script:ShowProgress = $false
    $lblRef.Text = "未选择"
    if ($picRef.Image) { $picRef.Image.Dispose(); $picRef.Image = $null }
    $chkUseRef.Checked = $false
    $chkUseRef.Enabled = $false
    $tbDenoise.Enabled = $false
})

$chkFix = New-Object System.Windows.Forms.CheckBox
$chkFix.Text = "自动修肢体（较慢）"; $chkFix.Checked = $false
$chkFix.Location = New-Object System.Drawing.Point(20, 724); $chkFix.Size = New-Object System.Drawing.Size(220, 24); $chkFix.Font = $font
$form.Controls.Add($chkFix)

$chkFaceFix = New-Object System.Windows.Forms.CheckBox
$chkFaceFix.Text = "仅修复面部"; $chkFaceFix.Checked = $false
$chkFaceFix.Location = New-Object System.Drawing.Point(250, 724); $chkFaceFix.Size = New-Object System.Drawing.Size(140, 24); $chkFaceFix.Font = $font
$form.Controls.Add($chkFaceFix)

$btnGen = New-Object System.Windows.Forms.Button
$btnGen.Text = "生成图片"; $btnGen.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 11, [System.Drawing.FontStyle]::Bold)
$btnGen.Location = New-Object System.Drawing.Point(20, 752); $btnGen.Size = New-Object System.Drawing.Size(190, 46)
$form.Controls.Add($btnGen)

$btnOpen = New-Object System.Windows.Forms.Button
$btnOpen.Text = "打开输出目录"; $btnOpen.Font = $font
$btnOpen.Location = New-Object System.Drawing.Point(220, 752); $btnOpen.Size = New-Object System.Drawing.Size(130, 46)
$form.Controls.Add($btnOpen)
$btnOpen.Add_Click({ Start-Process explorer.exe $script:OutDir })

$btnCancel = New-Object System.Windows.Forms.Button
$btnCancel.Text = "取消"; $btnCancel.Font = $font
$btnCancel.Location = New-Object System.Drawing.Point(360, 752); $btnCancel.Size = New-Object System.Drawing.Size(80, 46)
$btnCancel.Enabled = $false
$form.Controls.Add($btnCancel)

$btnRepair = New-Object System.Windows.Forms.Button
$btnRepair.Text = "手动修复肢体"; $btnRepair.Font = $font
$btnRepair.Location = New-Object System.Drawing.Point(20, 690); $btnRepair.Size = New-Object System.Drawing.Size(170, 28)
$form.Controls.Add($btnRepair)
$btnRepair.Add_Click({
    if (Get-Command Show-RepairFormModern -ErrorAction SilentlyContinue) { Show-RepairFormModern } else { Show-RepairFormLegacy }
})
$btnSwap = New-Object System.Windows.Forms.Button
$btnSwap.Text = "换脸"; $btnSwap.Font = $font
$btnSwap.Location = New-Object System.Drawing.Point(200, 690); $btnSwap.Size = New-Object System.Drawing.Size(80, 28)
$form.Controls.Add($btnSwap)
$btnSwap.Add_Click({
    if (Get-Command Show-SwapFormModern -ErrorAction SilentlyContinue) {
        $swapResult = Show-SwapFormModern
        if ($swapResult -and (Test-Path $swapResult)) {
            $script:LastImage = [string]$swapResult
            Update-MainPreview $script:LastImage
            $lblStatus.Text = "换脸完成：$($script:LastImage)"
        }
        return
    }
    if (-not $script:FacePath -or -not (Test-Path $script:FacePath)) {
        [void][System.Windows.Forms.MessageBox]::Show("请先在【面部参考图】中选择源脸图片。", "缺少源脸")
        return
    }
    if ($chkUseRef.Checked -and $chkFace.Checked -and $script:RefPath -and (Test-Path $script:RefPath)) {
        $btnGen.PerformClick()
        return
    }
    if (-not $script:LastImage -or -not (Test-Path $script:LastImage)) {
        [void][System.Windows.Forms.MessageBox]::Show("请先生成一张图片，再对它换脸。", "没有目标图")
        return
    }
    $lblStatus.Text = "换脸中..."
    [System.Windows.Forms.Application]::DoEvents()
    try {
        $stamp = Get-Date -Format "HHmmss"
        $tgt = "swap_t_$stamp" + [System.IO.Path]::GetExtension($script:LastImage)
        $src = "swap_s_$stamp" + [System.IO.Path]::GetExtension($script:FacePath)
        Copy-Item $script:LastImage (Join-Path $script:ComfyInput $tgt) -Force
        Copy-Item $script:FacePath (Join-Path $script:ComfyInput $src) -Force
        $im0 = [System.Drawing.Image]::FromFile($script:LastImage)
        $tw = $im0.Width; $th = $im0.Height
        $im0.Dispose()
        $r = Submit-AndFetch (Build-SwapWorkflow $tgt $src 1 "retinaface_resnet50" $tw $th) "4" "swap" 0
        if (-not $r.Error -and (Test-BlackImage $r.Path)) {
            Remove-Item ([string]$r.Path) -Force -ErrorAction SilentlyContinue
            $lblStatus.Text = "未检测到人脸，正在放大重试..."
            [System.Windows.Forms.Application]::DoEvents()
            $r = Submit-AndFetch (Build-SwapWorkflow $tgt $src 2 "YOLOv5l" $tw $th) "4" "swap2" 0
        }
        if ($r.Error) {
            $lblStatus.Text = "换脸失败: $($r.Error)"
            [void][System.Windows.Forms.MessageBox]::Show([string]$r.Error, "换脸失败")
            return
        }
        if (Test-BlackImage $r.Path) {
            Remove-Item ([string]$r.Path) -Force -ErrorAction SilentlyContinue
            $lblStatus.Text = "换脸失败：检测未通过"
            [void][System.Windows.Forms.MessageBox]::Show("换脸失败：原图和放大重试都没通过检测。常见原因：目标图或源脸不够清晰，或目标图内容被 ReActor 的安全过滤拦截。", "换脸失败")
            return
        }
        $script:LastImage = [string]$r.Path
        Update-MainPreview $script:LastImage
        $lblStatus.Text = "换脸完成：$($script:LastImage)"
    } catch {
        $lblStatus.Text = "换脸失败: $($_.Exception.Message)"
    }
})
$btnPose = New-Object System.Windows.Forms.Button
$btnPose.Text = "选择图片..."; $btnPose.Font = $font
$btnPose.Location = New-Object System.Drawing.Point(120, 512); $btnPose.Size = New-Object System.Drawing.Size(92, 26)
$form.Controls.Add($btnPose)

$lblPose = New-Object System.Windows.Forms.Label
$lblPose.Text = "未选择"; $lblPose.AutoEllipsis = $true
$lblPose.Location = New-Object System.Drawing.Point(278, 516); $lblPose.Size = New-Object System.Drawing.Size(100, 20)
    $lblPose.Visible = $true
    $form.Controls.Add($lblPose)

$chkPose = New-Object System.Windows.Forms.CheckBox
$chkPose.Text = "使用姿势参考图"; $chkPose.Font = $font
$chkPose.Location = New-Object System.Drawing.Point(20, 548); $chkPose.Size = New-Object System.Drawing.Size(150, 22)
$chkPose.Enabled = $false
$form.Controls.Add($chkPose)

$btnFace = New-Object System.Windows.Forms.Button
$btnFace.Text = "选择图片..."; $btnFace.Font = $font
$btnFace.Location = New-Object System.Drawing.Point(120, 578); $btnFace.Size = New-Object System.Drawing.Size(92, 26)
$form.Controls.Add($btnFace)

$chkFace = New-Object System.Windows.Forms.CheckBox
$chkFace.Text = "使用面部参考图"; $chkFace.Font = $font
$chkFace.Location = New-Object System.Drawing.Point(20, 614); $chkFace.Size = New-Object System.Drawing.Size(150, 22)
$chkFace.Enabled = $false
$form.Controls.Add($chkFace)

$form.Controls.Add((New-Label "姿势参考图" 20 512))
$form.Controls.Add((New-Label "面部参考图" 20 578))

$btnClearPose = New-Object System.Windows.Forms.Button
$btnClearPose.Text = "清除"; $btnClearPose.Font = $font
$btnClearPose.Location = New-Object System.Drawing.Point(216, 512); $btnClearPose.Size = New-Object System.Drawing.Size(56, 26)
$form.Controls.Add($btnClearPose)
$btnClearPose.Add_Click({
    if ($picPose.Image) { $picPose.Image.Dispose(); $picPose.Image = $null }
    $script:PosePath = ""
    $lblPose.Text = "未选择"
    $chkPose.Checked = $false
    $chkPose.Enabled = $false
})

$lblFace = New-Object System.Windows.Forms.Label
$lblFace.Text = "未选择"; $lblFace.AutoEllipsis = $true
$lblFace.Location = New-Object System.Drawing.Point(278, 582); $lblFace.Size = New-Object System.Drawing.Size(100, 20)
$form.Controls.Add($lblFace)

$btnClearFace = New-Object System.Windows.Forms.Button
$btnClearFace.Text = "清除"; $btnClearFace.Font = $font
$btnClearFace.Location = New-Object System.Drawing.Point(216, 578); $btnClearFace.Size = New-Object System.Drawing.Size(56, 26)
$form.Controls.Add($btnClearFace)
$btnClearFace.Add_Click({
    if ($picFace.Image) { $picFace.Image.Dispose(); $picFace.Image = $null }
    $script:FacePath = ""
    $lblFace.Text = "未选择"
    $chkFace.Checked = $false
    $chkFace.Enabled = $false
})

$btnFace.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = "图片|*.png;*.jpg;*.jpeg;*.webp"
    if ($dlg.ShowDialog() -eq "OK") {
        $script:FacePath = $dlg.FileName
        $lblFace.Text = [System.IO.Path]::GetFileName($script:FacePath)
        try { if ($picFace.Image) { $picFace.Image.Dispose() }; $picFace.Image = [System.Drawing.Image]::FromFile($script:FacePath) } catch {}
        $chkFace.Enabled = $true
        $chkFace.Checked = $true
    }
})

$btnPose.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = "图片|*.png;*.jpg;*.jpeg;*.webp"
    if ($dlg.ShowDialog() -eq "OK") {
        $script:PosePath = $dlg.FileName
        $lblPose.Text = [System.IO.Path]::GetFileName($script:PosePath)
        try { if ($picPose.Image) { $picPose.Image.Dispose() }; $picPose.Image = [System.Drawing.Image]::FromFile($script:PosePath) } catch {}
        $chkPose.Enabled = $true
        $chkPose.Checked = $true
    }
})

$script:SyncingModes = $false
$chkPose.Add_CheckedChanged({
    if ($script:SyncingModes -or -not $chkPose.Checked) { return }
    $script:SyncingModes = $true
    $chkFix.Checked = $false
    $chkFaceFix.Checked = $false
    $script:SyncingModes = $false
})
$chkFace.Add_CheckedChanged({
    if ($script:SyncingModes -or -not $chkFace.Checked) { return }
    $script:SyncingModes = $true
    $chkFix.Checked = $false
    $chkFaceFix.Checked = $false
    $script:SyncingModes = $false
})
$chkFix.Add_CheckedChanged({
    if ($script:SyncingModes -or -not $chkFix.Checked) { return }
    $script:SyncingModes = $true
    $chkFaceFix.Checked = $false
    $chkPose.Checked = $false
    $chkFace.Checked = $false
    $script:SyncingModes = $false
})
$chkFaceFix.Add_CheckedChanged({
    if ($script:SyncingModes -or -not $chkFaceFix.Checked) { return }
    $script:SyncingModes = $true
    $chkFix.Checked = $false
    $chkPose.Checked = $false
    $chkFace.Checked = $false
    $script:SyncingModes = $false
})

$btnFree = New-Object System.Windows.Forms.Button
$btnFree.Text = "释放显存"; $btnFree.Font = $font
$btnFree.Location = New-Object System.Drawing.Point(20, 804); $btnFree.Size = New-Object System.Drawing.Size(120, 26)
$form.Controls.Add($btnFree)
$btnFree.Add_Click({
    if ($script:Worker -and $script:Worker.InvocationStateInfo.State -eq "Running") {
        $lblStatus.Text = "正在生成，结束后再释放"
        return
    }
    try {
        [void](Clear-OllamaModels)
        $body = '{"unload_models":true,"free_memory":true}'
        Invoke-RestMethod -Uri "$($script:Base)/free" -Method Post -Body $body -ContentType "application/json" -TimeoutSec 15 | Out-Null
        Start-Sleep -Milliseconds 800
        $s = Invoke-RestMethod -Uri "$($script:Base)/system_stats" -TimeoutSec 5
        $freeGb = [math]::Round($s.devices[0].vram_free / 1GB, 2)
        $lblStatus.Text = "已释放显存（含本地模型），ComfyUI 当前空闲 $freeGb GB"
    } catch {
        $lblStatus.Text = "释放失败: $($_.Exception.Message)"
    }
})

$progress = New-Object System.Windows.Forms.ProgressBar
$progress.Location = New-Object System.Drawing.Point(20, 834); $progress.Size = New-Object System.Drawing.Size(440, 14)
$progress.Style = "Continuous"; $progress.Maximum = 100; $progress.Style = "Marquee"; $progress.MarqueeAnimationSpeed = 30; $progress.Value = 0; $progress.Visible = $false
$form.Controls.Add($progress)

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Text = "就绪"; $lblStatus.Font = $font
$lblStatus.Location = New-Object System.Drawing.Point(20, 862); $lblStatus.Size = New-Object System.Drawing.Size(460, 40)
$form.Controls.Add($lblStatus)

$pic = New-Object System.Windows.Forms.PictureBox
$pic.Location = New-Object System.Drawing.Point(510, 15)
$pic.Size = New-Object System.Drawing.Size(500, 870)
$pic.SizeMode = "Zoom"; $pic.BorderStyle = "FixedSingle"
$pic.BackColor = [System.Drawing.Color]::FromArgb(30, 30, 30)
$form.Controls.Add($pic)

$script:WorkerCode = @'
param($Base, $Payloads, $OutNode, $OutDir, $Tag, $PhaseFile)
$ProgressPreference = "SilentlyContinue"
$paths = @()
$clientId = [guid]::NewGuid().ToString()
$ws = $null
try {
    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    $ct = [System.Threading.CancellationToken]::None
    $wsBase = $Base -replace '^http://', 'ws://' -replace '^https://', 'wss://'
    $ws.ConnectAsync([uri]($wsBase + "/ws?clientId=" + $clientId), $ct).Wait(5000)
} catch { $ws = $null }
$buf = New-Object byte[] 65536
$seg = New-Object System.ArraySegment[byte] -ArgumentList @(, $buf)
$stageLabels = @{
    "CheckpointLoaderSimple" = "加载模型"
    "CLIPTextEncode" = "编码提示词"
    "EmptyLatentImage" = "准备画布"
    "KSampler" = "采样"
    "VAEDecode" = "解码图像"
    "SaveImage" = "保存图片"
    "LoadImage" = "读取参考图"
    "ImageScale" = "缩放图像"
    "VAEEncode" = "编码参考图"
    "FaceDetailer" = "局部修复"
    "UltralyticsDetectorProvider" = "加载检测器"
}

for ($n = 0; $n -lt $Payloads.Count; $n++) {
    $obj = $Payloads[$n] | ConvertFrom-Json
    $obj | Add-Member -NotePropertyName client_id -NotePropertyValue $clientId -Force
    $nodeMap = @{}
    foreach ($k in $obj.prompt.PSObject.Properties.Name) {
        $nodeMap[$k] = $obj.prompt.$k.class_type
    }
    $json = $obj | ConvertTo-Json -Depth 30
    Set-Content -Path $PhaseFile -Value ("提交中|" + ($n + 1) + "|" + $Payloads.Count) -Encoding UTF8
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $resp = Invoke-RestMethod -Uri "$Base/prompt" -Method Post -Body $bytes -ContentType "application/json; charset=utf-8"
    $id = $resp.prompt_id
    Set-Content -Path $PhaseFile -Value "阶段|等待调度" -Encoding UTF8

    $task = $null
    if ($ws -and $ws.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
        try { $task = $ws.ReceiveAsync($seg, [System.Threading.CancellationToken]::None) } catch { $task = $null }
    }
    $deadline = (Get-Date).AddMinutes(25)
    $lastPoll = Get-Date
    $done = $false
    while ((Get-Date) -lt $deadline) {
        if ($task) {
            if ($task.Wait(150)) {
                $res = $task.Result
                if ($res.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) {
                    $ws = $null; $task = $null
                } else {
                    if ($res.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Text) {
                        $txt = [System.Text.Encoding]::UTF8.GetString($buf, 0, $res.Count)
                        foreach ($ln in ($txt -split "`n")) {
                            if (-not $ln.Trim()) { continue }
                            try {
                                $m = $ln | ConvertFrom-Json
                                if ($m.data.prompt_id -and $m.data.prompt_id -ne $id) { continue }
                                if ($m.type -eq "progress") {
                                    Set-Content -Path $PhaseFile -Value ("生成中|" + $m.data.value + "|" + $m.data.max) -Encoding UTF8
                                } elseif ($m.type -eq "executing") {
                                    $nid = [string]$m.data.node
                                    if ($nid -and $nodeMap.ContainsKey($nid)) {
                                        $cls = $nodeMap[$nid]
                                        $label = if ($stageLabels.ContainsKey($cls)) { $stageLabels[$cls] } else { $cls }
                                        Set-Content -Path $PhaseFile -Value ("阶段|" + $label) -Encoding UTF8
                                    } elseif (-not $nid) {
                                        Set-Content -Path $PhaseFile -Value "阶段|收尾" -Encoding UTF8
                                    }
                                }
                            } catch {}
                        }
                    }
                    try { $task = $ws.ReceiveAsync($seg, [System.Threading.CancellationToken]::None) } catch { $task = $null }
                }
            }
        } else {
            Start-Sleep -Milliseconds 200
        }

        if (((Get-Date) - $lastPoll).TotalSeconds -ge 1.5) {
            $lastPoll = Get-Date
            try { $h = Invoke-RestMethod -Uri "$Base/history/$id" -TimeoutSec 5 } catch { $h = $null }
            if ($null -ne $h -and ($h.PSObject.Properties.Name -contains $id)) {
                $rec = $h.$id
                if ($rec.status.status_str -eq "error") {
                    $mm = ($rec.status.messages | Where-Object { $_[0] -eq "execution_error" } | Select-Object -First 1)
                    throw $mm[1].exception_message
                }
                $out = $rec.outputs.$OutNode
                if ($out -and $out.images) {
                    $img = $out.images[0]
                    $name = "{0:yyyyMMdd_HHmmss}_{1}.png" -f (Get-Date), $Tag
                    $path = Join-Path $OutDir $name
                    Set-Content -Path $PhaseFile -Value ("下载中|" + ($n + 1) + "|" + $Payloads.Count) -Encoding UTF8
                    $url = "$Base/view?filename=$([uri]::EscapeDataString($img.filename))&subfolder=$([uri]::EscapeDataString($img.subfolder))&type=$($img.type)"
                    Invoke-WebRequest -Uri $url -OutFile $path -TimeoutSec 120 | Out-Null
                    $paths += $path
                    $done = $true
                    break
                }
            }
        }
    }
    if (-not $done) { throw "生成超时" }
}

if ($ws) { try { $ws.CloseAsync([System.Net.WebSockets.WebSocketCloseStatus]::NormalClosure, "done", [System.Threading.CancellationToken]::None).Wait(2000) | Out-Null } catch {} }
Set-Content -Path $PhaseFile -Value "完成" -Encoding UTF8
return $paths

'@

$script:Worker = $null
$script:WorkerHandle = $null
$script:WorkerStart = $null
$script:WorkerCount = 0
$script:ProgStartValue = -1
$script:ProgStartMax = 0
$script:ProgStartTime = Get-Date

$script:StartPostProcessStage = {
    param($inputPath, $stage, $seed)
    $stamp = Get-Date -Format "yyyyMMdd_HHmmss_fff"
    $inputName = "post_${stage}_$stamp" + [System.IO.Path]::GetExtension($inputPath)
    Copy-Item -LiteralPath $inputPath -Destination (Join-Path $script:ComfyInput $inputName) -Force
    if ($stage -eq "hires") {
        $workflow = Build-PostHiresWorkflow $inputName $txtPrompt.Text $txtNeg.Text $seed ([int]$tbSteps.Value) ([double]$tbCfg.Value / 10.0) 1.25
        $outNode = "9"
        $tag = "post_hires"
    } else {
        $workflow = Build-PostFaceDetailWorkflow $inputName $txtPrompt.Text $txtNeg.Text $seed ([int]$tbSteps.Value) ([double]$tbCfg.Value / 10.0)
        $outNode = "7"
        $tag = "post_face"
    }
    $postScale = if ($stage -eq "hires") { 1.25 } else { 1.0 }
    $workflow = Set-HighResolutionDecode $workflow ([int]([double]$numW.Value * $postScale)) ([int]([double]$numH.Value * $postScale))
    $json = @{ prompt = $workflow; client_id = "dsh-post" } | ConvertTo-Json -Depth 30
    $phase = Join-Path $script:TempDir "post_phase.txt"
    Set-Content -Path $phase -Value "准备后期处理" -Encoding UTF8
    $script:ActivePhaseFile = $phase
    $script:PostStage = $stage
    $script:ProgStartValue = -1
    $script:ProgStartMax = 0
    $script:ProgStartTime = Get-Date
    $script:EstimateSec = if ($stage -eq "hires") {
        [Math]::Max(15, [int]($script:EstimateSec * 0.5))
    } else {
        [Math]::Max(10, [int]($script:EstimateSec * 0.35))
    }
    $script:progress.Visible = $true
    $script:progress.Style = "Marquee"
    $script:progress.MarqueeAnimationSpeed = 30
    $script:progress.Value = 0
    $script:Worker = [powershell]::Create()
    $null = $script:Worker.AddScript($script:WorkerCode)
    $null = $script:Worker.AddArgument($script:Base)
    $null = $script:Worker.AddArgument(@($json))
    $null = $script:Worker.AddArgument($outNode)
    $null = $script:Worker.AddArgument($script:OutDir)
    $null = $script:Worker.AddArgument($tag)
    $null = $script:Worker.AddArgument($phase)
    $script:WorkerHandle = $script:Worker.BeginInvoke()
    $script:WorkerStart = Get-Date
    $script:lblStatus.Text = if ($stage -eq "hires") { "正在进行高分辨率细化..." } else { "正在进行人脸细化..." }
    $script:timer.Start()
}

$script:timer = New-Object System.Windows.Forms.Timer
$script:timer.Interval = 500
$script:timer.Add_Tick({
    if (-not $script:Worker) { $script:timer.Stop(); return }
    $state = $script:Worker.InvocationStateInfo.State
    if ($state -eq "Running") {
        $elapsed = [math]::Round(((Get-Date) - $script:WorkerStart).TotalSeconds)
        $raw = ""
        try {
            if ($script:ActivePhaseFile -and (Test-Path $script:ActivePhaseFile)) {
                $raw = (Get-Content $script:ActivePhaseFile -Raw -ErrorAction SilentlyContinue)
                if ($raw) { $raw = $raw.Trim() }
            }
        } catch {}
        $parts = @($raw -split '\|')
        if ($parts.Count -ge 2 -and $parts[0] -eq "阶段") {
            if ($progress.Style -ne "Marquee") { $progress.Style = "Marquee"; $progress.MarqueeAnimationSpeed = 30 }
            $lblStatus.Text = "$($parts[1]) ... 已用 $elapsed 秒"
            return
        }
        if ($parts.Count -ge 3 -and $parts[0] -eq "生成中") {
            $val = 0; $max = 0
            [void][int]::TryParse($parts[1], [ref]$val)
            [void][int]::TryParse($parts[2], [ref]$max)
            if ($max -gt 0) {
                if ($script:ProgStartValue -lt 0 -or $script:ProgStartMax -ne $max) {
                    $script:ProgStartValue = $val
                    $script:ProgStartMax = $max
                    $script:ProgStartTime = Get-Date
                }
                $pct = [Math]::Min(99, [Math]::Round(100.0 * $val / $max))
                if ($progress.Style -ne "Continuous") { $progress.Style = "Continuous" }
                $progress.Value = [int]$pct
                $rateElapsed = ((Get-Date) - $script:ProgStartTime).TotalSeconds
                $rate = 0.0
                if ($rateElapsed -ge 0.5 -and $val -gt $script:ProgStartValue) {
                    $rate = ($val - $script:ProgStartValue) / $rateElapsed
                }
                if ($rate -gt 0) {
                    $eta = [Math]::Round(($max - $val) / $rate)
                    $lblStatus.Text = "生成中 $val/$max（$pct%），预计剩余 $eta 秒"
                } else {
                    $lblStatus.Text = "生成中 $val/$max（$pct%）..."
                }
                return
            }
        }
        $phase = if ($parts.Count -ge 1 -and $parts[0]) { $parts[0] } else { "生成中" }
        $est = [double]$script:EstimateSec
        $pct = if ($est -gt 0) { [Math]::Min(99, [Math]::Round(100.0 * $elapsed / $est)) } else { 0 }
        if ($progress.Style -ne "Continuous") { $progress.Style = "Continuous" }
        $progress.Value = [int]$pct
        $lblStatus.Text = "$phase ... 已用 $elapsed 秒 / 预计约 $([int]$est) 秒（$pct%）"
        return
    }
    $script:timer.Stop()
    $progress.Visible = $false
    if ($state -eq "Completed") {
        try {
            $res = $script:Worker.EndInvoke($script:WorkerHandle)
            $paths = @($res | Where-Object { $_ })
            if ($paths.Count -gt 0) {
                $actual = ((Get-Date) - $script:WorkerStart).TotalSeconds
                $resultPath = [string]$paths[$paths.Count - 1]
                if (-not $script:PostStage -and ($chkPostHires.Checked -or $chkPostFaceDetail.Checked)) {
                    $script:GeneratedBeforePost = $resultPath
                    $script:Worker.Dispose()
                    $script:Worker = $null
                    $script:WorkerHandle = $null
                    $nextStage = if ($chkPostHires.Checked) { "hires" } else { "face" }
                    & $script:StartPostProcessStage $resultPath $nextStage ($script:CurrentBaseSeed + $script:WorkerCount - 1)
                    return
                }
                if ($script:PostStage -eq "hires" -and $chkPostFaceDetail.Checked) {
                    $script:GeneratedBeforePost = $resultPath
                    $script:Worker.Dispose()
                    $script:Worker = $null
                    $script:WorkerHandle = $null
                    & $script:StartPostProcessStage $resultPath "face" ($script:CurrentBaseSeed + $script:WorkerCount - 1)
                    return
                }
                if ($script:TimingKey) { Save-Timing $script:TimingKey $actual }
                $script:LastImage = $resultPath
                $script:CurrentGeneration.BaseImage = if ($script:GeneratedBeforePost) { $script:GeneratedBeforePost } else { $resultPath }
                $script:CurrentGeneration.FinalImage = $resultPath
                $script:CurrentGeneration.CompletedAt = Get-Date
                $script:CurrentGeneration.Status = "success"
                Add-GenerationHistory $script:AppConfig $script:CurrentGeneration
                Update-MainPreview $script:LastImage
                $suffix = if ($script:PostStage) { "（含后期细化）" } else { "" }
                $lblStatus.Text = "完成$suffix，共 $($paths.Count) 张，已保存到 $($script:OutDir)"
            } else {
                $lblStatus.Text = "完成，但没有返回图片"
            }
        } catch {
            if ($script:PostStage -and $script:GeneratedBeforePost -and (Test-Path $script:GeneratedBeforePost)) {
                $script:LastImage = $script:GeneratedBeforePost
                Update-MainPreview $script:LastImage
                $lblStatus.Text = "后期细化失败，已保留基础生成结果：" + $_.Exception.Message
            } else {
                $lblStatus.Text = "失败: $($_.Exception.Message)"
            }
        }
    } elseif ($state -eq "Failed") {
        $err = ($script:Worker.Streams.Error | Select-Object -First 1)
        $msg = if ($err) { $err.ToString() } else { "后台任务失败" }
        $script:CurrentGeneration.Status = "failed"
        $script:CurrentGeneration.Error = $msg
        $script:CurrentGeneration.CompletedAt = Get-Date
        Add-GenerationHistory $script:AppConfig $script:CurrentGeneration
        if ($script:PostStage -and $script:GeneratedBeforePost -and (Test-Path $script:GeneratedBeforePost)) {
            $script:LastImage = $script:GeneratedBeforePost
            Update-MainPreview $script:LastImage
            $lblStatus.Text = "后期细化失败，已保留基础生成结果：$msg"
        } else {
            $lblStatus.Text = "失败: $msg"
        }
    } else {
        $lblStatus.Text = "已取消"
    }
    $script:Worker.Dispose()
    $script:Worker = $null
    $script:WorkerHandle = $null
    $script:PostStage = ""
    $script:GeneratedBeforePost = ""
    $script:Busy = $false
    $btnGen.Enabled = $true
    $btnCancel.Enabled = $false
})

$btnGen.Add_Click({
    if ($script:Busy) { return }
    $script:Busy = $true
    $btnGen.Enabled = $false
    $btnCancel.Enabled = $true
    try {
        if (-not $script:SkipServerCheck) {
            $prompt = $txtPrompt.Text
            $negative = $txtNeg.Text
            $aligned = Align-GenerationSize ([int]$numW.Value) ([int]$numH.Value)
            $w = [int]$aligned[0]
            $h = [int]$aligned[1]
            if ([int]$numW.Value -ne $w) { $numW.Value = $w }
            if ([int]$numH.Value -ne $h) { $numH.Value = $h }
            $useRef = $chkUseRef.Checked -and $script:RefPath -ne ""
            $usePose = $chkPose.Checked -and $script:PosePath -ne ""
            $useFace = $chkFace.Checked -and $script:FacePath -ne ""
            $needsFaceDetail = $chkPostFaceDetail.Checked -or $chkFaceFix.Checked -or $chkFix.Checked
            $preflightProblems = @(Test-GenerationPrerequisites $script:Checkpoint $usePose $useFace $useRef $needsFaceDetail)
            if ($preflightProblems.Count -gt 0) {
                throw ($preflightProblems -join "；")
            }
            if (($w * $h) -gt (1024 * 1024)) {
                $megapixels = [Math]::Round(($w * $h) / 1000000.0, 2)
                $decodeMode = if (($w * $h) -gt (1024 * 1536)) { "将自动使用分块 VAE 解码以降低显存峰值。" } else { "" }
                $vramAnswer = [System.Windows.Forms.MessageBox]::Show(
                    ("当前分辨率 {0}×{1}（约 {2} 百万像素）可能占用较多显存并明显增加生成时间。`r`n`r`n{3}`r`n建议一次生成 1 张；如显存不足，可降低分辨率或改用后期高分辨率细化。是否继续？" -f $w, $h, $megapixels, $decodeMode),
                    "高分辨率提示", "YesNo", "Warning"
                )
                if ($vramAnswer -ne [System.Windows.Forms.DialogResult]::Yes) { throw "已取消高分辨率生成" }
            }
            $lblStatus.Text = "检查 ComfyUI 服务..."
            [System.Windows.Forms.Application]::DoEvents()
            $startupState = Start-ComfyServerAsync
            if ($startupState -eq "pending") {
                $progress.Style = "Marquee"
                $progress.Visible = $true
                $lblStatus.Text = "ComfyUI 正在后台启动..."
                return
            }
            if ($startupState -ne "ready") { throw "ComfyUI 启动失败" }
        }
        $script:SkipServerCheck = $false
        $lblStatus.Text = "释放本地模型占用的显存..."
        [System.Windows.Forms.Application]::DoEvents()
        [void](Clear-OllamaModels)

        New-Item -ItemType Directory -Force -Path $script:TempDir | Out-Null
        $script:PhaseFile = Join-Path $script:TempDir "phase.txt"
        $script:ActivePhaseFile = $script:PhaseFile
        Set-Content -Path $script:PhaseFile -Value "准备中" -Encoding UTF8
        $progress.Visible = $true

        $prompt = $txtPrompt.Text
        $negative = $txtNeg.Text
        Save-PromptHistory $prompt $negative
        try { Save-UiSettings } catch {}
        $w = [int]$numW.Value; $h = [int]$numH.Value
        $steps = [int]$tbSteps.Value
        $cfg = [double]$tbCfg.Value / 10.0
        $count = [int]$numCount.Value
        $denoise = [double]$tbDenoise.Value / 100.0
        $useRef = $chkUseRef.Checked -and $script:RefPath -ne ""
        $baseSeed = if ($chkRandom.Checked) { Get-Random -Minimum 1 -Maximum 2147483000 } else { [long]$txtSeed.Text }
        if ($chkRandom.Checked) { $txtSeed.Text = [string]$baseSeed }
        $script:CurrentBaseSeed = [long]$baseSeed
        $script:PostStage = ""
        $script:GeneratedBeforePost = ""
        $script:CurrentGeneration = New-GenerationState
        $script:CurrentGeneration.Prompt = $prompt
        $script:CurrentGeneration.Negative = $negative
        $script:CurrentGeneration.Width = $w
        $script:CurrentGeneration.Height = $h
        $script:CurrentGeneration.Steps = $steps
        $script:CurrentGeneration.Cfg = $cfg
        $script:CurrentGeneration.Seed = [long]$baseSeed
        $script:CurrentGeneration.Count = $count
        $script:CurrentGeneration.Reference = $useRef
        $script:CurrentGeneration.Face = $useFace
        $script:CurrentGeneration.Pose = $usePose

        $refName = ""
        if ($useRef) {
            $refSource = $script:RefPath
            $tempReference = ""
            if ($cmbRefFit.SelectedIndex -eq 1) {
                $tempReference = New-PaddedReference $script:RefPath $w $h $script:TempDir
                if ($tempReference) { $refSource = $tempReference }
            }
            $refExtension = if ($tempReference) { ".png" } else { [System.IO.Path]::GetExtension($script:RefPath) }
            $refName = "ref_" + (Get-Date -Format "yyyyMMdd_HHmmss") + $refExtension
            Copy-Item $refSource (Join-Path $script:ComfyInput $refName) -Force
            if ($tempReference) { Remove-Item $tempReference -Force -ErrorAction SilentlyContinue }
        }

        $usePose = $chkPose.Checked -and $script:PosePath -ne ""
        $poseName = ""
        if ($usePose) {
            $poseName = "pose_" + (Get-Date -Format "yyyyMMdd_HHmmss") + [System.IO.Path]::GetExtension($script:PosePath)
            Copy-Item $script:PosePath (Join-Path $script:ComfyInput $poseName) -Force
            if ($chkValidatePose.Checked) {
                $lblStatus.Text = "检查姿势参考图..."
                [System.Windows.Forms.Application]::DoEvents()
                if (-not (Test-PoseReference $poseName)) {
                    $qualityMessage = if ($script:LastPoseQuality -and $script:LastPoseQuality.Message) { $script:LastPoseQuality.Message } else { "未检测到完整人体" }
                    throw ("姿势参考图未通过检查：{0}。请使用光线清晰、四肢无遮挡、全身可见的图片" -f $qualityMessage)
                }
            }
        }
        $useFace = $chkFace.Checked -and $script:FacePath -ne ""
        $faceName = ""
        if ($useFace) {
            $faceSource = $script:FacePath
            $tempFace = ""
            if ($chkSquareFace.Checked) {
                $tempFace = New-SquareFaceReference $script:FacePath $script:TempDir
                if ($tempFace) { $faceSource = $tempFace }
            }
            $faceExtension = if ($tempFace) { ".png" } else { [System.IO.Path]::GetExtension($script:FacePath) }
            $faceName = "face_" + (Get-Date -Format "yyyyMMdd_HHmmss") + $faceExtension
            Copy-Item $faceSource (Join-Path $script:ComfyInput $faceName) -Force
            if ($tempFace) { Remove-Item $tempFace -Force -ErrorAction SilentlyContinue }
        }

        $useTwoStage = $chkTwoStage.Checked -and $useFace -and ($usePose -or $useRef)
        $script:CurrentGeneration.Reference = $useRef
        $script:CurrentGeneration.Face = $useFace
        $script:CurrentGeneration.Pose = $usePose
        $refOutNode = if ($useTwoStage) { "33" } else { "11" }
        if ($usePose -and $useFace) { $outNode = $refOutNode; $tag = "ref"; $mode = "facepose" }
        elseif ($useFace) { $outNode = $refOutNode; $tag = "face"; $mode = "face" }
        elseif ($usePose) { $outNode = $refOutNode; $tag = "pose"; $mode = "pose" }
        elseif ($chkFaceFix.Checked) { $outNode = "15"; $tag = "facefix"; $mode = "fix" }
        elseif ($chkFix.Checked) { $outNode = "15"; $tag = "fix"; $mode = "fix" }
        elseif ($useRef) { $outNode = "9"; $tag = "ref"; $mode = "ref" }
        else { $outNode = "7"; $tag = "gen"; $mode = "txt" }
        $script:CurrentGeneration.Mode = $mode
        $script:CurrentGeneration.ModeLabel = ($lblMode.Text -replace '^生成模式：', '')
        $script:CurrentGeneration.TwoStage = $useTwoStage
        $stages = @()
        if ($chkPostHires.Checked) { $stages += "高分辨率细化" }
        if ($chkPostFaceDetail.Checked) { $stages += "人脸细化" }
        $script:CurrentGeneration.PostStages = $stages

        $script:BaseEstimate = Estimate-Seconds $w $h $steps $count $mode
        $script:TimingKey = "$mode|$w|$h|$steps|$count"
        $script:EstimateSec = Get-TimingEstimate $script:TimingKey $script:BaseEstimate
        $progress.Style = "Marquee"; $progress.MarqueeAnimationSpeed = 30; $progress.Value = 0
        $lblStatus.Text = "本次种子 $baseSeed，预计约 $($script:EstimateSec) 秒..."

        $payloads = @()
        for ($i = 0; $i -lt $count; $i++) {
            $seed = $baseSeed + $i
            if ($usePose -or $useFace) {
                $controlStrength = [double]$tbControlStrength.Value / 100.0
                $faceWeight = [double]$tbFaceWeight.Value / 100.0
                $workflow = Build-RefWorkflow $prompt $negative $seed $w $h $steps $cfg $poseName $faceName $controlStrength $refName $denoise $faceWeight $useTwoStage 0.25
                $obj = @{ prompt = (Set-HighResolutionDecode $workflow $w $h); client_id = "dsh-app" }
            } elseif ($chkFaceFix.Checked) {
                $obj = Get-FaceFixWorkflow $prompt $negative $seed $w $h $steps $cfg
                $obj.prompt = Set-HighResolutionDecode $obj.prompt $w $h
            } elseif ($chkFix.Checked) {
                $obj = Get-AutoFixWorkflow $prompt $negative $seed $w $h $steps $cfg $(if ($useRef) { $refName } else { "" }) $denoise
                $obj.prompt = Set-HighResolutionDecode $obj.prompt $w $h
            } elseif ($useRef) {
                $workflow = Build-Img2Img $prompt $negative $seed $w $h $steps $cfg $denoise $refName
                $obj = @{ prompt = (Set-HighResolutionDecode $workflow $w $h); client_id = "dsh-app" }
            } else {
                $workflow = Build-Txt2Img $prompt $negative $seed $w $h $steps $cfg
                $obj = @{ prompt = (Set-HighResolutionDecode $workflow $w $h); client_id = "dsh-app" }
            }
            $payloads += ($obj | ConvertTo-Json -Depth 30)
        }

        $script:WorkerCount = $payloads.Count
        $script:WorkerStart = Get-Date
        $script:ProgStartValue = -1
        $script:ProgStartMax = 0
        $script:ProgStartTime = Get-Date
        $script:Worker = [powershell]::Create()
        $null = $script:Worker.AddScript($script:WorkerCode).AddArgument($script:Base).AddArgument($payloads).AddArgument($outNode).AddArgument($script:OutDir).AddArgument($tag).AddArgument($script:PhaseFile)
        $script:WorkerHandle = $script:Worker.BeginInvoke()
        $script:timer.Start()
        $lblStatus.Text = "已提交，生成中..."
    } catch {
        $lblStatus.Text = "错误: $($_.Exception.Message)"
        $progress.Visible = $false
        $script:Busy = $false
        $script:SkipServerCheck = $false
        $btnGen.Enabled = $true
        $btnCancel.Enabled = $false
    }
})

$btnCancel.Add_Click({
    if ($script:ServerStartupTimer) { $script:ServerStartupTimer.Stop() }
    $script:ServerStartupTask = $null
    $script:SkipServerCheck = $false
    if ($script:Worker) {
        try { $script:Worker.Stop() } catch {}
    }
    try { Invoke-RestMethod -Uri "$($script:Base)/interrupt" -Method Post -TimeoutSec 5 | Out-Null } catch {}
    $script:timer.Stop()
    if ($script:Worker) { $script:Worker.Dispose(); $script:Worker = $null }
    $progress.Visible = $false
    $script:WorkerHandle = $null
    $script:Busy = $false
    $btnGen.Enabled = $true
    $btnCancel.Enabled = $false
    $lblStatus.Text = "已取消"
})

# ---------------- Responsive main layout ----------------
$form.Controls.Clear()
$form.FormBorderStyle = "Sizable"
$form.MaximizeBox = $true
$form.MinimumSize = New-Object System.Drawing.Size(1000, 680)
$form.BackColor = [System.Drawing.Color]::FromArgb(242, 244, 247)

function New-MainCard($title, $height) {
    $card = New-Object System.Windows.Forms.Panel
    $card.Width = 580
    $card.Height = $height
    $card.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
    $card.BackColor = [System.Drawing.Color]::White
    $card.BorderStyle = "FixedSingle"
    $header = New-Object System.Windows.Forms.Label
    $header.Text = $title
    $header.Location = New-Object System.Drawing.Point(10, 8)
    $header.AutoSize = $true
    $header.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
    $card.Controls.Add($header)
    return [pscustomobject]@{ Card = $card; BodyTop = 31 }
}

$promptCardInfo = New-MainCard "提示词" 244
$promptCard = $promptCardInfo.Card
$paramsCardInfo = New-MainCard "画布与采样" 250
$paramsCard = $paramsCardInfo.Card
$optimizationCardInfo = New-MainCard "工作流优化" 275
$optimizationCard = $optimizationCardInfo.Card
$referenceCardInfo = New-MainCard "参考图片" 315
$referenceCard = $referenceCardInfo.Card
$postCardInfo = New-MainCard "后期处理" 95
$postCard = $postCardInfo.Card
$actionCardInfo = New-MainCard "生成控制" 156
$actionCard = $actionCardInfo.Card

$lblPosTitle = New-Object System.Windows.Forms.Label
$lblPosTitle.Text = "正向提示词"
$lblPosTitle.Location = New-Object System.Drawing.Point(10, 34)
$lblPosTitle.AutoSize = $true
$lblPosTitle.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9, [System.Drawing.FontStyle]::Bold)
$promptCard.Controls.Add($lblPosTitle)
$lblPromptCount = New-Object System.Windows.Forms.Label
$lblPromptCount.Text = "0 字"
$lblPromptCount.TextAlign = "MiddleRight"
$lblPromptCount.Location = New-Object System.Drawing.Point(245, 34)
$lblPromptCount.Size = New-Object System.Drawing.Size(55, 22)
$lblPromptCount.ForeColor = [System.Drawing.Color]::FromArgb(100, 105, 115)
$promptCard.Controls.Add($lblPromptCount)
$btnPromptHistory = New-Object System.Windows.Forms.Button
$btnPromptHistory.Text = "历史"
$btnPromptHistory.Location = New-Object System.Drawing.Point(306, 32)
$btnPromptHistory.Size = New-Object System.Drawing.Size(52, 25)
$btnClearPrompt = New-Object System.Windows.Forms.Button
$btnClearPrompt.Text = "清空"
$btnClearPrompt.Location = New-Object System.Drawing.Point(362, 32)
$btnClearPrompt.Size = New-Object System.Drawing.Size(52, 25)
$btnTpl.Location = New-Object System.Drawing.Point(418, 32)
$btnTpl.Text = "模板"
$btnTpl.Size = New-Object System.Drawing.Size(64, 25)
$btnEditP.Text = "编辑"
$btnEditP.Location = New-Object System.Drawing.Point(486, 32)
$btnEditP.Size = New-Object System.Drawing.Size(74, 25)
$btnEditP.Visible = $true
$txtPrompt.Location = New-Object System.Drawing.Point(10, 61)
$txtPrompt.Size = New-Object System.Drawing.Size(550, 70)
$txtPrompt.Anchor = "Top,Left,Right"
$promptCard.Controls.AddRange(@($lblPromptCount, $btnPromptHistory, $btnClearPrompt, $btnTpl, $btnEditP, $txtPrompt))

$lblNegTitle = New-Object System.Windows.Forms.Label
$lblNegTitle.Text = "反向提示词"
$lblNegTitle.Location = New-Object System.Drawing.Point(10, 140)
$lblNegTitle.AutoSize = $true
$lblNegTitle.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9, [System.Drawing.FontStyle]::Bold)
$promptCard.Controls.Add($lblNegTitle)
$lblNegCount = New-Object System.Windows.Forms.Label
$lblNegCount.Text = "0 字"
$lblNegCount.TextAlign = "MiddleRight"
$lblNegCount.Location = New-Object System.Drawing.Point(245, 140)
$lblNegCount.Size = New-Object System.Drawing.Size(55, 22)
$lblNegCount.ForeColor = [System.Drawing.Color]::FromArgb(100, 105, 115)
$btnNegHistory = New-Object System.Windows.Forms.Button
$btnNegHistory.Text = "历史"
$btnNegHistory.Location = New-Object System.Drawing.Point(306, 138)
$btnNegHistory.Size = New-Object System.Drawing.Size(52, 25)
$btnClearNeg = New-Object System.Windows.Forms.Button
$btnClearNeg.Text = "清空"
$btnClearNeg.Location = New-Object System.Drawing.Point(362, 138)
$btnClearNeg.Size = New-Object System.Drawing.Size(52, 25)
$btnTplNeg.Location = New-Object System.Drawing.Point(418, 138)
$btnTplNeg.Size = New-Object System.Drawing.Size(64, 25)
$btnTplNeg.Text = "模板"
$btnEditN.Text = "编辑"
$btnEditN.Location = New-Object System.Drawing.Point(486, 138)
$btnEditN.Size = New-Object System.Drawing.Size(74, 25)
$btnEditN.Visible = $true
$txtNeg.Location = New-Object System.Drawing.Point(10, 167)
$txtNeg.Size = New-Object System.Drawing.Size(550, 62)
$txtNeg.Anchor = "Top,Left,Right"
$promptCard.Controls.AddRange(@($lblNegCount, $btnNegHistory, $btnClearNeg, $btnTplNeg, $btnEditN, $txtNeg))

$lblWidth = New-Object System.Windows.Forms.Label
$lblWidth.Text = "宽度"
$lblWidth.Location = New-Object System.Drawing.Point(10, 37)
$lblWidth.AutoSize = $true
$numW.Location = New-Object System.Drawing.Point(58, 34)
$numW.Size = New-Object System.Drawing.Size(82, 26)
$lblHeight = New-Object System.Windows.Forms.Label
$lblHeight.Text = "高度"
$lblHeight.Location = New-Object System.Drawing.Point(155, 37)
$lblHeight.AutoSize = $true
$numH.Location = New-Object System.Drawing.Point(202, 34)
$numH.Size = New-Object System.Drawing.Size(82, 26)
$cmbSize.Location = New-Object System.Drawing.Point(300, 34)
$cmbSize.Size = New-Object System.Drawing.Size(222, 26)
$paramsCard.Controls.AddRange(@($lblWidth, $numW, $lblHeight, $numH, $cmbSize))

$lblStepsTitle = New-Object System.Windows.Forms.Label
$lblStepsTitle.Text = "步数"
$lblStepsTitle.Location = New-Object System.Drawing.Point(10, 75)
$lblStepsTitle.AutoSize = $true
$tbSteps.Location = New-Object System.Drawing.Point(58, 66)
$tbSteps.Size = New-Object System.Drawing.Size(270, 36)
$lblSteps.Location = New-Object System.Drawing.Point(338, 75)
$paramsCard.Controls.AddRange(@($lblStepsTitle, $tbSteps, $lblSteps))
$lblCfgTitle = New-Object System.Windows.Forms.Label
$lblCfgTitle.Text = "CFG"
$lblCfgTitle.Location = New-Object System.Drawing.Point(10, 127)
$lblCfgTitle.AutoSize = $true
$tbCfg.Location = New-Object System.Drawing.Point(58, 118)
$tbCfg.Size = New-Object System.Drawing.Size(270, 36)
$lblCfg.Location = New-Object System.Drawing.Point(338, 127)
$paramsCard.Controls.AddRange(@($lblCfgTitle, $tbCfg, $lblCfg))
$lblCount = New-Object System.Windows.Forms.Label
$lblCount.Text = "数量"
$lblCount.Location = New-Object System.Drawing.Point(10, 177)
$lblCount.AutoSize = $true
$numCount.Location = New-Object System.Drawing.Point(58, 172)
$numCount.Size = New-Object System.Drawing.Size(62, 26)
$lblSeed = New-Object System.Windows.Forms.Label
$lblSeed.Text = "种子"
$lblSeed.Location = New-Object System.Drawing.Point(140, 177)
$lblSeed.AutoSize = $true
$txtSeed.Location = New-Object System.Drawing.Point(180, 172)
$txtSeed.Size = New-Object System.Drawing.Size(155, 26)
$chkRandom.Location = New-Object System.Drawing.Point(348, 173)
$chkRandom.Size = New-Object System.Drawing.Size(105, 24)
$paramsCard.Controls.AddRange(@($lblCount, $numCount, $lblSeed, $txtSeed, $chkRandom))

$lblPreset = New-Object System.Windows.Forms.Label
$lblPreset.Text = "模式预设"
$lblPreset.Location = New-Object System.Drawing.Point(10, 37)
$lblPreset.AutoSize = $true
$cmbModePreset = New-Object System.Windows.Forms.ComboBox
$cmbModePreset.DropDownStyle = "DropDownList"
$cmbModePreset.Location = New-Object System.Drawing.Point(78, 33)
$cmbModePreset.Size = New-Object System.Drawing.Size(190, 26)
[void]$cmbModePreset.Items.AddRange(@("默认", "文生图均衡", "构图融入", "姿势精准", "面部身份", "复杂组合稳定"))
$cmbModePreset.SelectedIndex = 0
$btnApplyPreset = New-Object System.Windows.Forms.Button
$btnApplyPreset.Text = "应用预设"
$btnApplyPreset.Location = New-Object System.Drawing.Point(276, 32)
$btnApplyPreset.Size = New-Object System.Drawing.Size(92, 28)

$lblRefFit = New-Object System.Windows.Forms.Label
$lblRefFit.Text = "构图适配"
$lblRefFit.Location = New-Object System.Drawing.Point(10, 70)
$lblRefFit.AutoSize = $true
$cmbRefFit = New-Object System.Windows.Forms.ComboBox
$cmbRefFit.DropDownStyle = "DropDownList"
$cmbRefFit.Location = New-Object System.Drawing.Point(78, 66)
$cmbRefFit.Size = New-Object System.Drawing.Size(155, 26)
[void]$cmbRefFit.Items.AddRange(@("中心裁切", "完整适配（补边）"))
$cmbRefFit.SelectedIndex = 0
$chkValidatePose = New-Object System.Windows.Forms.CheckBox
$chkValidatePose.Text = "生成前检查姿势"
$chkValidatePose.Checked = $true
$chkValidatePose.Location = New-Object System.Drawing.Point(246, 67)
$chkValidatePose.Size = New-Object System.Drawing.Size(140, 24)

$lblControlStrength = New-Object System.Windows.Forms.Label
$lblControlStrength.Text = "姿势强度"
$lblControlStrength.Location = New-Object System.Drawing.Point(10, 108)
$lblControlStrength.AutoSize = $true
$tbControlStrength = New-Object System.Windows.Forms.TrackBar
$tbControlStrength.Minimum = 20
$tbControlStrength.Maximum = 120
$tbControlStrength.Value = 80
$tbControlStrength.TickFrequency = 10
$tbControlStrength.Location = New-Object System.Drawing.Point(78, 100)
$tbControlStrength.Size = New-Object System.Drawing.Size(210, 40)
$lblControlStrengthValue = New-Object System.Windows.Forms.Label
$lblControlStrengthValue.Text = "0.80"
$lblControlStrengthValue.Location = New-Object System.Drawing.Point(295, 108)
$lblControlStrengthValue.AutoSize = $true

$lblFaceWeight = New-Object System.Windows.Forms.Label
$lblFaceWeight.Text = "面部权重"
$lblFaceWeight.Location = New-Object System.Drawing.Point(10, 158)
$lblFaceWeight.AutoSize = $true
$tbFaceWeight = New-Object System.Windows.Forms.TrackBar
$tbFaceWeight.Minimum = 20
$tbFaceWeight.Maximum = 120
$tbFaceWeight.Value = 80
$tbFaceWeight.TickFrequency = 10
$tbFaceWeight.Location = New-Object System.Drawing.Point(78, 150)
$tbFaceWeight.Size = New-Object System.Drawing.Size(210, 40)
$lblFaceWeightValue = New-Object System.Windows.Forms.Label
$lblFaceWeightValue.Text = "0.90"
$lblFaceWeightValue.Location = New-Object System.Drawing.Point(295, 158)
$lblFaceWeightValue.AutoSize = $true

$chkSquareFace = New-Object System.Windows.Forms.CheckBox
$chkSquareFace.Text = "面部图自动方形裁切"
$chkSquareFace.Checked = $true
$chkSquareFace.Location = New-Object System.Drawing.Point(10, 202)
$chkSquareFace.Size = New-Object System.Drawing.Size(165, 24)
$chkTwoStage = New-Object System.Windows.Forms.CheckBox
$chkTwoStage.Text = "复杂组合两阶段"
$chkTwoStage.Checked = $true
$chkTwoStage.Location = New-Object System.Drawing.Point(200, 202)
$chkTwoStage.Size = New-Object System.Drawing.Size(150, 24)
$chkPostFaceDetail = New-Object System.Windows.Forms.CheckBox
$chkPostFaceDetail.Text = "生成后人脸细化"
$chkPostFaceDetail.Location = New-Object System.Drawing.Point(10, 234)
$chkPostFaceDetail.Size = New-Object System.Drawing.Size(145, 24)
$chkPostHires = New-Object System.Windows.Forms.CheckBox
$chkPostHires.Text = "高分辨率细化 1.25×"
$chkPostHires.Location = New-Object System.Drawing.Point(175, 234)
$chkPostHires.Size = New-Object System.Drawing.Size(175, 24)
$optimizationCard.Controls.AddRange(@(
    $lblPreset, $cmbModePreset, $btnApplyPreset,
    $lblRefFit, $cmbRefFit, $chkValidatePose,
    $lblControlStrength, $tbControlStrength, $lblControlStrengthValue,
    $lblFaceWeight, $tbFaceWeight, $lblFaceWeightValue,
    $chkSquareFace, $chkTwoStage, $chkPostFaceDetail, $chkPostHires
))
$updateAdvancedWorkflowLabels = {
    $lblControlStrengthValue.Text = ($tbControlStrength.Value / 100.0).ToString("0.00")
    $lblFaceWeightValue.Text = ($tbFaceWeight.Value / 100.0).ToString("0.00")
}
$tbControlStrength.Add_Scroll({ & $updateAdvancedWorkflowLabels })
$tbFaceWeight.Add_Scroll({ & $updateAdvancedWorkflowLabels })
$btnApplyPreset.Add_Click({
    switch ([string]$cmbModePreset.SelectedItem) {
        "文生图均衡" { $tbSteps.Value = 24; $tbCfg.Value = 55 }
        "构图融入" { $tbSteps.Value = 28; $tbCfg.Value = 55; $tbDenoise.Value = 55; $tbControlStrength.Value = 70 }
        "姿势精准" { $tbSteps.Value = 30; $tbCfg.Value = 55; $tbControlStrength.Value = 75 }
        "面部身份" { $tbSteps.Value = 30; $tbCfg.Value = 55; $tbFaceWeight.Value = 90 }
        "复杂组合稳定" {
            $tbSteps.Value = 32; $tbCfg.Value = 50; $tbDenoise.Value = 45
            $tbControlStrength.Value = 70; $tbFaceWeight.Value = 80
            $chkTwoStage.Checked = $true; $chkValidatePose.Checked = $true
        }
        default { $tbSteps.Value = 25; $tbCfg.Value = 65; $tbDenoise.Value = 55; $tbControlStrength.Value = 80; $tbFaceWeight.Value = 80 }
    }
    $lblSteps.Text = $tbSteps.Value.ToString()
    $lblCfg.Text = ($tbCfg.Value / 10.0).ToString("0.0")
    $lblDenoise.Text = ($tbDenoise.Value / 100.0).ToString("0.00")
    & $updateAdvancedWorkflowLabels
})
& $updateAdvancedWorkflowLabels

$refRows = @(
    @{ Label = "构图参考图"; Top = 34; Pic = $picRef; Button = $btnRef; Clear = $btnClearRef; Toggle = $chkUseRef; File = $lblRef },
    @{ Label = "姿势参考图"; Top = 100; Pic = $picPose; Button = $btnPose; Clear = $btnClearPose; Toggle = $chkPose; File = $lblPose },
    @{ Label = "面部参考图"; Top = 166; Pic = $picFace; Button = $btnFace; Clear = $btnClearFace; Toggle = $chkFace; File = $lblFace }
)
foreach ($row in $refRows) {
    $row.Pic.Location = New-Object System.Drawing.Point(10, $row.Top)
    $row.Pic.Size = New-Object System.Drawing.Size(78, 56)
    $row.LabelControl = New-Object System.Windows.Forms.Label
    $row.LabelControl.Text = $row.Label
    $row.LabelControl.Location = New-Object System.Drawing.Point(98, $row.Top)
    $row.LabelControl.AutoSize = $true
    $row.LabelControl.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9, [System.Drawing.FontStyle]::Bold)
    $row.Toggle.Text = "启用"
    $row.Toggle.Location = New-Object System.Drawing.Point(98, ($row.Top + 25))
    $row.Toggle.Size = New-Object System.Drawing.Size(70, 23)
    $row.Button.Location = New-Object System.Drawing.Point(178, ($row.Top + 20))
    $row.Button.Size = New-Object System.Drawing.Size(88, 28)
    $row.Clear.Location = New-Object System.Drawing.Point(272, ($row.Top + 20))
    $row.Clear.Size = New-Object System.Drawing.Size(56, 28)
    $row.File.Location = New-Object System.Drawing.Point(340, ($row.Top + 25))
    $row.File.Size = New-Object System.Drawing.Size(225, 20)
    $referenceCard.Controls.AddRange(@($row.Pic, $row.LabelControl, $row.Toggle, $row.Button, $row.Clear, $row.File))
}
$lblDenoiseTitle = New-Object System.Windows.Forms.Label
$lblDenoiseTitle.Text = "重绘幅度"
$lblDenoiseTitle.Location = New-Object System.Drawing.Point(10, 237)
$lblDenoiseTitle.AutoSize = $true
$tbDenoise.Location = New-Object System.Drawing.Point(83, 228)
$tbDenoise.Size = New-Object System.Drawing.Size(300, 30)
$lblDenoise.Location = New-Object System.Drawing.Point(390, 237)
$referenceCard.Controls.AddRange(@($lblDenoiseTitle, $tbDenoise, $lblDenoise))

$btnRepair.Location = New-Object System.Drawing.Point(10, 34)
$btnRepair.Size = New-Object System.Drawing.Size(170, 28)
$btnSwap.Location = New-Object System.Drawing.Point(188, 34)
$btnSwap.Size = New-Object System.Drawing.Size(80, 28)
$chkFix.Location = New-Object System.Drawing.Point(10, 66)
$chkFix.Size = New-Object System.Drawing.Size(220, 24)
$chkFaceFix.Location = New-Object System.Drawing.Point(250, 66)
$chkFaceFix.Size = New-Object System.Drawing.Size(140, 24)
$postCard.Controls.AddRange(@($btnRepair, $btnSwap, $chkFix, $chkFaceFix))

$lblMode = New-Object System.Windows.Forms.Label
$lblMode.Text = "生成模式：文生图"
$lblMode.Location = New-Object System.Drawing.Point(10, 34)
$lblMode.Size = New-Object System.Drawing.Size(540, 22)
$lblMode.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9, [System.Drawing.FontStyle]::Bold)
$lblMode.ForeColor = [System.Drawing.Color]::FromArgb(35, 95, 165)
$btnGen.Location = New-Object System.Drawing.Point(10, 61)
$btnGen.Size = New-Object System.Drawing.Size(178, 40)
$btnCancel.Location = New-Object System.Drawing.Point(196, 61)
$btnCancel.Size = New-Object System.Drawing.Size(74, 40)
$btnOpen.Location = New-Object System.Drawing.Point(278, 61)
$btnOpen.Size = New-Object System.Drawing.Size(124, 40)
$btnFree.Location = New-Object System.Drawing.Point(410, 61)
$btnFree.Size = New-Object System.Drawing.Size(110, 40)
$progress.Location = New-Object System.Drawing.Point(10, 108)
$progress.Size = New-Object System.Drawing.Size(540, 12)
$lblStatus.Location = New-Object System.Drawing.Point(10, 126)
$lblStatus.Size = New-Object System.Drawing.Size(540, 24)
$actionCard.Controls.AddRange(@($lblMode, $btnGen, $btnCancel, $btnOpen, $btnFree, $progress, $lblStatus))

$split = New-Object System.Windows.Forms.TableLayoutPanel
$split.Dock = "Fill"
$split.ColumnCount = 2
$split.RowCount = 1
$split.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 620))) | Out-Null
$split.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
$split.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
$form.Controls.Add($split)

$left = New-Object System.Windows.Forms.TableLayoutPanel
$left.Dock = "Fill"
$left.BackColor = [System.Drawing.Color]::FromArgb(242, 244, 247)
$left.ColumnCount = 1
$left.RowCount = 2
$left.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
$left.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 180))) | Out-Null
$leftTabs = New-Object System.Windows.Forms.TabControl
$leftTabs.Dock = "Fill"
$leftTabs.Padding = New-Object System.Drawing.Point(16, 6)
$left.Controls.Add($leftTabs, 0, 0)
$basePage = New-Object System.Windows.Forms.TabPage
$basePage.Text = "基础生成"
$basePage.BackColor = [System.Drawing.Color]::FromArgb(242, 244, 247)
$basePage.AutoScroll = $true
$refPage = New-Object System.Windows.Forms.TabPage
$refPage.Text = "参考与修复"
$refPage.BackColor = [System.Drawing.Color]::FromArgb(242, 244, 247)
$refPage.AutoScroll = $true
$optPage = New-Object System.Windows.Forms.TabPage
$optPage.Text = "工作流优化"
$optPage.BackColor = [System.Drawing.Color]::FromArgb(242, 244, 247)
$optPage.AutoScroll = $true
$leftTabs.TabPages.Add($basePage)
$leftTabs.TabPages.Add($refPage)
$leftTabs.TabPages.Add($optPage)
$baseStack = New-Object System.Windows.Forms.FlowLayoutPanel
$baseStack.FlowDirection = "TopDown"
$baseStack.WrapContents = $false
$baseStack.AutoSize = $true
$baseStack.AutoSizeMode = "GrowAndShrink"
$baseStack.Dock = "Top"
$baseStack.BackColor = [System.Drawing.Color]::FromArgb(242, 244, 247)
$baseStack.Controls.AddRange(@($promptCard, $paramsCard))
$basePage.Controls.Add($baseStack)
$refStack = New-Object System.Windows.Forms.FlowLayoutPanel
$refStack.FlowDirection = "TopDown"
$refStack.WrapContents = $false
$refStack.AutoSize = $true
$refStack.AutoSizeMode = "GrowAndShrink"
$refStack.Dock = "Top"
$refStack.BackColor = [System.Drawing.Color]::FromArgb(242, 244, 247)
$refStack.Controls.AddRange(@($referenceCard, $postCard))
$refPage.Controls.Add($refStack)
$optStack = New-Object System.Windows.Forms.FlowLayoutPanel
$optStack.FlowDirection = "TopDown"
$optStack.WrapContents = $false
$optStack.AutoSize = $true
$optStack.AutoSizeMode = "GrowAndShrink"
$optStack.Dock = "Top"
$optStack.BackColor = [System.Drawing.Color]::FromArgb(242, 244, 247)
$optStack.Controls.Add($optimizationCard)
$optPage.Controls.Add($optStack)
$actionHost = New-Object System.Windows.Forms.Panel
$actionHost.Dock = "Fill"
$actionHost.BackColor = [System.Drawing.Color]::FromArgb(242, 244, 247)
$actionHost.Padding = New-Object System.Windows.Forms.Padding(14, 8, 14, 8)
$actionHost.Controls.Add($actionCard)
$left.Controls.Add($actionHost, 0, 1)
$split.Controls.Add($left, 0, 0)

$resizeCards = {
    $width = [Math]::Max(520, $left.ClientSize.Width - 50)
    $baseStack.Width = [Math]::Max(540, $left.ClientSize.Width - 34)
    $refStack.Width = [Math]::Max(540, $left.ClientSize.Width - 34)
    $optStack.Width = [Math]::Max(540, $left.ClientSize.Width - 34)
    foreach ($card in @($promptCard, $paramsCard, $optimizationCard, $referenceCard, $postCard)) { $card.Width = $width }
    $actionCard.Width = [Math]::Max(520, $left.ClientSize.Width - 34)
}
$left.Add_SizeChanged($resizeCards)

$right = New-Object System.Windows.Forms.TableLayoutPanel
$right.Dock = "Fill"
$right.RowCount = 3
$right.Padding = New-Object System.Windows.Forms.Padding(12)
$right.BackColor = [System.Drawing.Color]::FromArgb(242, 244, 247)
$right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 42))) | Out-Null
$right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
$right.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 30))) | Out-Null
$split.Controls.Add($right, 1, 0)

$previewHeader = New-Object System.Windows.Forms.FlowLayoutPanel
$previewHeader.Dock = "Fill"
$previewHeader.FlowDirection = "LeftToRight"
$previewHeader.WrapContents = $true
$previewHeader.BackColor = [System.Drawing.Color]::White
$previewTitle = New-Object System.Windows.Forms.Label
$previewTitle.Text = "预览"
$previewTitle.Size = New-Object System.Drawing.Size(64, 32)
$previewTitle.TextAlign = "MiddleLeft"
$previewTitle.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
$btnZoomOut = New-Object System.Windows.Forms.Button
$btnZoomOut.Text = "−"
$btnZoomOut.Size = New-Object System.Drawing.Size(34, 30)
$lblZoom = New-Object System.Windows.Forms.Label
$lblZoom.Text = "适应"
$lblZoom.Size = New-Object System.Drawing.Size(46, 30)
$lblZoom.TextAlign = "MiddleCenter"
$btnZoomIn = New-Object System.Windows.Forms.Button
$btnZoomIn.Text = "+"
$btnZoomIn.Size = New-Object System.Drawing.Size(34, 30)
$btnZoomFit = New-Object System.Windows.Forms.Button
$btnZoomFit.Text = "适应"
$btnZoomFit.Size = New-Object System.Drawing.Size(48, 30)
$btnOpenImage = New-Object System.Windows.Forms.Button
$btnOpenImage.Text = "打开图片"
$btnOpenImage.Size = New-Object System.Drawing.Size(76, 30)
$btnSaveImage = New-Object System.Windows.Forms.Button
$btnSaveImage.Text = "另存为"
$btnSaveImage.Size = New-Object System.Drawing.Size(64, 30)
$btnGenHistory = New-Object System.Windows.Forms.Button
$btnGenHistory.Text = "生成历史"
$btnGenHistory.Size = New-Object System.Drawing.Size(78, 30)
$btnLogs = New-Object System.Windows.Forms.Button
$btnLogs.Text = "日志"
$btnLogs.Size = New-Object System.Drawing.Size(52, 30)
$previewHeader.Controls.AddRange(@($previewTitle, $btnZoomOut, $lblZoom, $btnZoomIn, $btnZoomFit, $btnOpenImage, $btnSaveImage, $btnGenHistory, $btnLogs))
$right.Controls.Add($previewHeader, 0, 0)
$right.Add_SizeChanged({
    $right.RowStyles[0].Height = if (($right.ClientSize.Width - 24) -lt 570) { 76 } else { 42 }
})

$previewCanvas = New-Object System.Windows.Forms.Panel
$previewCanvas.Dock = "Fill"
$previewCanvas.AutoScroll = $true
$previewCanvas.BackColor = [System.Drawing.Color]::FromArgb(28, 30, 34)
$pic.Dock = "None"
$pic.SizeMode = "Zoom"
$pic.BorderStyle = "None"
$pic.BackColor = [System.Drawing.Color]::FromArgb(28, 30, 34)
$previewCanvas.Controls.Add($pic)
$right.Controls.Add($previewCanvas, 0, 1)
$lblPreviewEmpty = New-Object System.Windows.Forms.Label
$lblPreviewEmpty.Text = "尚未生成图片`r`n点击左下角「生成图片」开始"
$lblPreviewEmpty.Dock = "Fill"
$lblPreviewEmpty.TextAlign = "MiddleCenter"
$lblPreviewEmpty.ForeColor = [System.Drawing.Color]::FromArgb(150, 155, 165)
$lblPreviewEmpty.BackColor = [System.Drawing.Color]::FromArgb(28, 30, 34)
$lblPreviewEmpty.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 13)
$previewCanvas.Controls.Add($lblPreviewEmpty)

$lblImageMeta = New-Object System.Windows.Forms.Label
$lblImageMeta.Text = "尚未生成图片"
$lblImageMeta.Dock = "Fill"
$lblImageMeta.TextAlign = "MiddleLeft"
$lblImageMeta.AutoEllipsis = $true
$lblImageMeta.ForeColor = [System.Drawing.Color]::FromArgb(85, 90, 100)
$right.Controls.Add($lblImageMeta, 0, 2)

$script:PreviewZoom = 1.0
$btnZoomOut.Enabled = $false
$btnZoomIn.Enabled = $false
$btnZoomFit.Enabled = $false
$btnOpenImage.Enabled = $false
$btnSaveImage.Enabled = $false
function Update-MainPreviewLayout {
    if (-not $pic.Image) {
        $pic.Visible = $false
        $lblPreviewEmpty.Visible = $true
        return
    }
    $pic.Visible = $true
    $lblPreviewEmpty.Visible = $false
    $availableWidth = [Math]::Max(100, $previewCanvas.ClientSize.Width - 4)
    $availableHeight = [Math]::Max(100, $previewCanvas.ClientSize.Height - 4)
    $fit = [Math]::Min($availableWidth / $pic.Image.Width, $availableHeight / $pic.Image.Height)
    $targetWidth = [Math]::Max(1, [int]($pic.Image.Width * $fit * $script:PreviewZoom))
    $targetHeight = [Math]::Max(1, [int]($pic.Image.Height * $fit * $script:PreviewZoom))
    $pic.Size = New-Object System.Drawing.Size($targetWidth, $targetHeight)
    $pic.Left = [Math]::Max(0, [int](($previewCanvas.ClientSize.Width - $targetWidth) / 2))
    $pic.Top = [Math]::Max(0, [int](($previewCanvas.ClientSize.Height - $targetHeight) / 2))
    $lblZoom.Text = if ([Math]::Abs($script:PreviewZoom - 1.0) -lt 0.01) { "适应" } else { "{0}%" -f [int]($script:PreviewZoom * 100) }
}
function Update-MainPreview($path) {
    if (-not $path -or -not (Test-Path $path)) { return }
    try {
        $image = [System.Drawing.Image]::FromFile($path)
        if ($pic.Image) { $pic.Image.Dispose() }
        $pic.Image = $image
        $script:LastImage = [string]$path
        $script:PreviewZoom = 1.0
        $btnZoomOut.Enabled = $true
        $btnZoomIn.Enabled = $true
        $btnZoomFit.Enabled = $true
        $btnOpenImage.Enabled = $true
        $btnSaveImage.Enabled = $true
        $info = Get-Item $path
        $lblImageMeta.Text = ("{0} × {1}  ·  {2:HH:mm:ss}  ·  {3}" -f $image.Width, $image.Height, $info.LastWriteTime, $path)
        $lblPreviewEmpty.Visible = $false
        Update-MainPreviewLayout
    } catch {}
}
$previewCanvas.Add_SizeChanged({ Update-MainPreviewLayout })
$btnZoomOut.Add_Click({
    $script:PreviewZoom = [Math]::Max(0.25, $script:PreviewZoom - 0.25)
    Update-MainPreviewLayout
})
$btnZoomIn.Add_Click({
    $script:PreviewZoom = [Math]::Min(3.0, $script:PreviewZoom + 0.25)
    Update-MainPreviewLayout
})
$btnZoomFit.Add_Click({
    $script:PreviewZoom = 1.0
    Update-MainPreviewLayout
})
$btnOpenImage.Add_Click({
    if ($script:LastImage -and (Test-Path $script:LastImage)) { Start-Process $script:LastImage }
})
$btnSaveImage.Add_Click({
    if (-not $script:LastImage -or -not (Test-Path $script:LastImage)) { return }
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = "PNG 图片|*.png"
    $dlg.FileName = [System.IO.Path]::GetFileName($script:LastImage)
    if ($dlg.ShowDialog($form) -eq "OK") {
        Copy-Item -LiteralPath $script:LastImage -Destination $dlg.FileName -Force
        $lblImageMeta.Text = "已另存为：" + $dlg.FileName
    }
})
$btnGenHistory.Add_Click({
    Show-GenerationHistoryForm $script:AppConfig
})
$btnLogs.Add_Click({
    $log = if ($script:ComfyStderrLog -and (Test-Path $script:ComfyStderrLog)) {
        $script:ComfyStderrLog
    } else {
        Join-Path $script:TempDir "comfyui-server.err.log"
    }
    if (Test-Path $log) {
        Start-Process notepad.exe $log
    } else {
        Start-Process explorer.exe $script:TempDir
    }
})

$updatePromptCounts = {
    $lblPromptCount.Text = ("{0} 字" -f $txtPrompt.Text.Length)
    $lblNegCount.Text = ("{0} 字" -f $txtNeg.Text.Length)
}
$txtPrompt.Add_TextChanged({ & $updatePromptCounts })
$txtNeg.Add_TextChanged({ & $updatePromptCounts })
$btnClearPrompt.Add_Click({ $txtPrompt.Clear() })
$btnClearNeg.Add_Click({ $txtNeg.Clear() })

$showPromptHistory = {
    param($target, $positive)
    $items = @(Get-PromptHistory)
    if ($items.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show("还没有提示词历史。生成图片后会自动记录。", "提示词历史")
        return
    }
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $script:ActivePromptHistoryMenu = $menu
    $choice = [pscustomobject]@{ Text = "" }
    foreach ($item in $items) {
        $text = if ($positive) { [string]$item.positive } else { [string]$item.negative }
        if (-not $text) { continue }
        if ($text.Length -gt 48) { $text = $text.Substring(0, 48) + "..." }
        $menuItem = New-Object System.Windows.Forms.ToolStripMenuItem
        $menuItem.Text = ("{0}  {1}" -f $item.time, $text)
        $menuItem.Tag = if ($positive) { [string]$item.positive } else { [string]$item.negative }
        $menuItem.Add_Click({
            param($sender, $eventArgs)
            $choice.Text = [string]$sender.Tag
            $menu.Close()
        })
        [void]$menu.Items.Add($menuItem)
    }
    $menu.Show([System.Windows.Forms.Cursor]::Position)
    while ($menu.Visible -and $form.Visible) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 20
    }
    if ($choice.Text) {
        $target.Text = $choice.Text
        $target.SelectionStart = $target.Text.Length
        $target.SelectionLength = 0
    }
    $menu.Dispose()
    $script:ActivePromptHistoryMenu = $null
}
$btnPromptHistory.Add_Click({ & $showPromptHistory $txtPrompt $true })
$btnNegHistory.Add_Click({ & $showPromptHistory $txtNeg $false })

$updateMainMode = {
    $mode = "文生图"
    $useRef = $chkUseRef.Checked
    $useFace = $chkFace.Checked
    $usePose = $chkPose.Checked
    if ($useRef -and $useFace -and $usePose) { $mode = "构图 + 面部 + 姿势" }
    elseif ($useRef -and $useFace) { $mode = "构图 + 面部" }
    elseif ($useRef -and $usePose) { $mode = "构图 + 姿势" }
    elseif ($useFace -and $usePose) { $mode = "面部 + 姿势" }
    elseif ($useFace) { $mode = "面部参考" }
    elseif ($usePose) { $mode = "姿势参考" }
    elseif ($chkFaceFix.Checked) { $mode = "仅修复面部" }
    elseif ($chkFix.Checked) { $mode = "自动修复肢体" }
    elseif ($useRef) { $mode = "构图参考" }
    $lblMode.Text = "生成模式：" + $mode
    $cmbRefFit.Enabled = $useRef
    $chkValidatePose.Enabled = $usePose
    $tbControlStrength.Enabled = $usePose
    $tbFaceWeight.Enabled = $useFace
    $chkSquareFace.Enabled = $useFace
    $chkTwoStage.Enabled = $useFace -and ($usePose -or $useRef)
}
foreach ($toggle in @($chkPose, $chkFace, $chkFix, $chkFaceFix, $chkUseRef)) {
    $toggle.Add_CheckedChanged({ & $updateMainMode })
}
$lblStatus.Add_TextChanged({
    $text = $lblStatus.Text
    if ($text -match "失败|错误|未通过") {
        $lblStatus.ForeColor = [System.Drawing.Color]::FromArgb(185, 45, 45)
    } elseif ($text -match "完成|已保存|已释放") {
        $lblStatus.ForeColor = [System.Drawing.Color]::FromArgb(30, 125, 70)
    } elseif ($text -match "生成中|检查|启动|提交") {
        $lblStatus.ForeColor = [System.Drawing.Color]::FromArgb(35, 95, 165)
    } else {
        $lblStatus.ForeColor = [System.Drawing.Color]::FromArgb(75, 80, 90)
    }
})

$mainButtons = @($btnApplyPreset, $btnRef, $btnClearRef, $btnPose, $btnClearPose, $btnFace, $btnClearFace, $btnRepair, $btnSwap, $btnOpen, $btnCancel, $btnFree, $btnZoomOut, $btnZoomIn, $btnZoomFit, $btnOpenImage, $btnSaveImage, $btnGenHistory, $btnLogs)
$txtPrompt.Name = "MainPrompt"
$txtNeg.Name = "MainNegative"
$lblPromptCount.Name = "MainPromptCount"
$lblNegCount.Name = "MainNegativeCount"
$lblMode.Name = "MainMode"
$lblStatus.Name = "MainStatus"
$pic.Name = "MainPreview"
$lblPreviewEmpty.Name = "MainPreviewEmpty"
$lblImageMeta.Name = "MainImageMeta"
$btnGen.Name = "MainGenerate"
$btnCancel.Name = "MainCancel"
$btnPromptHistory.Name = "MainPromptHistory"
$btnClearPrompt.Name = "MainClearPrompt"
$btnNegHistory.Name = "MainNegativeHistory"
$btnClearNeg.Name = "MainClearNegative"
$btnZoomOut.Name = "MainZoomOut"
$btnZoomIn.Name = "MainZoomIn"
$btnZoomFit.Name = "MainZoomFit"
$btnOpenImage.Name = "MainOpenImage"
$btnSaveImage.Name = "MainSaveImage"
$btnGenHistory.Name = "MainGenerationHistory"
$btnLogs.Name = "MainLogs"
$cmbModePreset.Name = "MainModePreset"
$btnApplyPreset.Name = "MainApplyPreset"
$cmbRefFit.Name = "MainRefFit"
$chkValidatePose.Name = "MainValidatePose"
$tbControlStrength.Name = "MainControlStrength"
$tbFaceWeight.Name = "MainFaceWeight"
$chkSquareFace.Name = "MainSquareFace"
$chkTwoStage.Name = "MainTwoStage"
$chkPostFaceDetail.Name = "MainPostFaceDetail"
$chkPostHires.Name = "MainPostHires"
foreach ($button in $mainButtons) {
    $button.FlatStyle = "Flat"
    $button.BackColor = [System.Drawing.Color]::White
    $button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(205, 210, 218)
}
$btnGen.FlatStyle = "Flat"
$btnGen.BackColor = [System.Drawing.Color]::FromArgb(36, 112, 190)
$btnGen.ForeColor = [System.Drawing.Color]::White
$btnGen.FlatAppearance.BorderSize = 0

$form.Add_KeyDown({
    param($sender, $eventArgs)
    if ($eventArgs.Control -and $eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
        if ($btnGen.Enabled) { $btnGen.PerformClick() }
        $eventArgs.SuppressKeyPress = $true
    } elseif ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
        if ($btnCancel.Enabled) { $btnCancel.PerformClick() }
        $eventArgs.SuppressKeyPress = $true
    } elseif ($eventArgs.Control -and $eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::O) {
        $btnRef.PerformClick()
        $eventArgs.SuppressKeyPress = $true
    }
})

& $resizeCards
& $updatePromptCounts
& $updateMainMode
$lblStatus.Text = "就绪"

# 恢复上次窗口大小，并在关闭时保存
$script:WindowStateFile = Join-Path $script:TempDir "window.json"
New-Item -ItemType Directory -Force -Path $script:TempDir | Out-Null
if (Test-Path $script:WindowStateFile) {
    try {
        $st = Get-Content $script:WindowStateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $sw = [int]$st.width; $sh = [int]$st.height
        $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        if ($sw -ge 760 -and $sh -ge 600) {
            if ($sw -gt $wa.Width) { $sw = $wa.Width }
            if ($sh -gt $wa.Height) { $sh = $wa.Height }
            $form.Size = New-Object System.Drawing.Size($sw, $sh)
        }
        if ($st.maximized) { $form.WindowState = [System.Windows.Forms.FormWindowState]::Maximized }
    } catch {}
}
# 保存/恢复全部界面设置
function Save-UiSettings {
    $s = @{
        positive = $txtPrompt.Text; negative = $txtNeg.Text
        width = [int]$numW.Value; height = [int]$numH.Value
        steps = [int]$tbSteps.Value; cfg = [int]$tbCfg.Value
        count = [int]$numCount.Value; seed = $txtSeed.Text; random = [bool]$chkRandom.Checked
        denoise = [int]$tbDenoise.Value; fix = [bool]$chkFix.Checked; faceFix = [bool]$chkFaceFix.Checked
        useRef = [bool]$chkUseRef.Checked; refPath = $script:RefPath
        usePose = [bool]$chkPose.Checked; posePath = $script:PosePath
        useFace = [bool]$chkFace.Checked; facePath = $script:FacePath
    }
    $s | ConvertTo-Json | Set-Content $script:SettingsFile -Encoding UTF8
}
function Apply-UiSettings {
    if (-not (Test-Path $script:SettingsFile)) { return }
    try { $s = Get-Content $script:SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return }
    try { if ($s.positive) { $txtPrompt.Text = [string]$s.positive } } catch {}
    try { if ($s.negative) { $txtNeg.Text = [string]$s.negative } } catch {}
    try { $numW.Value = [decimal]$s.width } catch {}
    try { $numH.Value = [decimal]$s.height } catch {}
    try { $tbSteps.Value = [int]$s.steps; $lblSteps.Text = $tbSteps.Value.ToString() } catch {}
    try { $tbCfg.Value = [int]$s.cfg; $lblCfg.Text = ($tbCfg.Value / 10.0).ToString("0.0") } catch {}
    try { $numCount.Value = [decimal]$s.count } catch {}
    try { if ($s.seed) { $txtSeed.Text = [string]$s.seed } } catch {}
    try { $chkRandom.Checked = [bool]$s.random } catch {}
    try { $tbDenoise.Value = [int]$s.denoise; $lblDenoise.Text = ($tbDenoise.Value / 100.0).ToString("0.00") } catch {}
    try { $chkFix.Checked = [bool]$s.fix } catch {}
    try { $chkFaceFix.Checked = [bool]$s.faceFix } catch {}
    if ($s.refPath -and (Test-Path $s.refPath)) {
        try {
            $script:RefPath = [string]$s.refPath
            $lblRef.Text = [System.IO.Path]::GetFileName($script:RefPath)
            $picRef.Image = [System.Drawing.Image]::FromFile($script:RefPath)
            $chkUseRef.Enabled = $true
            $chkUseRef.Checked = [bool]$s.useRef
        } catch {}
    }
    if ($s.posePath -and (Test-Path $s.posePath)) {
        try {
            $script:PosePath = [string]$s.posePath
            $lblPose.Text = [System.IO.Path]::GetFileName($script:PosePath)
            $picPose.Image = [System.Drawing.Image]::FromFile($script:PosePath)
            $chkPose.Enabled = $true
            $chkPose.Checked = [bool]$s.usePose
        } catch {}
    }
    if ($s.facePath -and (Test-Path $s.facePath)) {
        try {
            $script:FacePath = [string]$s.facePath
            $lblFace.Text = [System.IO.Path]::GetFileName($script:FacePath)
            $picFace.Image = [System.Drawing.Image]::FromFile($script:FacePath)
            $chkFace.Enabled = $true
            $chkFace.Checked = [bool]$s.useFace
        } catch {}
    }
}
Apply-UiSettings
& $updateMainMode

$form.Add_Shown({
    try {
        $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        if ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) {
            $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
        }
        if ($form.WindowState -ne [System.Windows.Forms.FormWindowState]::Maximized) {
            $form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
            $centerX = [int]($wa.Left + [Math]::Max(0, ($wa.Width - $form.Width) / 2))
            $centerY = [int]($wa.Top + [Math]::Max(0, ($wa.Height - $form.Height) / 2))
            $form.Location = New-Object System.Drawing.Point($centerX, $centerY)
        }
        $form.ShowInTaskbar = $true
        [void][ImageGen.NativeWindow]::ShowWindow($form.Handle, 9)
        [ImageGen.NativeWindow]::CenterWindow($form.Handle)
        $script:CenterTimer = New-Object System.Windows.Forms.Timer
        $script:CenterTimer.Interval = 250
        $script:CenterTimer.Add_Tick({
            $script:CenterTimer.Stop()
            try {
                if ($form.WindowState -ne [System.Windows.Forms.FormWindowState]::Maximized) {
                    $form.CenterToScreen()
                }
                [void][ImageGen.NativeWindow]::ShowWindow($form.Handle, 9)
                [ImageGen.NativeWindow]::CenterWindow($form.Handle)
                $leftTabs.SelectedIndex = 0
                $txtPrompt.Focus()
            } catch {}
        })
        $script:CenterTimer.Start()
    } catch {}
})

$form.Add_FormClosing({
    $script:Closing = $true
    if ($script:ServerStartupTimer) { $script:ServerStartupTimer.Stop() }
    $script:ServerStartupTask = $null
    $script:SkipServerCheck = $false
    try { Invoke-RestMethod -Uri "$($script:Base)/interrupt" -Method Post -TimeoutSec 2 | Out-Null } catch {}
    if ($script:Worker) {
        try { $script:Worker.Stop() } catch {}
    }
    Stop-ComfyServer
    try {
        $w = $form.Size.Width
        $h = $form.Size.Height
        $max = ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Maximized)
        if ($max) {
            $rb = $form.RestoreBounds
            if ($rb.Width -gt 0) { $w = $rb.Width; $h = $rb.Height }
        }
        @{ width = $w; height = $h; maximized = $max } | ConvertTo-Json | Set-Content $script:WindowStateFile -Encoding UTF8
        try { Save-UiSettings } catch {}
    } catch {}
})

if ($RepairOnly) {
    if (-not (Ensure-Server)) { Write-Host "ComfyUI 未就绪" }
    if (Get-Command Show-RepairFormModern -ErrorAction SilentlyContinue) { Show-RepairFormModern } else { Show-RepairFormLegacy }
    exit 0
}

if ($SelfTest) {
    Write-Output "UI OK"
    $form.Dispose()
    exit 0
}

[void]$form.ShowDialog()
