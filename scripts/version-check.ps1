#Requires -Version 5.1
<#
.SYNOPSIS
    Live version auditor with offline grace (<=6s per request) for CLAUDE BLENDER STUDIO.
.DESCRIPTION
    Checks installed vs live stable latest versions (ignoring rc/alpha/beta prereleases)
    and returns a structured update plan. Never installs or modifies anything itself.
    Can be dot-sourced by setup.ps1 or run standalone.
#>
[CmdletBinding()]
param(
    [int]$TierLevel = 1,
    [string[]]$SelectedTracks = @('full-studio'),
    [switch]$NonInteractive,
    [switch]$SkipOptional,
    [switch]$Json,
    [string]$WorkspaceDir = ''
)

Set-StrictMode -Version Latest

. (Join-Path -Path $PSScriptRoot -ChildPath 'ui-helpers.ps1')

function Enable-Tls12 {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {
        # Ignore on runtimes where TLS 1.2+ is enforced by OS
    }
}

function Test-IsStableVersionString {
    param([string]$VersionText)
    if ([string]::IsNullOrWhiteSpace($VersionText)) {
        return $false
    }
    if ($VersionText -match '(?i)(alpha|beta|-rc|\brc\d|dev|nightly|pre|canary|snapshot)') {
        return $false
    }
    return ($VersionText -match '\d+\.\d+')
}

function ConvertTo-CleanVersion {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) {
        return ''
    }
    if ($Raw -match '(\d+\.\d+(?:\.\d+)?)') {
        return $Matches[1]
    }
    return ''
}

function Compare-SemVer {
    param(
        [string]$Left,
        [string]$Right
    )
    $lClean = ConvertTo-CleanVersion -Raw $Left
    $rClean = ConvertTo-CleanVersion -Raw $Right
    if ([string]::IsNullOrWhiteSpace($lClean) -or [string]::IsNullOrWhiteSpace($rClean)) {
        return $null
    }
    $lp = $lClean -split '\.'
    $rp = $rClean -split '\.'
    $lArr = @(0, 0, 0)
    $rArr = @(0, 0, 0)
    for ($i = 0; $i -lt 3; $i++) {
        $lVal = 0
        $rVal = 0
        if ($i -lt $lp.Count -and [int]::TryParse($lp[$i], [ref]$lVal)) { $lArr[$i] = $lVal }
        if ($i -lt $rp.Count -and [int]::TryParse($rp[$i], [ref]$rVal)) { $rArr[$i] = $rVal }
    }
    for ($i = 0; $i -lt 3; $i++) {
        if ($lArr[$i] -lt $rArr[$i]) { return -1 }
        if ($lArr[$i] -gt $rArr[$i]) { return 1 }
    }
    return 0
}

function Invoke-LiveJson {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [int]$TimeoutSec = 6
    )
    Enable-Tls12
    $headers = @{
        'User-Agent' = 'claude-blender-studio/0.1.0'
        'Accept'     = 'application/json'
    }
    try {
        return (Invoke-RestMethod -Uri $Url -Headers $headers -TimeoutSec $TimeoutSec -ErrorAction Stop)
    } catch {
        return $null
    }
}

function Invoke-LiveText {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [int]$TimeoutSec = 6
    )
    Enable-Tls12
    $headers = @{
        'User-Agent' = 'claude-blender-studio/0.1.0'
    }
    try {
        $resp = Invoke-WebRequest -Uri $Url -Headers $headers -TimeoutSec $TimeoutSec -UseBasicParsing -ErrorAction Stop
        return [string]$resp.Content
    } catch {
        return ''
    }
}

function Get-BlenderInstalls {
    $found = New-Object System.Collections.Generic.List[object]
    $seenPaths = @{}

    $candidates = New-Object System.Collections.Generic.List[string]
    $cmd = Get-Command -Name 'blender' -ErrorAction SilentlyContinue
    if ($null -ne $cmd -and -not [string]::IsNullOrWhiteSpace($cmd.Source)) {
        [void]$candidates.Add($cmd.Source)
    }

    $scanRoots = @()
    if (-not [string]::IsNullOrWhiteSpace($env:ProgramFiles)) {
        $scanRoots += (Join-Path -Path $env:ProgramFiles -ChildPath 'Blender Foundation')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $scanRoots += (Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Programs')
    }
    foreach ($root in $scanRoots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $dirs = @(Get-ChildItem -LiteralPath $root -Directory -Filter 'Blender*' -ErrorAction SilentlyContinue)
        foreach ($d in $dirs) {
            $exe = Join-Path -Path $d.FullName -ChildPath 'blender.exe'
            if (Test-Path -LiteralPath $exe) {
                [void]$candidates.Add($exe)
            }
        }
    }

    foreach ($exePath in $candidates) {
        $norm = $exePath.ToLowerInvariant()
        if ($seenPaths.ContainsKey($norm)) { continue }
        $seenPaths[$norm] = $true
        $res = Invoke-ExternalWithTimeout -FilePath $exePath -Arguments '--version' -TimeoutSeconds 5
        $ver = ''
        if ($res.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($res.StdOut)) {
            if ($res.StdOut -match 'Blender\s+(\d+\.\d+(?:\.\d+)?)') {
                $ver = $Matches[1]
            }
        }
        [void]$found.Add([PSCustomObject]@{
            path    = $exePath
            version = $ver
        })
    }

    return @($found.ToArray())
}

function Get-LatestBlenderReleaseFromIndex {
    param([string]$MinorSeries = '5.2')
    $url = "https://download.blender.org/release/Blender$MinorSeries/"
    $html = Invoke-LiveText -Url $url -TimeoutSec 6
    if ([string]::IsNullOrWhiteSpace($html)) {
        return ''
    }
    $pattern = 'blender-(' + [regex]::Escape($MinorSeries) + '\.\d+)-windows-x64\.msi'
    $matchesList = [regex]::Matches($html, $pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    $best = ''
    foreach ($m in $matchesList) {
        $v = $m.Groups[1].Value
        if (-not (Test-IsStableVersionString -VersionText $v)) { continue }
        if ([string]::IsNullOrWhiteSpace($best) -or (Compare-SemVer -Left $v -Right $best) -gt 0) {
            $best = $v
        }
    }
    return $best
}

function Get-LatestBlender53Version {
    $rootHtml = Invoke-LiveText -Url 'https://download.blender.org/release/' -TimeoutSec 6
    if ([string]::IsNullOrWhiteSpace($rootHtml)) {
        return ''
    }
    $seriesMatches = [regex]::Matches($rootHtml, 'Blender(5\.3)/', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($seriesMatches.Count -eq 0) {
        return ''
    }
    return (Get-LatestBlenderReleaseFromIndex -MinorSeries '5.3')
}

function Get-LocalCommandVersion {
    param(
        [Parameter(Mandatory = $true)][string]$CommandName,
        [string]$VersionArgs = '--version'
    )
    $cmd = Get-Command -Name $CommandName -ErrorAction SilentlyContinue
    if ($null -eq $cmd) {
        return ''
    }
    $res = Invoke-ExternalWithTimeout -FilePath $cmd.Source -Arguments $VersionArgs -TimeoutSeconds 5
    if ($res.Blocked) {
        return 'BLOCKED'
    }
    if ($res.ExitCode -ne 0 -and [string]::IsNullOrWhiteSpace($res.StdOut) -and [string]::IsNullOrWhiteSpace($res.StdErr)) {
        return ''
    }
    $combined = ($res.StdOut + "`n" + $res.StdErr).Trim()
    return (ConvertTo-CleanVersion -Raw $combined)
}

function Get-LatestNodeLtsVersion {
    $data = Invoke-LiveJson -Url 'https://nodejs.org/dist/index.json' -TimeoutSec 6
    if ($null -eq $data) {
        return ''
    }
    $acceptedMajors = @(22, 24, 26)
    foreach ($entry in @($data)) {
        $lts = Get-SafeProp -Object $entry -Name 'lts' -Default $false
        $verRaw = [string](Get-SafeProp -Object $entry -Name 'version' -Default '')
        if ($lts -ne $false -and -not [string]::IsNullOrWhiteSpace($verRaw)) {
            $clean = ConvertTo-CleanVersion -Raw $verRaw
            if (-not (Test-IsStableVersionString -VersionText $clean)) { continue }
            $major = 0
            [void][int]::TryParse(($clean -split '\.')[0], [ref]$major)
            if ($acceptedMajors -contains $major) {
                return $clean
            }
        }
    }
    return ''
}

function Get-LatestGitHubTagVersion {
    param([Parameter(Mandatory = $true)][string]$RepoSlug)
    $data = Invoke-LiveJson -Url "https://api.github.com/repos/$RepoSlug/releases/latest" -TimeoutSec 6
    if ($null -eq $data) {
        return ''
    }
    $tag = [string](Get-SafeProp -Object $data -Name 'tag_name' -Default '')
    if (-not (Test-IsStableVersionString -VersionText $tag)) {
        return ''
    }
    return (ConvertTo-CleanVersion -Raw $tag)
}

function Get-LatestNpmVersion {
    param([Parameter(Mandatory = $true)][string]$PackageName)
    $data = Invoke-LiveJson -Url "https://registry.npmjs.org/$PackageName/latest" -TimeoutSec 6
    if ($null -eq $data) {
        return ''
    }
    $ver = [string](Get-SafeProp -Object $data -Name 'version' -Default '')
    if (-not (Test-IsStableVersionString -VersionText $ver)) {
        return ''
    }
    return (ConvertTo-CleanVersion -Raw $ver)
}

function Get-LatestPyPiVersion {
    param([Parameter(Mandatory = $true)][string]$PackageName)
    $data = Invoke-LiveJson -Url "https://pypi.org/pypi/$PackageName/json" -TimeoutSec 6
    if ($null -eq $data) {
        return ''
    }
    $info = Get-SafeProp -Object $data -Name 'info' -Default $null
    $ver = [string](Get-SafeProp -Object $info -Name 'version' -Default '')
    if (-not (Test-IsStableVersionString -VersionText $ver)) {
        return ''
    }
    return (ConvertTo-CleanVersion -Raw $ver)
}

function Get-LatestPythonVersion {
    $data = Invoke-LiveJson -Url 'https://endoflife.date/api/python.json' -TimeoutSec 6
    if ($null -eq $data) {
        return ''
    }
    $best = ''
    foreach ($entry in @($data)) {
        $eol = Get-SafeProp -Object $entry -Name 'eol' -Default $true
        if ($eol -eq $true) { continue }
        $latest = [string](Get-SafeProp -Object $entry -Name 'latest' -Default '')
        if (-not (Test-IsStableVersionString -VersionText $latest)) { continue }
        if ([string]::IsNullOrWhiteSpace($best) -or (Compare-SemVer -Left $latest -Right $best) -gt 0) {
            $best = $latest
        }
    }
    return $best
}

function Find-DaVinciResolve {
    $cmd = Get-Command -Name 'Resolve' -ErrorAction SilentlyContinue
    if ($null -ne $cmd) {
        return $cmd.Source
    }
    if (-not [string]::IsNullOrWhiteSpace($env:ProgramFiles)) {
        $p = Join-Path -Path (Join-Path -Path (Join-Path -Path $env:ProgramFiles -ChildPath 'Blackmagic Design') -ChildPath 'DaVinci Resolve') -ChildPath 'Resolve.exe'
        if (Test-Path -LiteralPath $p) {
            return $p
        }
    }
    return ''
}

function Show-VersionAuditTable {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Rows)
    $sep = '-' * 96
    Write-Host ''
    Write-Host '  LIVE VERSION AUDIT (stable releases only; <=6s timeout per check)' -ForegroundColor Cyan
    Write-Host $sep -ForegroundColor DarkCyan
    Write-Host ("  {0,-20} {1,-14} {2,-18} {3,-18} {4}" -f 'Tool', 'Installed', 'Latest', 'Recommended', 'Status') -ForegroundColor White
    Write-Host $sep -ForegroundColor DarkCyan
    foreach ($r in $Rows) {
        $color = 'White'
        if ($r.status -match 'UP TO DATE|INSTALLED|OK') { $color = 'Green' }
        elseif ($r.status -match 'UNKNOWN') { $color = 'DarkGray' }
        elseif ($r.status -match 'UPDATE|MISSING|RISK|BLOCKED|NEEDS') { $color = 'Yellow' }
        elseif ($r.status -match 'MANUAL') { $color = 'Cyan' }
        Write-Host ("  {0,-20} {1,-14} {2,-18} {3,-18} {4}" -f $r.tool, $r.installed, $r.latest, $r.recommended, $r.status) -ForegroundColor $color
    }
    Write-Host $sep -ForegroundColor DarkCyan
}

function Invoke-StudioVersionAudit {
    param(
        [int]$TierLevel = 1,
        [string[]]$SelectedTracks = @('full-studio'),
        [switch]$NonInteractive,
        [switch]$SkipOptional,
        [switch]$Quiet
    )

    $tracksLower = @($SelectedTracks | ForEach-Object { $_.ToLowerInvariant() })
    $wantsHyperFrames = ($tracksLower -contains 'motion-graphics') -or ($tracksLower -contains 'full-studio')
    $wantsKaggle = ($tracksLower -contains 'hybrid-photoreal')

    $rows = New-Object System.Collections.Generic.List[object]
    $warnings = New-Object System.Collections.Generic.List[string]

    # 1. Blender (scan PATH + Program Files + LocalAppData\Programs)
    $blenderInstalls = @(Get-BlenderInstalls)
    $blenderInstalledText = if ($blenderInstalls.Count -eq 0) {
        'missing'
    } elseif ($blenderInstalls.Count -eq 1) {
        if (-not [string]::IsNullOrWhiteSpace($blenderInstalls[0].version)) { $blenderInstalls[0].version } else { 'installed' }
    } else {
        $vs = ($blenderInstalls | ForEach-Object { $_.version }) -join ','
        "$vs ($($blenderInstalls.Count)x)"
    }
    $blenderPrimary = if ($blenderInstalls.Count -gt 0) { $blenderInstalls[0].version } else { '' }
    $blender52 = Get-LatestBlenderReleaseFromIndex -MinorSeries '5.2'
    $blender53 = Get-LatestBlender53Version
    $blenderLatestText = if (-not [string]::IsNullOrWhiteSpace($blender53)) {
        "$blender53 (5.3)"
    } elseif (-not [string]::IsNullOrWhiteSpace($blender52)) {
        "$blender52 (LTS)"
    } else {
        'UNKNOWN (offline)'
    }
    $blenderRec = if (-not [string]::IsNullOrWhiteSpace($blender52)) { "$blender52 (5.2 LTS)" } else { '5.2 LTS' }
    $blenderStatus = 'MISSING'
    if ($blenderInstalls.Count -gt 0) {
        if ($blenderLatestText -eq 'UNKNOWN (offline)') {
            $blenderStatus = 'UNKNOWN (offline)'
        } elseif ($blenderPrimary -match '^5\.2\.') {
            if (-not [string]::IsNullOrWhiteSpace($blender52) -and (Compare-SemVer -Left $blenderPrimary -Right $blender52) -lt 0) {
                $blenderStatus = 'UPDATE (LTS)'
            } else {
                $blenderStatus = 'UP TO DATE (LTS)'
            }
        } elseif ($TierLevel -le 2) {
            $blenderStatus = 'SUGGEST 5.2 LTS'
        } else {
            $blenderStatus = 'INSTALLED'
        }
    } elseif ($blenderLatestText -eq 'UNKNOWN (offline)') {
        $blenderStatus = 'MISSING (offline)'
    }
    if ($blenderInstalls.Count -gt 1) {
        [void]$warnings.Add("Multiple Blender installs detected ($blenderInstalledText). Side-by-side installs are safe; confirm target version.")
    }
    [void]$rows.Add([PSCustomObject]@{
        id          = 'blender'
        tool        = 'Blender'
        installed   = $blenderInstalledText
        latest      = $blenderLatestText
        recommended = $blenderRec
        status      = $blenderStatus
        optional    = $false
        riskyJump   = $false
        target      = '5.2-lts'
        notes       = if ($TierLevel -le 2) { 'Tier 1-2 recommends 5.2 LTS.' } else { '5.3.x available side-by-side.' }
    })

    # 2. mcp-for-blender (safe dry-run check, never auto-downgrade)
    $mcpLatest = Get-LatestPyPiVersion -PackageName 'mcp-for-blender'
    $mcpInstalled = 'unknown'
    $pyCmd = Get-Command -Name 'py' -ErrorAction SilentlyContinue
    if ($null -eq $pyCmd) { $pyCmd = Get-Command -Name 'python' -ErrorAction SilentlyContinue }
    if ($null -ne $pyCmd) {
        $chk = Invoke-ExternalWithTimeout -FilePath $pyCmd.Source -Arguments '-m pip show mcp-for-blender' -TimeoutSeconds 5
        if ($chk.ExitCode -eq 0 -and $chk.StdOut -match 'Version:\s*(\S+)') {
            $mcpInstalled = $Matches[1].Trim()
        } else {
            $mcpInstalled = 'via uvx/none'
        }
    }
    $mcpLatestText = if (-not [string]::IsNullOrWhiteSpace($mcpLatest)) { $mcpLatest } else { 'UNKNOWN (offline)' }
    $mcpStatus = if ($mcpLatestText -eq 'UNKNOWN (offline)') {
        'UNKNOWN (offline)'
    } elseif ($mcpInstalled -match '^\d+\.' -and (Compare-SemVer -Left $mcpInstalled -Right $mcpLatest) -ge 0) {
        'UP TO DATE'
    } elseif ($mcpInstalled -match '^\d+\.') {
        'UPDATE AVAILABLE'
    } else {
        'VERIFY ON SETUP'
    }
    [void]$rows.Add([PSCustomObject]@{
        id          = 'mcp-for-blender'
        tool        = 'mcp-for-blender'
        installed   = $mcpInstalled
        latest      = $mcpLatestText
        recommended = if ($mcpLatestText -ne 'UNKNOWN (offline)') { $mcpLatestText } else { 'latest stable' }
        status      = $mcpStatus
        optional    = $false
        riskyJump   = $false
        target      = 'latest'
        notes       = 'Never auto-downgraded.'
    })

    # 3. Node.js (LTS 22/24/26; require >= 22.19 if HyperFrames selected)
    $nodeInstalled = Get-LocalCommandVersion -CommandName 'node' -VersionArgs '--version'
    $nodeLatest = Get-LatestNodeLtsVersion
    $nodeLatestText = if (-not [string]::IsNullOrWhiteSpace($nodeLatest)) { $nodeLatest } else { 'UNKNOWN (offline)' }
    $nodeRec = if ($wantsHyperFrames) { '>=22.19 LTS' } else { '22/24/26 LTS' }
    $nodeStatus = 'MISSING'
    if (-not [string]::IsNullOrWhiteSpace($nodeInstalled) -and $nodeInstalled -ne 'BLOCKED') {
        $cmpMin = Compare-SemVer -Left $nodeInstalled -Right '22.19.0'
        if ($wantsHyperFrames -and $null -ne $cmpMin -and $cmpMin -lt 0) {
            $nodeStatus = 'NEEDS >=22.19'
        } elseif ($nodeLatestText -eq 'UNKNOWN (offline)') {
            $nodeStatus = 'UNKNOWN (offline)'
        } elseif ((Compare-SemVer -Left $nodeInstalled -Right $nodeLatest) -lt 0) {
            $nodeStatus = 'UPDATE AVAILABLE'
        } else {
            $nodeStatus = 'UP TO DATE'
        }
    } elseif ($nodeInstalled -eq 'BLOCKED') {
        $nodeStatus = 'BLOCKED'
    }
    [void]$rows.Add([PSCustomObject]@{
        id          = 'node'
        tool        = 'Node.js'
        installed   = if (-not [string]::IsNullOrWhiteSpace($nodeInstalled)) { $nodeInstalled } else { 'missing' }
        latest      = $nodeLatestText
        recommended = $nodeRec
        status      = $nodeStatus
        optional    = (-not $wantsHyperFrames)
        riskyJump   = $false
        target      = 'lts'
        notes       = if ($wantsHyperFrames) { 'HyperFrames requires Node >= 22.19.' } else { 'Active LTS 22/24/26 accepted.' }
    })

    # 4. Git
    $gitInstalled = Get-LocalCommandVersion -CommandName 'git' -VersionArgs '--version'
    $gitLatest = Get-LatestGitHubTagVersion -RepoSlug 'git-for-windows/git'
    $gitLatestText = if (-not [string]::IsNullOrWhiteSpace($gitLatest)) { $gitLatest } else { 'UNKNOWN (offline)' }
    $gitStatus = if ([string]::IsNullOrWhiteSpace($gitInstalled)) { 'MISSING' }
        elseif ($gitLatestText -eq 'UNKNOWN (offline)') { 'UNKNOWN (offline)' }
        elseif ((Compare-SemVer -Left $gitInstalled -Right $gitLatest) -lt 0) { 'UPDATE AVAILABLE' }
        else { 'UP TO DATE' }
    [void]$rows.Add([PSCustomObject]@{
        id          = 'git'
        tool        = 'Git'
        installed   = if (-not [string]::IsNullOrWhiteSpace($gitInstalled)) { $gitInstalled } else { 'missing' }
        latest      = $gitLatestText
        recommended = if ($gitLatestText -ne 'UNKNOWN (offline)') { $gitLatestText } else { 'latest' }
        status      = $gitStatus
        optional    = $false
        riskyJump   = $false
        target      = 'latest'
        notes       = ''
    })

    # 5. Python (warn on major/minor jumps)
    $pyInstalled = Get-LocalCommandVersion -CommandName 'python' -VersionArgs '--version'
    if ([string]::IsNullOrWhiteSpace($pyInstalled)) {
        $pyInstalled = Get-LocalCommandVersion -CommandName 'py' -VersionArgs '--version'
    }
    $pyLatest = Get-LatestPythonVersion
    $pyLatestText = if (-not [string]::IsNullOrWhiteSpace($pyLatest)) { $pyLatest } else { 'UNKNOWN (offline)' }
    $pyRisky = $false
    $pyStatus = 'MISSING'
    if (-not [string]::IsNullOrWhiteSpace($pyInstalled) -and $pyInstalled -ne 'BLOCKED') {
        if ($pyLatestText -eq 'UNKNOWN (offline)') {
            $pyStatus = 'UNKNOWN (offline)'
        } else {
            $ip = $pyInstalled -split '\.'
            $lp = $pyLatest -split '\.'
            if ($ip.Count -ge 2 -and $lp.Count -ge 2 -and ($ip[0] -ne $lp[0] -or $ip[1] -ne $lp[1])) {
                $pyRisky = $true
                $pyStatus = 'RISK (major/minor jump)'
                [void]$warnings.Add("Python $pyInstalled -> $pyLatest is a major/minor jump; [A] will keep your current Python to avoid breaking compiled packages.")
            } elseif ((Compare-SemVer -Left $pyInstalled -Right $pyLatest) -lt 0) {
                $pyStatus = 'UPDATE AVAILABLE'
            } else {
                $pyStatus = 'UP TO DATE'
            }
        }
    }
    [void]$rows.Add([PSCustomObject]@{
        id          = 'python'
        tool        = 'Python'
        installed   = if (-not [string]::IsNullOrWhiteSpace($pyInstalled)) { $pyInstalled } else { 'missing' }
        latest      = $pyLatestText
        recommended = if ($pyRisky) { "Keep $pyInstalled" } elseif ($pyLatestText -ne 'UNKNOWN (offline)') { $pyLatestText } else { '3.12+' }
        status      = $pyStatus
        optional    = $true
        riskyJump   = $pyRisky
        target      = if ($pyRisky) { 'skip' } else { 'latest' }
        notes       = if ($pyRisky) { 'Skipped in [A] to avoid wheel breakage.' } else { '' }
    })

    # 6. uv
    $uvInstalled = Get-LocalCommandVersion -CommandName 'uv' -VersionArgs '--version'
    $uvLatest = Get-LatestGitHubTagVersion -RepoSlug 'astral-sh/uv'
    $uvLatestText = if (-not [string]::IsNullOrWhiteSpace($uvLatest)) { $uvLatest } else { 'UNKNOWN (offline)' }
    $uvStatus = if ([string]::IsNullOrWhiteSpace($uvInstalled)) { 'MISSING' }
        elseif ($uvInstalled -eq 'BLOCKED') { 'BLOCKED' }
        elseif ($uvLatestText -eq 'UNKNOWN (offline)') { 'UNKNOWN (offline)' }
        elseif ((Compare-SemVer -Left $uvInstalled -Right $uvLatest) -lt 0) { 'UPDATE AVAILABLE' }
        else { 'UP TO DATE' }
    [void]$rows.Add([PSCustomObject]@{
        id          = 'uv'
        tool        = 'uv / uvx'
        installed   = if (-not [string]::IsNullOrWhiteSpace($uvInstalled)) { $uvInstalled } else { 'missing' }
        latest      = $uvLatestText
        recommended = if ($uvLatestText -ne 'UNKNOWN (offline)') { $uvLatestText } else { 'latest' }
        status      = $uvStatus
        optional    = $false
        riskyJump   = $false
        target      = 'latest'
        notes       = ''
    })

    # 7. FFmpeg
    $ffInstalled = Get-LocalCommandVersion -CommandName 'ffmpeg' -VersionArgs '-version'
    $ffLatest = Get-LatestGitHubTagVersion -RepoSlug 'GyanD/codexffmpeg'
    $ffLatestText = if (-not [string]::IsNullOrWhiteSpace($ffLatest)) { $ffLatest } else { 'UNKNOWN (offline)' }
    $ffStatus = if ([string]::IsNullOrWhiteSpace($ffInstalled)) { 'MISSING' }
        elseif ($ffLatestText -eq 'UNKNOWN (offline)') { 'UNKNOWN (offline)' }
        elseif ((Compare-SemVer -Left $ffInstalled -Right $ffLatest) -lt 0) { 'UPDATE AVAILABLE' }
        else { 'UP TO DATE' }
    [void]$rows.Add([PSCustomObject]@{
        id          = 'ffmpeg'
        tool        = 'FFmpeg'
        installed   = if (-not [string]::IsNullOrWhiteSpace($ffInstalled)) { $ffInstalled } else { 'missing' }
        latest      = $ffLatestText
        recommended = if ($ffLatestText -ne 'UNKNOWN (offline)') { $ffLatestText } else { 'latest' }
        status      = $ffStatus
        optional    = (-not $wantsHyperFrames)
        riskyJump   = $false
        target      = 'latest'
        notes       = ''
    })

    # 8. HyperFrames CLI (if selected)
    if ($wantsHyperFrames) {
        $hfLatest = Get-LatestNpmVersion -PackageName 'hyperframes'
        $hfLatestText = if (-not [string]::IsNullOrWhiteSpace($hfLatest)) { $hfLatest } else { 'UNKNOWN (offline)' }
        $hfInstalled = Get-LocalCommandVersion -CommandName 'hyperframes' -VersionArgs '--version'
        $hfStatus = if ([string]::IsNullOrWhiteSpace($hfInstalled)) { 'ON-DEMAND (npx)' }
            elseif ($hfLatestText -eq 'UNKNOWN (offline)') { 'UNKNOWN (offline)' }
            elseif ((Compare-SemVer -Left $hfInstalled -Right $hfLatest) -lt 0) { 'UPDATE AVAILABLE' }
            else { 'UP TO DATE' }
        [void]$rows.Add([PSCustomObject]@{
            id          = 'hyperframes'
            tool        = 'HyperFrames CLI'
            installed   = if (-not [string]::IsNullOrWhiteSpace($hfInstalled)) { $hfInstalled } else { 'not global' }
            latest      = $hfLatestText
            recommended = if ($hfLatestText -ne 'UNKNOWN (offline)') { $hfLatestText } else { 'latest' }
            status      = $hfStatus
            optional    = $false
            riskyJump   = $false
            target      = 'latest'
            notes       = 'Runs via npx --yes hyperframes.'
        })
    }

    # 9. Claude Code (never restart mid-session)
    $ccInstalled = Get-LocalCommandVersion -CommandName 'claude' -VersionArgs '--version'
    $ccLatest = Get-LatestNpmVersion -PackageName '@anthropic-ai/claude-code'
    $ccLatestText = if (-not [string]::IsNullOrWhiteSpace($ccLatest)) { $ccLatest } else { 'UNKNOWN (offline)' }
    $ccStatus = if ([string]::IsNullOrWhiteSpace($ccInstalled)) { 'MISSING' }
        elseif ($ccLatestText -eq 'UNKNOWN (offline)') { 'UNKNOWN (offline)' }
        elseif ((Compare-SemVer -Left $ccInstalled -Right $ccLatest) -lt 0) { 'UPDATE (no restart)' }
        else { 'UP TO DATE' }
    if ($ccStatus -eq 'UPDATE (no restart)') {
        [void]$warnings.Add('Claude Code update available. Do NOT restart Claude Code mid-session; update after finishing setup.')
    }
    [void]$rows.Add([PSCustomObject]@{
        id          = 'claude'
        tool        = 'Claude Code'
        installed   = if (-not [string]::IsNullOrWhiteSpace($ccInstalled)) { $ccInstalled } else { 'missing' }
        latest      = $ccLatestText
        recommended = if ($ccLatestText -ne 'UNKNOWN (offline)') { $ccLatestText } else { 'latest' }
        status      = $ccStatus
        optional    = $true
        riskyJump   = $false
        target      = 'manual'
        notes       = 'Do NOT restart mid-session.'
    })

    # 10. Optional: Kaggle CLI (Track 4 only) & DaVinci Resolve Free (detect only)
    if (-not $SkipOptional) {
        if ($wantsKaggle) {
            $kgInstalled = Get-LocalCommandVersion -CommandName 'kaggle' -VersionArgs '--version'
            $kgLatest = Get-LatestPyPiVersion -PackageName 'kaggle'
            $kgLatestText = if (-not [string]::IsNullOrWhiteSpace($kgLatest)) { $kgLatest } else { 'UNKNOWN (offline)' }
            $kgStatus = if ([string]::IsNullOrWhiteSpace($kgInstalled)) { 'OPTIONAL MISSING' }
                elseif ($kgLatestText -eq 'UNKNOWN (offline)') { 'UNKNOWN (offline)' }
                elseif ((Compare-SemVer -Left $kgInstalled -Right $kgLatest) -lt 0) { 'UPDATE AVAILABLE' }
                else { 'UP TO DATE' }
            [void]$rows.Add([PSCustomObject]@{
                id          = 'kaggle'
                tool        = 'Kaggle CLI (Track 4)'
                installed   = if (-not [string]::IsNullOrWhiteSpace($kgInstalled)) { $kgInstalled } else { 'missing' }
                latest      = $kgLatestText
                recommended = if ($kgLatestText -ne 'UNKNOWN (offline)') { $kgLatestText } else { 'latest' }
                status      = $kgStatus
                optional    = $true
                riskyJump   = $false
                target      = 'latest'
                notes       = 'Free T4x2 cloud offload only.'
            })
        }

        $resolvePath = Find-DaVinciResolve
        [void]$rows.Add([PSCustomObject]@{
            id          = 'davinci-resolve'
            tool        = 'DaVinci Resolve Free'
            installed   = if (-not [string]::IsNullOrWhiteSpace($resolvePath)) { 'detected' } else { 'not found' }
            latest      = 'manual check'
            recommended = 'Free edition'
            status      = 'MANUAL - Backup project library first'
            optional    = $true
            riskyJump   = $false
            target      = 'manual'
            notes       = 'Detect only; never auto-upgraded.'
        })
    }

    if (-not $Quiet) {
        Show-VersionAuditTable -Rows @($rows.ToArray())
        foreach ($w in $warnings) {
            Write-Host "  [!] $w" -ForegroundColor Yellow
        }
    }

    # Build update plan
    $plan = [ordered]@{}
    $keptVersions = New-Object System.Collections.Generic.List[string]
    $skippedVersions = New-Object System.Collections.Generic.List[string]
    $mode = 'recommended'

    if (-not $NonInteractive -and -not $Quiet -and (Test-StudioInteractive)) {
        Write-Host ''
        Write-Host '  Update choice:' -ForegroundColor Cyan
        Write-Host '    [A] Update ALL recommended (keeps Blender 5.2 LTS on Tier 1-2; skips risky Python jumps)'
        Write-Host '    [C] Choose one-by-one'
        Write-Host '    [S] Skip ALL optional updates'
        $choice = (Read-Host '  Select [A/C/S, default A]').Trim().ToUpperInvariant()
        if ($choice -eq 'S') {
            $mode = 'skip-optional'
        } elseif ($choice -eq 'C') {
            $mode = 'choose'
        } else {
            $mode = 'recommended'
        }
    } elseif ($SkipOptional) {
        $mode = 'skip-optional'
    }

    foreach ($r in $rows) {
        if ($r.id -eq 'davinci-resolve' -or $r.id -eq 'claude') {
            $plan[$r.id] = 'skip'
            if ($r.installed -notin @('missing', 'not found', '')) {
                [void]$keptVersions.Add("$($r.tool): $($r.installed) (manual)")
            }
            continue
        }

        $isMissing = ($r.status -match 'MISSING')
        $hasUpdate = ($r.status -match 'UPDATE|NEEDS')

        if ($mode -eq 'choose') {
            if ($r.id -eq 'blender') {
                $bAns = (Read-Host "  Blender [$($r.installed)] -> [L] 5.2 LTS, [N] Latest side-by-side, [S] Skip").Trim().ToUpperInvariant()
                if ($bAns -eq 'L') { $plan[$r.id] = 'install-5.2-lts' }
                elseif ($bAns -eq 'N') { $plan[$r.id] = 'install-latest-side-by-side' }
                else {
                    $plan[$r.id] = 'skip'
                    [void]$skippedVersions.Add("$($r.tool): kept $($r.installed)")
                }
            } elseif ($isMissing -or $hasUpdate -or $r.id -eq 'mcp-for-blender' -or $r.id -eq 'hyperframes') {
                $uAns = (Read-Host "  $($r.tool) [$($r.installed) -> $($r.recommended)] -> [U] Update/Install, [S] Skip").Trim().ToUpperInvariant()
                if ($uAns -eq 'U') { $plan[$r.id] = 'update' }
                else {
                    $plan[$r.id] = 'skip'
                    [void]$skippedVersions.Add("$($r.tool): skipped ($($r.installed))")
                }
            } else {
                $plan[$r.id] = 'skip'
                [void]$keptVersions.Add("$($r.tool): $($r.installed)")
            }
        } elseif ($mode -eq 'skip-optional') {
            if ($r.optional -and -not $isMissing) {
                $plan[$r.id] = 'skip'
                [void]$skippedVersions.Add("$($r.tool): kept $($r.installed)")
            } elseif ($r.riskyJump) {
                $plan[$r.id] = 'skip'
                [void]$keptVersions.Add("$($r.tool): kept $($r.installed) (skipped major/minor jump)")
            } elseif ($r.id -eq 'blender') {
                if ($isMissing -or ($hasUpdate -and $r.installed -match '^5\.2\.')) {
                    $plan[$r.id] = 'install-5.2-lts'
                } else {
                    $plan[$r.id] = 'skip'
                    [void]$keptVersions.Add("$($r.tool): kept $($r.installed)")
                }
            } elseif ($isMissing -or $r.status -match 'NEEDS >=22\.19' -or $r.id -eq 'mcp-for-blender' -or $r.id -eq 'hyperframes') {
                $plan[$r.id] = 'update'
            } else {
                $plan[$r.id] = 'skip'
                [void]$keptVersions.Add("$($r.tool): $($r.installed)")
            }
        } else {
            # recommended ([A])
            if ($r.riskyJump) {
                $plan[$r.id] = 'skip'
                [void]$keptVersions.Add("$($r.tool): kept $($r.installed) (skipped risky jump)")
            } elseif ($r.id -eq 'blender') {
                if ($isMissing -or $r.status -eq 'UPDATE (LTS)') {
                    $plan[$r.id] = 'install-5.2-lts'
                } else {
                    $plan[$r.id] = 'skip'
                    [void]$keptVersions.Add("$($r.tool): kept $($r.installed)")
                }
            } elseif ($isMissing -or $hasUpdate -or $r.id -eq 'mcp-for-blender' -or $r.id -eq 'hyperframes') {
                $plan[$r.id] = 'update'
            } else {
                $plan[$r.id] = 'skip'
                [void]$keptVersions.Add("$($r.tool): $($r.installed)")
            }
        }
    }

    return [PSCustomObject]@{
        checkedAtUtc    = (Get-Date).ToUniversalTime().ToString('o')
        tierLevel       = $TierLevel
        selectedTracks  = @($SelectedTracks)
        mode            = $mode
        rows            = @($rows.ToArray())
        plan            = [PSCustomObject]$plan
        keptVersions    = @($keptVersions.ToArray())
        skippedVersions = @($skippedVersions.ToArray())
        warnings        = @($warnings.ToArray())
    }
}

# Run standalone only when invoked directly (not dot-sourced)
if ($MyInvocation.InvocationName -ne '.') {
    $audit = Invoke-StudioVersionAudit `
        -TierLevel $TierLevel `
        -SelectedTracks $SelectedTracks `
        -NonInteractive:$NonInteractive `
        -SkipOptional:$SkipOptional `
        -Quiet:$Json

    if ($Json) {
        $audit | ConvertTo-Json -Depth 8
    }
}

