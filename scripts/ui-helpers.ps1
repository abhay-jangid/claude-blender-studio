#Requires -Version 5.1
<#
.SYNOPSIS
    Shared UI, JSON (UTF-8 no BOM), progress, and safe subprocess helpers for CLAUDE BLENDER STUDIO.
.DESCRIPTION
    Dot-source this file from other scripts in scripts/.
    Strictly compatible with Windows PowerShell 5.1 and PowerShell 7+.
#>

Set-StrictMode -Version Latest

$script:StudioDisplayTitle = 'CLAUDE BLENDER STUDIO'
$script:StudioCreatorCredit = 'Abhay Jangid'
$script:StudioRepoUrl = 'https://github.com/abhay-jangid/claude-blender-studio'
$script:StudioCloneUrl = 'https://github.com/abhay-jangid/claude-blender-studio.git'
$script:StudioEmDash = [char]0x2014

function Get-StudioMeta {
    return [PSCustomObject]@{
        ProjectName   = 'claude-blender-studio'
        DisplayTitle  = $script:StudioDisplayTitle
        CreatorCredit = $script:StudioCreatorCredit
        RepoUrl       = $script:StudioRepoUrl
        CloneUrl      = $script:StudioCloneUrl
        License       = 'MIT'
    }
}

function Get-StudioVersion {
    param(
        [string]$RepoRoot
    )
    if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
        $RepoRoot = Split-Path -Parent $PSScriptRoot
    }
    $versionFile = Join-Path -Path $RepoRoot -ChildPath 'VERSION'
    if (Test-Path -LiteralPath $versionFile) {
        try {
            $raw = [System.IO.File]::ReadAllText($versionFile, [System.Text.Encoding]::UTF8).Trim()
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                return $raw
            }
        } catch {
            # Fallback to default version below
        }
    }
    return '0.1.0'
}

function Get-SafeProp {
    param(
        $Object,
        [Parameter(Mandatory = $true)][string]$Name,
        $Default = $null
    )
    if ($null -eq $Object) {
        return $Default
    }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) {
            return $Object[$Name]
        }
        return $Default
    }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -ne $prop) {
        return $prop.Value
    }
    return $Default
}

function Write-Utf8NoBom {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content
    )
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $parentDir = Split-Path -Parent $fullPath
    if (-not [string]::IsNullOrWhiteSpace($parentDir) -and -not (Test-Path -LiteralPath $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($fullPath, $Content, $utf8NoBom)
}

function Write-JsonFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Data
    )
    $json = ($Data | ConvertTo-Json -Depth 8) + [Environment]::NewLine
    Write-Utf8NoBom -Path $Path -Content $json
}

function Read-JsonFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }
    try {
        $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($text)) {
            return $null
        }
        # Strip leading BOM if an external tool introduced one before parsing
        if ($text.Length -gt 0 -and [int]$text[0] -eq 0xFEFF) {
            $text = $text.Substring(1)
        }
        return ($text | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Test-StudioInteractive {
    try {
        if (-not [Environment]::UserInteractive) {
            return $false
        }
        if ([Console]::IsOutputRedirected) {
            return $false
        }
        return $true
    } catch {
        return $false
    }
}

function Invoke-ExternalWithTimeout {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string]$Arguments = '',
        [int]$TimeoutSeconds = 6,
        [string]$WorkingDirectory = ''
    )
    $result = [ordered]@{
        ExitCode = -1
        StdOut   = ''
        StdErr   = ''
        TimedOut = $false
        Blocked  = $false
        NotFound = $false
    }

    $launchFile = $FilePath
    $launchArgs = $Arguments
    $ext = [System.IO.Path]::GetExtension($FilePath)
    if ($ext -ieq '.ps1') {
        $cmdSibling = [System.IO.Path]::ChangeExtension($FilePath, '.cmd')
        if (Test-Path -LiteralPath $cmdSibling) {
            $launchFile = if (-not [string]::IsNullOrWhiteSpace($env:ComSpec)) { $env:ComSpec } else { 'cmd.exe' }
            $launchArgs = "/c `"`"$cmdSibling`" $Arguments`""
        } else {
            $launchFile = 'powershell.exe'
            $launchArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$FilePath`" $Arguments"
        }
    } elseif ($ext -ieq '.cmd' -or $ext -ieq '.bat') {
        $launchFile = if (-not [string]::IsNullOrWhiteSpace($env:ComSpec)) { $env:ComSpec } else { 'cmd.exe' }
        $launchArgs = "/c `"`"$FilePath`" $Arguments`""
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $launchFile
    $psi.Arguments = $launchArgs
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory) -and (Test-Path -LiteralPath $WorkingDirectory)) {
        $psi.WorkingDirectory = $WorkingDirectory
    }

    $proc = $null
    try {
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        [void]$proc.Start()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $ms = [Math]::Max(500, $TimeoutSeconds * 1000)
        $finished = $proc.WaitForExit($ms)
        if (-not $finished) {
            $result.TimedOut = $true
            try { $proc.Kill() } catch { }
            try { [void]$proc.WaitForExit(1500) } catch { }
        } else {
            # Ensure async readers drain
            [void]$outTask.Wait(1500)
            [void]$errTask.Wait(1500)
            $result.ExitCode = $proc.ExitCode
        }
        if ($outTask.IsCompleted) { $result.StdOut = $outTask.Result }
        if ($errTask.IsCompleted) { $result.StdErr = $errTask.Result }
    } catch [System.ComponentModel.Win32Exception] {
        $win32Code = $_.Exception.NativeErrorCode
        $result.StdErr = $_.Exception.Message
        if ($win32Code -eq 2 -or $win32Code -eq 3) {
            $result.NotFound = $true
        } elseif ($win32Code -eq 4551 -or $win32Code -eq 1260 -or $win32Code -eq 5) {
            $result.Blocked = $true
            $result.ExitCode = $win32Code
        }
    } catch {
        $result.StdErr = $_.Exception.Message
        if ($_.Exception.Message -match '4551|Application Control|App Control|Smart App Control|blocked') {
            $result.Blocked = $true
        }
    } finally {
        if ($null -ne $proc) {
            $proc.Dispose()
        }
    }

    return [PSCustomObject]$result
}

function Show-StudioBanner {
    param(
        [string]$UserName = '',
        [string]$Version = ''
    )
    if ([string]::IsNullOrWhiteSpace($Version)) {
        $Version = Get-StudioVersion
    }
    $line = '=' * 72
    $title = "$script:StudioDisplayTitle v$Version | Created by $script:StudioCreatorCredit"
    Write-Host ''
    Write-Host $line -ForegroundColor Cyan
    Write-Host "  $title" -ForegroundColor Cyan
    Write-Host "  $script:StudioRepoUrl" -ForegroundColor DarkGray
    Write-Host $line -ForegroundColor Cyan
    if (-not [string]::IsNullOrWhiteSpace($UserName)) {
        Write-Host "  Welcome to the director's chair, $UserName!" -ForegroundColor Green
    } else {
        Write-Host "  Welcome to the director's chair!" -ForegroundColor Green
    }
    Write-Host ''
}

function Write-StudioProgress {
    param(
        [Parameter(Mandatory = $true)][int]$Percent,
        [Parameter(Mandatory = $true)][string]$Activity,
        [string]$Detail = ''
    )
    $clamped = [Math]::Max(0, [Math]::Min(100, $Percent))
    $barWidth = 20
    $filled = [int][Math]::Round(($clamped / 100.0) * $barWidth)
    $empty = $barWidth - $filled
    $bar = ('#' * $filled) + ('-' * $empty)
    $pctText = ('{0,3}%' -f $clamped)
    $line = "[$bar] $pctText  $Activity"
    if (-not [string]::IsNullOrWhiteSpace($Detail)) {
        $line = "$line - $Detail"
    }

    if (Test-StudioInteractive) {
        $maxWidth = 110
        try {
            if ($Host.UI.RawUI.WindowSize.Width -gt 20) {
                $maxWidth = $Host.UI.RawUI.WindowSize.Width - 2
            }
        } catch {
            # Ignore console size probe failures
        }
        if ($line.Length -gt $maxWidth) {
            $line = $line.Substring(0, $maxWidth)
        }
        $pad = ''
        if ($line.Length -lt $maxWidth) {
            $pad = ' ' * ($maxWidth - $line.Length)
        }
        if ($clamped -ge 100) {
            Write-Host ("`r$line$pad") -ForegroundColor Cyan
        } else {
            Write-Host ("`r$line$pad") -NoNewline -ForegroundColor Cyan
        }
    } else {
        Write-Host $line
    }
}

function Show-HardwareCard {
    param(
        [Parameter(Mandatory = $true)]$Hardware,
        [Parameter(Mandatory = $true)]$TierInfo
    )
    $sep = '-' * 72
    $cpuName = Get-SafeProp -Object $Hardware -Name 'cpuName' -Default 'Unknown CPU'
    $cores = Get-SafeProp -Object $Hardware -Name 'cpuCores' -Default 0
    $logical = Get-SafeProp -Object $Hardware -Name 'cpuLogical' -Default 0
    $ramTotal = Get-SafeProp -Object $Hardware -Name 'ramTotalGb' -Default 0
    $ramFree = Get-SafeProp -Object $Hardware -Name 'ramFreeGb' -Default 0
    $gpuName = Get-SafeProp -Object $Hardware -Name 'gpuName' -Default 'Unknown GPU'
    $vramGb = Get-SafeProp -Object $Hardware -Name 'vramGb' -Default 0
    $isRtx = [bool](Get-SafeProp -Object $Hardware -Name 'isRtx' -Default $false)
    $pagefileMb = Get-SafeProp -Object $Hardware -Name 'pagefileAllocatedMb' -Default 0
    $disks = @(Get-SafeProp -Object $Hardware -Name 'disks' -Default @())

    $tierLevel = Get-SafeProp -Object $TierInfo -Name 'level' -Default 1
    $tierLabel = Get-SafeProp -Object $TierInfo -Name 'label' -Default 'Lightweight'
    $defaults = Get-SafeProp -Object $TierInfo -Name 'defaults' -Default $null
    $canMake = @(Get-SafeProp -Object $TierInfo -Name 'canMake' -Default @())
    $notRec = @(Get-SafeProp -Object $TierInfo -Name 'notRecommended' -Default @())

    Write-Host $sep -ForegroundColor DarkCyan
    Write-Host '  HARDWARE SNAPSHOT & STUDIO TIER' -ForegroundColor Cyan
    Write-Host $sep -ForegroundColor DarkCyan
    Write-Host ("  CPU      : {0} ({1} cores / {2} threads)" -f $cpuName, $cores, $logical)
    Write-Host ("  RAM      : {0} GB total ({1} GB free)" -f $ramTotal, $ramFree)
    $rtxTag = if ($isRtx) { ' [RTX]' } else { '' }
    Write-Host ("  GPU      : {0} ({1} GB VRAM){2}" -f $gpuName, $vramGb, $rtxTag)
    Write-Host ("  Pagefile : {0} MB allocated" -f $pagefileMb)
    foreach ($d in $disks) {
        if ($null -ne $d) {
            $id = Get-SafeProp -Object $d -Name 'drive' -Default ''
            $free = Get-SafeProp -Object $d -Name 'freeGb' -Default 0
            $size = Get-SafeProp -Object $d -Name 'totalGb' -Default 0
            Write-Host ("  Disk {0,-3} : {1} GB free / {2} GB total" -f $id, $free, $size)
        }
    }
    Write-Host ''
    Write-Host ("  TIER {0}   : {1}" -f $tierLevel, $tierLabel) -ForegroundColor Yellow
    if ($null -ne $defaults) {
        $fps = Get-SafeProp -Object $defaults -Name 'fps' -Default 24
        $res = Get-SafeProp -Object $defaults -Name 'resolution' -Default '720p'
        $tex = Get-SafeProp -Object $defaults -Name 'textures' -Default '1K'
        $eng = Get-SafeProp -Object $defaults -Name 'renderEngine' -Default 'EEVEE'
        Write-Host ("  Defaults : {0}fps | {1} | {2} | {3}" -f $fps, $res, $tex, $eng) -ForegroundColor DarkGray
    }
    if ($canMake.Count -gt 0) {
        Write-Host '  Can make :' -ForegroundColor Green
        foreach ($item in $canMake) {
            Write-Host "    + $item"
        }
    }
    if ($notRec.Count -gt 0) {
        Write-Host '  Limits   :' -ForegroundColor DarkYellow
        foreach ($item in $notRec) {
            Write-Host "    - $item"
        }
    }
    Write-Host $sep -ForegroundColor DarkCyan
    Write-Host ''
}

function Show-ReadyScreen {
    param(
        [Parameter(Mandatory = $true)]$Profile,
        [AllowEmptyCollection()][string[]]$KeptVersions = @(),
        [string]$StarterPrompt = ''
    )
    $userName = [string](Get-SafeProp -Object $Profile -Name 'userName' -Default 'CREATOR')
    $upperName = $userName.ToUpperInvariant()
    $tier = Get-SafeProp -Object $Profile -Name 'tier' -Default $null
    $tierLevel = Get-SafeProp -Object $tier -Name 'level' -Default 1
    $tierLabel = Get-SafeProp -Object $tier -Name 'label' -Default 'Lightweight'
    $tracks = @(Get-SafeProp -Object $Profile -Name 'selectedTracks' -Default @())
    $notRec = @(Get-SafeProp -Object $tier -Name 'notRecommended' -Default @())

    if ([string]::IsNullOrWhiteSpace($StarterPrompt)) {
        $StarterPrompt = 'Create a 10-second low-poly stylized studio reveal at 24fps matching my machine-profile.json tier, using EEVEE and local-only $0 assets.'
    }

    $line = '=' * 72
    Write-Host ''
    Write-Host $line -ForegroundColor Green
    Write-Host "  ALL READY, $upperName!" -ForegroundColor Green
    Write-Host $line -ForegroundColor Green
    Write-Host ("  Tier     : Tier {0} ({1})" -f $tierLevel, $tierLabel)
    Write-Host ("  Tracks   : {0}" -f ($tracks -join ', '))
    if ($notRec.Count -gt 0) {
        Write-Host ("  Limits   : {0}" -f ($notRec -join '; ')) -ForegroundColor DarkGray
    }
    if (@($KeptVersions).Count -gt 0) {
        Write-Host '  Kept / Skipped versions:' -ForegroundColor DarkCyan
        foreach ($kv in @($KeptVersions)) {
            if (-not [string]::IsNullOrWhiteSpace($kv)) {
                Write-Host "    * $kv"
            }
        }
    }
    Write-Host ''
    Write-Host '  Starter prompt (paste into Claude Code):' -ForegroundColor Yellow
    Write-Host "    `"$StarterPrompt`"" -ForegroundColor White
    Write-Host ''
    Write-Host "  Built by $script:StudioCreatorCredit $script:StudioEmDash if this pack saved you hours, give the repo a Star on GitHub: $script:StudioRepoUrl" -ForegroundColor Cyan
    Write-Host $line -ForegroundColor Green
    Write-Host ''
}

function Show-ActionNeededScreen {
    param(
        [Parameter(Mandatory = $true)]$Profile,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Issues
    )
    $userName = [string](Get-SafeProp -Object $Profile -Name 'userName' -Default 'CREATOR')
    $upperName = $userName.ToUpperInvariant()

    $line = '=' * 72
    Write-Host ''
    Write-Host $line -ForegroundColor Yellow
    Write-Host "  ALMOST READY, $upperName $script:StudioEmDash ACTION NEEDED" -ForegroundColor Yellow
    Write-Host $line -ForegroundColor Yellow

    $idx = 1
    foreach ($issue in @($Issues)) {
        if ($null -eq $issue) { continue }
        $title = ''
        $fix = ''
        if ($issue -is [string]) {
            $title = $issue
        } else {
            $title = [string](Get-SafeProp -Object $issue -Name 'title' -Default 'Unresolved item')
            $fix = [string](Get-SafeProp -Object $issue -Name 'fix' -Default '')
        }
        Write-Host ("  {0}. {1}" -f $idx, $title) -ForegroundColor Red
        if (-not [string]::IsNullOrWhiteSpace($fix)) {
            Write-Host ("     Fix: {0}" -f $fix) -ForegroundColor White
        }
        $idx++
    }

    Write-Host ''
    Write-Host '  Resume setup after fixing the items above:' -ForegroundColor Cyan
    Write-Host '    .\scripts\setup.ps1' -ForegroundColor White
    Write-Host '  Or re-run diagnostics only:' -ForegroundColor DarkGray
    Write-Host '    .\scripts\doctor.ps1' -ForegroundColor DarkGray
    Write-Host $line -ForegroundColor Yellow
    Write-Host ''
}

