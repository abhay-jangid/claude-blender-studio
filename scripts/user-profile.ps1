#Requires -Version 5.1
<#
.SYNOPSIS
    Resolves user identity, inspects hardware read-only, assigns Studio Tier 1-4,
    selects tracks, and writes .claude/machine-profile.json (UTF-8 no BOM).
.DESCRIPTION
    Can be dot-sourced by setup.ps1/doctor.ps1 or run standalone.
#>
[CmdletBinding()]
param(
    [switch]$NonInteractive,
    [string]$Track = '',
    [string]$WorkspaceDir = '',
    [switch]$NoSave
)

Set-StrictMode -Version Latest

. (Join-Path -Path $PSScriptRoot -ChildPath 'ui-helpers.ps1')

function Resolve-FriendlyUserName {
    param(
        [switch]$NonInteractive
    )
    $candidate = ''

    # 1. Local Windows account FullName
    try {
        $localUser = Get-LocalUser -Name $env:USERNAME -ErrorAction Stop
        if ($null -ne $localUser -and -not [string]::IsNullOrWhiteSpace($localUser.FullName)) {
            $full = $localUser.FullName.Trim()
            if ($full -match '\(([^)]+)\)') {
                $candidate = $Matches[1].Trim()
            } else {
                $candidate = $full
            }
        }
    } catch {
        # Domain-joined or restricted environments may not support Get-LocalUser
    }

    # 2. Global git user.name
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        $gitCmd = Get-Command -Name 'git' -ErrorAction SilentlyContinue
        if ($null -ne $gitCmd) {
            $res = Invoke-ExternalWithTimeout -FilePath $gitCmd.Source -Arguments 'config --global user.name' -TimeoutSeconds 4
            if ($res.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($res.StdOut)) {
                $candidate = $res.StdOut.Trim()
            }
        }
    }

    # 3. Environment username fallback
    if ([string]::IsNullOrWhiteSpace($candidate) -and -not [string]::IsNullOrWhiteSpace($env:USERNAME)) {
        $candidate = $env:USERNAME.Trim()
    }
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        $candidate = 'Creator'
    }

    # 4. Single interactive confirm prompt (skipped when -NonInteractive)
    if (-not $NonInteractive -and (Test-StudioInteractive)) {
        try {
            $answer = Read-Host "Press Enter to use '$candidate' as your director name (or type your preferred name)"
            if (-not [string]::IsNullOrWhiteSpace($answer)) {
                $candidate = $answer.Trim()
            }
        } catch {
            # Keep resolved candidate if stdin unavailable
        }
    }

    return $candidate
}

function Get-HardwareSnapshot {
    $cpuName = 'Unknown CPU'
    $cpuCores = 0
    $cpuLogical = 0
    $ramTotalGb = 0.0
    $ramFreeGb = 0.0
    $gpuName = 'Unknown GPU'
    $vramGb = 0.0
    $gpuSource = 'unknown'
    $isRtx = $false
    $isIntegrated = $false
    $vramNote = ''
    $pagefileAllocatedMb = 0
    $pagefileCurrentMb = 0
    $disks = @()
    $warnings = @()
    $appControlEvents = @()
    $appControlNote = ''

    # CPU
    try {
        $cpus = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop)
        if ($cpus.Count -gt 0) {
            $cpuName = ([string]$cpus[0].Name).Trim()
            $cpuCores = [int](($cpus | Measure-Object -Property NumberOfCores -Sum).Sum)
            $cpuLogical = [int](($cpus | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum)
        }
    } catch {
        $warnings += "Could not query CPU via CIM: $($_.Exception.Message)"
    }

    # RAM
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        if ($null -ne $os) {
            $ramTotalGb = [Math]::Round(([double]$os.TotalVisibleMemorySize / 1048576.0), 1)
            $ramFreeGb = [Math]::Round(([double]$os.FreePhysicalMemory / 1048576.0), 1)
        }
    } catch {
        $warnings += "Could not query RAM via CIM: $($_.Exception.Message)"
    }

    # GPU: nvidia-smi first (accurate VRAM beyond 4 GB WMI cap)
    $smiCmd = Get-Command -Name 'nvidia-smi' -ErrorAction SilentlyContinue
    if ($null -ne $smiCmd) {
        $smi = Invoke-ExternalWithTimeout -FilePath $smiCmd.Source -Arguments '--query-gpu=name,memory.total --format=csv,noheader,nounits' -TimeoutSeconds 5
        if ($smi.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($smi.StdOut)) {
            $bestVramMb = -1.0
            $bestName = ''
            $lines = $smi.StdOut -split "`r?`n"
            foreach ($line in $lines) {
                $trimmed = $line.Trim()
                if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
                $parts = $trimmed -split ','
                if ($parts.Count -ge 2) {
                    $name = $parts[0].Trim()
                    $mb = 0.0
                    if ([double]::TryParse($parts[1].Trim(), [ref]$mb)) {
                        if ($mb -gt $bestVramMb) {
                            $bestVramMb = $mb
                            $bestName = $name
                        }
                    }
                }
            }
            if ($bestVramMb -ge 0 -and -not [string]::IsNullOrWhiteSpace($bestName)) {
                $gpuName = $bestName
                $vramGb = [Math]::Round(($bestVramMb / 1024.0), 1)
                $gpuSource = 'nvidia-smi'
            }
        }
    }

    # GPU fallback: Win32_VideoController
    if ($gpuSource -eq 'unknown') {
        try {
            $gpus = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop)
            $bestScore = -1.0
            foreach ($g in $gpus) {
                $name = ([string](Get-SafeProp -Object $g -Name 'Name' -Default '')).Trim()
                if ([string]::IsNullOrWhiteSpace($name)) { continue }
                $adapterRam = Get-SafeProp -Object $g -Name 'AdapterRAM' -Default 0
                $gb = 0.0
                if ($null -ne $adapterRam -and [double]$adapterRam -gt 0) {
                    $gb = [Math]::Round(([double]$adapterRam / 1073741824.0), 1)
                }
                $score = $gb
                if ($name -match 'RTX|GTX|Radeon RX|Arc A|Arc B') { $score += 100.0 }
                if ($name -match 'Microsoft Basic') { $score -= 50.0 }
                if ($score -gt $bestScore) {
                    $bestScore = $score
                    $gpuName = $name
                    $vramGb = $gb
                    $gpuSource = 'Win32_VideoController'
                }
            }
            if ($gpuSource -eq 'Win32_VideoController' -and $vramGb -ge 3.9 -and $vramGb -le 4.1) {
                $vramNote = 'Win32_VideoController caps reported AdapterRAM at ~4 GB; dedicated GPUs may have more VRAM.'
            }
        } catch {
            $warnings += "Could not query GPU via CIM: $($_.Exception.Message)"
        }
    }

    if ($gpuName -match '\bRTX\b') {
        $isRtx = $true
    }
    if (-not $isRtx -and ($gpuName -match 'Intel.*(UHD|Iris|HD Graphics)|AMD.*(Radeon\(TM\) Graphics|Vega|680M|780M|890M)|Microsoft Basic|Virtual|Remote')) {
        $isIntegrated = $true
    }

    # Pagefile
    try {
        $pfs = @(Get-CimInstance -ClassName Win32_PageFileUsage -ErrorAction Stop)
        if ($pfs.Count -gt 0) {
            $pagefileAllocatedMb = [int](($pfs | Measure-Object -Property AllocatedBaseSize -Sum).Sum)
            $pagefileCurrentMb = [int](($pfs | Measure-Object -Property CurrentUsage -Sum).Sum)
        }
        if ($pagefileAllocatedMb -lt 4096) {
            $warnings += "Pagefile is ${pagefileAllocatedMb} MB (< 4096 MB). Blender renders/physics can crash on out-of-memory; raise it manually via Win+R -> sysdm.cpl -> Advanced -> Performance Settings -> Virtual memory."
        }
    } catch {
        $warnings += "Could not query pagefile usage: $($_.Exception.Message)"
    }

    # Disks (use $env:SystemDrive dynamically - no hardcoded drive letter)
    $systemDrive = if (-not [string]::IsNullOrWhiteSpace($env:SystemDrive)) { $env:SystemDrive.TrimEnd('\').ToUpperInvariant() } else { '' }
    try {
        $logicalDisks = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop)
        foreach ($ld in $logicalDisks) {
            $devId = ([string]$ld.DeviceID).TrimEnd('\')
            $freeGb = 0.0
            $totalGb = 0.0
            if ($null -ne $ld.FreeSpace) { $freeGb = [Math]::Round(([double]$ld.FreeSpace / 1073741824.0), 1) }
            if ($null -ne $ld.Size) { $totalGb = [Math]::Round(([double]$ld.Size / 1073741824.0), 1) }
            $disks += [PSCustomObject]@{
                drive   = $devId
                freeGb  = $freeGb
                totalGb = $totalGb
            }
            if (-not [string]::IsNullOrWhiteSpace($systemDrive) -and $devId.ToUpperInvariant() -eq $systemDrive -and $freeGb -lt 15.0) {
                $warnings += "System drive $devId has only ${freeGb} GB free (< 15 GB recommended for Blender, caches, and temp renders)."
            }
        }
    } catch {
        $warnings += "Could not query fixed disks: $($_.Exception.Message)"
    }

    # App Control / Code Integrity Event IDs 3076, 3077, 3089, 3091, 3092 (read-only)
    try {
        $since = (Get-Date).AddDays(-7)
        $events = @(Get-WinEvent -FilterHashtable @{
                LogName   = 'Microsoft-Windows-CodeIntegrity/Operational'
                Id        = @(3076, 3077, 3089, 3091, 3092)
                StartTime = $since
            } -MaxEvents 20 -ErrorAction Stop)
        foreach ($ev in $events) {
            $msg = ([string]$ev.Message) -replace '\s+', ' '
            if ($msg.Length -gt 220) {
                $msg = $msg.Substring(0, 220) + '...'
            }
            $appControlEvents += [PSCustomObject]@{
                id      = [int]$ev.Id
                timeUtc = $ev.TimeCreated.ToUniversalTime().ToString('o')
                summary = $msg.Trim()
            }
        }
    } catch {
        $appControlNote = 'CodeIntegrity operational log unavailable or empty (non-fatal).'
    }

    return [PSCustomObject]@{
        cpuName             = $cpuName
        cpuCores            = $cpuCores
        cpuLogical          = $cpuLogical
        ramTotalGb          = $ramTotalGb
        ramFreeGb           = $ramFreeGb
        gpuName             = $gpuName
        vramGb              = $vramGb
        gpuSource           = $gpuSource
        isRtx               = $isRtx
        isIntegrated        = $isIntegrated
        vramNote            = $vramNote
        pagefileAllocatedMb = $pagefileAllocatedMb
        pagefileCurrentMb   = $pagefileCurrentMb
        disks               = $disks
        warnings            = $warnings
        appControlEvents    = $appControlEvents
        appControlNote      = $appControlNote
    }
}

function Get-StudioTier {
    param(
        [Parameter(Mandatory = $true)]$Hardware
    )
    $cores = [int](Get-SafeProp -Object $Hardware -Name 'cpuCores' -Default 0)
    $ramGb = [double](Get-SafeProp -Object $Hardware -Name 'ramTotalGb' -Default 0)
    $vramGb = [double](Get-SafeProp -Object $Hardware -Name 'vramGb' -Default 0)
    $isRtx = [bool](Get-SafeProp -Object $Hardware -Name 'isRtx' -Default $false)
    $isIntegrated = [bool](Get-SafeProp -Object $Hardware -Name 'isIntegrated' -Default $false)

    $level = 1
    $label = 'Lightweight'
    $defaults = $null
    $canMake = @()
    $notRecommended = @()

    # Check highest tier down; tolerate minor OS-reserved RAM margin (e.g. 15.0 GB for "16 GB")
    if ($cores -ge 8 -and $ramGb -ge 31.0 -and $isRtx -and $vramGb -ge 12.0) {
        $level = 4
        $label = 'Studio Workstation'
        $defaults = [PSCustomObject]@{
            fps          = 24
            resolution   = '1080p / 4K'
            draftRes     = '1080p'
            textures     = '2K-4K PBR'
            renderEngine = 'Cycles OptiX'
            physics      = 'Full simulation'
        }
        $canMake = @(
            '1080p and 4K feature-quality Cycles OptiX renders',
            'Dense PBR hard-surface CGI, fluid/cloth sims, and crowd scenes',
            'HyperFrames motion graphics + fast Blender VSE/FFmpeg finishing'
        )
        $notRecommended = @(
            'Unbounded 8K texture packs without scene memory budgeting',
            'Multi-hour local video-diffusion training (use free Kaggle T4x2 for Track 4)'
        )
    } elseif ($cores -ge 6 -and $ramGb -ge 15.0 -and $isRtx -and $vramGb -ge 6.0 -and $vramGb -lt 12.0) {
        $level = 3
        $label = 'RTX Creator'
        $defaults = [PSCustomObject]@{
            fps          = 24
            resolution   = '1080p'
            draftRes     = '720p'
            textures     = '2K-4K hero PBR'
            renderEngine = 'EEVEE / Cycles OptiX'
            physics      = 'Standard baked'
        }
        $canMake = @(
            '1080p EEVEE shorts and Cycles OptiX hero shots',
            'Hard-surface CGI with 2K-4K hero PBR textures',
            'HyperFrames motion graphics and low-poly animated movies'
        )
        $notRecommended = @(
            'Heavy 4K Cycles sequences with dense volumetrics locally',
            'Simultaneous 4K textures on dozens of background props'
        )
    } elseif (-not $isIntegrated -and $cores -ge 4 -and $ramGb -ge 15.0 -and $vramGb -ge 3.5) {
        $level = 2
        $label = 'Mid-Range Creator'
        $defaults = [PSCustomObject]@{
            fps          = 24
            resolution   = '720p draft / 1080p final'
            draftRes     = '720p'
            textures     = '1K-2K PBR'
            renderEngine = 'EEVEE'
            physics      = 'Proxy physics'
        }
        $canMake = @(
            '720p drafts and 1080p final EEVEE low-poly movies',
            'Clean hard-surface shots with 1K-2K PBR and proxy rigid bodies',
            'HyperFrames motion graphics + FFmpeg compilation'
        )
        $notRecommended = @(
            'Heavy Cycles CPU/non-RTX animation sequences locally',
            '4K texture libraries and high-res fluid/smoke simulations'
        )
    } else {
        $level = 1
        $label = 'Lightweight'
        $defaults = [PSCustomObject]@{
            fps          = 24
            resolution   = '720p draft'
            draftRes     = '720p'
            textures     = '1K textures'
            renderEngine = 'EEVEE'
            physics      = 'Minimal / baked'
        }
        $canMake = @(
            'HyperFrames motion graphics and kinetic typography',
            'Stylized low-poly scenes and short 720p EEVEE drafts',
            'Lightweight rig blocking + hybrid cloud offloads on free Kaggle T4x2'
        )
        $notRecommended = @(
            'Local Cycles path-traced animations or dense particle/fluid sims',
            '2K-4K PBR scenes or 1080p+ long-form Blender renders',
            'Running Blender 5.3 experimental builds alongside low RAM/disk'
        )
    }

    return [PSCustomObject]@{
        level          = $level
        label          = $label
        defaults       = $defaults
        canMake        = $canMake
        notRecommended = $notRecommended
    }
}

function Get-TrackCatalog {
    return @(
        [PSCustomObject]@{ id = '1'; slug = 'motion-graphics';  label = 'HyperFrames + FFmpeg' },
        [PSCustomObject]@{ id = '2'; slug = 'low-poly-movie';   label = 'Blender 5.2 LTS + Rig/Physics/Foley' },
        [PSCustomObject]@{ id = '3'; slug = 'hard-surface-cgi'; label = 'Blender 5.2 LTS + PBR/Rigid Body' },
        [PSCustomObject]@{ id = '4'; slug = 'hybrid-photoreal'; label = 'Blender 5.2 LTS + free Kaggle T4x2 LTX-2.5/Wan 2.2' },
        [PSCustomObject]@{ id = '5'; slug = 'full-studio';      label = 'All Tier-matched tools' }
    )
}

function Select-StudioTracks {
    param(
        [string]$Track = '',
        [switch]$NonInteractive
    )
    $catalog = Get-TrackCatalog
    $byId = @{}
    $bySlug = @{}
    foreach ($t in $catalog) {
        $byId[$t.id] = $t.slug
        $bySlug[$t.slug] = $t.slug
    }

    $rawInput = $Track
    if ([string]::IsNullOrWhiteSpace($rawInput)) {
        if ($NonInteractive -or -not (Test-StudioInteractive)) {
            $rawInput = '5'
        } else {
            Write-Host '  Select studio track(s) (single or comma-separated, e.g. 1,2):' -ForegroundColor Cyan
            foreach ($t in $catalog) {
                Write-Host ("    [{0}] {1,-17} ({2})" -f $t.id, $t.slug, $t.label)
            }
            $rawInput = Read-Host '  Tracks [default: 5]'
            if ([string]::IsNullOrWhiteSpace($rawInput)) {
                $rawInput = '5'
            }
        }
    }

    $selected = New-Object System.Collections.Generic.List[string]
    foreach ($token in ($rawInput -split ',')) {
        $clean = $token.Trim().ToLowerInvariant()
        if ([string]::IsNullOrWhiteSpace($clean)) { continue }
        $slug = $null
        if ($byId.ContainsKey($clean)) {
            $slug = $byId[$clean]
        } elseif ($bySlug.ContainsKey($clean)) {
            $slug = $bySlug[$clean]
        }
        if ($null -ne $slug -and -not $selected.Contains($slug)) {
            [void]$selected.Add($slug)
        }
    }

    if ($selected.Count -eq 0) {
        [void]$selected.Add('full-studio')
    }
    return @($selected.ToArray())
}

function Get-ActiveStudioSkills {
    param(
        [Parameter(Mandatory = $true)][string]$WorkspaceDir,
        [AllowEmptyCollection()][string[]]$SelectedTracks = @('full-studio')
    )
    $allCanonical = @(
        'studio-setup',
        'cinema-director',
        'world-and-lookdev',
        'rig-and-motion',
        'physics-and-vfx',
        'foley-and-sound',
        'cloud-render',
        'quality-gate'
    )
    $tracksLower = @($SelectedTracks | ForEach-Object { ([string]$_).ToLowerInvariant() })

    # Map selected tracks to the exact 7 studio skill names
    $wanted = New-Object System.Collections.Generic.List[string]
    [void]$wanted.Add('studio-setup')
    [void]$wanted.Add('cinema-director')
    if ($tracksLower -contains 'full-studio' -or $tracksLower.Count -eq 0) {
        foreach ($s in $allCanonical) {
            if (-not $wanted.Contains($s)) { [void]$wanted.Add($s) }
        }
    } else {
        if ($tracksLower -contains 'motion-graphics') {
            foreach ($s in @('world-and-lookdev', 'foley-and-sound')) {
                if (-not $wanted.Contains($s)) { [void]$wanted.Add($s) }
            }
        }
        if ($tracksLower -contains 'low-poly-movie') {
            foreach ($s in @('world-and-lookdev', 'rig-and-motion', 'physics-and-vfx', 'foley-and-sound')) {
                if (-not $wanted.Contains($s)) { [void]$wanted.Add($s) }
            }
        }
        if ($tracksLower -contains 'hard-surface-cgi') {
            foreach ($s in @('world-and-lookdev', 'physics-and-vfx', 'foley-and-sound')) {
                if (-not $wanted.Contains($s)) { [void]$wanted.Add($s) }
            }
        }
        if ($tracksLower -contains 'hybrid-photoreal') {
            foreach ($s in @('world-and-lookdev', 'rig-and-motion', 'physics-and-vfx', 'foley-and-sound', 'cloud-render')) {
                if (-not $wanted.Contains($s)) { [void]$wanted.Add($s) }
            }
        }
    }
    if (-not $wanted.Contains('quality-gate')) { [void]$wanted.Add('quality-gate') }

    # Filter to skills actually installed in .claude/skills/*/SKILL.md (preserve canonical order)
    $skillsDir = Join-Path -Path (Join-Path -Path $WorkspaceDir -ChildPath '.claude') -ChildPath 'skills'
    $installed = @()
    if (Test-Path -LiteralPath $skillsDir) {
        $skillFiles = @(Get-ChildItem -LiteralPath $skillsDir -Recurse -Filter 'SKILL.md' -File -ErrorAction SilentlyContinue)
        foreach ($sf in $skillFiles) {
            $parentName = Split-Path -Leaf (Split-Path -Parent $sf.FullName)
            if (-not [string]::IsNullOrWhiteSpace($parentName) -and ($installed -notcontains $parentName)) {
                $installed += $parentName
            }
        }
    }

    $result = @()
    foreach ($name in $allCanonical) {
        if ($wanted.Contains($name) -and ($installed -contains $name)) {
            $result += $name
        }
    }
    return $result
}

function Save-MachineProfile {
    param(
        [Parameter(Mandatory = $true)][string]$WorkspaceDir,
        [Parameter(Mandatory = $true)]$Profile
    )
    $claudeDir = Join-Path -Path $WorkspaceDir -ChildPath '.claude'
    $outPath = Join-Path -Path $claudeDir -ChildPath 'machine-profile.json'
    Write-JsonFile -Path $outPath -Data $Profile
    return $outPath
}

function New-MachineProfileObject {
    param(
        [Parameter(Mandatory = $true)][string]$WorkspaceDir,
        [Parameter(Mandatory = $true)][string]$UserName,
        [Parameter(Mandatory = $true)]$Hardware,
        [Parameter(Mandatory = $true)]$Tier,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][string[]]$SelectedTracks,
        [AllowEmptyCollection()][string[]]$ActiveSkills = @(),
        $ToolVersions = $null,
        [string]$McpRuntime = 'uvx'
    )
    $meta = Get-StudioMeta
    $packVersion = Get-StudioVersion -RepoRoot $WorkspaceDir
    if ($null -eq $ToolVersions) {
        $ToolVersions = [ordered]@{}
    }
    if (@($ActiveSkills).Count -eq 0) {
        $ActiveSkills = @(Get-ActiveStudioSkills -WorkspaceDir $WorkspaceDir -SelectedTracks $SelectedTracks)
    }

    return [PSCustomObject]@{
        schemaVersion  = 1
        packVersion    = $packVersion
        creatorCredit  = $meta.CreatorCredit
        repoUrl        = $meta.RepoUrl
        generatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
        userName       = $UserName
        workspaceDir   = $WorkspaceDir
        hardware       = $Hardware
        tier           = $Tier
        selectedTracks = @($SelectedTracks)
        activeSkills   = @($ActiveSkills)
        toolVersions   = $ToolVersions
        mcpRuntime     = $McpRuntime
    }
}

# Run standalone only when invoked directly (not dot-sourced)
if ($MyInvocation.InvocationName -ne '.') {
    $resolvedWorkspace = if (-not [string]::IsNullOrWhiteSpace($WorkspaceDir)) {
        [System.IO.Path]::GetFullPath($WorkspaceDir)
    } else {
        Split-Path -Parent $PSScriptRoot
    }
    $version = Get-StudioVersion -RepoRoot $resolvedWorkspace
    $userName = Resolve-FriendlyUserName -NonInteractive:$NonInteractive
    Show-StudioBanner -UserName $userName -Version $version
    $hardware = Get-HardwareSnapshot
    $tier = Get-StudioTier -Hardware $hardware
    Show-HardwareCard -Hardware $hardware -TierInfo $tier
    $tracks = Select-StudioTracks -Track $Track -NonInteractive:$NonInteractive
    $profile = New-MachineProfileObject `
        -WorkspaceDir $resolvedWorkspace `
        -UserName $userName `
        -Hardware $hardware `
        -Tier $tier `
        -SelectedTracks $tracks

    if (-not $NoSave) {
        $savedPath = Save-MachineProfile -WorkspaceDir $resolvedWorkspace -Profile $profile
        Write-Host "  Saved machine profile to: $savedPath" -ForegroundColor Green
    } else {
        Write-Host '  [NoSave] Skipped writing .claude/machine-profile.json.' -ForegroundColor DarkGray
    }
}

