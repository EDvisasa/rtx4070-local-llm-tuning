<#
.SYNOPSIS
Check local status and GitHub upstream updates for polystrata, kvmem-poly, and llama-main.

.PARAMETER NoFetch
Skip git fetch on polystrata (only run read-only ls-remote / local checks unless -Offline is also set).

.PARAMETER FetchKvmem
Also run git fetch upstream --tags on kvmem-poly.

.PARAMETER Offline
Only inspect local repo states without querying GitHub.

.PARAMETER Json
Emit machine-readable JSON summary instead of formatted console text.
#>
[CmdletBinding()]
param(
    [switch]$NoFetch,
    [switch]$FetchKvmem,
    [switch]$Offline,
    [switch]$Json
)

# Keep this script pure 7-bit ASCII so Windows PowerShell 5.1 never depends on a UTF-8 BOM.
$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
try {
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
} catch {}

$WorkspaceRoot = Split-Path -Parent $PSScriptRoot
$totalWatch = [System.Diagnostics.Stopwatch]::StartNew()

function Load-Messages {
    param([string]$Path)
    $defaults = [ordered]@{
        title            = "llama.cpp Multi-Repo & Upstream Status Check"
        mode_label       = "Mode"
        mode_offline     = "Offline (-Offline)"
        mode_nofetch     = "Online read-only (-NoFetch)"
        mode_online      = "Online full check (with polystrata/strata fetch)"
        step_root        = "-> [0/4] Checking root workspace..."
        step_poly        = "-> [1/4] Checking polystrata (simplexai-labs/PolyStrata)..."
        step_poly_fetch  = "   - fetching origin --tags..."
        step_poly_query  = "   - querying GitHub Latest Release and commits..."
        step_kv          = "-> [2/4] Checking kvmem-poly (kvmem/kvmem)..."
        step_kv_fetch    = "   - fetching upstream --tags..."
        step_kv_query    = "   - querying GitHub: kvmem/kvmem, ninfer-all, PolyStrata..."
        step_lm          = "-> [3/4] Checking llama-main (ggml-org/llama.cpp)..."
        step_lm_query    = "   - querying GitHub Release and b-tags..."
        step_strata      = "-> [4/4] Checking strata (Niko1221/Strata)..."
        step_strata_fetch = "   - fetching origin --tags..."
        step_strata_query = "   - querying GitHub Latest Release and commits..."
        fetch_failed     = "fetch failed"
        ls_remote_failed = "ls-remote failed"
        query_failed     = "(query failed)"
        no_behind_count  = "commit count unavailable"
        no_build_diff    = "build diff unavailable"
        done_elapsed     = "Check completed in {0:N1}s"
        summary_line     = "Summary: root={0} | polystrata={1} | kvmem-poly={2} | llama-main={3} | strata={4}"
        warn_count       = "Warnings: {0} (see Warning above)"
        unexpected_error = "[ERROR] Unexpected failure: {0}"
    }
    if (Test-Path -LiteralPath $Path) {
        try {
            $raw = [System.IO.File]::ReadAllText($Path, [System.Text.UTF8Encoding]::new($false))
            $loaded = $raw | ConvertFrom-Json
            foreach ($k in @($defaults.Keys)) {
                $prop = $loaded.PSObject.Properties[$k]
                if ($prop -and -not [string]::IsNullOrEmpty([string]$prop.Value)) {
                    $defaults[$k] = [string]$prop.Value
                }
            }
        } catch {}
    }
    return $defaults
}

$msg = Load-Messages -Path (Join-Path $PSScriptRoot "check-upstream.messages.json")

function Write-Step {
    param(
        [Parameter(Mandatory)][string]$Message,
        [string]$Color = "DarkCyan"
    )
    if (-not $Json) {
        Write-Host $Message -ForegroundColor $Color
    }
}

function Write-StatusLine {
    param(
        [string]$Label,
        [string]$Value,
        [string]$Color = "Gray"
    )
    Write-Host ("  {0,-18}: " -f $Label) -NoNewline -ForegroundColor DarkGray
    Write-Host $Value -ForegroundColor $Color
}

function Get-StatusColor {
    param([string]$Status)
    switch ($Status) {
        "UP_TO_DATE"         { return "Green" }
        "UP_TO_DATE_RELEASE" { return "Cyan" }
        "UPDATE_AVAILABLE"   { return "Yellow" }
        "NETWORK_ERROR"      { return "Red" }
        default              { return "DarkYellow" }
    }
}

function Invoke-Native {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string[]]$Args
    )
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = & $FilePath @Args 2>&1
        $rc = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevPref
    }
    return [PSCustomObject]@{
        ExitCode = $rc
        Output   = (($out | Out-String).TrimEnd())
        Lines    = @($out | ForEach-Object { "$_" } | Where-Object { $_ -ne "" })
    }
}

function Invoke-Git {
    param(
        [Parameter(Mandatory)][string]$Repo,
        [Parameter(Mandatory)][string[]]$Args
    )
    return Invoke-Native -FilePath "git" -Args (@("-C", $Repo) + $Args)
}

function Invoke-GitRemoteList {
    param([Parameter(Mandatory)][string[]]$Args)
    return Invoke-Native -FilePath "git" -Args (@("ls-remote") + $Args)
}

function Get-LatestReleaseTagRedirect {
    param([Parameter(Mandatory)][string]$RepoSlug)
    $url = "https://github.com/$RepoSlug/releases/latest"
    $req = [System.Net.HttpWebRequest]::Create($url)
    $req.Method = "HEAD"
    $req.AllowAutoRedirect = $false
    $req.Timeout = 8000
    $req.UserAgent = "check-upstream-ps1"
    try {
        $resp = $req.GetResponse()
        $loc = $resp.Headers["Location"]
        $resp.Close()
        if ($loc -match '/releases/tag/([^/?#]+)$') { return $Matches[1] }
    } catch [System.Net.WebException] {
        $resp = $_.Exception.Response
        if ($resp) {
            $loc = $resp.Headers["Location"]
            $resp.Close()
            if ($loc -match '/releases/tag/([^/?#]+)$') { return $Matches[1] }
        }
    } catch {}
    return $null
}

function Get-LatestLlamaPrebuiltRelease {
    param([string]$Variant = "win-cuda-13.5-x64")
    $url = "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=8"
    $pat = [regex]::Escape($Variant) + '\.zip$'
    try {
        $rels = Invoke-RestMethod -Uri $url -Headers @{ "User-Agent" = "check-upstream-ps1" } -TimeoutSec 8 -ErrorAction Stop
        foreach ($r in @($rels)) {
            if ($r.tag_name -match '^b(\d+)$') {
                $bNum = [int]$Matches[1]
                $hit = @($r.assets | Where-Object { $_.name -match $pat })
                if ($hit.Count -gt 0) {
                    $sha = if ($r.target_commitish -and $r.target_commitish.Length -ge 8) { $r.target_commitish.Substring(0, 8) } else { "" }
                    return [PSCustomObject]@{
                        Tag = $r.tag_name
                        Num = $bNum
                        Sha = $sha
                    }
                }
            }
        }
    } catch {}
    return $null
}

function Sort-PolyTags {
    param([string[]]$Tags)
    return $Tags | Where-Object { $_ -match '^v?\d+\.\d+\.\d+-poly\.\d+' } | Sort-Object {
        if ($_ -match '^v?(\d+)\.(\d+)\.(\d+)-poly\.(\d+)(.*)$') {
            "{0:D4}.{1:D4}.{2:D4}.{3:D4}.{4}" -f [int]$Matches[1], [int]$Matches[2], [int]$Matches[3], [int]$Matches[4], $(if ($Matches[5]) { "1" } else { "0" })
        }
    }
}

function Test-ShaDiffers {
    param([string]$ShaA, [string]$ShaB)
    if ([string]::IsNullOrEmpty($ShaA) -or [string]::IsNullOrEmpty($ShaB)) {
        return $false
    }
    $len = [Math]::Min($ShaA.Length, $ShaB.Length)
    if ($len -lt 4) { return $false }
    return ($ShaA.Substring(0, $len).ToLowerInvariant() -ne $ShaB.Substring(0, $len).ToLowerInvariant())
}

try {
    if (-not $Json) {
        $modeDesc = if ($Offline) { $msg.mode_offline } elseif ($NoFetch) { $msg.mode_nofetch } else { $msg.mode_online }
        Write-Host ""
        Write-Host "========================================================================" -ForegroundColor Cyan
        Write-Host ("  {0}" -f $msg.title) -ForegroundColor Cyan
        Write-Host "========================================================================" -ForegroundColor Cyan
        Write-Host ("  {0}: {1}" -f $msg.mode_label, $modeDesc) -ForegroundColor DarkGray
    }

    $results = [ordered]@{}
    $warnings = [System.Collections.Generic.List[string]]::new()

    # ------------------------------------------------------------------
    # 0. Root workspace repo
    # ------------------------------------------------------------------
    Write-Step ("`n{0}" -f $msg.step_root)
    $rootBranch = (Invoke-Git -Repo $WorkspaceRoot -Args @("branch", "--show-current")).Output
    $rootHead = (Invoke-Git -Repo $WorkspaceRoot -Args @("rev-parse", "--short", "HEAD")).Output
    $rootDirty = @((Invoke-Git -Repo $WorkspaceRoot -Args @("status", "--short")).Lines)
    $results["root"] = [ordered]@{
        path        = $WorkspaceRoot
        branch      = $rootBranch
        head        = $rootHead
        dirty       = $rootDirty.Count
        dirty_files = $rootDirty
    }
    if (-not $Json) {
        Write-Host "[root] $WorkspaceRoot" -ForegroundColor White
        Write-StatusLine "Git Branch" "$($results.root.branch) @ $($results.root.head)" "White"
        Write-StatusLine "Working Tree" $(if ($results.root.dirty -eq 0) { "clean" } else { "$($results.root.dirty) modified/untracked" }) $(if ($results.root.dirty -eq 0) { "Green" } else { "Yellow" })
    }

    # ------------------------------------------------------------------
    # 1. polystrata (simplexai-labs/PolyStrata)
    # ------------------------------------------------------------------
    $stepWatch = [System.Diagnostics.Stopwatch]::StartNew()
    Write-Step ("`n{0}" -f $msg.step_poly)
    $polyDir = Join-Path $WorkspaceRoot "polystrata"
    $polyBranch = (Invoke-Git -Repo $polyDir -Args @("branch", "--show-current")).Output
    $polyHead = (Invoke-Git -Repo $polyDir -Args @("rev-parse", "--short", "HEAD")).Output
    $polyMain = (Invoke-Git -Repo $polyDir -Args @("rev-parse", "--short", "main")).Output
    $polyDirty = @((Invoke-Git -Repo $polyDir -Args @("status", "--short")).Lines)

    $polyAgentsPath = Join-Path $polyDir "AGENTS.md"
    $polySourceVer = $null; $polyEngineVer = $null
    if (Test-Path $polyAgentsPath) {
        $firstLines = (Get-Content $polyAgentsPath -TotalCount 5 -Encoding UTF8) -join "`n"
        if ($firstLines -match 'Version\s+([0-9.]+),\s+engine\s+([0-9.]+)') {
            $polySourceVer = $Matches[1]; $polyEngineVer = $Matches[2]
        }
    }
    $polyBuildJson = Join-Path $polyDir "terminal\engine-poly\BUILD.json"
    $polyEngineMeta = if (Test-Path $polyBuildJson) { Get-Content $polyBuildJson -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
    $polyLocalTags = (Invoke-Git -Repo $polyDir -Args @("tag", "--points-at", "main")).Lines
    $polyLocalTag = @($polyLocalTags | Where-Object { $_ -match 'poly' } | Select-Object -Last 1)
    $polyLocalTagStr = if ($polyLocalTag.Count -gt 0) { $polyLocalTag[0] } elseif ($polySourceVer) { "v$polySourceVer" } else { $polyMain }

    $polyBehind = $null; $polyLatestMain = $null; $polyLatestRelease = $null; $polyLatestTag = $null; $polyNewCommits = @()
    $polyWarn = $null
    if (-not $Offline) {
        if (-not $NoFetch) {
            Write-Step $msg.step_poly_fetch "DarkGray"
            $fetchRes = Invoke-Git -Repo $polyDir -Args @("fetch", "origin", "--tags", "-q")
            if ($fetchRes.ExitCode -ne 0) {
                $polyWarn = "{0} (exit {1}): {2}" -f $msg.fetch_failed, $fetchRes.ExitCode, $fetchRes.Output
                $warnings.Add("[polystrata] $polyWarn")
            }
        }
        Write-Step $msg.step_poly_query "DarkGray"
        $polyLatestRelease = Get-LatestReleaseTagRedirect -RepoSlug "simplexai-labs/PolyStrata"
        $remoteMainRes = Invoke-Git -Repo $polyDir -Args @("rev-parse", "--short", "origin/main")
        if ($remoteMainRes.ExitCode -eq 0 -and -not $NoFetch -and -not $polyWarn) {
            $polyLatestMain = $remoteMainRes.Output
            $cntRes = Invoke-Git -Repo $polyDir -Args @("rev-list", "--count", "main..origin/main")
            if ($cntRes.ExitCode -eq 0) { $polyBehind = [int]$cntRes.Output }
            $logRes = Invoke-Git -Repo $polyDir -Args @("log", "--oneline", "-n", "5", "main..origin/main")
            if ($logRes.ExitCode -eq 0) { $polyNewCommits = $logRes.Lines }
            $allTags = (Invoke-Git -Repo $polyDir -Args @("tag", "-l", "v*-poly*")).Lines
            $sorted = @(Sort-PolyTags -Tags $allTags)
            if ($sorted.Count -gt 0) { $polyLatestTag = $sorted[-1] }
        } else {
            $lsRes = Invoke-GitRemoteList -Args @("--heads", "--tags", "https://github.com/simplexai-labs/PolyStrata.git", "refs/heads/main", "refs/tags/v*-poly*")
            if ($lsRes.ExitCode -ne 0) {
                $polyWarn = "{0}: {1}" -f $msg.ls_remote_failed, $lsRes.Output
                $warnings.Add("[polystrata] $polyWarn")
            } else {
                $lsOut = $lsRes.Lines
                $mainLine = $lsOut | Where-Object { $_ -match '\trefs/heads/main$' } | Select-Object -First 1
                if ($mainLine -match '^([0-9a-f]+)\t') {
                    $sha = $Matches[1]
                    $polyLatestMain = $sha.Substring(0, [Math]::Min(9, $sha.Length))
                }
                $rTags = @($lsOut | ForEach-Object { if ($_ -match '\trefs/tags/(v[^\^]+)$') { $Matches[1] } } | Select-Object -Unique)
                $sorted = @(Sort-PolyTags -Tags $rTags)
                if ($sorted.Count -gt 0) { $polyLatestTag = $sorted[-1] }
            }
        }
    }

    $polyReleaseUpdate = ($polyLatestRelease -and $polyLatestRelease -ne $polyLocalTagStr) `
        -or ($polyLatestTag -and $polyLatestTag -ne $polyLocalTagStr)
    $polySourceAhead = ($null -ne $polyBehind -and $polyBehind -gt 0) `
        -or (Test-ShaDiffers $polyMain $polyLatestMain)
    $polyNoRemote = (-not $polyLatestRelease) -and (-not $polyLatestTag) -and (-not $polyLatestMain)
    $polyStatus = if ($Offline) {
        "OFFLINE"
    } elseif ($polyReleaseUpdate) {
        "UPDATE_AVAILABLE"
    } elseif ($polyNoRemote) {
        "NETWORK_ERROR"
    } elseif ($polySourceAhead) {
        "UP_TO_DATE_RELEASE"
    } else {
        "UP_TO_DATE"
    }
    $results["polystrata"] = [ordered]@{
        repo            = "https://github.com/simplexai-labs/PolyStrata"
        branch          = $polyBranch
        local_head      = $polyHead
        local_base_main = $polyMain
        local_tag       = $polyLocalTagStr
        engine_version  = if ($polyEngineMeta) { "$($polyEngineMeta.version) (CUDA $($polyEngineMeta.cuda), src $($polyEngineMeta.src))" } else { $polyEngineVer }
        dirty           = $polyDirty.Count
        upstream_main   = $polyLatestMain
        behind_commits  = $polyBehind
        latest_tag      = $polyLatestTag
        latest_release  = $polyLatestRelease
        recent_commits  = $polyNewCommits
        status          = $polyStatus
    }
    if (-not $Json) {
        $pColor = Get-StatusColor $polyStatus
        $pRelColor = if ($polyReleaseUpdate) { "Yellow" } elseif ($polyNoRemote) { "Red" } else { "Green" }
        $pMainColor = if ($polyReleaseUpdate) { "Yellow" } elseif ($polySourceAhead) { "DarkCyan" } else { "Green" }
        Write-Host ("[1] polystrata  ->  {0}  ({1:N1}s)" -f $results.polystrata.repo, $stepWatch.Elapsed.TotalSeconds) -ForegroundColor White
        Write-StatusLine "Status" $polyStatus $pColor
        Write-StatusLine "Local Git" "HEAD=$($results.polystrata.branch)@$($results.polystrata.local_head) | main=$($results.polystrata.local_base_main) ($($results.polystrata.local_tag)) | dirty=$($results.polystrata.dirty)" "White"
        Write-StatusLine "Local Engine" "strata-poly $($results.polystrata.engine_version)" "White"
        if (-not $Offline) {
            $relStr = if ($polyLatestRelease) { $polyLatestRelease } else { $msg.query_failed }
            $tagStr = if ($polyLatestTag) { $polyLatestTag } else { "-" }
            $upMainStr = if ($polyLatestMain) { $polyLatestMain } else { $msg.query_failed }
            $behindStr = if ($null -ne $polyBehind) { "main behind: $polyBehind unreleased commits" } else { $msg.no_behind_count }
            Write-StatusLine "Latest Release" "$relStr (latest tag: $tagStr)" $pRelColor
            Write-StatusLine "Upstream main" "$upMainStr ($behindStr)" $pMainColor
            if ($polyWarn) {
                Write-StatusLine "Warning" $polyWarn "Red"
            }
            if ($polyNewCommits.Count -gt 0) {
                Write-Host "  Recent upstream commits (main..origin/main):" -ForegroundColor DarkGray
                foreach ($c in $polyNewCommits) {
                    Write-Host "    - $c" -ForegroundColor DarkCyan
                }
            }
        }
    }

    # ------------------------------------------------------------------
    # 2. kvmem-poly (kvmem/kvmem + ninfer-all / VecSzn/PolyStrata)
    # ------------------------------------------------------------------
    $stepWatch.Restart()
    Write-Step ("`n{0}" -f $msg.step_kv)
    $kvDir = Join-Path $WorkspaceRoot "kvmem-poly"
    $kvBranch = (Invoke-Git -Repo $kvDir -Args @("branch", "--show-current")).Output
    $kvHead = (Invoke-Git -Repo $kvDir -Args @("rev-parse", "--short", "HEAD")).Output
    $kvBase = (Invoke-Git -Repo $kvDir -Args @("rev-parse", "--short", "upstream-release")).Output
    $kvDirty = @((Invoke-Git -Repo $kvDir -Args @("status", "--short")).Lines)
    $kvCustomCount = 0
    $kvAheadRes = Invoke-Git -Repo $kvDir -Args @("rev-list", "--count", "upstream-release..main")
    if ($kvAheadRes.ExitCode -eq 0) { $kvCustomCount = [int]$kvAheadRes.Output }

    $kvVersion = if (Test-Path (Join-Path $kvDir "VERSION")) { (Get-Content (Join-Path $kvDir "VERSION") -Raw -Encoding UTF8).Trim() } else { "?" }
    $kvBuild = if (Test-Path (Join-Path $kvDir "BUILD-INFO.json")) { Get-Content (Join-Path $kvDir "BUILD-INFO.json") -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
    $kvSrcRaw = if ($kvBuild -and $kvBuild.source_commit) {
        [string]$kvBuild.source_commit
    } elseif ($kvBuild -and $kvBuild.source -and $kvBuild.source.base_commit) {
        [string]$kvBuild.source.base_commit
    } else {
        ""
    }
    $kvSrcCommit = if ($kvSrcRaw.Length -ge 8) { $kvSrcRaw.Substring(0, 8) } else { "?" }
    $kvPkgRev = if ($kvBuild -and $kvBuild.package_revision) {
        [string]$kvBuild.package_revision
    } elseif ($kvBuild -and $kvBuild.target) {
        [string]$kvBuild.target
    } else {
        "?"
    }

    $kvLatestRelease = $null; $kvLatestTag = $null; $kvUpstreamMaster = $null
    $ninferBase = $null; $ninferRemoteHead = $null
    $kvPolyBaseTag = $null; $kvPolyLatestTag = $null
    $kvPolyUpstreamUrl = "https://github.com/simplexai-labs/PolyStrata.git"
    $kvWarn = $null

    $ninferBuildPath = Join-Path $kvDir "provenance\components\ninfer\BUILD-INFO.json"
    if (Test-Path $ninferBuildPath) {
        $nb = Get-Content $ninferBuildPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $ninferBase = "$($nb.backend_sources.ninfer.base_commit)".Substring(0, 8)
    }
    $kvPolyBuildPath = Join-Path $kvDir "provenance\components\polystrata\BUILD-INFO.json"
    if (Test-Path $kvPolyBuildPath) {
        $pb = Get-Content $kvPolyBuildPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $kvPolyBaseTag = $pb.source.source_tag
        if ($pb.source.upstream) { $kvPolyUpstreamUrl = [string]$pb.source.upstream }
    } elseif ($kvBuild -and $kvBuild.source) {
        if ($kvBuild.source.upstream) { $kvPolyUpstreamUrl = [string]$kvBuild.source.upstream }
        if ($kvBuild.source.local_changes -match '(v\d+\.\d+\.\d+-poly\.\d+)') {
            $kvPolyBaseTag = $Matches[1]
        } elseif ($kvBuild.source.base_commit) {
            $kvPolyBaseTag = ([string]$kvBuild.source.base_commit).Substring(0, 8)
        }
    }

    if (-not $Offline) {
        if ($FetchKvmem) {
            Write-Step $msg.step_kv_fetch "DarkGray"
            $kvFetchRes = Invoke-Git -Repo $kvDir -Args @("fetch", "upstream", "--tags", "-q")
            if ($kvFetchRes.ExitCode -ne 0) {
                $kvWarn = "{0}: {1}" -f $msg.fetch_failed, $kvFetchRes.Output
                $warnings.Add("[kvmem-poly] $kvWarn")
            }
        }
        Write-Step $msg.step_kv_query "DarkGray"
        $kvLatestRelease = Get-LatestReleaseTagRedirect -RepoSlug "kvmem/kvmem"
        $kvLsRes = Invoke-GitRemoteList -Args @("--heads", "--tags", "https://github.com/kvmem/kvmem.git", "refs/heads/master", "refs/tags/v*")
        if ($kvLsRes.ExitCode -ne 0) {
            $kvWarn = "{0}: {1}" -f $msg.ls_remote_failed, $kvLsRes.Output
            $warnings.Add("[kvmem-poly] $kvWarn")
        } else {
            $kvLs = $kvLsRes.Lines
            $mLine = $kvLs | Where-Object { $_ -match '\trefs/heads/master$' } | Select-Object -First 1
            if ($mLine -match '^([0-9a-f]{8})') { $kvUpstreamMaster = $Matches[1] }
            $kvTags = @($kvLs | ForEach-Object { if ($_ -match '\trefs/tags/(v[^\^]+)$') { $Matches[1] } } | Select-Object -Unique)
            if ($kvLatestRelease -and ($kvTags -contains $kvLatestRelease)) {
                $kvLatestTag = $kvLatestRelease
            } else {
                $kvSemverTags = @($kvTags | Where-Object { $_ -match '^v?\d+\.\d+\.\d+$' })
                if ($kvSemverTags.Count -eq 0) {
                    $kvSemverTags = @($kvTags | Where-Object { $_ -match '^v?\d+\.\d+\.\d+' })
                }
                if ($kvSemverTags.Count -gt 0) {
                    $kvLatestTag = ($kvSemverTags | Sort-Object {
                        if ($_ -match '^v?(\d+)\.(\d+)\.(\d+)(.*)$') {
                            $relRank = if ([string]::IsNullOrEmpty($Matches[4])) { "1" } else { "0" }
                            "{0:D4}.{1:D4}.{2:D4}.{3}.{4}" -f [int]$Matches[1], [int]$Matches[2], [int]$Matches[3], $relRank, $Matches[4]
                        }
                    })[-1]
                }
            }
        }

        $nLsRes = Invoke-GitRemoteList -Args @("--heads", "https://github.com/iamwavecut/ninfer-all.git", "refs/heads/master", "refs/heads/main")
        if ($nLsRes.ExitCode -eq 0) {
            $nLs = $nLsRes.Lines | Select-Object -First 1
            if ($nLs -match '^([0-9a-f]{8})') { $ninferRemoteHead = $Matches[1] }
        }

        $vLsRes = Invoke-GitRemoteList -Args @("--tags", $kvPolyUpstreamUrl, "refs/tags/v*-poly*")
        if ($vLsRes.ExitCode -eq 0) {
            $vTags = @($vLsRes.Lines | ForEach-Object { if ($_ -match '\trefs/tags/(v[^\^]+)$') { $Matches[1] } } | Select-Object -Unique)
            $vSorted = @(Sort-PolyTags -Tags $vTags)
            if ($vSorted.Count -gt 0) { $kvPolyLatestTag = $vSorted[-1] }
        }
    }

    $kvLocalTag = "v$kvVersion"
    $kvHasUpdate = ($kvLatestRelease -and $kvLatestRelease -ne $kvLocalTag) -or ($kvLatestTag -and $kvLatestTag -ne $kvLocalTag)
    $kvNoRemote = (-not $kvLatestRelease) -and (-not $kvLatestTag)
    $kvStatus = if ($Offline) { "OFFLINE" } elseif ($kvHasUpdate) { "UPDATE_AVAILABLE" } elseif ($kvNoRemote) { "NETWORK_ERROR" } else { "UP_TO_DATE" }
    $results["kvmem-poly"] = [ordered]@{
        repo                 = "https://github.com/kvmem/kvmem"
        branch               = $kvBranch
        local_head           = $kvHead
        vendor_base          = $kvBase
        custom_commits       = $kvCustomCount
        local_version        = "$kvLocalTag ($kvPkgRev, src $kvSrcCommit)"
        dirty                = $kvDirty.Count
        latest_tag           = $kvLatestTag
        latest_release       = $kvLatestRelease
        upstream_master      = $kvUpstreamMaster
        ninfer_upstream_head = if ($ninferRemoteHead) { "$ninferRemoteHead (local base $ninferBase)" } else { $null }
        polystrata_upstream  = if ($kvPolyLatestTag) { "$kvPolyLatestTag (local base $kvPolyBaseTag)" } else { $null }
        status               = $kvStatus
    }
    if (-not $Json) {
        $kColor = Get-StatusColor $kvStatus
        Write-Host ("[2] kvmem-poly  ->  {0}  ({1:N1}s)" -f $results['kvmem-poly'].repo, $stepWatch.Elapsed.TotalSeconds) -ForegroundColor White
        Write-StatusLine "Status" $kvStatus $kColor
        Write-StatusLine "Local Git" "HEAD=$($results['kvmem-poly'].branch)@$($results['kvmem-poly'].local_head) | upstream-release=$($results['kvmem-poly'].vendor_base) | +$($results['kvmem-poly'].custom_commits) local commit(s) | dirty=$($results['kvmem-poly'].dirty)" "White"
        Write-StatusLine "Local Package" $results['kvmem-poly'].local_version "White"
        if (-not $Offline) {
            $kRel = if ($kvLatestRelease) { $kvLatestRelease } else { $msg.query_failed }
            $kUp = if ($kvUpstreamMaster) { $kvUpstreamMaster } else { $msg.query_failed }
            Write-StatusLine "Latest Release" "$kRel (upstream/master: $kUp)" $kColor
            if ($results['kvmem-poly'].ninfer_upstream_head) {
                Write-StatusLine "Sub: ninfer-all" $results['kvmem-poly'].ninfer_upstream_head "DarkCyan"
            }
            if ($results['kvmem-poly'].polystrata_upstream) {
                Write-StatusLine "Sub: PolyStrata" $results['kvmem-poly'].polystrata_upstream "DarkCyan"
            }
            if ($kvWarn) {
                Write-StatusLine "Warning" $kvWarn "Red"
            }
        }
    }

    # ------------------------------------------------------------------
    # 3. llama-main (ggml-org/llama.cpp)
    # ------------------------------------------------------------------
    $stepWatch.Restart()
    Write-Step ("`n{0}" -f $msg.step_lm)
    $lmDir = Join-Path $WorkspaceRoot "llama-main"
    $lmBranch = (Invoke-Git -Repo $lmDir -Args @("branch", "--show-current")).Output
    $lmHead = (Invoke-Git -Repo $lmDir -Args @("rev-parse", "--short", "HEAD")).Output
    $lmDirty = @((Invoke-Git -Repo $lmDir -Args @("status", "--short")).Lines)

    $lmUpMetaPath = Join-Path $lmDir "UPSTREAM.json"
    $lmMeta = if (Test-Path $lmUpMetaPath) { Get-Content $lmUpMetaPath -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
    $lmCliPath = Join-Path $lmDir "llama-cli.exe"
    $lmBuildNum = $null; $lmCommit = $null
    if (Test-Path $lmCliPath) {
        $verOut = (Invoke-Native -FilePath $lmCliPath -Args @("--version")).Output
        if ($verOut -match 'build\s+(\d+),\s+commit\s+([0-9a-f]+)') {
            $lmBuildNum = [int]$Matches[1]; $lmCommit = $Matches[2]
        }
    }
    if (-not $lmBuildNum -and $lmMeta -and $lmMeta.tag -match '^b(\d+)$') {
        $lmBuildNum = [int]$Matches[1]; $lmCommit = $lmMeta.commit
    }

    $lmLatestBuild = $null; $lmLatestBuildTag = $null; $lmLatestRelease = $null; $lmBehindBuilds = $null
    $lmPrebuilt = $null; $lmBehindPrebuilt = $null
    $lmVariant = if ($lmMeta -and $lmMeta.variant) { [string]$lmMeta.variant } else { "win-cuda-13.5-x64" }
    $lmWarn = $null
    if (-not $Offline) {
        Write-Step $msg.step_lm_query "DarkGray"
        $lmLatestRelease = Get-LatestReleaseTagRedirect -RepoSlug "ggml-org/llama.cpp"
        $lmPrebuilt = Get-LatestLlamaPrebuiltRelease -Variant $lmVariant
        if ($lmPrebuilt -and $lmBuildNum) {
            $lmBehindPrebuilt = $lmPrebuilt.Num - $lmBuildNum
        }
        $lmLsRes = Invoke-GitRemoteList -Args @("--tags", "https://github.com/ggml-org/llama.cpp.git", "refs/tags/b*")
        if ($lmLsRes.ExitCode -ne 0) {
            $lmWarn = "{0}: {1}" -f $msg.ls_remote_failed, $lmLsRes.Output
            $warnings.Add("[llama-main] $lmWarn")
        } else {
            $bParsed = @($lmLsRes.Lines | ForEach-Object {
                if ($_ -match '^([0-9a-f]+)\trefs/tags/b(\d+)$') {
                    [PSCustomObject]@{ Num = [int]$Matches[2]; Tag = "b$($Matches[2])"; Sha = $Matches[1].Substring(0, 8) }
                }
            }) | Sort-Object Num
            if ($bParsed.Count -gt 0) {
                $top = $bParsed[-1]
                $lmLatestBuild = $top.Num
                $lmLatestBuildTag = "$($top.Tag) ($($top.Sha))"
                if ($lmBuildNum) { $lmBehindBuilds = $lmLatestBuild - $lmBuildNum }
            }
        }
    }

    $lmPrebuiltUpdate = ($null -ne $lmBehindPrebuilt -and $lmBehindPrebuilt -gt 0)
    $lmTagOnlyAhead = ($null -ne $lmBehindPrebuilt -and $lmBehindPrebuilt -le 0) -and ($null -ne $lmBehindBuilds -and $lmBehindBuilds -gt 0)
    $lmFallbackUpdate = ($null -eq $lmBehindPrebuilt) -and (
        ($null -ne $lmBehindBuilds -and $lmBehindBuilds -gt 0) `
        -or ($lmLatestRelease -and $lmLatestRelease -match '^b\d+$' -and $lmLatestRelease -ne "b$lmBuildNum") `
        -or ($null -eq $lmBehindBuilds -and $lmLatestRelease -and $lmLatestRelease -notmatch "^b$lmBuildNum$")
    )
    $lmNoRemote = (-not $lmLatestRelease) -and (-not $lmLatestBuildTag) -and (-not $lmPrebuilt)
    $lmStatus = if ($Offline) {
        "OFFLINE"
    } elseif ($lmPrebuiltUpdate -or $lmFallbackUpdate) {
        "UPDATE_AVAILABLE"
    } elseif ($lmNoRemote) {
        "NETWORK_ERROR"
    } elseif ($lmTagOnlyAhead) {
        "UP_TO_DATE_RELEASE"
    } else {
        "UP_TO_DATE"
    }
    $results["llama-main"] = [ordered]@{
        repo                    = "https://github.com/ggml-org/llama.cpp"
        branch                  = $lmBranch
        local_head              = $lmHead
        local_build             = if ($lmBuildNum) { "b$lmBuildNum ($lmCommit)" } else { "?" }
        dirty                   = $lmDirty.Count
        latest_prebuilt_release = if ($lmPrebuilt) { if ($lmPrebuilt.Sha) { "$($lmPrebuilt.Tag) ($($lmPrebuilt.Sha))" } else { $lmPrebuilt.Tag } } else { $null }
        behind_prebuilt_builds  = $lmBehindPrebuilt
        latest_build_tag        = $lmLatestBuildTag
        behind_builds           = $lmBehindBuilds
        latest_release          = $lmLatestRelease
        status                  = $lmStatus
    }
    if (-not $Json) {
        $lColor = Get-StatusColor $lmStatus
        $lPreColor = if ($lmPrebuiltUpdate) { "Yellow" } elseif ($lmPrebuilt) { "Green" } else { $lColor }
        $lTagColor = if ($lmPrebuiltUpdate -or $lmFallbackUpdate) { "Yellow" } elseif ($lmTagOnlyAhead) { "DarkCyan" } else { "Green" }
        Write-Host ("[3] llama-main  ->  {0}  ({1:N1}s)" -f $results['llama-main'].repo, $stepWatch.Elapsed.TotalSeconds) -ForegroundColor White
        Write-StatusLine "Status" $lmStatus $lColor
        Write-StatusLine "Local Git" "HEAD=$($results['llama-main'].branch)@$($results['llama-main'].local_head) | dirty=$($results['llama-main'].dirty)" "White"
        Write-StatusLine "Local Build" $results['llama-main'].local_build "White"
        if (-not $Offline) {
            $lRel = if ($lmLatestRelease) { $lmLatestRelease } else { $msg.query_failed }
            $lTag = if ($lmLatestBuildTag) { $lmLatestBuildTag } else { $msg.query_failed }
            $lBeh = if ($null -ne $lmBehindBuilds) { "behind $lmBehindBuilds b-tags" } else { $msg.no_build_diff }
            if ($lmPrebuilt) {
                $lPreBeh = if ($null -ne $lmBehindPrebuilt -and $lmBehindPrebuilt -gt 0) { "behind $lmBehindPrebuilt builds" } else { "up to date" }
                Write-StatusLine "Latest Prebuilt" "$($results['llama-main'].latest_prebuilt_release) [$lmVariant] ($lPreBeh)" $lPreColor
            }
            Write-StatusLine "Latest Release" "$lRel | latest b-tag: $lTag ($lBeh)" $lTagColor
            if ($lmWarn) {
                Write-StatusLine "Warning" $lmWarn "Red"
            }
        }
    }

    # ------------------------------------------------------------------
    # 4. strata (Niko1221/Strata)
    # ------------------------------------------------------------------
    $stepWatch.Restart()
    Write-Step ("`n{0}" -f $msg.step_strata)
    $stDir = Join-Path $WorkspaceRoot "strata"
    $stStatus = "MISSING"
    if (Test-Path (Join-Path $stDir ".git")) {
        $stBranch = (Invoke-Git -Repo $stDir -Args @("branch", "--show-current")).Output
        $stHead = (Invoke-Git -Repo $stDir -Args @("rev-parse", "--short", "HEAD")).Output
        $stDirty = @((Invoke-Git -Repo $stDir -Args @("status", "--short")).Lines)
        $stAgentsPath = Join-Path $stDir "AGENTS.md"
        $stSourceVer = $null; $stEngineVer = $null; $stEngineCuda = "CUDA 13"
        if (Test-Path $stAgentsPath) {
            $stFirst = (Get-Content $stAgentsPath -TotalCount 6 -Encoding UTF8) -join "`n"
            if ($stFirst -match 'Version\s+([0-9.]+),\s+engine\s+([0-9.]+)') {
                $stSourceVer = $Matches[1].TrimEnd('.'); $stEngineVer = $Matches[2].TrimEnd('.')
            }
        }
        if ($env:LOCALAPPDATA) {
            $stCompRoot = Join-Path $env:LOCALAPPDATA "Strata\components\shapes\q4_lite\engine"
            if (Test-Path $stCompRoot) {
                $stInstalled = @(Get-ChildItem -LiteralPath $stCompRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                    if ($_.Name -match '^(\d+\.\d+\.\d+)-windows-.*-cuda(\d+)$' -and (Test-Path (Join-Path $_.FullName "strata.exe"))) {
                        [PSCustomObject]@{
                            Ver  = [version]$Matches[1]
                            Raw  = $Matches[1]
                            Cuda = "CUDA $($Matches[2])"
                        }
                    }
                } | Sort-Object Ver -Descending)
                if ($stInstalled.Count -gt 0) {
                    $stEngineVer = $stInstalled[0].Raw
                    $stEngineCuda = $stInstalled[0].Cuda
                }
            }
        }
        $stDescRes = Invoke-Git -Repo $stDir -Args @("describe", "--tags", "--abbrev=0")
        $stLocalTag = if ($stDescRes.ExitCode -eq 0 -and $stDescRes.Output) { $stDescRes.Output.Trim() } elseif ($stSourceVer) { "v$stSourceVer" } else { $stHead }

        $stLatestRelease = $null; $stUpstreamMain = $null; $stBehind = $null; $stNewCommits = @(); $stWarn = $null
        if (-not $Offline) {
            if (-not $NoFetch) {
                Write-Step $msg.step_strata_fetch "DarkGray"
                $stFetchRes = Invoke-Git -Repo $stDir -Args @("fetch", "origin", "--tags", "-q")
                if ($stFetchRes.ExitCode -ne 0) {
                    $stWarn = "{0} (exit {1}): {2}" -f $msg.fetch_failed, $stFetchRes.ExitCode, $stFetchRes.Output
                    $warnings.Add("[strata] $stWarn")
                }
            }
            Write-Step $msg.step_strata_query "DarkGray"
            $stLatestRelease = Get-LatestReleaseTagRedirect -RepoSlug "Niko1221/Strata"
            $stOmRes = Invoke-Git -Repo $stDir -Args @("rev-parse", "--short", "origin/main")
            if ($stOmRes.ExitCode -eq 0 -and -not $NoFetch -and -not $stWarn) {
                $stUpstreamMain = $stOmRes.Output
                $stCntRes = Invoke-Git -Repo $stDir -Args @("rev-list", "--count", "HEAD..origin/main")
                if ($stCntRes.ExitCode -eq 0) { $stBehind = [int]$stCntRes.Output }
                $stLogRes = Invoke-Git -Repo $stDir -Args @("log", "--oneline", "-n", "5", "HEAD..origin/main")
                if ($stLogRes.ExitCode -eq 0) { $stNewCommits = $stLogRes.Lines }
            } else {
                $stLsRes = Invoke-GitRemoteList -Args @("--heads", "https://github.com/Niko1221/Strata.git", "refs/heads/main")
                if ($stLsRes.ExitCode -ne 0) {
                    $stWarn = "{0}: {1}" -f $msg.ls_remote_failed, $stLsRes.Output
                    $warnings.Add("[strata] $stWarn")
                } else {
                    $stLine = $stLsRes.Lines | Select-Object -First 1
                    if ($stLine -match '^([0-9a-f]+)\t') {
                        $stUpstreamMain = $Matches[1].Substring(0, [Math]::Min(9, $Matches[1].Length))
                    }
                }
            }
        }

        $stReleaseUpdate = ($stLatestRelease -and $stLatestRelease -ne $stLocalTag)
        $stSourceAhead = ($null -ne $stBehind -and $stBehind -gt 0)
        $stNoRemote = (-not $stLatestRelease) -and (-not $stUpstreamMain)
        $stStatus = if ($Offline) {
            "OFFLINE"
        } elseif ($stReleaseUpdate) {
            "UPDATE_AVAILABLE"
        } elseif ($stNoRemote) {
            "NETWORK_ERROR"
        } elseif ($stSourceAhead) {
            "UP_TO_DATE_RELEASE"
        } else {
            "UP_TO_DATE"
        }
        $results["strata"] = [ordered]@{
            repo           = "https://github.com/Niko1221/Strata"
            branch         = $stBranch
            local_head     = $stHead
            local_tag      = $stLocalTag
            engine_version = if ($stEngineVer) { "q4_lite $stEngineVer ($stEngineCuda)" } else { "?" }
            dirty          = $stDirty.Count
            upstream_main  = $stUpstreamMain
            behind_commits = $stBehind
            latest_release = $stLatestRelease
            recent_commits = $stNewCommits
            status         = $stStatus
        }
        if (-not $Json) {
            $sColor = Get-StatusColor $stStatus
            Write-Host ("[4] strata      ->  {0}  ({1:N1}s)" -f $results.strata.repo, $stepWatch.Elapsed.TotalSeconds) -ForegroundColor White
            Write-StatusLine "Status" $stStatus $sColor
            Write-StatusLine "Local Git" "HEAD=$($results.strata.branch)@$($results.strata.local_head) ($($results.strata.local_tag)) | dirty=$($results.strata.dirty)" "White"
            Write-StatusLine "Local Engine" "strata $($results.strata.engine_version)" "White"
            if (-not $Offline) {
                $sRel = if ($stLatestRelease) { $stLatestRelease } else { $msg.query_failed }
                $sUp = if ($stUpstreamMain) { $stUpstreamMain } else { $msg.query_failed }
                $sBeh = if ($null -ne $stBehind) { "behind: $stBehind unreleased commits" } else { $msg.no_behind_count }
                Write-StatusLine "Latest Release" $sRel $sColor
                Write-StatusLine "Upstream main" "$sUp ($sBeh)" "DarkCyan"
                if ($stWarn) { Write-StatusLine "Warning" $stWarn "Red" }
                if ($stNewCommits.Count -gt 0) {
                    Write-Host "  Recent upstream commits (HEAD..origin/main):" -ForegroundColor DarkGray
                    foreach ($c in $stNewCommits) { Write-Host "    - $c" -ForegroundColor DarkCyan }
                }
            }
        }
    }

    if ($Json) {
        $results | ConvertTo-Json -Depth 5
        exit 0
    }

    Write-Host ""
    Write-Host "------------------------------------------------------------------------" -ForegroundColor Cyan
    Write-Host ("  " + ($msg.done_elapsed -f $totalWatch.Elapsed.TotalSeconds)) -ForegroundColor Cyan
    $rootSummary = if ($results.root.dirty -eq 0) { "clean" } else { "$($results.root.dirty) dirty" }
    Write-Host ("  " + ($msg.summary_line -f $rootSummary, $polyStatus, $kvStatus, $lmStatus, $stStatus)) -ForegroundColor White
    if ($warnings.Count -gt 0) {
        Write-Host ("  " + ($msg.warn_count -f $warnings.Count)) -ForegroundColor Red
    }
    Write-Host "------------------------------------------------------------------------" -ForegroundColor Cyan
    Write-Host ""
} catch {
    if ($Json) {
        throw
    }
    Write-Host ""
    Write-Host ($msg.unexpected_error -f $_.Exception.Message) -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor DarkRed
    exit 1
}
