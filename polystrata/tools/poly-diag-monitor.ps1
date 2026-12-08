<#
.SYNOPSIS
    PolyStrata diagnostic supervisor & real-time GPU/Windows error monitor.
    Pure 7-bit ASCII for Windows PowerShell 5.1 compatibility.
#>
[CmdletBinding()]
param(
    [string]$Config = "strata-cyber-tiel-35b-general-diag.json",
    [int]$Port = 18200,
    [switch]$SafeMode,
    [switch]$NoI8mRaw,
    [switch]$NoI8Mma,
    [int]$AutoRecover = 1,
    [int]$TelemetryIntervalSec = 5,
    [int]$SelfTestSeconds = 0,
    [switch]$SkipGpuTelemetry
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

$ToolsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ToolsDir
$TerminalDir = Join-Path $RepoRoot "terminal"
$DiagDir = Join-Path $TerminalDir "logs\diag"
New-Item -ItemType Directory -Force -Path $DiagDir | Out-Null

$PythonExe = Join-Path $TerminalDir ".venv\Scripts\python.exe"
$ServerPy = Join-Path $TerminalDir "serve\server.py"
$BaseConfigPath = if ([System.IO.Path]::IsPathRooted($Config)) { $Config } else { Join-Path $TerminalDir $Config }

if (-not (Test-Path $PythonExe)) { throw "Missing venv python: $PythonExe" }
if (-not (Test-Path $ServerPy)) { throw "Missing server.py: $ServerPy" }
if (-not (Test-Path $BaseConfigPath)) { throw "Missing config JSON: $BaseConfigPath" }

$SessionTs = Get-Date -Format "yyyyMMdd-HHmmss"
$SessionLogPath = Join-Path $DiagDir "session-$SessionTs.log"
$TelemetryPath = Join-Path $DiagDir "telemetry-$SessionTs.jsonl"
$IncidentsJsonl = Join-Path $DiagDir "incidents.jsonl"
$LatestIncidentPtr = Join-Path $DiagDir "LATEST_INCIDENT.txt"
$ServerOutLog = Join-Path $DiagDir "server-out-$SessionTs.log"
$ServerErrLog = Join-Path $DiagDir "server-err-$SessionTs.log"

$CfgObj = Get-Content -LiteralPath $BaseConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$EngineLogPath = if ($CfgObj.log) { [string]$CfgObj.log } else { Join-Path $DiagDir "engine-diag.log" }
$EngineLogDir = Split-Path -Parent $EngineLogPath
if ($EngineLogDir) { New-Item -ItemType Directory -Force -Path $EngineLogDir | Out-Null }

# Rotate engine-diag.log if over 20 MB so logs remain fast to inspect
if ((Test-Path $EngineLogPath) -and ((Get-Item $EngineLogPath).Length -gt 20MB)) {
    $rotName = "engine-diag-$SessionTs.bak.log"
    Move-Item -LiteralPath $EngineLogPath -Destination (Join-Path $EngineLogDir $rotName) -Force
}

$EffectiveConfigPath = $BaseConfigPath
$isolationTags = New-Object System.Collections.Generic.List[string]
if ($NoI8mRaw) { $isolationTags.Add("STRATA_I8M_RAW=0") }
if ($NoI8Mma)  { $isolationTags.Add("STRATA_PF_I8MMA=0") }
if ($SafeMode) { $isolationTags.Add("SafeMode(--no-graphs,PF_I8MMA=0,GDN_MMA=0)") }
$IsolationLabel = if ($isolationTags.Count -gt 0) { $isolationTags -join "; " } else { "Baseline(default i8m_kernel)" }

if ($SafeMode -or $NoI8mRaw -or $NoI8Mma) {
    $effObj = Get-Content -LiteralPath $BaseConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $effObj.env) {
        $effObj | Add-Member -NotePropertyName "env" -NotePropertyValue ([PSCustomObject]@{})
    }
    $nameTags = New-Object System.Collections.Generic.List[string]
    if ($NoI8mRaw) {
        $effObj.env | Add-Member -NotePropertyName "STRATA_I8M_RAW" -NotePropertyValue "0" -Force
        $nameTags.Add("NoI8mRaw")
    }
    if ($NoI8Mma) {
        $effObj.env | Add-Member -NotePropertyName "STRATA_PF_I8MMA" -NotePropertyValue "0" -Force
        $nameTags.Add("NoI8Mma")
    }
    if ($SafeMode) {
        $argsList = @($effObj.args)
        if ($argsList -notcontains "--no-graphs") { $argsList += "--no-graphs" }
        $effObj.args = $argsList
        $effObj.env | Add-Member -NotePropertyName "STRATA_PF_I8MMA" -NotePropertyValue "0" -Force
        $effObj.env | Add-Member -NotePropertyName "STRATA_GDN_MMA" -NotePropertyValue "0" -Force
        $nameTags.Add("SafeFallback")
    }
    $effObj.display_name = "$($effObj.display_name) [$($nameTags -join '+')]"
    $EffectiveConfigPath = Join-Path $DiagDir "strata-cyber-tiel-35b-general-diag-effective.json"
    $effJson = $effObj | ConvertTo-Json -Depth 10
    [System.IO.File]::WriteAllText($EffectiveConfigPath, $effJson, (New-Object System.Text.UTF8Encoding($false)))
}

function Write-SessionLine {
    param(
        [string]$Text,
        [string]$Color = "Gray",
        [switch]$NoConsole
    )
    try {
        [System.IO.File]::AppendAllText($SessionLogPath, "$Text`r`n", (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
    if (-not $NoConsole) {
        Write-Host $Text -ForegroundColor $Color
    }
}

function Get-PortListenerInfo {
    param([int]$TargetPort)
    try {
        $conns = Get-NetTCPConnection -LocalPort $TargetPort -State Listen -ErrorAction SilentlyContinue
        if ($conns) {
            $ownerPid = $conns[0].OwningProcess
            $p = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue
            $pname = if ($p) { $p.ProcessName } else { "unknown" }
            return [PSCustomObject]@{ Pid = $ownerPid; Name = $pname }
        }
    } catch { }
    return $null
}

function Get-GpuSnapshot {
    if ($SkipGpuTelemetry) { return $null }
    try {
        $csv = & nvidia-smi --query-gpu=timestamp,driver_version,pstate,temperature.gpu,power.draw,power.limit,clocks.current.graphics,clocks.current.sm,clocks.current.memory,clocks_throttle_reasons.sw_power_cap,clocks_throttle_reasons.sw_thermal_slowdown,clocks_throttle_reasons.hw_thermal_slowdown --format=csv,noheader,nounits 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $csv) { return $null }
        $parts = ($csv | Select-Object -First 1).Split(",") | ForEach-Object { $_.Trim() }
        if ($parts.Count -lt 9) { return $null }
        return [PSCustomObject]@{
            nvidia_ts       = $parts[0]
            driver_version  = $parts[1]
            pstate          = $parts[2]
            temp_c          = $parts[3]
            power_w         = $parts[4]
            power_limit_w   = $parts[5]
            clk_gfx_mhz     = $parts[6]
            clk_sm_mhz      = $parts[7]
            clk_mem_mhz     = $parts[8]
            sw_pwr_cap      = if ($parts.Count -gt 9) { $parts[9] } else { "" }
            sw_therm_cap    = if ($parts.Count -gt 10) { $parts[10] } else { "" }
            hw_therm_cap    = if ($parts.Count -gt 11) { $parts[11] } else { "" }
        }
    } catch {
        return $null
    }
}

function Get-DescendantPids {
    param([int]$RootPid)
    $result = New-Object System.Collections.Generic.List[int]
    if ($RootPid -le 0) { return @() }
    try {
        $all = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
        $queue = New-Object System.Collections.Generic.Queue[int]
        $queue.Enqueue($RootPid)
        $seen = @{}
        $seen[$RootPid] = $true
        while ($queue.Count -gt 0) {
            $cur = $queue.Dequeue()
            foreach ($p in $all) {
                if ([int]$p.ParentProcessId -eq $cur) {
                    $cpid = [int]$p.ProcessId
                    if (-not $seen.ContainsKey($cpid)) {
                        $seen[$cpid] = $true
                        $result.Add($cpid)
                        $queue.Enqueue($cpid)
                    }
                }
            }
        }
    } catch { }
    return $result.ToArray()
}

function Get-ChildEngineProcess {
    param([int]$ServerPid)
    try {
        $desc = @(Get-DescendantPids -RootPid $ServerPid)
        if ($desc.Count -eq 0) { return $null }
        $all = @(Get-CimInstance Win32_Process -Filter "Name='strata-poly.exe'" -ErrorAction SilentlyContinue)
        foreach ($item in $all) {
            if ($desc -contains ([int]$item.ProcessId)) { return $item }
        }
    } catch { }
    return $null
}

function Get-ProcessLoadedCudaModules {
    param([int]$TargetPid)
    $list = @()
    if ($TargetPid -le 0) { return $list }
    try {
        $p = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
        if ($p) {
            foreach ($m in $p.Modules) {
                if ($m.ModuleName -match "cuda|cublas|nv|strata|vcruntime|msvcp") {
                    $list += "$($m.ModuleName) | Ver=$($m.FileVersion) | Path=$($m.FileName)"
                }
            }
        }
    } catch { }
    return $list
}

function Get-MechrevoOcState {
    $res = @()
    # Wildcard lookup keeps this .ps1 strictly 7-bit ASCII across OEM folder names
    $oemRoot = Get-ChildItem "C:\Program Files\OEM" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($oemRoot) {
        $cc = Join-Path $oemRoot.FullName "UniwillService\MyControlCenter"
        $hwoc = Join-Path $cc "LiquidHWOC\LiquidHWOC.json"
        if (Test-Path $hwoc) {
            $res += "LiquidHWOC.json: " + ((Get-Content $hwoc -Raw) -replace "\s+", " ")
        }
        $profDir = Join-Path $cc "UserPofiles"
        if (Test-Path $profDir) {
            foreach ($f in (Get-ChildItem $profDir -Filter "*.json" -ErrorAction SilentlyContinue)) {
                try {
                    $j = Get-Content $f.FullName -Raw | ConvertFrom-Json
                    if ($j.Activated -eq $true) {
                        $res += "ActiveProfile=$($f.Name) OC=$($j.OverClockingEnabled) CoreOff=$($j.GPU.CoreClockOffset) MemOff=$($j.GPU.MemoryClockOffset) TGP=$($j.GPU.ConfigurableTGPTarget) Whisper=$($j.GPU.WhisperModeSwitch)"
                    }
                } catch { }
            }
        }
    }
    return $res
}

function Collect-Sample {
    param([int]$ServerPid, [string]$LastPromptLine)
    $gpu = Get-GpuSnapshot
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $eng = Get-ChildEngineProcess -ServerPid $ServerPid
    $engWsMb = $null
    $engPrivMb = $null
    $engPid = 0
    if ($eng) {
        $engPid = [int]$eng.ProcessId
        $p = Get-Process -Id $engPid -ErrorAction SilentlyContinue
        if ($p) {
            $engWsMb = [Math]::Round($p.WorkingSet64 / 1MB, 1)
            $engPrivMb = [Math]::Round($p.PrivateMemorySize64 / 1MB, 1)
        }
    }
    return [PSCustomObject]@{
        ts             = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        gpu            = $gpu
        poly_pid       = $engPid
        poly_ws_mb     = $engWsMb
        poly_priv_mb   = $engPrivMb
        sys_free_ram_mb = if ($os) { [Math]::Round($os.FreePhysicalMemory / 1024.0, 1) } else { $null }
        sys_free_vm_mb  = if ($os) { [Math]::Round($os.FreeVirtualMemory / 1024.0, 1) } else { $null }
        last_engine    = $LastPromptLine
    }
}

function Get-RecentWindowsGpuEvents {
    param([datetime]$SinceTime)
    $events = @()
    try {
        $evSys = Get-WinEvent -FilterHashtable @{LogName="System"; ProviderName="nvlddmkm","Display","Application Popup","Microsoft-Windows-Resource-Exhaustion-Detector"; StartTime=$SinceTime} -ErrorAction SilentlyContinue
        foreach ($e in $evSys) {
            if ($e.ProviderName -eq "nvlddmkm" -and ($e.Id -notin @(13, 153))) { continue }
            $props = ""
            try { $props = ($e.Properties | ForEach-Object { $_.Value }) -join " | " } catch { }
            $msg = if ($e.Message) { ($e.Message -replace "\r?\n", " ") } else { $props }
            $events += [PSCustomObject]@{
                Time     = $e.TimeCreated
                Log      = "System"
                Provider = $e.ProviderName
                Id       = $e.Id
                RecordId = $e.RecordId
                Detail   = $msg
            }
        }
    } catch { }
    try {
        $evApp = Get-WinEvent -FilterHashtable @{LogName="Application"; ProviderName="Windows Error Reporting"; Id=1001; StartTime=$SinceTime} -ErrorAction SilentlyContinue
        foreach ($e in $evApp) {
            if ($e.Message -match "141|nvlddmkm|strata|LiveKernelEvent") {
                $lines = ($e.Message -split "`r?`n") | Where-Object { $_ -match "^(Fault bucket|Event Name:|Cab Id:|P1:|P2:|P3:|P4:|P7:|P8:|Attached files:|Report Id:)" }
                $events += [PSCustomObject]@{
                    Time     = $e.TimeCreated
                    Log      = "Application"
                    Provider = $e.ProviderName
                    Id       = $e.Id
                    RecordId = $e.RecordId
                    Detail   = ($lines -join " ; ")
                }
            }
        }
    } catch { }
    return ($events | Sort-Object Time)
}

function Read-NewLinesFromOffset {
    param(
        [string]$Path,
        [ref]$OffsetRef
    )
    $lines = @()
    if (-not (Test-Path $Path)) { return $lines }
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            if ($fs.Length -lt $OffsetRef.Value) {
                $OffsetRef.Value = 0L
            }
            if ($fs.Length -gt $OffsetRef.Value) {
                [void]$fs.Seek($OffsetRef.Value, [System.IO.SeekOrigin]::Begin)
                $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
                while (-not $sr.EndOfStream) {
                    $ln = $sr.ReadLine()
                    if ($null -ne $ln) { $lines += $ln }
                }
                $OffsetRef.Value = $fs.Position
            }
        } finally {
            $fs.Close()
        }
    } catch { }
    return $lines
}

function Write-IncidentBundle {
    param(
        [string]$Reason,
        [string]$TriggerLine,
        [array]$TelemetryRing,
        [array]$CachedModules,
        [int]$ServerPid,
        [bool]$AllowWait
    )
    if ($AllowWait) { Start-Sleep -Seconds 3 }
    $ts = Get-Date -Format "yyyyMMdd-HHmmss"
    $incPath = Join-Path $DiagDir "incident-$ts.txt"
    $since = (Get-Date).AddSeconds(-25)
    $winEvents = @(Get-RecentWindowsGpuEvents -SinceTime $since)
    $engProc = Get-ChildEngineProcess -ServerPid $ServerPid
    $liveMods = if ($engProc) { @(Get-ProcessLoadedCudaModules -TargetPid ([int]$engProc.ProcessId)) } else { @() }
    if ($liveMods.Count -eq 0) { $liveMods = $CachedModules }
    $gpuNow = Get-GpuSnapshot
    $ocState = @(Get-MechrevoOcState)
    $coredumps = @(Get-ChildItem $DiagDir -Filter "*.nvcudmp" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    $dispatchFile = Join-Path $DiagDir "dispatch_report.json"

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("============================================================")
    [void]$sb.AppendLine("POLYSTRATA DIAGNOSTIC INCIDENT REPORT ($ts)")
    [void]$sb.AppendLine("Reason      : $Reason")
    [void]$sb.AppendLine("TriggerLine : $TriggerLine")
    [void]$sb.AppendLine("Config      : $EffectiveConfigPath")
    [void]$sb.AppendLine("Isolation   : $IsolationLabel")
    [void]$sb.AppendLine("SafeMode    : $SafeMode (NoI8mRaw=$NoI8mRaw, NoI8Mma=$NoI8Mma)")
    [void]$sb.AppendLine("ServerPID   : $ServerPid")
    [void]$sb.AppendLine("EnginePID   : $(if ($engProc) { $engProc.ProcessId } else { 'not running' })")
    [void]$sb.AppendLine("============================================================")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[1] Live GPU & OEM OC State:")
    if ($gpuNow) { [void]$sb.AppendLine(($gpuNow | ConvertTo-Json -Compress)) } else { [void]$sb.AppendLine("gpuNow: unavailable") }
    foreach ($oc in $ocState) { [void]$sb.AppendLine("  $oc") }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[2] Windows Event Log (-25s..now): count=$($winEvents.Count)")
    foreach ($we in $winEvents) {
        [void]$sb.AppendLine("  [$($we.Time.ToString('yyyy-MM-dd HH:mm:ss'))] $($we.Log)/$($we.Provider) Id=$($we.Id): $($we.Detail)")
    }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[3] Loaded CUDA / cuBLAS / Driver Modules:")
    foreach ($m in $liveMods) { [void]$sb.AppendLine("  $m") }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[4] CUDA Coredumps & Dispatch Report:")
    if ($coredumps.Count -gt 0) {
        foreach ($cd in $coredumps) { [void]$sb.AppendLine("  Coredump: $($cd.FullName) ($($cd.Length) bytes, $($cd.LastWriteTime))") }
    } else {
        [void]$sb.AppendLine("  Coredump: none written (note: WDDM driver 610.47 may not emit .nvcudmp on TDR)")
    }
    if (Test-Path $dispatchFile) {
        $di = Get-Item $dispatchFile
        [void]$sb.AppendLine("  DispatchReport: $($di.FullName) ($($di.Length) bytes, $($di.LastWriteTime))")
    }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[5] Rolling Pre-Crash Telemetry (last $($TelemetryRing.Count) samples):")
    foreach ($t in $TelemetryRing) {
        [void]$sb.AppendLine("  " + ($t | ConvertTo-Json -Compress))
    }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[6] Engine Log Tail (last 100 lines of $EngineLogPath):")
    if (Test-Path $EngineLogPath) {
        foreach ($ln in (Get-Content -LiteralPath $EngineLogPath -Tail 100 -ErrorAction SilentlyContinue)) {
            [void]$sb.AppendLine("  $ln")
        }
    }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[7] Server Log Tail (stdout/stderr last 40 lines):")
    foreach ($pLog in @($ServerOutLog, $ServerErrLog)) {
        if (Test-Path $pLog) {
            [void]$sb.AppendLine("  -- $pLog --")
            foreach ($ln in (Get-Content -LiteralPath $pLog -Tail 40 -ErrorAction SilentlyContinue)) {
                [void]$sb.AppendLine("  $ln")
            }
        }
    }

    [System.IO.File]::WriteAllText($incPath, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText($LatestIncidentPtr, $incPath, (New-Object System.Text.UTF8Encoding($false)))
    $rec = [PSCustomObject]@{
        ts           = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        reason       = $Reason
        trigger      = $TriggerLine
        report_file  = $incPath
        win_events   = $winEvents.Count
        coredumps    = $coredumps.Count
    } | ConvertTo-Json -Compress
    [System.IO.File]::AppendAllText($IncidentsJsonl, "$rec`r`n", (New-Object System.Text.UTF8Encoding($false)))

    Write-SessionLine "[ALERT] $Reason -> saved incident bundle: $incPath" "Red"
    return [PSCustomObject]@{ Path = $incPath; WinEvents = $winEvents }
}

# --- Pre-Flight Checks ---
$listener = Get-PortListenerInfo -TargetPort $Port
if ($listener) {
    Write-SessionLine "[ERROR] Port $Port is already in use by PID $($listener.Pid) ($($listener.Name)). Close the existing server first." "Red"
    exit 3
}

$epDir = Split-Path -Parent ([string]$CfgObj.exe)
$cublasInfo = Get-Item (Join-Path $epDir "cublas64_13.dll"), (Join-Path $epDir "cublasLt64_13.dll") -ErrorAction SilentlyContinue |
    ForEach-Object { "$($_.Name)=$($_.VersionInfo.FileVersion)" }
$tdrDelay = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -ErrorAction SilentlyContinue).TdrDelay
$initSample = Collect-Sample -ServerPid 0 -LastPromptLine ""

Write-SessionLine "================================================================" "Cyan"
Write-SessionLine "[DIAG] Session: $SessionTs | Port: $Port | Isolation: $IsolationLabel | AutoRecover: $AutoRecover" "Cyan"
Write-SessionLine "[DIAG] Config : $EffectiveConfigPath" "Cyan"
Write-SessionLine "[DIAG] cuBLAS : $($cublasInfo -join ', ') | TdrDelay=$tdrDelay" "Cyan"
Write-SessionLine "[DIAG] OEM OC : $((Get-MechrevoOcState) -join ' ; ')" "Cyan"
Write-SessionLine "[DIAG] Logs   : $DiagDir" "Cyan"
Write-SessionLine "================================================================" "Cyan"

$env:PYTHONUTF8 = "1"
$env:PYTHONUNBUFFERED = "1"

$serverArgs = @(
    "-u",
    "`"$ServerPy`"",
    "--engine", "strata",
    "--config", "`"$EffectiveConfigPath`"",
    "--port", "$Port"
)

$outOffset = 0L
$errOffset = 0L
$engOffset = if (Test-Path $EngineLogPath) { (Get-Item $EngineLogPath).Length } else { 0L }
$lastEventPoll = (Get-Date).AddSeconds(-2)
$seenWinEventKeys = New-Object "System.Collections.Generic.HashSet[string]"
$lastTelemTime = (Get-Date).AddSeconds(-$TelemetryIntervalSec)
$lastIncidentAt = (Get-Date).AddMinutes(-5)
$telemRing = New-Object System.Collections.Generic.List[object]
$cachedModules = @()
$lastEngineLine = ""
$lastEngPid = 0
$poisonRecoveredCount = 0

$serverProc = Start-Process -FilePath $PythonExe -ArgumentList $serverArgs -WorkingDirectory $TerminalDir `
    -NoNewWindow -PassThru -RedirectStandardOutput $ServerOutLog -RedirectStandardError $ServerErrLog

Write-SessionLine "[DIAG] Started server.py PID=$($serverProc.Id). Press Ctrl+C to stop cleanly." "Green"

try {
    $startTime = Get-Date
    $selfTestHealthyReported = $false

    while ($true) {
        Start-Sleep -Milliseconds 500
        $now = Get-Date

        # 1. Read new lines from server stdout, server stderr, and engine-diag.log
        $newOut = @(Read-NewLinesFromOffset -Path $ServerOutLog -OffsetRef ([ref]$outOffset))
        $newErr = @(Read-NewLinesFromOffset -Path $ServerErrLog -OffsetRef ([ref]$errOffset))
        $newEng = @(Read-NewLinesFromOffset -Path $EngineLogPath -OffsetRef ([ref]$engOffset))

        $triggeredReason = ""
        $triggeredLine = ""
        $isPoisonedCuda = $false

        foreach ($ln in $newOut) {
            $col = if ($ln -match "error|failed|ended without|illegal") { "Yellow" } elseif ($ln -match "^\[strata\] request ") { "Green" } else { "Gray" }
            Write-SessionLine "[SERVER] $ln" $col
            if ($ln -match "the engine ended without the server asking") {
                $triggeredReason = "Engine exited unexpectedly"
                $triggeredLine = $ln
            }
        }
        foreach ($ln in $newErr) {
            Write-SessionLine "[SERVER-ERR] $ln" "Red"
            if ($ln -match "Traceback|EngineDied|illegal instruction|cudaMemGetInfo|out of memory") {
                $triggeredReason = "Server stderr exception"
                $triggeredLine = $ln
            }
        }
        foreach ($ln in $newEng) {
            $col = "DarkGray"
            if ($ln -match "native ERR|illegal instruction|cudaMemGetInfo|out of memory|fatal") {
                $col = "Red"
                $triggeredReason = "Engine runtime error"
                $triggeredLine = $ln
                if ($ln -match "an illegal instruction was encountered") { $isPoisonedCuda = $true }
            } elseif ($ln -match "ready for requests|loaded in|expert cache .*->|shrink|the engine ends") {
                $col = "Cyan"
            } elseif ($ln -match "^strata serve:") {
                $col = "White"
            }
            Write-SessionLine "[ENGINE] $ln" $col
            $lastEngineLine = $ln
        }

        # 2. Periodic GPU / memory telemetry + cache loaded DLLs of active strata-poly.exe
        if (($now - $lastTelemTime).TotalSeconds -ge $TelemetryIntervalSec) {
            $lastTelemTime = $now
            $snap = Collect-Sample -ServerPid $serverProc.Id -LastPromptLine $lastEngineLine
            if ($snap.poly_pid -gt 0 -and $snap.poly_pid -ne $lastEngPid) {
                $lastEngPid = $snap.poly_pid
                $mods = @(Get-ProcessLoadedCudaModules -TargetPid $lastEngPid)
                if ($mods.Count -gt 0) {
                    $cachedModules = $mods
                    $cbSummary = ($mods | Where-Object { $_ -match "cublas|nvcuda\.dll" }) -join " ; "
                    Write-SessionLine "[DIAG] Engine PID=$lastEngPid modules: $cbSummary" "DarkCyan"
                }
            }
            $telemRing.Add($snap)
            if ($telemRing.Count -gt 24) { $telemRing.RemoveAt(0) }
            try {
                [System.IO.File]::AppendAllText($TelemetryPath, (($snap | ConvertTo-Json -Compress) + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
            } catch { }
        }

        # 3. Poll Windows nvlddmkm / Display / WER / Resource-Exhaustion events every 2s
        if (($now - $lastEventPoll).TotalSeconds -ge 2) {
            $querySince = $lastEventPoll.AddSeconds(-5)
            $winHits = @(Get-RecentWindowsGpuEvents -SinceTime $querySince)
            $lastEventPoll = $now
            foreach ($wh in $winHits) {
                $evKey = "$($wh.Log)|$($wh.Provider)|$($wh.Id)|$($wh.RecordId)"
                if (-not $seenWinEventKeys.Add($evKey)) { continue }
                Write-SessionLine "[WIN-$($wh.Provider):$($wh.Id)] $($wh.Detail)" "Red"
                if (-not $triggeredReason) {
                    $triggeredReason = "Windows $($wh.Provider) Event $($wh.Id)"
                    $triggeredLine = $wh.Detail
                }
                if ($wh.Provider -eq "nvlddmkm" -and $wh.Id -eq 13) {
                    $isPoisonedCuda = $true
                }
            }
        }

        # 4. Handle incident capture & poisoned CUDA auto-recovery
        if ($triggeredReason -and (($now - $lastIncidentAt).TotalSeconds -ge 15)) {
            $lastIncidentAt = Get-Date
            [void](Write-IncidentBundle -Reason $triggeredReason -TriggerLine $triggeredLine -TelemetryRing $telemRing.ToArray() -CachedModules $cachedModules -ServerPid $serverProc.Id -AllowWait:$true)

            if ($isPoisonedCuda -and ($AutoRecover -eq 1)) {
                $engProc = Get-ChildEngineProcess -ServerPid $serverProc.Id
                if ($engProc) {
                    $poisonRecoveredCount++
                    Write-SessionLine "[RECOVER] Killing poisoned strata-poly.exe PID=$($engProc.ProcessId) (recovery #$poisonRecoveredCount); server.py remains on :$Port and respawns on next request." "Yellow"
                    Stop-Process -Id ([int]$engProc.ProcessId) -Force -ErrorAction SilentlyContinue
                }
            }
        }

        # 5. Self-test mode (for automated end-to-end verification)
        if ($SelfTestSeconds -gt 0) {
            if (-not $selfTestHealthyReported) {
                try {
                    $resp = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/health" -TimeoutSec 2 -ErrorAction Stop
                    Write-SessionLine "[SELFTEST] /health OK: status=$($resp.status) max_context=$($resp.max_context) model=$($resp.model)" "Green"
                    $selfTestHealthyReported = $true
                } catch { }
            }
            if ((($now - $startTime).TotalSeconds -ge $SelfTestSeconds) -and ($selfTestHealthyReported -or (($now - $startTime).TotalSeconds -ge ($SelfTestSeconds + 15)))) {
                Write-SessionLine "[SELFTEST] Completed cleanly after $([Math]::Round(($now - $startTime).TotalSeconds, 1))s." "Cyan"
                break
            }
        }

        if ($serverProc.HasExited) {
            # Drain final output
            foreach ($ln in (Read-NewLinesFromOffset -Path $ServerOutLog -OffsetRef ([ref]$outOffset))) { Write-SessionLine "[SERVER] $ln" "Gray" }
            foreach ($ln in (Read-NewLinesFromOffset -Path $ServerErrLog -OffsetRef ([ref]$errOffset))) { Write-SessionLine "[SERVER-ERR] $ln" "Red" }
            foreach ($ln in (Read-NewLinesFromOffset -Path $EngineLogPath -OffsetRef ([ref]$engOffset))) { Write-SessionLine "[ENGINE] $ln" "Red" }
            if ($serverProc.ExitCode -ne 0) {
                Write-SessionLine "[ALERT] server.py exited unexpectedly with code $($serverProc.ExitCode)" "Red"
                [void](Write-IncidentBundle -Reason "server.py exit code $($serverProc.ExitCode)" -TriggerLine "exit=$($serverProc.ExitCode)" -TelemetryRing $telemRing.ToArray() -CachedModules $cachedModules -ServerPid $serverProc.Id -AllowWait:$false)
            } else {
                Write-SessionLine "[DIAG] server.py exited with code 0." "Cyan"
            }
            break
        }
    }
} finally {
    Write-SessionLine "[DIAG] Stopping server & child processes..." "Cyan"
    try {
        $desc = if ($serverProc) { @(Get-DescendantPids -RootPid $serverProc.Id) } else { @() }
        if ($serverProc -and (-not $serverProc.HasExited)) {
            [Array]::Reverse($desc)
            foreach ($dpid in $desc) {
                Stop-Process -Id $dpid -Force -ErrorAction SilentlyContinue
            }
            Stop-Process -Id $serverProc.Id -Force -ErrorAction SilentlyContinue
        }
        foreach ($dpid in $desc) {
            Wait-Process -Id $dpid -Timeout 5 -ErrorAction SilentlyContinue
        }
        if ($serverProc) {
            Wait-Process -Id $serverProc.Id -Timeout 5 -ErrorAction SilentlyContinue
        }
    } catch { }
    Write-SessionLine "[DIAG] Session ended. Logs in: $DiagDir" "Cyan"
}
