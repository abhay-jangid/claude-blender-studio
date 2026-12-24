#Requires -Version 5.1
<#
.SYNOPSIS
    Safe, idempotent Phase 1 bootstrapper for CLAUDE BLENDER STUDIO on Windows 10/11.
.DESCRIPTION
    Orchestrates banner -> user-profile -> doctor -> version-check -> progress-bar installs
    (with resume state in .claude/.state/setup-state.json), .mcp.json generation (UTF-8 no BOM),
    Blender API verification, and honest exit codes (0 = ALL READY, 2 = ACTION NEEDED).
    In -DryRun mode, ZERO installs and ZERO file/system mutations occur.
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$NonInteractive,
    [switch]$SkipOptional,
    [string]$Track = '',
    [string]$WorkspaceDir = '',
    [switch]$ResetState
)

Set-StrictMode -Version Latest

# Capture caller parameters BEFORE dot-sourcing helper scripts (prevents scope clobber in PS 5.1)
$reqDryRun = [bool]$DryRun
$reqNonInteractive = [bool]$NonInteractive
$reqSkipOptional = [bool]$SkipOptional
$reqTrack = $Track
$reqWorkspaceDir = $WorkspaceDir
$reqResetState = [bool]$ResetState

. (Join-Path -Path $PSScriptRoot -ChildPath 'ui-helpers.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'user-profile.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'version-check.ps1')

$DryRun = $reqDryRun
$NonInteractive = $reqNonInteractive
$SkipOptional = $reqSkipOptional
$Track = $reqTrack
$ResetState = $reqResetState
if ([string]::IsNullOrWhiteSpace($reqWorkspaceDir)) {
    $WorkspaceDir = Split-Path -Parent $PSScriptRoot
} else {
    $WorkspaceDir = [System.IO.Path]::GetFullPath($reqWorkspaceDir)
}

function Update-ProcessPath {
    try {
        $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        $parts = @()
        if (-not [string]::IsNullOrWhiteSpace($machinePath)) { $parts += $machinePath }
        if (-not [string]::IsNullOrWhiteSpace($userPath)) { $parts += $userPath }
        if ($parts.Count -gt 0) {
            $env:Path = ($parts -join ';')
        }
    } catch {
        # Leave current PATH intact if registry read is restricted
    }
}

function Get-SetupStatePath {
    param([string]$Root)
    $dotClaude = Join-Path -Path $Root -ChildPath '.claude'
    $stateDir = Join-Path -Path $dotClaude -ChildPath '.state'
    return (Join-Path -Path $stateDir -ChildPath 'setup-state.json')
}

function Load-SetupState {
    param([string]$StatePath)
    $loaded = Read-JsonFile -Path $StatePath
    if ($null -ne $loaded) {
        $completed = @(Get-SafeProp -Object $loaded -Name 'completedSteps' -Default @())
        $mcpRt = [string](Get-SafeProp -Object $loaded -Name 'mcpRuntime' -Default 'uvx')
        return @{
            completedSteps = New-Object System.Collections.Generic.List[string] (,[string[]]$completed)
            mcpRuntime     = if ([string]::IsNullOrWhiteSpace($mcpRt)) { 'uvx' } else { $mcpRt }
        }
    }
    return @{
        completedSteps = New-Object System.Collections.Generic.List[string]
        mcpRuntime     = 'uvx'
    }
}

function Save-SetupState {
    param(
        [string]$StatePath,
        [hashtable]$State
    )
    $obj = [PSCustomObject]@{
        schemaVersion  = 1
        updatedAtUtc   = (Get-Date).ToUniversalTime().ToString('o')
        completedSteps = @($State.completedSteps.ToArray())
        mcpRuntime     = [string]$State.mcpRuntime
    }
    Write-JsonFile -Path $StatePath -Data $obj
}

function Add-SetupIssue {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$Issues,
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][string]$Fix
    )
    [void]$Issues.Add([PSCustomObject]@{
        title = $Title
        fix   = $Fix
    })
}

function Find-BlenderExeForSetup {
    $cmd = Get-Command -Name 'blender' -ErrorAction SilentlyContinue
    if ($null -ne $cmd -and -not [string]::IsNullOrWhiteSpace($cmd.Source)) {
        return $cmd.Source
    }
    $roots = @()
    if (-not [string]::IsNullOrWhiteSpace($env:ProgramFiles)) {
        $roots += (Join-Path -Path $env:ProgramFiles -ChildPath 'Blender Foundation')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $roots += (Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Programs')
    }
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $dirs = @(Get-ChildItem -LiteralPath $root -Directory -Filter 'Blender*' -ErrorAction SilentlyContinue | Sort-Object -Property Name -Descending)
        foreach ($d in $dirs) {
            $exe = Join-Path -Path $d.FullName -ChildPath 'blender.exe'
            if (Test-Path -LiteralPath $exe) {
                return $exe
            }
        }
    }
    return ''
}

function Invoke-WinGetInstall {
    param(
        [Parameter(Mandatory = $true)][string]$PackageId,
        [string]$Version = '',
        [string]$DisplayName = ''
    )
    $label = if (-not [string]::IsNullOrWhiteSpace($DisplayName)) { $DisplayName } else { $PackageId }
    $wg = Get-Command -Name 'winget' -ErrorAction SilentlyContinue
    if ($null -eq $wg) {
        return [PSCustomObject]@{
            ok      = $false
            blocked = $false
            message = "winget is not available to install $label."
            fix     = "Install App Installer from Microsoft Store, or install $label manually."
        }
    }

    $argList = @('install', '--id', $PackageId, '--exact', '--accept-package-agreements', '--accept-source-agreements')
    if (-not [string]::IsNullOrWhiteSpace($Version)) {
        $argList += @('--version', $Version)
    }

    $res = Invoke-ExternalWithTimeout -FilePath $wg.Source -Arguments ($argList -join ' ') -TimeoutSeconds 300
    Update-ProcessPath

    $combined = ($res.StdOut + "`n" + $res.StdErr).Trim()
    if ($res.Blocked -or $combined -match '4551|Application Control|Smart App Control') {
        return [PSCustomObject]@{
            ok      = $false
            blocked = $true
            message = "$label was blocked by Windows App Control / Smart App Control."
            fix     = "Review Windows Security -> App & browser control, or install the signed MSI/installer for $label."
        }
    }
    if ($res.ExitCode -eq 0 -or $combined -match 'already installed|No available upgrade found|No newer package versions') {
        return [PSCustomObject]@{
            ok      = $true
            blocked = $false
            message = "$label installed/verified."
            fix     = ''
        }
    }
    if ($res.ExitCode -eq 1602 -or $combined -match 'cancelled|canceled|declined') {
        return [PSCustomObject]@{
            ok      = $false
            blocked = $false
            message = "$label installation was cancelled or UAC was declined."
            fix     = "Re-run .\scripts\setup.ps1 and accept the UAC prompt, or run: winget install --id $PackageId --exact"
        }
    }
    return [PSCustomObject]@{
        ok      = $false
        blocked = $false
        message = "$label install exited with code $($res.ExitCode)."
        fix     = "Run manually: winget install --id $PackageId --exact"
    }
}

function Find-WinGetBlender52Version {
    $wg = Get-Command -Name 'winget' -ErrorAction SilentlyContinue
    if ($null -eq $wg) {
        return ''
    }
    $res = Invoke-ExternalWithTimeout -FilePath $wg.Source -Arguments 'show --id BlenderFoundation.Blender --versions --accept-source-agreements' -TimeoutSeconds 20
    if ($res.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($res.StdOut)) {
        return ''
    }
    $best = ''
    foreach ($line in ($res.StdOut -split "`r?`n")) {
        $trim = $line.Trim()
        if ($trim -match '^(5\.2\.\d+)$') {
            $v = $Matches[1]
            if ([string]::IsNullOrWhiteSpace($best) -or (Compare-SemVer -Left $v -Right $best) -gt 0) {
                $best = $v
            }
        }
    }
    return $best
}

function Install-Blender52Lts {
    # 1. Check winget versions first for exact 5.2.* (never blindly install 5.3)
    $wgVer = Find-WinGetBlender52Version
    if (-not [string]::IsNullOrWhiteSpace($wgVer)) {
        return (Invoke-WinGetInstall -PackageId 'BlenderFoundation.Blender' -Version $wgVer -DisplayName "Blender $wgVer LTS")
    }

    # 2. Fallback: official MSI from https://download.blender.org/release/Blender5.2/
    $latest52 = Get-LatestBlenderReleaseFromIndex -MinorSeries '5.2'
    if ([string]::IsNullOrWhiteSpace($latest52)) {
        return [PSCustomObject]@{
            ok      = $false
            blocked = $false
            message = 'Could not locate a Blender 5.2 LTS installer via WinGet or blender.org (offline or not yet published).'
            fix     = 'Check internet access or download Blender 5.2 LTS manually from https://www.blender.org/download/lts/ and rerun .\scripts\setup.ps1.'
        }
    }

    $msiName = "blender-$latest52-windows-x64.msi"
    $msiUrl = "https://download.blender.org/release/Blender5.2/$msiName"
    $tempMsi = Join-Path -Path $env:TEMP -ChildPath $msiName

    try {
        Enable-Tls12
        Invoke-WebRequest -Uri $msiUrl -OutFile $tempMsi -TimeoutSec 180 -UseBasicParsing -ErrorAction Stop
    } catch {
        return [PSCustomObject]@{
            ok      = $false
            blocked = $false
            message = "Failed to download $msiName from blender.org: $($_.Exception.Message)"
            fix     = "Download manually from $msiUrl and run it, then rerun .\scripts\setup.ps1."
        }
    }

    $msiArgs = "/i `"$tempMsi`" /passive /norestart"
    $res = Invoke-ExternalWithTimeout -FilePath 'msiexec.exe' -Arguments $msiArgs -TimeoutSeconds 300
    Update-ProcessPath
    if (Test-Path -LiteralPath $tempMsi) {
        try { Remove-Item -LiteralPath $tempMsi -Force -ErrorAction SilentlyContinue } catch { }
    }

    if ($res.ExitCode -eq 0 -or $res.ExitCode -eq 3010) {
        return [PSCustomObject]@{
            ok      = $true
            blocked = $false
            message = "Blender $latest52 LTS installed via official MSI."
            fix     = ''
        }
    }
    if ($res.ExitCode -eq 1602) {
        return [PSCustomObject]@{
            ok      = $false
            blocked = $false
            message = "Blender $latest52 LTS installation was cancelled or UAC was declined."
            fix     = 'Rerun .\scripts\setup.ps1 and accept the UAC prompt.'
        }
    }
    return [PSCustomObject]@{
        ok      = $false
        blocked = ($res.Blocked)
        message = "Blender $latest52 LTS MSI installer exited with code $($res.ExitCode)."
        fix     = "Download and install $msiUrl manually, then rerun .\scripts\setup.ps1."
    }
}

function Install-McpForBlender {
    # Prefer uvx mcp-for-blender; auto-fallback to signed Python if App Control / OS error 4551 blocks uvx
    $uvxCmd = Get-Command -Name 'uvx' -ErrorAction SilentlyContinue
    $blockedOrMissing = $false

    if ($null -ne $uvxCmd) {
        $probe = Invoke-ExternalWithTimeout -FilePath $uvxCmd.Source -Arguments '--version' -TimeoutSeconds 6
        if ($probe.Blocked -or $probe.StdErr -match '4551|Application Control|Smart App Control') {
            $blockedOrMissing = $true
        } else {
            $res = Invoke-ExternalWithTimeout -FilePath $uvxCmd.Source -Arguments 'mcp-for-blender install-addon' -TimeoutSeconds 120
            $combined = ($res.StdOut + "`n" + $res.StdErr).Trim()
            if ($res.ExitCode -eq 0) {
                return [PSCustomObject]@{
                    ok      = $true
                    runtime = 'uvx'
                    message = 'mcp-for-blender addon installed via uvx.'
                    fix     = ''
                }
            }
            if ($res.Blocked -or $combined -match '4551|Application Control|Smart App Control|Access is denied') {
                $blockedOrMissing = $true
            } else {
                # Try fallback once in case uvx CLI entry differs
                $blockedOrMissing = $true
            }
        }
    } else {
        $blockedOrMissing = $true
    }

    if ($blockedOrMissing) {
        $pyCmd = Get-Command -Name 'py' -ErrorAction SilentlyContinue
        $pyRuntime = 'py'
        if ($null -eq $pyCmd) {
            $pyCmd = Get-Command -Name 'python' -ErrorAction SilentlyContinue
            $pyRuntime = 'python'
        }
        if ($null -eq $pyCmd) {
            return [PSCustomObject]@{
                ok      = $false
                runtime = 'uvx'
                message = 'uvx was unavailable or blocked by App Control, and no signed Python (py/python) was found for fallback.'
                fix     = 'Install Python 3.12+ (signed python.org build) or allow uvx in Windows Security, then rerun .\scripts\setup.ps1.'
            }
        }

        $pipRes = Invoke-ExternalWithTimeout -FilePath $pyCmd.Source -Arguments '-m pip install --upgrade mcp-for-blender' -TimeoutSeconds 180
        if ($pipRes.ExitCode -ne 0) {
            return [PSCustomObject]@{
                ok      = $false
                runtime = $pyRuntime
                message = "Signed Python fallback failed installing mcp-for-blender (exit $($pipRes.ExitCode))."
                fix     = "Run manually: $pyRuntime -m pip install --upgrade mcp-for-blender"
            }
        }

        $addonRes = Invoke-ExternalWithTimeout -FilePath $pyCmd.Source -Arguments '-m blender_mcp install-addon' -TimeoutSeconds 60
        if ($addonRes.ExitCode -eq 0) {
            return [PSCustomObject]@{
                ok      = $true
                runtime = $pyRuntime
                message = "mcp-for-blender installed via signed Python fallback ($pyRuntime -m blender_mcp)."
                fix     = ''
            }
        }

        # Package installed even if headless addon flag differs; keep going with explicit warning
        return [PSCustomObject]@{
            ok      = $false
            runtime = $pyRuntime
            message = "mcp-for-blender Python package installed, but addon auto-install exited with code $($addonRes.ExitCode)."
            fix     = "Run manually inside a terminal (with Blender closed): $pyRuntime -m blender_mcp install-addon (or install addon from https://github.com/ahujasid/mcp-for-blender)."
        }
    }

    return [PSCustomObject]@{
        ok      = $false
        runtime = 'uvx'
        message = 'Unable to configure mcp-for-blender.'
        fix     = 'Review https://github.com/ahujasid/mcp-for-blender and rerun .\scripts\setup.ps1.'
    }
}

function Write-StudioMcpConfig {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [ValidateSet('uvx', 'py', 'python')][string]$Runtime = 'uvx'
    )
    $mcpPath = Join-Path -Path $Root -ChildPath '.mcp.json'
    $serverSpec = if ($Runtime -eq 'uvx') {
        [ordered]@{
            command = 'uvx'
            args    = @('mcp-for-blender')
            env     = [ordered]@{
                BLENDER_MCP_SAFE_MODE = '1'
            }
        }
    } else {
        [ordered]@{
            command = $Runtime
            args    = @('-m', 'blender_mcp')
            env     = [ordered]@{
                BLENDER_MCP_SAFE_MODE = '1'
            }
        }
    }

    $cfg = [ordered]@{
        mcpServers = [ordered]@{
            blender = $serverSpec
        }
    }
    Write-JsonFile -Path $mcpPath -Data $cfg
    return $mcpPath
}

# =====================================================================
# MAIN ORCHESTRATION
# =====================================================================
$version = Get-StudioVersion -RepoRoot $WorkspaceDir
$userName = Resolve-FriendlyUserName -NonInteractive:$NonInteractive
Show-StudioBanner -UserName $userName -Version $version

if ($DryRun) {
    Write-Host '  MODE: DRY RUN (read-only - ZERO installs, ZERO file or system changes)' -ForegroundColor Magenta
    Write-Host ''
}

Write-StudioProgress -Percent 10 -Activity 'Scanning hardware & tier'
$hardware = Get-HardwareSnapshot
$tier = Get-StudioTier -Hardware $hardware
Write-StudioProgress -Percent 20 -Activity 'Hardware scan complete' -Detail "Tier $($tier.level) ($($tier.label))"
Write-Host ''
Show-HardwareCard -Hardware $hardware -TierInfo $tier

$selectedTracks = Select-StudioTracks -Track $Track -NonInteractive:$NonInteractive
$tracksLower = @($selectedTracks | ForEach-Object { $_.ToLowerInvariant() })
$wantsHyperFrames = ($tracksLower -contains 'motion-graphics') -or ($tracksLower -contains 'full-studio')
$wantsKaggle = ($tracksLower -contains 'hybrid-photoreal')

Write-StudioProgress -Percent 30 -Activity 'Running doctor diagnostics'
$doctorScript = Join-Path -Path $PSScriptRoot -ChildPath 'doctor.ps1'
$doctorReport = $null
if (Test-Path -LiteralPath $doctorScript) {
    try {
        $docOut = (& $doctorScript -Json -WorkspaceDir $WorkspaceDir | Out-String)
        if (-not [string]::IsNullOrWhiteSpace($docOut)) {
            $doctorReport = $docOut | ConvertFrom-Json
        }
    } catch {
        $doctorReport = $null
    }
}
if ($null -ne $doctorReport) {
    $sum = $doctorReport.summary
    Write-StudioProgress -Percent 40 -Activity 'Doctor complete' -Detail "$($sum.pass) PASS | $($sum.warn) WARN | $($sum.fail) FAIL"
} else {
    Write-StudioProgress -Percent 40 -Activity 'Doctor check finished'
}

Write-StudioProgress -Percent 45 -Activity 'Auditing live tool versions'
$audit = Invoke-StudioVersionAudit `
    -TierLevel $tier.level `
    -SelectedTracks $selectedTracks `
    -NonInteractive:$NonInteractive `
    -SkipOptional:$SkipOptional

$plan = $audit.plan
$issues = New-Object System.Collections.Generic.List[object]

# Surface critical doctor security failures (e.g. port 9876 exposed off localhost)
if ($null -ne $doctorReport) {
    foreach ($chk in @($doctorReport.checks)) {
        if ($chk.status -eq 'FAIL' -and $chk.name -eq 'Port 9876') {
            Add-SetupIssue -Issues $issues -Title $chk.message -Fix $chk.fix
        }
    }
}

if ($DryRun) {
    Write-Host ''
    Write-StudioProgress -Percent 60 -Activity 'Planning WinGet packages' -Detail 'Git.Git, OpenJS.NodeJS.LTS, astral-sh.uv, Gyan.FFmpeg'
    Write-StudioProgress -Percent 70 -Activity 'Planning Blender 5.2 LTS' -Detail (Get-SafeProp -Object $plan -Name 'blender' -Default 'skip')
    Write-StudioProgress -Percent 80 -Activity 'Planning MCP bridge' -Detail 'uvx mcp-for-blender (auto-fallback: py -m blender_mcp)'
    Write-StudioProgress -Percent 90 -Activity 'Planning profile & caps probe' -Detail '.mcp.json, blender-caps.json, machine-profile.json'
    Write-StudioProgress -Percent 100 -Activity 'Dry run plan ready'
    Write-Host ''
    Write-Host '  PLANNED ACTIONS (NO CHANGES MADE):' -ForegroundColor Magenta
    $wingetMap = [ordered]@{
        'git'    = 'Git.Git'
        'node'   = 'OpenJS.NodeJS.LTS'
        'uv'     = 'astral-sh.uv'
        'ffmpeg' = 'Gyan.FFmpeg'
    }
    foreach ($k in $wingetMap.Keys) {
        $action = [string](Get-SafeProp -Object $plan -Name $k -Default 'skip')
        if ($action -ne 'skip') {
            Write-Host ("    * Would install/update {0} via winget ({1})" -f $k, $wingetMap[$k])
        } else {
            Write-Host ("    * Would keep/skip {0}" -f $k) -ForegroundColor DarkGray
        }
    }
    $blenderAction = [string](Get-SafeProp -Object $plan -Name 'blender' -Default 'skip')
    if ($blenderAction -eq 'install-5.2-lts') {
        Write-Host '    * Would check WinGet for Blender 5.2.* LTS; fallback to official blender-5.2.*-windows-x64.msi'
    } elseif ($blenderAction -eq 'install-latest-side-by-side') {
        Write-Host '    * Would install latest Blender side-by-side (never replacing 5.2 LTS)'
    } else {
        Write-Host '    * Would keep/skip Blender' -ForegroundColor DarkGray
    }
    Write-Host '    * Would configure mcp-for-blender via uvx (auto-fallback to signed Python on OS error 4551)'
    if ($wantsHyperFrames) {
        Write-Host '    * Would verify Node >= 22 + FFmpeg and run: npx --yes hyperframes skills update'
    }
    if ($wantsKaggle -and -not $SkipOptional) {
        Write-Host '    * Would check/install optional Kaggle CLI for Track 4 free T4x2 offloads'
    }
    Write-Host '    * Would write .mcp.json (UTF-8 no BOM, BLENDER_MCP_SAFE_MODE=1)'
    Write-Host '    * Would run scripts/verify_api.py -> .claude/blender-caps.json (if Blender found)'
    Write-Host '    * Would write .claude/machine-profile.json (UTF-8 no BOM)'
    Write-Host ''
    Write-Host '  DRY RUN COMPLETE: 0 installs executed, 0 files created or modified.' -ForegroundColor Green
    exit 0
}

# =====================================================================
# REAL SETUP (STATEFUL & RESUMABLE)
# =====================================================================
$statePath = Get-SetupStatePath -Root $WorkspaceDir
if ($ResetState -and (Test-Path -LiteralPath $statePath)) {
    Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
}
$state = Load-SetupState -StatePath $statePath
$completed = $state.completedSteps
$mcpRuntime = [string]$state.mcpRuntime

# 1. Core WinGet tools
$wingetTargets = @(
    @{ key = 'git';    id = 'Git.Git';           label = 'Git';            required = $true },
    @{ key = 'uv';     id = 'astral-sh.uv';      label = 'uv / uvx';       required = $false },
    @{ key = 'node';   id = 'OpenJS.NodeJS.LTS'; label = 'Node.js LTS';    required = $wantsHyperFrames },
    @{ key = 'ffmpeg'; id = 'Gyan.FFmpeg';       label = 'FFmpeg';         required = $wantsHyperFrames }
)

$pct = 50
foreach ($wt in $wingetTargets) {
    $pct += 5
    $action = [string](Get-SafeProp -Object $plan -Name $wt.key -Default 'skip')
    if ($action -eq 'skip' -or $completed.Contains("winget-$($wt.key)")) {
        Write-StudioProgress -Percent $pct -Activity "Skipping $($wt.label)" -Detail 'already satisfied or skipped'
        continue
    }
    Write-StudioProgress -Percent $pct -Activity "Installing $($wt.label)" -Detail $wt.id
    $res = Invoke-WinGetInstall -PackageId $wt.id -DisplayName $wt.label
    if ($res.ok) {
        if (-not $completed.Contains("winget-$($wt.key)")) { [void]$completed.Add("winget-$($wt.key)") }
        Save-SetupState -StatePath $statePath -State $state
    } else {
        if ($wt.required -or -not $SkipOptional) {
            Add-SetupIssue -Issues $issues -Title $res.message -Fix $res.fix
        }
    }
}

# 2. Blender 5.2 LTS (or side-by-side latest)
$blenderAction = [string](Get-SafeProp -Object $plan -Name 'blender' -Default 'skip')
if ($blenderAction -eq 'install-5.2-lts' -and -not $completed.Contains('blender-install')) {
    Write-StudioProgress -Percent 75 -Activity 'Installing Blender 5.2 LTS'
    $bRes = Install-Blender52Lts
    if ($bRes.ok) {
        [void]$completed.Add('blender-install')
        Save-SetupState -StatePath $statePath -State $state
    } else {
        Add-SetupIssue -Issues $issues -Title $bRes.message -Fix $bRes.fix
    }
} elseif ($blenderAction -eq 'install-latest-side-by-side' -and -not $completed.Contains('blender-install')) {
    Write-StudioProgress -Percent 75 -Activity 'Installing latest Blender side-by-side'
    $bRes = Invoke-WinGetInstall -PackageId 'BlenderFoundation.Blender' -DisplayName 'Blender (Latest)'
    if ($bRes.ok) {
        [void]$completed.Add('blender-install')
        Save-SetupState -StatePath $statePath -State $state
    } else {
        Add-SetupIssue -Issues $issues -Title $bRes.message -Fix $bRes.fix
    }
}

# 3. MCP for Blender (uvx with signed Python fallback)
Write-StudioProgress -Percent 82 -Activity 'Configuring mcp-for-blender'
$mcpAction = [string](Get-SafeProp -Object $plan -Name 'mcp-for-blender' -Default 'update')
if ($mcpAction -ne 'skip' -and -not $completed.Contains('mcp-install')) {
    $mRes = Install-McpForBlender
    $mcpRuntime = [string]$mRes.runtime
    $state.mcpRuntime = $mcpRuntime
    if ($mRes.ok) {
        [void]$completed.Add('mcp-install')
        Save-SetupState -StatePath $statePath -State $state
    } else {
        Add-SetupIssue -Issues $issues -Title $mRes.message -Fix $mRes.fix
    }
}

# 4. HyperFrames (Track 1 / Track 5)
if ($wantsHyperFrames) {
    Write-StudioProgress -Percent 88 -Activity 'Checking HyperFrames skills'
    $nodeVer = Get-LocalCommandVersion -CommandName 'node' -VersionArgs '--version'
    $nodeMajor = 0
    if (-not [string]::IsNullOrWhiteSpace($nodeVer)) {
        [void][int]::TryParse(($nodeVer -split '\.')[0], [ref]$nodeMajor)
    }
    $ffCmd = Get-Command -Name 'ffmpeg' -ErrorAction SilentlyContinue
    $npxCmd = Get-Command -Name 'npx' -ErrorAction SilentlyContinue
    if ($nodeMajor -ge 22 -and $null -ne $ffCmd -and $null -ne $npxCmd) {
        $hfRes = Invoke-ExternalWithTimeout -FilePath $npxCmd.Source -Arguments '--yes hyperframes skills update' -TimeoutSeconds 90 -WorkingDirectory $WorkspaceDir
        if ($hfRes.ExitCode -ne 0) {
            Add-SetupIssue -Issues $issues `
                -Title "HyperFrames skills update exited with code $($hfRes.ExitCode)." `
                -Fix 'Run manually: npx --yes hyperframes skills update'
        }
    } else {
        Add-SetupIssue -Issues $issues `
            -Title 'HyperFrames requires Node.js >= 22 (with npx) and FFmpeg.' `
            -Fix 'Run: winget install --id OpenJS.NodeJS.LTS --exact; winget install --id Gyan.FFmpeg --exact'
    }
}

# 5. Write .mcp.json (UTF-8 no BOM, BLENDER_MCP_SAFE_MODE=1)
Write-StudioProgress -Percent 92 -Activity 'Writing .mcp.json' -Detail "runtime: $mcpRuntime"
[void](Write-StudioMcpConfig -Root $WorkspaceDir -Runtime $mcpRuntime)

# 6. Run scripts/verify_api.py if Blender installed
Write-StudioProgress -Percent 95 -Activity 'Probing Blender API capabilities'
$blenderExe = Find-BlenderExeForSetup
$verifyPy = Join-Path -Path $PSScriptRoot -ChildPath 'verify_api.py'
$capsOut = Join-Path -Path (Join-Path -Path $WorkspaceDir -ChildPath '.claude') -ChildPath 'blender-caps.json'
if (-not [string]::IsNullOrWhiteSpace($blenderExe) -and (Test-Path -LiteralPath $verifyPy)) {
    $vArgs = "--background --factory-startup --python `"$verifyPy`" -- `"$capsOut`""
    $vRes = Invoke-ExternalWithTimeout -FilePath $blenderExe -Arguments $vArgs -TimeoutSeconds 45
    if ($vRes.ExitCode -ne 0) {
        Add-SetupIssue -Issues $issues `
            -Title "Blender capability probe (verify_api.py) exited with code $($vRes.ExitCode)." `
            -Fix "Run manually: `"$blenderExe`" --background --factory-startup --python scripts/verify_api.py -- .claude/blender-caps.json"
    }
}

# 7. Save .claude/machine-profile.json
Write-StudioProgress -Percent 98 -Activity 'Saving machine-profile.json'
$toolVersions = [ordered]@{}
foreach ($r in @($audit.rows)) {
    $toolVersions[$r.id] = [ordered]@{
        installed   = $r.installed
        latest      = $r.latest
        recommended = $r.recommended
        status      = $r.status
    }
}
$profile = New-MachineProfileObject `
    -WorkspaceDir $WorkspaceDir `
    -UserName $userName `
    -Hardware $hardware `
    -Tier $tier `
    -SelectedTracks $selectedTracks `
    -ToolVersions $toolVersions `
    -McpRuntime $mcpRuntime
[void](Save-MachineProfile -WorkspaceDir $WorkspaceDir -Profile $profile)

# 8. Smoke tests on required tools (NO fake ALL READY)
$requiredSmoke = @('git')
if ($wantsHyperFrames) { $requiredSmoke += @('node', 'ffmpeg') }
foreach ($req in $requiredSmoke) {
    if ($null -eq (Get-Command -Name $req -ErrorAction SilentlyContinue)) {
        Add-SetupIssue -Issues $issues `
            -Title "Required tool '$req' is still not available on PATH." `
            -Fix "Restart your terminal (or install $req via WinGet) and rerun .\scripts\setup.ps1."
    }
}
if ([string]::IsNullOrWhiteSpace((Find-BlenderExeForSetup))) {
    Add-SetupIssue -Issues $issues `
        -Title 'Blender is not installed or not detected.' `
        -Fix 'Install Blender 5.2 LTS from https://www.blender.org/download/lts/ and rerun .\scripts\setup.ps1.'
}
if ($mcpRuntime -eq 'uvx') {
    if ($null -eq (Get-Command -Name 'uvx' -ErrorAction SilentlyContinue)) {
        Add-SetupIssue -Issues $issues `
            -Title 'MCP runtime uvx is not available on PATH.' `
            -Fix 'Restart your terminal, or rerun .\scripts\setup.ps1 after installing uv or Python 3.12+.'
    }
} else {
    if ($null -eq (Get-Command -Name $mcpRuntime -ErrorAction SilentlyContinue)) {
        Add-SetupIssue -Issues $issues `
            -Title "MCP fallback runtime '$mcpRuntime' is not available on PATH." `
            -Fix 'Install Python 3.12+ and rerun .\scripts\setup.ps1.'
    }
}

Write-StudioProgress -Percent 100 -Activity 'Setup finished'

$kept = @($audit.keptVersions + $audit.skippedVersions)
if ($issues.Count -eq 0) {
    Show-ReadyScreen -Profile $profile -KeptVersions $kept
    exit 0
} else {
    Show-ActionNeededScreen -Profile $profile -Issues @($issues.ToArray())
    exit 2
}

