#Requires -Version 5.1
<#
.SYNOPSIS
    Read-only diagnostic scanner for CLAUDE BLENDER STUDIO.
.DESCRIPTION
    Performs PASS/WARN/FAIL checks on hardware headroom, App Control blocks,
    port 9876 binding safety, running Blender processes, CLI tool inventory,
    legacy blender-mcp conflicts, skills discovery, and JSON configuration health.
    Never modifies files or installs software.
#>
[CmdletBinding()]
param(
    [switch]$Json,
    [string]$WorkspaceDir = ''
)

Set-StrictMode -Version Latest

$reqJson = [bool]$Json
$reqWorkspaceDir = $WorkspaceDir

. (Join-Path -Path $PSScriptRoot -ChildPath 'ui-helpers.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'user-profile.ps1')

$Json = $reqJson
if ([string]::IsNullOrWhiteSpace($reqWorkspaceDir)) {
    $WorkspaceDir = Split-Path -Parent $PSScriptRoot
} else {
    $WorkspaceDir = [System.IO.Path]::GetFullPath($reqWorkspaceDir)
}

function Add-Check {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$List,
        [Parameter(Mandatory = $true)][string]$Category,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][ValidateSet('PASS', 'WARN', 'FAIL')][string]$Status,
        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Fix = ''
    )
    [void]$List.Add([PSCustomObject]@{
        category = $Category
        name     = $Name
        status   = $Status
        message  = $Message
        fix      = $Fix
    })
}

function Get-ToolVersionShort {
    param(
        [Parameter(Mandatory = $true)][string]$ToolName,
        [Parameter(Mandatory = $true)][string]$FilePath
    )
    $argsMap = @{
        'winget'  = '--version'
        'git'     = '--version'
        'node'    = '--version'
        'npm'     = '--version'
        'npx'     = '--version'
        'python'  = '--version'
        'py'      = '--version'
        'uv'      = '--version'
        'uvx'     = '--version'
        'ffmpeg'  = '-version'
        'ffprobe' = '-version'
        'blender' = '--version'
        'claude'  = '--version'
        'kaggle'  = '--version'
    }
    $cmdArgs = if ($argsMap.ContainsKey($ToolName)) { $argsMap[$ToolName] } else { '--version' }
    $res = Invoke-ExternalWithTimeout -FilePath $FilePath -Arguments $cmdArgs -TimeoutSeconds 5
    if ($res.Blocked) {
        return 'BLOCKED (App Control)'
    }
    if ($res.TimedOut) {
        return 'TIMEOUT'
    }
    $combined = ($res.StdOut + "`n" + $res.StdErr).Trim()
    if ([string]::IsNullOrWhiteSpace($combined)) {
        return 'installed'
    }
    $firstLine = ($combined -split "`r?`n")[0].Trim()
    if ($firstLine.Length -gt 64) {
        $firstLine = $firstLine.Substring(0, 64)
    }
    return $firstLine
}

function Test-JsonFileNoBom {
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )
    $out = [ordered]@{
        exists   = $false
        hasBom   = $false
        valid    = $false
        data     = $null
        errorMsg = ''
    }
    if (-not (Test-Path -LiteralPath $Path)) {
        $out.errorMsg = 'File does not exist.'
        return [PSCustomObject]$out
    }
    $out.exists = $true
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
            $out.hasBom = $true
        }
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        if ($out.hasBom -and $text.Length -gt 0 -and [int]$text[0] -eq 0xFEFF) {
            $text = $text.Substring(1)
        }
        $parsed = $text | ConvertFrom-Json
        $out.valid = $true
        $out.data = $parsed
    } catch {
        $out.errorMsg = $_.Exception.Message
    }
    return [PSCustomObject]$out
}

function Find-BlenderExecutable {
    $cmd = Get-Command -Name 'blender' -ErrorAction SilentlyContinue
    if ($null -ne $cmd) {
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
    return $null
}

$checks = New-Object System.Collections.Generic.List[object]
$version = Get-StudioVersion -RepoRoot $WorkspaceDir
$userName = Resolve-FriendlyUserName -NonInteractive
$hardware = Get-HardwareSnapshot
$tier = Get-StudioTier -Hardware $hardware

if (-not $Json) {
    Show-StudioBanner -UserName $userName -Version $version
    Show-HardwareCard -Hardware $hardware -TierInfo $tier
}

# 1. RAM / Pagefile / Disk checks
if ($hardware.ramTotalGb -lt 8.0) {
    Add-Check -List $checks -Category 'Hardware' -Name 'RAM' -Status 'WARN' `
        -Message ("{0} GB RAM detected (< 8 GB minimum recommended)." -f $hardware.ramTotalGb) `
        -Fix 'Close heavy browser tabs before launching Blender; stay on Tier 1 EEVEE defaults.'
} elseif ($hardware.ramTotalGb -lt 12.0) {
    Add-Check -List $checks -Category 'Hardware' -Name 'RAM' -Status 'WARN' `
        -Message ("{0} GB RAM detected (< 12 GB recommended for smooth Blender scenes)." -f $hardware.ramTotalGb) `
        -Fix 'Keep textures at 1K and avoid high-density physics caches.'
} else {
    Add-Check -List $checks -Category 'Hardware' -Name 'RAM' -Status 'PASS' `
        -Message ("{0} GB total ({1} GB free)." -f $hardware.ramTotalGb, $hardware.ramFreeGb)
}

if ($hardware.pagefileAllocatedMb -lt 4096) {
    Add-Check -List $checks -Category 'Hardware' -Name 'Pagefile' -Status 'WARN' `
        -Message ("Pagefile allocated is {0} MB (< 4096 MB recommended)." -f $hardware.pagefileAllocatedMb) `
        -Fix 'Open Win+R -> sysdm.cpl -> Advanced -> Performance Settings -> Virtual memory and set >= 8192 MB (manual, never edited automatically).'
} else {
    Add-Check -List $checks -Category 'Hardware' -Name 'Pagefile' -Status 'PASS' `
        -Message ("Pagefile allocated: {0} MB." -f $hardware.pagefileAllocatedMb)
}

$sysDrive = if (-not [string]::IsNullOrWhiteSpace($env:SystemDrive)) { $env:SystemDrive.TrimEnd('\').ToUpperInvariant() } else { '' }
$sysDisk = $null
foreach ($d in @($hardware.disks)) {
    if ($null -ne $d -and ([string]$d.drive).ToUpperInvariant() -eq $sysDrive) {
        $sysDisk = $d
        break
    }
}
if ($null -ne $sysDisk) {
    if ($sysDisk.freeGb -lt 15.0) {
        Add-Check -List $checks -Category 'Hardware' -Name "Disk ($($sysDisk.drive))" -Status 'WARN' `
            -Message ("Only {0} GB free on {1} (< 15 GB recommended)." -f $sysDisk.freeGb, $sysDisk.drive) `
            -Fix 'Free up disk space before installing Blender 5.2 LTS and caching renders.'
    } else {
        Add-Check -List $checks -Category 'Hardware' -Name "Disk ($($sysDisk.drive))" -Status 'PASS' `
            -Message ("{0} GB free on {1}." -f $sysDisk.freeGb, $sysDisk.drive)
    }
} else {
    Add-Check -List $checks -Category 'Hardware' -Name 'System Disk' -Status 'WARN' `
        -Message 'Could not determine free space on system drive.'
}

# 2. App Control / Code Integrity Event ID 3077
$events3077 = @($hardware.appControlEvents | Where-Object { $_.id -eq 3077 })
$otherCiEvents = @($hardware.appControlEvents | Where-Object { $_.id -ne 3077 })
if ($events3077.Count -gt 0) {
    Add-Check -List $checks -Category 'Security' -Name 'App Control (Event 3077)' -Status 'WARN' `
        -Message ("Detected {0} Code Integrity block event(s) (ID 3077) in the last 7 days." -f $events3077.Count) `
        -Fix 'Smart App Control / WDAC may block unsigned uvx binaries (OS error 4551). setup.ps1 will auto-fallback to signed Python (py -m blender_mcp).'
} elseif ($otherCiEvents.Count -gt 0) {
    Add-Check -List $checks -Category 'Security' -Name 'App Control (Code Integrity)' -Status 'WARN' `
        -Message ("Detected {0} Code Integrity advisory event(s) (3076/3089/3091/3092) in the last 7 days." -f $otherCiEvents.Count) `
        -Fix 'Review Event Viewer -> Microsoft-Windows-CodeIntegrity/Operational if any tool fails to launch.'
} else {
    Add-Check -List $checks -Category 'Security' -Name 'App Control (Code Integrity)' -Status 'PASS' `
        -Message 'No recent Code Integrity block events (ID 3077) detected.'
}

# 3. Port 9876 binding safety (must NOT bind to non-127.0.0.1)
$portListeners = @()
try {
    $conns = @(Get-NetTCPConnection -LocalPort 9876 -State Listen -ErrorAction Stop)
    foreach ($c in $conns) {
        $portListeners += [PSCustomObject]@{
            localAddress  = [string]$c.LocalAddress
            owningProcess = [int]$c.OwningProcess
        }
    }
} catch {
    # Fallback to netstat if Get-NetTCPConnection returns no matches or fails
    $netstatCmd = Get-Command -Name 'netstat' -ErrorAction SilentlyContinue
    if ($null -ne $netstatCmd) {
        $ns = Invoke-ExternalWithTimeout -FilePath $netstatCmd.Source -Arguments '-ano' -TimeoutSeconds 4
        if ($ns.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($ns.StdOut)) {
            foreach ($line in ($ns.StdOut -split "`r?`n")) {
                if ($line -match '^\s*TCP\s+(\S+):9876\s+\S+\s+LISTENING\s+(\d+)\s*$') {
                    $portListeners += [PSCustomObject]@{
                        localAddress  = $Matches[1].Trim('[', ']')
                        owningProcess = [int]$Matches[2]
                    }
                }
            }
        }
    }
}

if ($portListeners.Count -eq 0) {
    Add-Check -List $checks -Category 'Security' -Name 'Port 9876' -Status 'PASS' `
        -Message 'Port 9876 is currently closed (will bind to 127.0.0.1 when Blender MCP addon starts).'
} else {
    $nonLocal = @($portListeners | Where-Object { $_.localAddress -notin @('127.0.0.1', '::1') })
    if ($nonLocal.Count -gt 0) {
        $addrs = ($nonLocal | ForEach-Object { "$($_.localAddress) (PID $($_.owningProcess))" }) -join ', '
        Add-Check -List $checks -Category 'Security' -Name 'Port 9876' -Status 'FAIL' `
            -Message ("UNSAFE: Port 9876 is exposed on non-localhost interface: {0}" -f $addrs) `
            -Fix 'Stop the process or reconfigure Blender MCP addon host strictly to 127.0.0.1 (never 0.0.0.0 or LAN IP).'
    } else {
        $pids = ($portListeners | ForEach-Object { $_.owningProcess }) -join ', '
        Add-Check -List $checks -Category 'Security' -Name 'Port 9876' -Status 'PASS' `
            -Message ("Port 9876 is listening safely on localhost only (PID {0})." -f $pids)
    }
}

# 4. Running blender.exe check
$blenderProcs = @(Get-Process -Name 'blender' -ErrorAction SilentlyContinue)
if ($blenderProcs.Count -gt 0) {
    Add-Check -List $checks -Category 'Runtime' -Name 'Running blender.exe' -Status 'WARN' `
        -Message ("{0} blender.exe process(es) currently running." -f $blenderProcs.Count) `
        -Fix 'Save your work and close Blender before updating Blender or installing the MCP addon.'
} else {
    Add-Check -List $checks -Category 'Runtime' -Name 'Running blender.exe' -Status 'PASS' `
        -Message 'No running blender.exe processes blocking updates.'
}

# 5. Tool Inventory
$toolNames = @('winget', 'git', 'node', 'npm', 'npx', 'python', 'py', 'uv', 'uvx', 'ffmpeg', 'ffprobe', 'blender', 'claude', 'kaggle')
$optionalTools = @('kaggle')
$toolInventory = [ordered]@{}

foreach ($t in $toolNames) {
    $cmd = Get-Command -Name $t -ErrorAction SilentlyContinue
    $exePath = if ($null -ne $cmd) { $cmd.Source } else { $null }
    if ($null -eq $exePath -and $t -eq 'blender') {
        $exePath = Find-BlenderExecutable
    }
    if (-not [string]::IsNullOrWhiteSpace($exePath)) {
        $ver = Get-ToolVersionShort -ToolName $t -FilePath $exePath
        $toolInventory[$t] = [PSCustomObject]@{
            installed = $true
            path      = $exePath
            version   = $ver
        }
        $status = if ($ver -match 'BLOCKED') { 'WARN' } else { 'PASS' }
        $fix = if ($status -eq 'WARN') { 'Blocked by App Control; run .\scripts\setup.ps1 to use signed Python fallback.' } else { '' }
        Add-Check -List $checks -Category 'Tools' -Name $t -Status $status -Message $ver -Fix $fix
    } else {
        $toolInventory[$t] = [PSCustomObject]@{
            installed = $false
            path      = ''
            version   = 'not installed'
        }
        if ($optionalTools -contains $t) {
            Add-Check -List $checks -Category 'Tools' -Name "$t (optional)" -Status 'PASS' `
                -Message 'Not installed (only needed for Track 4 hybrid-photoreal).'
        } else {
            Add-Check -List $checks -Category 'Tools' -Name $t -Status 'WARN' `
                -Message 'Not found on PATH.' `
                -Fix 'Run .\scripts\setup.ps1 to install missing tools safely.'
        }
    }
}

# 6. Legacy blender-mcp warning
$legacyFound = @()
$legacyCmd = Get-Command -Name 'blender-mcp' -ErrorAction SilentlyContinue
if ($null -ne $legacyCmd) {
    $legacyFound += "CLI '$($legacyCmd.Source)'"
}
$mcpJsonPath = Join-Path -Path $WorkspaceDir -ChildPath '.mcp.json'
$mcpCheck = Test-JsonFileNoBom -Path $mcpJsonPath
if ($mcpCheck.exists -and $mcpCheck.valid -and $null -ne $mcpCheck.data) {
    $rawMcp = [System.IO.File]::ReadAllText($mcpJsonPath, [System.Text.Encoding]::UTF8)
    if ($rawMcp -match '"blender-mcp"') {
        $legacyFound += '.mcp.json references legacy "blender-mcp" package'
    }
}
if ($legacyFound.Count -gt 0) {
    Add-Check -List $checks -Category 'MCP' -Name 'Legacy blender-mcp' -Status 'WARN' `
        -Message ("Legacy package detected: {0}." -f ($legacyFound -join '; ')) `
        -Fix 'Migrate to ahujasid/mcp-for-blender (run .\scripts\setup.ps1 to update .mcp.json).'
} else {
    Add-Check -List $checks -Category 'MCP' -Name 'Legacy blender-mcp' -Status 'PASS' `
        -Message 'No legacy blender-mcp conflicts detected.'
}

# 7. .claude/skills/*/SKILL.md discovery
$skillsRoot = Join-Path -Path (Join-Path -Path $WorkspaceDir -ChildPath '.claude') -ChildPath 'skills'
$discoveredSkills = @()
if (Test-Path -LiteralPath $skillsRoot) {
    $skillFiles = @(Get-ChildItem -LiteralPath $skillsRoot -Recurse -Filter 'SKILL.md' -File -ErrorAction SilentlyContinue)
    foreach ($sf in $skillFiles) {
        $skillName = Split-Path -Leaf (Split-Path -Parent $sf.FullName)
        $content = [System.IO.File]::ReadAllText($sf.FullName, [System.Text.Encoding]::UTF8)
        $hasFm = ($content -match '(?s)^---\s*\r?\n.*?name:\s*\S+.*?description:\s*\S+.*?\r?\n---')
        if ($hasFm) {
            $discoveredSkills += $skillName
        } else {
            Add-Check -List $checks -Category 'Skills' -Name "Skill: $skillName" -Status 'WARN' `
                -Message 'SKILL.md is missing valid YAML frontmatter (name/description).' `
                -Fix "Add YAML frontmatter with name and description to $($sf.FullName)."
        }
    }
}
if ($discoveredSkills.Count -gt 0) {
    Add-Check -List $checks -Category 'Skills' -Name 'Claude Skills' -Status 'PASS' `
        -Message ("Discovered {0} valid skill(s): {1}." -f $discoveredSkills.Count, ($discoveredSkills -join ', '))
} else {
    Add-Check -List $checks -Category 'Skills' -Name 'Claude Skills' -Status 'WARN' `
        -Message 'No valid .claude/skills/*/SKILL.md files found.'
}

# 8. JSON validity of .mcp.json and .claude/settings.json
if (-not $mcpCheck.exists) {
    Add-Check -List $checks -Category 'Config' -Name '.mcp.json' -Status 'FAIL' `
        -Message 'Missing .mcp.json.' `
        -Fix 'Run .\scripts\setup.ps1 to regenerate .mcp.json (UTF-8 no BOM).'
} elseif (-not $mcpCheck.valid) {
    Add-Check -List $checks -Category 'Config' -Name '.mcp.json' -Status 'FAIL' `
        -Message ("Invalid JSON: {0}" -f $mcpCheck.errorMsg) `
        -Fix 'Fix JSON syntax or rerun .\scripts\setup.ps1.'
} elseif ($mcpCheck.hasBom) {
    Add-Check -List $checks -Category 'Config' -Name '.mcp.json' -Status 'FAIL' `
        -Message 'UTF-8 BOM detected (breaks Claude Code and Node/Python JSON parsers).' `
        -Fix 'Rewrite .mcp.json using Write-Utf8NoBom from scripts/ui-helpers.ps1.'
} else {
    $safeOk = $false
    $servers = Get-SafeProp -Object $mcpCheck.data -Name 'mcpServers' -Default $null
    $blenderSrv = Get-SafeProp -Object $servers -Name 'blender' -Default $null
    $srvEnv = Get-SafeProp -Object $blenderSrv -Name 'env' -Default $null
    $safeVal = [string](Get-SafeProp -Object $srvEnv -Name 'BLENDER_MCP_SAFE_MODE' -Default '')
    if ($safeVal -eq '1') { $safeOk = $true }
    if ($safeOk) {
        Add-Check -List $checks -Category 'Config' -Name '.mcp.json' -Status 'PASS' `
            -Message 'Valid UTF-8 (no BOM) with BLENDER_MCP_SAFE_MODE=1.'
    } else {
        Add-Check -List $checks -Category 'Config' -Name '.mcp.json' -Status 'WARN' `
            -Message 'Valid JSON (no BOM), but BLENDER_MCP_SAFE_MODE=1 is not set.' `
            -Fix 'Add "BLENDER_MCP_SAFE_MODE": "1" under mcpServers.blender.env.'
    }
}

$settingsPath = Join-Path -Path (Join-Path -Path $WorkspaceDir -ChildPath '.claude') -ChildPath 'settings.json'
$settingsCheck = Test-JsonFileNoBom -Path $settingsPath
if (-not $settingsCheck.exists) {
    Add-Check -List $checks -Category 'Config' -Name '.claude/settings.json' -Status 'FAIL' `
        -Message 'Missing .claude/settings.json.' `
        -Fix 'Create .claude/settings.json (UTF-8 no BOM) with BLENDER_MCP_SAFE_MODE=1.'
} elseif (-not $settingsCheck.valid) {
    Add-Check -List $checks -Category 'Config' -Name '.claude/settings.json' -Status 'FAIL' `
        -Message ("Invalid JSON: {0}" -f $settingsCheck.errorMsg) `
        -Fix 'Repair .claude/settings.json syntax.'
} elseif ($settingsCheck.hasBom) {
    Add-Check -List $checks -Category 'Config' -Name '.claude/settings.json' -Status 'FAIL' `
        -Message 'UTF-8 BOM detected on .claude/settings.json.' `
        -Fix 'Rewrite using Write-Utf8NoBom.'
} else {
    $hooks = Get-SafeProp -Object $settingsCheck.data -Name 'hooks' -Default $null
    $sessionStart = Get-SafeProp -Object $hooks -Name 'SessionStart' -Default $null
    if ($null -ne $sessionStart) {
        Add-Check -List $checks -Category 'Config' -Name '.claude/settings.json' -Status 'WARN' `
            -Message 'SessionStart hook present; verify it never runs installs or network fetches.'
    } else {
        Add-Check -List $checks -Category 'Config' -Name '.claude/settings.json' -Status 'PASS' `
            -Message 'Valid UTF-8 (no BOM), no unsafe SessionStart hooks.'
    }
}

$passCount = @($checks | Where-Object { $_.status -eq 'PASS' }).Count
$warnCount = @($checks | Where-Object { $_.status -eq 'WARN' }).Count
$failCount = @($checks | Where-Object { $_.status -eq 'FAIL' }).Count

$report = [PSCustomObject]@{
    schemaVersion    = 1
    packVersion      = $version
    checkedAtUtc     = (Get-Date).ToUniversalTime().ToString('o')
    userName         = $userName
    workspaceDir     = $WorkspaceDir
    tierLevel        = $tier.level
    tierLabel        = $tier.label
    summary          = [PSCustomObject]@{
        pass = $passCount
        warn = $warnCount
        fail = $failCount
    }
    discoveredSkills = $discoveredSkills
    tools            = $toolInventory
    checks           = @($checks.ToArray())
}

if ($Json) {
    $report | ConvertTo-Json -Depth 8
} else {
    Write-Host '  DOCTOR DIAGNOSTICS (READ-ONLY)' -ForegroundColor Cyan
    Write-Host ('-' * 72) -ForegroundColor DarkCyan
    foreach ($c in $checks) {
        $color = switch ($c.status) {
            'PASS' { 'Green' }
            'WARN' { 'Yellow' }
            'FAIL' { 'Red' }
            default { 'White' }
        }
        Write-Host ("  [{0,-4}] {1,-28} {2}" -f $c.status, $c.name, $c.message) -ForegroundColor $color
        if ($c.status -ne 'PASS' -and -not [string]::IsNullOrWhiteSpace($c.fix)) {
            Write-Host ("         -> {0}" -f $c.fix) -ForegroundColor DarkGray
        }
    }
    Write-Host ('-' * 72) -ForegroundColor DarkCyan
    Write-Host ("  Summary: {0} PASS | {1} WARN | {2} FAIL" -f $passCount, $warnCount, $failCount) -ForegroundColor White
    Write-Host ''
}

if ($failCount -gt 0) {
    exit 2
}
exit 0

