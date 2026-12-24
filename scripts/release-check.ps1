#Requires -Version 5.1
<#
.SYNOPSIS
    One-command 8-gate pre-publish QA and security sanitizer for CLAUDE BLENDER STUDIO.
.DESCRIPTION
    Runs all 8 release gates and exits 0 ONLY when every gate passes (exit 2 on any FAIL).
    Strictly read-only (cleans up any temporary __pycache__ or temp cell extraction files).
#>
[CmdletBinding()]
param(
    [switch]$SkipLiveChecks,
    [string]$WorkspaceDir = ''
)

Set-StrictMode -Version Latest

# Preserve caller params BEFORE dot-sourcing ui-helpers.ps1
$reqSkipLive = [bool]$SkipLiveChecks
$reqWorkspaceDir = $WorkspaceDir

. (Join-Path -Path $PSScriptRoot -ChildPath 'ui-helpers.ps1')

$SkipLiveChecks = $reqSkipLive
if ([string]::IsNullOrWhiteSpace($reqWorkspaceDir)) {
    $WorkspaceDir = Split-Path -Parent $PSScriptRoot
} else {
    $WorkspaceDir = [System.IO.Path]::GetFullPath($reqWorkspaceDir)
}

$gateResults = New-Object System.Collections.Generic.List[object]

function Add-GateResult {
    param(
        [Parameter(Mandatory = $true)][int]$Number,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][ValidateSet('PASS', 'FAIL', 'SKIP')][string]$Status,
        [Parameter(Mandatory = $true)][string]$Detail
    )
    [void]$gateResults.Add([PSCustomObject]@{
        number = $Number
        name   = $Name
        status = $Status
        detail = $Detail
    })
    $color = switch ($Status) {
        'PASS' { 'Green' }
        'FAIL' { 'Red' }
        default { 'Yellow' }
    }
    Write-Host ("  [Gate {0}] [{1,-4}] {2,-32} {3}" -f $Number, $Status, $Name, $Detail) -ForegroundColor $color
}

function Test-NoUtf8Bom {
    param([Parameter(Mandatory = $true)][string]$FilePath)
    $bytes = [System.IO.File]::ReadAllBytes($FilePath)
    return (-not ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF))
}

function Remove-PyCacheDirs {
    param([string]$Root)
    Get-ChildItem -LiteralPath $Root -Recurse -Directory -Filter '__pycache__' -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '\\\.git\\' } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Host ''
Write-Host ('=' * 76) -ForegroundColor Cyan
Write-Host '  CLAUDE BLENDER STUDIO - PRE-PUBLISH RELEASE CHECK (8 GATES)' -ForegroundColor Cyan
Write-Host ('=' * 76) -ForegroundColor Cyan

$workspaceFiles = @(Get-ChildItem -LiteralPath $WorkspaceDir -Recurse -Force -File |
    Where-Object { $_.FullName -notmatch '\\\.git\\' -and $_.FullName -notmatch '__pycache__' })

# ---------------------------------------------------------------------
# GATE 1: PS 5.1 AST parse + banned-syntax check across ALL scripts/*.ps1
# ---------------------------------------------------------------------
$psScripts = @(Get-ChildItem -LiteralPath (Join-Path -Path $WorkspaceDir -ChildPath 'scripts') -Filter '*.ps1' -File | Sort-Object -Property Name)
$g1Errors = New-Object System.Collections.Generic.List[string]
foreach ($ps in $psScripts) {
    $tokens = $null
    $parseErrs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($ps.FullName, [ref]$tokens, [ref]$parseErrs)
    if ($parseErrs.Count -gt 0) {
        [void]$g1Errors.Add("$($ps.Name): $($parseErrs.Count) AST error(s)")
    }
    foreach ($t in $tokens) {
        if ($t.Kind -eq 'StringLiteral' -or $t.Kind -eq 'StringExpandable' -or $t.Kind -eq 'Comment') {
            continue
        }
        $txt = $t.Text
        if ($txt -eq '-AsHashtable' -or $txt -eq '??' -or $txt -eq '??=' -or $txt -eq '&&' -or $txt -eq '||') {
            [void]$g1Errors.Add("$($ps.Name):$($t.Extent.StartLineNumber) banned token '$txt'")
        }
    }
}
if ($g1Errors.Count -eq 0) {
    Add-GateResult -Number 1 -Name 'PS 5.1 AST & Banned Syntax' -Status 'PASS' -Detail "$($psScripts.Count) scripts clean"
} else {
    Add-GateResult -Number 1 -Name 'PS 5.1 AST & Banned Syntax' -Status 'FAIL' -Detail ($g1Errors -join '; ')
}

# ---------------------------------------------------------------------
# GATE 2: Python py_compile across ALL scripts/*.py & templates/blender/*.py
# ---------------------------------------------------------------------
$pyFiles = @()
$scriptsPyDir = Join-Path -Path $WorkspaceDir -ChildPath 'scripts'
$blenderPyDir = Join-Path -Path (Join-Path -Path $WorkspaceDir -ChildPath 'templates') -ChildPath 'blender'
if (Test-Path -LiteralPath $scriptsPyDir) {
    $pyFiles += @(Get-ChildItem -LiteralPath $scriptsPyDir -Filter '*.py' -File)
}
if (Test-Path -LiteralPath $blenderPyDir) {
    $pyFiles += @(Get-ChildItem -LiteralPath $blenderPyDir -Filter '*.py' -File)
}

$pyCmd = Get-Command -Name 'py' -ErrorAction SilentlyContinue
if ($null -eq $pyCmd) { $pyCmd = Get-Command -Name 'python' -ErrorAction SilentlyContinue }
$g2Errors = New-Object System.Collections.Generic.List[string]
if ($null -eq $pyCmd) {
    [void]$g2Errors.Add('Neither py nor python found on PATH')
} else {
    foreach ($pf in $pyFiles) {
        $res = Invoke-ExternalWithTimeout -FilePath $pyCmd.Source -Arguments "-m py_compile `"$($pf.FullName)`"" -TimeoutSeconds 15
        if ($res.ExitCode -ne 0) {
            [void]$g2Errors.Add("$($pf.Name): exit $($res.ExitCode)")
        }
    }
    Remove-PyCacheDirs -Root $WorkspaceDir
}
if ($g2Errors.Count -eq 0) {
    Add-GateResult -Number 2 -Name 'Python py_compile' -Status 'PASS' -Detail "$($pyFiles.Count) Python file(s) compiled"
} else {
    Add-GateResult -Number 2 -Name 'Python py_compile' -Status 'FAIL' -Detail ($g2Errors -join '; ')
}

# ---------------------------------------------------------------------
# GATE 3: Valid JSON + ZERO UTF-8 BOM across ALL .json, .ipynb, and VERSION
# ---------------------------------------------------------------------
$g3Targets = @($workspaceFiles | Where-Object {
    $_.Extension -ieq '.json' -or $_.Extension -ieq '.ipynb' -or $_.Name -eq 'VERSION'
})
$g3Errors = New-Object System.Collections.Generic.List[string]
foreach ($tf in $g3Targets) {
    $rel = $tf.FullName.Substring($WorkspaceDir.Length).TrimStart('\', '/')
    if (-not (Test-NoUtf8Bom -FilePath $tf.FullName)) {
        [void]$g3Errors.Add("BOM detected: $rel")
    }
    if ($tf.Extension -ieq '.json' -or $tf.Extension -ieq '.ipynb') {
        try {
            $text = [System.IO.File]::ReadAllText($tf.FullName, [System.Text.Encoding]::UTF8)
            $null = $text | ConvertFrom-Json
        } catch {
            [void]$g3Errors.Add("Invalid JSON: $rel")
        }
    }
}
if ($g3Errors.Count -eq 0) {
    Add-GateResult -Number 3 -Name 'JSON & Zero UTF-8 BOM' -Status 'PASS' -Detail "$($g3Targets.Count) file(s) valid & no BOM"
} else {
    Add-GateResult -Number 3 -Name 'JSON & Zero UTF-8 BOM' -Status 'FAIL' -Detail ($g3Errors -join '; ')
}

# ---------------------------------------------------------------------
# GATE 4: Notebook cell syntax check (notebooks/*.ipynb -> py_compile)
# ---------------------------------------------------------------------
$nbDir = Join-Path -Path $WorkspaceDir -ChildPath 'notebooks'
$nbFiles = if (Test-Path -LiteralPath $nbDir) { @(Get-ChildItem -LiteralPath $nbDir -Filter '*.ipynb' -File) } else { @() }
$g4Errors = New-Object System.Collections.Generic.List[string]
$cellCountTotal = 0
$tmpNbDir = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('cbs_rel_nb_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpNbDir -Force | Out-Null
try {
    if ($null -eq $pyCmd) {
        [void]$g4Errors.Add('Python interpreter not found for notebook cell check')
    } else {
        foreach ($nbf in $nbFiles) {
            $nbObj = Read-JsonFile -Path $nbf.FullName
            if ($null -eq $nbObj -or [int](Get-SafeProp -Object $nbObj -Name 'nbformat' -Default 0) -ne 4) {
                [void]$g4Errors.Add("$($nbf.Name): invalid nbformat")
                continue
            }
            $cIdx = 0
            foreach ($cell in @(Get-SafeProp -Object $nbObj -Name 'cells' -Default @())) {
                if ([string](Get-SafeProp -Object $cell -Name 'cell_type' -Default '') -ne 'code') { continue }
                $cIdx++
                $cellCountTotal++
                $cleanLines = @()
                foreach ($line in @(Get-SafeProp -Object $cell -Name 'source' -Default @())) {
                    if ([string]$line -match '^\s*[%!]') {
                        $cleanLines += "# [magic stripped]`n"
                    } else {
                        $cleanLines += [string]$line
                    }
                }
                $tmpPy = Join-Path -Path $tmpNbDir -ChildPath "$($nbf.BaseName)_c$cIdx.py"
                Write-Utf8NoBom -Path $tmpPy -Content ($cleanLines -join '')
                $res = Invoke-ExternalWithTimeout -FilePath $pyCmd.Source -Arguments "-m py_compile `"$tmpPy`"" -TimeoutSeconds 15
                if ($res.ExitCode -ne 0) {
                    [void]$g4Errors.Add("$($nbf.Name) cell $cIdx failed py_compile")
                }
            }
        }
    }
} finally {
    if (Test-Path -LiteralPath $tmpNbDir) {
        Remove-Item -LiteralPath $tmpNbDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
if ($g4Errors.Count -eq 0 -and $nbFiles.Count -gt 0) {
    Add-GateResult -Number 4 -Name 'Notebook Cells py_compile' -Status 'PASS' -Detail "$($nbFiles.Count) notebook(s), $cellCountTotal code cell(s) clean"
} else {
    Add-GateResult -Number 4 -Name 'Notebook Cells py_compile' -Status 'FAIL' -Detail ($g4Errors -join '; ')
}

# ---------------------------------------------------------------------
# GATE 5: All 8 .claude/skills/*/SKILL.md YAML frontmatter check
# ---------------------------------------------------------------------
$skillsDir = Join-Path -Path (Join-Path -Path $WorkspaceDir -ChildPath '.claude') -ChildPath 'skills'
$skillFiles = if (Test-Path -LiteralPath $skillsDir) { @(Get-ChildItem -LiteralPath $skillsDir -Recurse -Filter 'SKILL.md' -File) } else { @() }
$g5Errors = New-Object System.Collections.Generic.List[string]
if ($skillFiles.Count -ne 8) {
    [void]$g5Errors.Add("Expected 8 skills, found $($skillFiles.Count)")
}
foreach ($sf in $skillFiles) {
    $folder = Split-Path -Leaf (Split-Path -Parent $sf.FullName)
    $raw = [System.IO.File]::ReadAllText($sf.FullName, [System.Text.Encoding]::UTF8)
    $ok = ($raw -match '(?s)^---\s*\r?\n.*?name:\s*([a-z0-9-]+).*?description:\s*\S+.*?\r?\n---')
    if (-not $ok) {
        [void]$g5Errors.Add("${folder}: missing YAML frontmatter")
    } elseif ($Matches[1] -ne $folder) {
        [void]$g5Errors.Add("${folder}: name mismatch ('$($Matches[1])')")
    }
}
if ($g5Errors.Count -eq 0) {
    Add-GateResult -Number 5 -Name '8-Skill YAML Frontmatter' -Status 'PASS' -Detail '8/8 skills valid'
} else {
    Add-GateResult -Number 5 -Name '8-Skill YAML Frontmatter' -Status 'FAIL' -Detail ($g5Errors -join '; ')
}

# ---------------------------------------------------------------------
# GATE 6: Security & PII leak audit
# ---------------------------------------------------------------------
$g6Errors = New-Object System.Collections.Generic.List[string]
$userLit = [regex]::Escape($env:USERNAME)
$hostLit = [regex]::Escape($env:COMPUTERNAME)
$winUsersPat = '[A-Za-z]:' + '\\' + 'Users' + '\\'
$drivePathPat = '(?<!\w)[CD]:' + '\\'
$hfTokPat = 'hf_' + '[A-Za-z0-9]{20,}'
$skTokPat = 'sk-' + '[A-Za-z0-9]{16,}'
$ghTokPat = 'ghp_' + '[A-Za-z0-9]{20,}'
$awsPat = 'AKIA' + '[0-9A-Z]{16}'
$combinedPii = "($userLit|$hostLit|$winUsersPat|$drivePathPat|$hfTokPat|$skTokPat|$ghTokPat|$awsPat)"

foreach ($wf in $workspaceFiles) {
    $rel = $wf.FullName.Substring($WorkspaceDir.Length).TrimStart('\', '/')
    if ($wf.Name -ieq 'kaggle.json') {
        [void]$g6Errors.Add("Forbidden credential file: $rel")
        continue
    }
    if ($wf.Extension -in @('.png', '.jpg', '.jpeg', '.webp', '.gif', '.mp4', '.mov', '.blend', '.wav', '.mp3', '.exr')) {
        continue
    }
    $hits = @(Select-String -LiteralPath $wf.FullName -Pattern $combinedPii -CaseSensitive:$false -ErrorAction SilentlyContinue)
    if ($hits.Count -gt 0) {
        [void]$g6Errors.Add("PII/secret hit in $rel ($($hits.Count) line(s))")
    }
}

$mcpPath = Join-Path -Path $WorkspaceDir -ChildPath '.mcp.json'
if (Test-Path -LiteralPath $mcpPath) {
    $mcpText = [System.IO.File]::ReadAllText($mcpPath, [System.Text.Encoding]::UTF8)
    if ($mcpText -match '"blender-mcp"') {
        [void]$g6Errors.Add('.mcp.json references legacy "blender-mcp"')
    }
    if ($mcpText -notmatch '"BLENDER_MCP_SAFE_MODE"\s*:\s*"1"') {
        [void]$g6Errors.Add('.mcp.json missing BLENDER_MCP_SAFE_MODE=1')
    }
} else {
    [void]$g6Errors.Add('Missing .mcp.json')
}

$settingsPath = Join-Path -Path (Join-Path -Path $WorkspaceDir -ChildPath '.claude') -ChildPath 'settings.json'
if (Test-Path -LiteralPath $settingsPath) {
    $setObj = Read-JsonFile -Path $settingsPath
    $hooksObj = Get-SafeProp -Object $setObj -Name 'hooks' -Default $null
    $sessStart = Get-SafeProp -Object $hooksObj -Name 'SessionStart' -Default $null
    if ($null -ne $sessStart) {
        [void]$g6Errors.Add('.claude/settings.json contains SessionStart hook')
    }
} else {
    [void]$g6Errors.Add('Missing .claude/settings.json')
}

if ($g6Errors.Count -eq 0) {
    Add-GateResult -Number 6 -Name 'Security & PII Leak Audit' -Status 'PASS' -Detail "0 leaks across $($workspaceFiles.Count) files"
} else {
    Add-GateResult -Number 6 -Name 'Security & PII Leak Audit' -Status 'FAIL' -Detail ($g6Errors -join '; ')
}

# ---------------------------------------------------------------------
# GATE 7: Version consistency (VERSION == README.md == CHANGELOG.md == user-profile.ps1 packVersion)
# ---------------------------------------------------------------------
$g7Errors = New-Object System.Collections.Generic.List[string]
$verStr = Get-StudioVersion -RepoRoot $WorkspaceDir
if ($verStr -notmatch '^\d+\.\d+\.\d+$') {
    [void]$g7Errors.Add("Invalid VERSION format: '$verStr'")
}
$readmePath = Join-Path -Path $WorkspaceDir -ChildPath 'README.md'
if (-not (Test-Path -LiteralPath $readmePath) -or ([System.IO.File]::ReadAllText($readmePath, [System.Text.Encoding]::UTF8) -notmatch [regex]::Escape($verStr))) {
    [void]$g7Errors.Add("README.md does not contain version $verStr")
}
$changelogPath = Join-Path -Path $WorkspaceDir -ChildPath 'CHANGELOG.md'
if (-not (Test-Path -LiteralPath $changelogPath) -or ([System.IO.File]::ReadAllText($changelogPath, [System.Text.Encoding]::UTF8) -notmatch ('\[' + [regex]::Escape($verStr) + '\]'))) {
    [void]$g7Errors.Add("CHANGELOG.md does not contain [$verStr]")
}
$profileScript = Join-Path -Path (Join-Path -Path $WorkspaceDir -ChildPath 'scripts') -ChildPath 'user-profile.ps1'
if (Test-Path -LiteralPath $profileScript) {
    $profSrc = [System.IO.File]::ReadAllText($profileScript, [System.Text.Encoding]::UTF8)
    if ($profSrc -notmatch 'Get-StudioVersion') {
        [void]$g7Errors.Add('user-profile.ps1 does not read VERSION dynamically via Get-StudioVersion')
    }
} else {
    [void]$g7Errors.Add('Missing scripts/user-profile.ps1')
}

if ($g7Errors.Count -eq 0) {
    Add-GateResult -Number 7 -Name 'Version Consistency' -Status 'PASS' -Detail "VERSION=$verStr synced everywhere"
} else {
    Add-GateResult -Number 7 -Name 'Version Consistency' -Status 'FAIL' -Detail ($g7Errors -join '; ')
}

# ---------------------------------------------------------------------
# GATE 8: Live read-only checks (doctor.ps1 + setup.ps1 -DryRun)
# ---------------------------------------------------------------------
if ($SkipLiveChecks) {
    Add-GateResult -Number 8 -Name 'Live Read-Only Checks' -Status 'SKIP' -Detail 'Skipped via -SkipLiveChecks'
} else {
    $g8Errors = New-Object System.Collections.Generic.List[string]
    $psExe = if (-not [string]::IsNullOrWhiteSpace((Get-Command -Name 'powershell.exe' -ErrorAction SilentlyContinue))) { 'powershell.exe' } else { 'pwsh' }
    $doctorScript = Join-Path -Path (Join-Path -Path $WorkspaceDir -ChildPath 'scripts') -ChildPath 'doctor.ps1'
    $setupScript = Join-Path -Path (Join-Path -Path $WorkspaceDir -ChildPath 'scripts') -ChildPath 'setup.ps1'

    $docRes = Invoke-ExternalWithTimeout -FilePath $psExe -Arguments "-NoProfile -ExecutionPolicy Bypass -File `"$doctorScript`" -Json -WorkspaceDir `"$WorkspaceDir`"" -TimeoutSeconds 45
    if ($docRes.ExitCode -ne 0) {
        [void]$g8Errors.Add("doctor.ps1 exited $($docRes.ExitCode)")
    } else {
        try {
            $docObj = $docRes.StdOut | ConvertFrom-Json
            if ([int]$docObj.summary.fail -gt 0) {
                [void]$g8Errors.Add("doctor.ps1 reported $($docObj.summary.fail) FAIL(s)")
            }
            if ([string]$docObj.packVersion -ne $verStr) {
                [void]$g8Errors.Add("doctor packVersion $($docObj.packVersion) != $verStr")
            }
        } catch {
            [void]$g8Errors.Add('doctor.ps1 -Json output failed to parse')
        }
    }

    $beforePaths = @(Get-ChildItem -LiteralPath $WorkspaceDir -Recurse -Force -File |
        Where-Object { $_.FullName -notmatch '\\\.git\\' -and $_.FullName -notmatch '__pycache__' } |
        ForEach-Object { $_.FullName } | Sort-Object)

    $setupRes = Invoke-ExternalWithTimeout -FilePath $psExe -Arguments "-NoProfile -ExecutionPolicy Bypass -File `"$setupScript`" -DryRun -NonInteractive -SkipOptional -WorkspaceDir `"$WorkspaceDir`"" -TimeoutSeconds 90
    if ($setupRes.ExitCode -ne 0) {
        [void]$g8Errors.Add("setup.ps1 -DryRun exited $($setupRes.ExitCode)")
    }

    $afterPaths = @(Get-ChildItem -LiteralPath $WorkspaceDir -Recurse -Force -File |
        Where-Object { $_.FullName -notmatch '\\\.git\\' -and $_.FullName -notmatch '__pycache__' } |
        ForEach-Object { $_.FullName } | Sort-Object)
    $pathDiff = Compare-Object -ReferenceObject $beforePaths -DifferenceObject $afterPaths
    if ($null -ne $pathDiff) {
        [void]$g8Errors.Add('setup.ps1 -DryRun created or removed workspace file(s)')
    }

    if ($g8Errors.Count -eq 0) {
        Add-GateResult -Number 8 -Name 'Live Read-Only Checks' -Status 'PASS' -Detail 'doctor 0 FAIL & setup -DryRun exit 0 (0 new files)'
    } else {
        Add-GateResult -Number 8 -Name 'Live Read-Only Checks' -Status 'FAIL' -Detail ($g8Errors -join '; ')
    }
}

$failGates = @($gateResults | Where-Object { $_.status -eq 'FAIL' }).Count
$passGates = @($gateResults | Where-Object { $_.status -eq 'PASS' }).Count
Write-Host ('-' * 76) -ForegroundColor DarkCyan
if ($failGates -eq 0) {
    Write-Host ("  RELEASE CHECK PASSED: {0}/{1} gates passed (0 FAIL)." -f $passGates, $gateResults.Count) -ForegroundColor Green
    Write-Host ('=' * 76) -ForegroundColor Cyan
    exit 0
} else {
    Write-Host ("  RELEASE CHECK FAILED: {0} gate(s) failed." -f $failGates) -ForegroundColor Red
    Write-Host ('=' * 76) -ForegroundColor Cyan
    exit 2
}

