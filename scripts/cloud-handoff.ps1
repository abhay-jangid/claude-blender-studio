#Requires -Version 5.1
<#
.SYNOPSIS
    Packages local Blender handoff assets and drives optional free Kaggle T4x2 CLI workflows.
.DESCRIPTION
    Automates Track 4 (hybrid-photoreal) handoff for Wan 2.2 TI2V-5B (primary) and
    LTX-2.5 (experimental joint audio+video). Strictly $0; never reads or prints secrets.
    Modes: Prepare | Push | Status | Pull | -Help
#>
[CmdletBinding()]
param(
    [ValidateSet('Prepare', 'Push', 'Status', 'Pull', '')]
    [string]$Mode = '',
    [ValidateSet('wan22', 'ltx25')]
    [string]$Model = 'wan22',
    [string]$ShotDir = '',
    [string]$KaggleUser = '',
    [int]$NumFrames = 49,
    [switch]$DryRun,
    [switch]$Help
)

Set-StrictMode -Version Latest

# Preserve caller params BEFORE dot-sourcing ui-helpers.ps1
$reqMode = $Mode
$reqModel = $Model
$reqShotDir = $ShotDir
$reqKaggleUser = $KaggleUser
$reqNumFrames = $NumFrames
$reqDryRun = [bool]$DryRun
$reqHelp = [bool]$Help

. (Join-Path -Path $PSScriptRoot -ChildPath 'ui-helpers.ps1')

$Mode = $reqMode
$Model = $reqModel
$ShotDir = $reqShotDir
$KaggleUser = $reqKaggleUser
$NumFrames = $reqNumFrames
$DryRun = $reqDryRun
$Help = $reqHelp

$repoRoot = Split-Path -Parent $PSScriptRoot

function Show-CloudHandoffHelp {
    Write-Host ''
    Write-Host 'CLAUDE BLENDER STUDIO - cloud-handoff.ps1 (Free Kaggle T4x2 Track)' -ForegroundColor Cyan
    Write-Host 'Usage:' -ForegroundColor White
    Write-Host '  .\scripts\cloud-handoff.ps1 -Mode Prepare -Model <wan22|ltx25> -ShotDir <path> [-KaggleUser <handle>] [-NumFrames 49] [-DryRun]'
    Write-Host '  .\scripts\cloud-handoff.ps1 -Mode Push    -Model <wan22|ltx25> -ShotDir <path> [-KaggleUser <handle>] [-DryRun]'
    Write-Host '  .\scripts\cloud-handoff.ps1 -Mode Status  -Model <wan22|ltx25> -ShotDir <path> [-KaggleUser <handle>] [-DryRun]'
    Write-Host '  .\scripts\cloud-handoff.ps1 -Mode Pull    -Model <wan22|ltx25> -ShotDir <path> [-KaggleUser <handle>] [-DryRun]'
    Write-Host '  .\scripts\cloud-handoff.ps1 -Help'
    Write-Host ''
    Write-Host 'Models:' -ForegroundColor Yellow
    Write-Host '  wan22 : Wan2.2-TI2V-5B-Diffusers (Apache-2.0, primary reliable T4x2 model, 4n+1 frames)'
    Write-Host '  ltx25 : Lightricks/LTX-2.5-Diffusers (EXPERIMENTAL 22B gated model, needs HF_TOKEN secret, 8n+1 frames)'
    Write-Host ''
}

if ($Help -or [string]::IsNullOrWhiteSpace($Mode)) {
    Show-CloudHandoffHelp
    exit 0
}

function Test-FrameMath {
    param(
        [Parameter(Mandatory = $true)][int]$Frames,
        [Parameter(Mandatory = $true)][string]$ModelName
    )
    $step = if ($ModelName -eq 'ltx25') { 8 } else { 4 }
    $rule = if ($ModelName -eq 'ltx25') { '8n+1' } else { '4n+1' }
    if (($Frames - 1) -lt 0 -or (($Frames - 1) % $step) -ne 0) {
        $low = ([int][Math]::Floor(([Math]::Max(1, $Frames) - 1) / $step) * $step) + 1
        $high = $low + $step
        return [PSCustomObject]@{
            ok      = $false
            rule    = $rule
            message = "Frame count $Frames does not satisfy $rule for $ModelName. Use $low or $high."
        }
    }
    return [PSCustomObject]@{
        ok      = $true
        rule    = $rule
        message = "Frame count $Frames satisfies $rule ($ModelName)."
    }
}

function Get-NotebookFileName {
    param([string]$ModelName)
    if ($ModelName -eq 'ltx25') {
        return 'ltx25_kaggle_t4x2.ipynb'
    }
    return 'wan22_kaggle_t4x2.ipynb'
}

function Get-KernelSlug {
    param(
        [string]$HandoffDir,
        [string]$ProvidedUser,
        [string]$ModelName,
        [string]$ShotName
    )
    $metaPath = Join-Path -Path $HandoffDir -ChildPath 'kernel-metadata.json'
    if (Test-Path -LiteralPath $metaPath) {
        $meta = Read-JsonFile -Path $metaPath
        $idVal = [string](Get-SafeProp -Object $meta -Name 'id' -Default '')
        if (-not [string]::IsNullOrWhiteSpace($idVal) -and $idVal -notmatch 'YOUR_KAGGLE_USERNAME') {
            return $idVal
        }
    }
    $user = if (-not [string]::IsNullOrWhiteSpace($ProvidedUser)) { $ProvidedUser.Trim() } else { 'YOUR_KAGGLE_USERNAME' }
    $cleanShot = ($ShotName.ToLowerInvariant() -replace '[^a-z0-9-]', '-').Trim('-')
    if ([string]::IsNullOrWhiteSpace($cleanShot)) { $cleanShot = 'render' }
    return "$user/cbs-$cleanShot-$ModelName"
}

function Assert-KaggleReady {
    param([switch]$IsDryRun)
    $kaggleCmd = Get-Command -Name 'kaggle' -ErrorAction SilentlyContinue
    $kaggleJson = Join-Path -Path (Join-Path -Path $env:USERPROFILE -ChildPath '.kaggle') -ChildPath 'kaggle.json'
    $missing = @()
    if ($null -eq $kaggleCmd) {
        $missing += 'kaggle CLI not found on PATH (install free via: py -m pip install kaggle)'
    }
    if (-not (Test-Path -LiteralPath $kaggleJson)) {
        $missing += "Kaggle credentials file not found at $kaggleJson (create token in Kaggle Account Settings; NEVER commit it)"
    }
    if ($missing.Count -gt 0) {
        if ($IsDryRun) {
            foreach ($m in $missing) { Write-Host "  [DRY-RUN WARN] $m" -ForegroundColor Yellow }
            return $null
        }
        foreach ($m in $missing) { Write-Host "  ERROR: $m" -ForegroundColor Red }
        exit 2
    }
    return $kaggleCmd.Source
}

function Find-FirstFrameFile {
    param([string]$Root)
    $candidates = @(
        (Join-Path -Path $Root -ChildPath 'first_frame.png'),
        (Join-Path -Path (Join-Path -Path $Root -ChildPath 'renders') -ChildPath 'first_frame.png'),
        (Join-Path -Path (Join-Path -Path (Join-Path -Path $Root -ChildPath 'renders') -ChildPath 'handoff') -ChildPath 'first_frame.png')
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ''
}

function Find-DepthFiles {
    param([string]$Root)
    $searchDirs = @(
        $Root,
        (Join-Path -Path (Join-Path -Path $Root -ChildPath 'renders') -ChildPath 'handoff'),
        (Join-Path -Path (Join-Path -Path (Join-Path -Path $Root -ChildPath 'renders') -ChildPath 'handoff') -ChildPath 'depth')
    )
    $found = New-Object System.Collections.Generic.List[string]
    foreach ($d in $searchDirs) {
        if (Test-Path -LiteralPath $d) {
            foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter 'depth_*.png' -File -ErrorAction SilentlyContinue)) {
                [void]$found.Add($f.FullName)
            }
        }
    }
    return @($found.ToArray())
}

if ([string]::IsNullOrWhiteSpace($ShotDir)) {
    Write-Host 'ERROR: -ShotDir is required.' -ForegroundColor Red
    Show-CloudHandoffHelp
    exit 2
}

$resolvedShotDir = [System.IO.Path]::GetFullPath($ShotDir)
$shotName = Split-Path -Leaf $resolvedShotDir
$handoffDir = Join-Path -Path $resolvedShotDir -ChildPath 'cloud_handoff'
$notebookName = Get-NotebookFileName -ModelName $Model
$srcNotebook = Join-Path -Path (Join-Path -Path $repoRoot -ChildPath 'notebooks') -ChildPath $notebookName
$kernelSlug = Get-KernelSlug -HandoffDir $handoffDir -ProvidedUser $KaggleUser -ModelName $Model -ShotName $shotName

# ---------------------------------------------------------------------
# MODE: Prepare
# ---------------------------------------------------------------------
if ($Mode -eq 'Prepare') {
    Write-Host ''
    Write-Host ("=== CLOUD HANDOFF :: PREPARE ({0}) ===" -f $Model.ToUpperInvariant()) -ForegroundColor Cyan
    if ($DryRun) {
        Write-Host '  MODE: DRY RUN (ZERO files created or modified)' -ForegroundColor Magenta
    }

    if (-not (Test-Path -LiteralPath $srcNotebook)) {
        Write-Host "  ERROR: Source notebook missing: $srcNotebook" -ForegroundColor Red
        exit 2
    }

    $frameCheck = Test-FrameMath -Frames $NumFrames -ModelName $Model
    if (-not $frameCheck.ok) {
        Write-Host ("  ERROR: {0}" -f $frameCheck.message) -ForegroundColor Red
        exit 2
    }
    Write-Host ("  [PASS] {0}" -f $frameCheck.message) -ForegroundColor Green

    $manifestPath = Join-Path -Path $resolvedShotDir -ChildPath 'scene_manifest.json'
    $manifest = Read-JsonFile -Path $manifestPath
    if ($null -eq $manifest) {
        Write-Host "  [WARN] scene_manifest.json not found at $manifestPath" -ForegroundColor Yellow
    } else {
        Write-Host ("  [PASS] Found scene_manifest.json (shotId={0}, fps={1})" -f (Get-SafeProp -Object $manifest -Name 'shotId' -Default '?'), (Get-SafeProp -Object $manifest -Name 'fps' -Default 24)) -ForegroundColor Green
    }

    $firstFrame = Find-FirstFrameFile -Root $resolvedShotDir
    if ([string]::IsNullOrWhiteSpace($firstFrame)) {
        Write-Host "  [WARN] first_frame.png not found yet. Export it via templates/blender/depth_and_firstframe.py." -ForegroundColor Yellow
    } else {
        Write-Host "  [PASS] Found first frame: $firstFrame" -ForegroundColor Green
    }

    $depthFiles = @(Find-DepthFiles -Root $resolvedShotDir)
    if ($depthFiles.Count -gt 0) {
        Write-Host ("  [PASS] Found {0} optional depth pass file(s)." -f $depthFiles.Count) -ForegroundColor Green
    } else {
        Write-Host '  [INFO] No optional depth_*.png files found (pure I2V handoff).' -ForegroundColor DarkGray
    }

    if ($Model -eq 'ltx25') {
        Write-Host '  [NOTE] LTX-2.5 is EXPERIMENTAL on T4x2 (22B gated). Accept HF license & add HF_TOKEN in Kaggle Secrets.' -ForegroundColor Yellow
    } else {
        Write-Host '  [INFO] Wan2.2-TI2V-5B is Apache-2.0 (primary reliable T4x2 track, no HF token needed).' -ForegroundColor Cyan
    }

    $metaObj = [ordered]@{
        id                  = $kernelSlug
        title               = ($kernelSlug -split '/')[-1]
        code_file           = $notebookName
        language            = 'python'
        kernel_type         = 'notebook'
        is_private          = $true
        enable_gpu          = $true
        enable_tpu          = $false
        enable_internet     = $true
        dataset_sources     = @()
        competition_sources = @()
        kernel_sources      = @()
        model_sources       = @()
    }

    if ($DryRun) {
        Write-Host ''
        Write-Host '  PLANNED ACTIONS (NO CHANGES MADE):' -ForegroundColor Magenta
        Write-Host "    * Would create: $handoffDir"
        Write-Host "    * Would copy notebook: $notebookName"
        Write-Host "    * Would write kernel-metadata.json (UTF-8 no BOM, id=$kernelSlug, is_private=true, enable_gpu=true)"
        if (-not [string]::IsNullOrWhiteSpace($firstFrame)) {
            Write-Host "    * Would copy first_frame.png into $handoffDir"
        }
        if ($depthFiles.Count -gt 0) {
            Write-Host "    * Would copy $($depthFiles.Count) depth_*.png file(s) into $handoffDir"
        }
        Write-Host ''
        Write-Host '  DRY RUN COMPLETE: 0 files created or modified.' -ForegroundColor Green
        exit 0
    }

    if (-not (Test-Path -LiteralPath $handoffDir)) {
        New-Item -ItemType Directory -Path $handoffDir -Force | Out-Null
    }
    Copy-Item -LiteralPath $srcNotebook -Destination (Join-Path -Path $handoffDir -ChildPath $notebookName) -Force
    Write-JsonFile -Path (Join-Path -Path $handoffDir -ChildPath 'kernel-metadata.json') -Data $metaObj
    if (-not [string]::IsNullOrWhiteSpace($firstFrame)) {
        Copy-Item -LiteralPath $firstFrame -Destination (Join-Path -Path $handoffDir -ChildPath 'first_frame.png') -Force
    }
    foreach ($df in $depthFiles) {
        Copy-Item -LiteralPath $df -Destination (Join-Path -Path $handoffDir -ChildPath (Split-Path -Leaf $df)) -Force
    }

    Write-Host ''
    Write-Host "  Prepared Kaggle handoff bundle: $handoffDir" -ForegroundColor Green
    Write-Host '  Option A (Manual upload - easiest):' -ForegroundColor Cyan
    Write-Host "    1. Open https://www.kaggle.com/code -> New Notebook -> File -> Import Notebook -> $notebookName"
    Write-Host '    2. Settings -> Accelerator: GPU T4 x2 | Internet: On'
    Write-Host '    3. Upload first_frame.png (and optional depth_*.png) as a private Dataset or into /kaggle/working/'
    Write-Host '  Option B (Kaggle CLI push):' -ForegroundColor Cyan
    Write-Host "    .\scripts\cloud-handoff.ps1 -Mode Push -Model $Model -ShotDir `"$resolvedShotDir`" -KaggleUser <YOUR_KAGGLE_USERNAME>"
    Write-Host ''
    exit 0
}

# ---------------------------------------------------------------------
# MODE: Push
# ---------------------------------------------------------------------
if ($Mode -eq 'Push') {
    $kaggleExe = Assert-KaggleReady -IsDryRun:$DryRun
    if ($kernelSlug -match 'YOUR_KAGGLE_USERNAME') {
        if ($DryRun) {
            Write-Host '  [DRY-RUN WARN] Specify -KaggleUser <handle> to replace YOUR_KAGGLE_USERNAME before real push.' -ForegroundColor Yellow
        } else {
            Write-Host '  ERROR: Replace YOUR_KAGGLE_USERNAME via -KaggleUser <handle> or edit kernel-metadata.json.' -ForegroundColor Red
            exit 2
        }
    }
    $pushArgs = "kernels push -p `"$handoffDir`" --accelerator NvidiaTeslaT4"
    if ($DryRun) {
        Write-Host "  [DRY-RUN] Would run: kaggle $pushArgs" -ForegroundColor Magenta
        exit 0
    }
    if (-not (Test-Path -LiteralPath (Join-Path -Path $handoffDir -ChildPath 'kernel-metadata.json'))) {
        Write-Host "  ERROR: Missing $handoffDir\kernel-metadata.json. Run -Mode Prepare first." -ForegroundColor Red
        exit 2
    }
    $res = Invoke-ExternalWithTimeout -FilePath $kaggleExe -Arguments $pushArgs -TimeoutSeconds 120
    if ($res.ExitCode -ne 0) {
        Write-Host "  ERROR: kaggle kernels push failed (exit $($res.ExitCode)): $($res.StdErr.Trim())" -ForegroundColor Red
        exit 2
    }
    Write-Host $res.StdOut.Trim() -ForegroundColor Green
    exit 0
}

# ---------------------------------------------------------------------
# MODE: Status
# ---------------------------------------------------------------------
if ($Mode -eq 'Status') {
    $kaggleExe = Assert-KaggleReady -IsDryRun:$DryRun
    $statusArgs = "kernels status `"$kernelSlug`""
    if ($DryRun) {
        Write-Host "  [DRY-RUN] Would run: kaggle $statusArgs" -ForegroundColor Magenta
        exit 0
    }
    $res = Invoke-ExternalWithTimeout -FilePath $kaggleExe -Arguments $statusArgs -TimeoutSeconds 30
    if ($res.ExitCode -ne 0) {
        Write-Host "  ERROR: kaggle kernels status failed (exit $($res.ExitCode)): $($res.StdErr.Trim())" -ForegroundColor Red
        exit 2
    }
    Write-Host $res.StdOut.Trim() -ForegroundColor Cyan
    exit 0
}

# ---------------------------------------------------------------------
# MODE: Pull
# ---------------------------------------------------------------------
if ($Mode -eq 'Pull') {
    $kaggleExe = Assert-KaggleReady -IsDryRun:$DryRun
    $outDir = Join-Path -Path (Join-Path -Path $resolvedShotDir -ChildPath 'renders') -ChildPath 'cloud'
    $pullArgs = "kernels output `"$kernelSlug`" -p `"$outDir`""
    if ($DryRun) {
        Write-Host "  [DRY-RUN] Would run: kaggle $pullArgs" -ForegroundColor Magenta
        exit 0
    }
    if (-not (Test-Path -LiteralPath $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }
    $res = Invoke-ExternalWithTimeout -FilePath $kaggleExe -Arguments $pullArgs -TimeoutSeconds 300
    if ($res.ExitCode -ne 0) {
        Write-Host "  ERROR: kaggle kernels output failed (exit $($res.ExitCode)): $($res.StdErr.Trim())" -ForegroundColor Red
        exit 2
    }
    Write-Host $res.StdOut.Trim() -ForegroundColor Green
    Write-Host "  Downloaded cloud renders to: $outDir" -ForegroundColor Green
    Write-Host "  Next: run .\scripts\verify-shot.ps1 -Mode ContactSheet -InputPath `"$outDir\output_$Model.mp4`"" -ForegroundColor Cyan
    exit 0
}

