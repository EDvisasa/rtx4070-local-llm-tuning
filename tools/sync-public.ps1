<#
.SYNOPSIS
Export and optionally push a clean, sanitized public view of this 5-repo workspace.

.DESCRIPTION
Collects public root documentation/tools plus custom .bat/.json/.ps1 launchers from the
four independent engine sub-repos (strata, polystrata, kvmem-poly, llama-main) into their
exact original relative paths inside a clean staging folder, without touching local files
or local git histories. Automatically sanitizes personal paths/GPU UUIDs and converts
local file:/// markdown links into GitHub-compatible relative links.

.PARAMETER RepoUrl
Target public GitHub repository URL (required when -Push is set).

.PARAMETER Branch
Target branch name on the remote repository (default: main).

.PARAMETER CommitMessage
Commit message when pushing to the public repository.

.PARAMETER DryRun
Build the sanitized export and run the privacy/hygiene check without pushing.

.PARAMETER Push
Push the sanitized export to -RepoUrl (requires -RepoUrl).

.PARAMETER KeepStaging
Keep the staging directory after completion so you can inspect the exported files.
#>
[CmdletBinding()]
param(
    [string]$RepoUrl = "https://github.com/EDvisasa/rtx4070-local-llm-tuning.git",
    [string]$Branch = "main",
    [string]$CommitMessage = "sync: update 4-engine RTX 4070 tuning configs and docs",
    [switch]$DryRun,
    [switch]$Push,
    [switch]$KeepStaging
)

# Keep this script pure 7-bit ASCII so Windows PowerShell 5.1 never depends on a UTF-8 BOM.
$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$WorkspaceRoot = Split-Path -Parent $PSScriptRoot
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$CurrentUser = if ($env:USERNAME) { $env:USERNAME } else { "" }

function Get-ExportRelativePaths {
    $list = [System.Collections.Generic.List[string]]::new()

    # 1. Root public docs & tools
    $rootFiles = @(
        "README.md",
        "AGENTS.md",
        ".gitignore",
        "docs\archive.md",
        "tools\check-upstream.bat",
        "tools\check-upstream.ps1",
        "tools\check-upstream.messages.json",
        "tools\sync-public.ps1",
        "tools\warmup.ps1",
        "tools\smart_proxy_openclaw.js"
    )
    foreach ($rel in $rootFiles) {
        if (Test-Path -LiteralPath (Join-Path $WorkspaceRoot $rel)) {
            $list.Add($rel)
        }
    }

    # 2. Custom launchers/configs across the 4 independent engine sub-repos (in-place paths)
    $patterns = @(
        "strata\start-qwen4-*.bat",
        "strata\configs\*.json",
        "polystrata\start\*.bat",
        "polystrata\terminal\strata-*.json",
        "polystrata\tools\poly-diag-monitor.ps1",
        "kvmem-poly\start\*.bat",
        "llama-main\start\*.bat",
        "llama-main\UPSTREAM.json"
    )
    foreach ($pat in $patterns) {
        $fullPat = Join-Path $WorkspaceRoot $pat
        foreach ($item in @(Get-ChildItem -Path $fullPat -File -ErrorAction SilentlyContinue | Sort-Object FullName)) {
            $rel = $item.FullName.Substring($WorkspaceRoot.Length + 1)
            if (-not $list.Contains($rel)) {
                $list.Add($rel)
            }
        }
    }

    return @($list | Sort-Object)
}

function Convert-ToSanitizedText {
    param(
        [Parameter(Mandatory)][string]$Content,
        [Parameter(Mandatory)][string]$RelativePath
    )
    $s = $Content

    # Sanitize current Windows username and any NVIDIA GPU hardware UUID
    if (-not [string]::IsNullOrWhiteSpace($CurrentUser)) {
        $uEsc = [regex]::Escape($CurrentUser)
        $s = [regex]::Replace($s, ('C:\\\\Users\\\\' + $uEsc), 'C:\\Users\\<YOUR_USER>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        $s = [regex]::Replace($s, ('C:\\Users\\' + $uEsc), 'C:\Users\<YOUR_USER>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        $s = [regex]::Replace($s, ('C:/Users/' + $uEsc), 'C:/Users/<YOUR_USER>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    $s = [regex]::Replace($s, 'GPU-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}', '<YOUR_GPU_UUID>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

    # Convert local file:///D:/Program%20Files/llama.cpp/... markdown links to GitHub-relative paths
    if ($RelativePath.EndsWith(".md", [System.StringComparison]::OrdinalIgnoreCase)) {
        $depth = ($RelativePath.Split('\').Length - 1)
        $prefix = if ($depth -gt 0) { ("../" * $depth) } else { "" }
        $s = [regex]::Replace(
            $s,
            'file:///D:/Program%20Files/llama\.cpp/([^\)\s]+)',
            {
                param($m)
                $target = $m.Groups[1].Value
                return ($prefix + $target)
            },
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
        $s = [regex]::Replace(
            $s,
            '\[D:\\Program Files\\llama\.cpp\]\(file:///D:/Program%20Files/llama\.cpp\)',
            '`D:\Program Files\llama.cpp`',
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
    }

    # In the exported public repo, do not ignore the 4 in-place engine config folders
    if ($RelativePath -eq ".gitignore") {
        $lines = $s -split "`r?`n" | Where-Object {
            $_ -notin @("kvmem-poly/", "polystrata/", "llama-main/", "strata/")
        }
        $s = ($lines -join "`r`n").TrimEnd() + "`r`n"
    }

    return $s
}

function Invoke-HygieneCheck {
    param([Parameter(Mandatory)][string]$StageDir)
    $badPatterns = [System.Collections.Generic.List[hashtable]]::new()
    if (-not [string]::IsNullOrWhiteSpace($CurrentUser)) {
        $badPatterns.Add(@{ Name = "Personal username"; Regex = ('(?i)\b' + [regex]::Escape($CurrentUser) + '\b') })
    }
    $badPatterns.Add(@{ Name = "Hardware GPU UUID"; Regex = '(?i)GPU-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' })
    $badPatterns.Add(@{ Name = "OpenAI-style secret"; Regex = 'sk-[a-zA-Z0-9]{16,}' })
    $badPatterns.Add(@{ Name = "GitHub token"; Regex = '(ghp_|github_pat_)[a-zA-Z0-9_]+' })
    $badPatterns.Add(@{ Name = "Local file URI"; Regex = '(?i)file:///D:/Program%20Files/llama\.cpp' })

    $hits = [System.Collections.Generic.List[string]]::new()
    foreach ($f in @(Get-ChildItem -LiteralPath $StageDir -Recurse -File)) {
        $rel = $f.FullName.Substring($StageDir.Length + 1)
        $txt = [System.IO.File]::ReadAllText($f.FullName, $Utf8NoBom)
        foreach ($rule in $badPatterns) {
            if ($rel -eq "tools\sync-public.ps1" -and $rule.Name -eq "Local file URI") { continue }
            if ([regex]::IsMatch($txt, $rule.Regex)) {
                $hits.Add(("{0}: matched [{1}]" -f $rel, $rule.Name))
            }
        }
    }
    return @($hits)
}

function Invoke-GitSafe {
    param([Parameter(Mandatory)][string[]]$Args)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = & git @Args 2>&1
        $rc = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    return [PSCustomObject]@{
        ExitCode = $rc
        Output   = (($out | Out-String).Trim())
    }
}

if ($Push -and [string]::IsNullOrWhiteSpace($RepoUrl)) {
    throw "Parameter -RepoUrl is required when -Push is specified."
}
if (-not $Push -and -not $DryRun) {
    $DryRun = $true
}

$files = Get-ExportRelativePaths
$stageDir = Join-Path $env:TEMP ("llama-public-export-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $stageDir | Out-Null

try {
    $totalBytes = 0
    foreach ($rel in $files) {
        $src = Join-Path $WorkspaceRoot $rel
        $dst = Join-Path $stageDir $rel
        $dstParent = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $dstParent)) {
            New-Item -ItemType Directory -Force -Path $dstParent | Out-Null
        }
        $raw = [System.IO.File]::ReadAllText($src, $Utf8NoBom)
        $clean = if ($rel -eq "tools\sync-public.ps1") { $raw } else { Convert-ToSanitizedText -Content $raw -RelativePath $rel }
        [System.IO.File]::WriteAllText($dst, $clean, $Utf8NoBom)
        $totalBytes += (Get-Item -LiteralPath $dst).Length
    }

    $hygieneHits = Invoke-HygieneCheck -StageDir $stageDir
    Write-Host ("Exported {0} files ({1:N1} KiB) to {2}" -f $files.Count, ($totalBytes / 1024.0), $stageDir) -ForegroundColor Cyan
    foreach ($rel in $files) {
        Write-Host ("  + {0}" -f $rel.Replace('\', '/'))
    }

    if ($hygieneHits.Count -gt 0) {
        Write-Host "`n[FAIL] Hygiene check found issues:" -ForegroundColor Red
        foreach ($h in $hygieneHits) { Write-Host ("  ! {0}" -f $h) -ForegroundColor Red }
        exit 2
    }
    Write-Host "`n[OK] Hygiene check passed (0 secrets, 0 personal paths, 0 broken file:/// links)." -ForegroundColor Green

    if ($Push) {
        $gitWork = Join-Path $env:TEMP ("llama-public-git-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $gitWork | Out-Null
        try {
            $cloneRes = Invoke-GitSafe -Args @("clone", "--depth", "1", "--branch", $Branch, $RepoUrl, $gitWork)
            if ($cloneRes.ExitCode -ne 0) {
                if (Test-Path -LiteralPath $gitWork) { Remove-Item -LiteralPath $gitWork -Recurse -Force }
                New-Item -ItemType Directory -Force -Path $gitWork | Out-Null
                $r1 = Invoke-GitSafe -Args @("-C", $gitWork, "init", "-b", $Branch)
                if ($r1.ExitCode -ne 0) { throw ("git init failed: " + $r1.Output) }
                $r2 = Invoke-GitSafe -Args @("-C", $gitWork, "remote", "add", "origin", $RepoUrl)
                if ($r2.ExitCode -ne 0) { throw ("git remote add failed: " + $r2.Output) }
            }
            # Clear old tracked files in gitWork (keep .git)
            foreach ($child in @(Get-ChildItem -LiteralPath $gitWork -Force | Where-Object { $_.Name -ne ".git" })) {
                Remove-Item -LiteralPath $child.FullName -Recurse -Force
            }
            # Copy sanitized export into gitWork
            foreach ($rel in $files) {
                $src = Join-Path $stageDir $rel
                $dst = Join-Path $gitWork $rel
                $dstParent = Split-Path -Parent $dst
                if (-not (Test-Path -LiteralPath $dstParent)) {
                    New-Item -ItemType Directory -Force -Path $dstParent | Out-Null
                }
                Copy-Item -LiteralPath $src -Destination $dst -Force
            }
            $addRes = Invoke-GitSafe -Args @("-C", $gitWork, "add", "-A")
            if ($addRes.ExitCode -ne 0) { throw ("git add failed: " + $addRes.Output) }
            $stRes = Invoke-GitSafe -Args @("-C", $gitWork, "status", "--short")
            if ([string]::IsNullOrWhiteSpace($stRes.Output)) {
                Write-Host "[OK] Remote repository is already up to date (0 changes)." -ForegroundColor Green
            } else {
                $ciRes = Invoke-GitSafe -Args @("-C", $gitWork, "commit", "-m", $CommitMessage)
                if ($ciRes.ExitCode -ne 0) { throw ("git commit failed: " + $ciRes.Output) }
                $puRes = Invoke-GitSafe -Args @("-C", $gitWork, "push", "-u", "origin", $Branch)
                if ($puRes.ExitCode -ne 0) { throw ("git push failed: " + $puRes.Output) }
                Write-Host ("[OK] Pushed clean public snapshot to {0} ({1})." -f $RepoUrl, $Branch) -ForegroundColor Green
            }
        } finally {
            if (Test-Path -LiteralPath $gitWork) {
                Remove-Item -LiteralPath $gitWork -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
} finally {
    if (-not $KeepStaging -and (Test-Path -LiteralPath $stageDir)) {
        Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
