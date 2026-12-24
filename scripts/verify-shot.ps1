#Requires -Version 5.1
<#
.SYNOPSIS
    Shot verification, single contact-sheet generator, sequence encoder, and audio frame probe.
.DESCRIPTION
    Three modes (all local $0 via FFmpeg/FFprobe, zero watermarks):
      -Mode ContactSheet : video OR PNG sequence folder -> one tiled contact_sheet.png
      -Mode Encode       : PNG/EXR sequence (+ optional audio) -> H.264 MP4 (yuv420p, crf 18, AAC)
      -Mode AudioProbe   : exact duration (sec) and frame count at given FPS
    Strictly Windows PowerShell 5.1 and PowerShell 7+ compatible.
#>
[CmdletBinding()]
param(
    [ValidateSet('ContactSheet', 'Encode', 'AudioProbe', '')]
    [string]$Mode = '',
    [string]$InputPath = '',
    [string]$OutFile = '',
    [string]$AudioFile = '',
    [string]$Frames = '',
    [int]$Fps = 24,
    [int]$Crf = 18,
    [int]$TileWidth = 640,
    [switch]$Json,
    [switch]$Help
)

Set-StrictMode -Version Latest

# Preserve caller params BEFORE dot-sourcing ui-helpers.ps1
$reqMode = $Mode
$reqInputPath = $InputPath
$reqOutFile = $OutFile
$reqAudioFile = $AudioFile
$reqFrames = $Frames
$reqFps = $Fps
$reqCrf = $Crf
$reqTileWidth = $TileWidth
$reqJson = [bool]$Json
$reqHelp = [bool]$Help

. (Join-Path -Path $PSScriptRoot -ChildPath 'ui-helpers.ps1')

$Mode = $reqMode
$InputPath = $reqInputPath
$OutFile = $reqOutFile
$AudioFile = $reqAudioFile
$Frames = $reqFrames
$Fps = $reqFps
$Crf = $reqCrf
$TileWidth = $reqTileWidth
$Json = $reqJson
$Help = $reqHelp

function Show-VerifyShotHelp {
    Write-Host ''
    Write-Host 'CLAUDE BLENDER STUDIO - verify-shot.ps1' -ForegroundColor Cyan
    Write-Host 'Usage:' -ForegroundColor White
    Write-Host '  .\scripts\verify-shot.ps1 -Mode ContactSheet -InputPath <video|png_dir> [-OutFile frames\contact_sheet.png] [-Frames "1,48,96,144,192"] [-TileWidth 640]'
    Write-Host '  .\scripts\verify-shot.ps1 -Mode Encode       -InputPath <png_or_exr_dir> -OutFile <out.mp4> [-AudioFile <mix.wav>] [-Fps 24] [-Crf 18]'
    Write-Host '  .\scripts\verify-shot.ps1 -Mode AudioProbe   -AudioFile <audio_path> [-Fps 24] [-Json]'
    Write-Host '  .\scripts\verify-shot.ps1 -Help'
    Write-Host ''
}

if ($Help -or [string]::IsNullOrWhiteSpace($Mode)) {
    Show-VerifyShotHelp
    exit 0
}

function Require-FfmpegTool {
    param([Parameter(Mandatory = $true)][string]$ToolName)
    $cmd = Get-Command -Name $ToolName -ErrorAction SilentlyContinue
    if ($null -eq $cmd -or [string]::IsNullOrWhiteSpace($cmd.Source)) {
        Write-Host ("ERROR: '{0}' is required for -Mode {1} but was not found on PATH." -f $ToolName, $Mode) -ForegroundColor Red
        Write-Host 'Install it safely with: winget install --id Gyan.FFmpeg --exact' -ForegroundColor Yellow
        exit 2
    }
    return $cmd.Source
}

function Get-AudioDurationSeconds {
    param(
        [Parameter(Mandatory = $true)][string]$FfprobePath,
        [Parameter(Mandatory = $true)][string]$Path
    )
    $argStr = "-v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 `"$Path`""
    $res = Invoke-ExternalWithTimeout -FilePath $FfprobePath -Arguments $argStr -TimeoutSeconds 15
    if ($res.ExitCode -ne 0) {
        throw "ffprobe failed (exit $($res.ExitCode)): $($res.StdErr.Trim())"
    }
    $raw = $res.StdOut.Trim()
    $val = 0.0
    if (-not [double]::TryParse($raw, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$val)) {
        throw "Could not parse duration from ffprobe output: '$raw'"
    }
    return $val
}

function Get-VideoStreamFrameCount {
    param(
        [Parameter(Mandatory = $true)][string]$FfprobePath,
        [Parameter(Mandatory = $true)][string]$Path
    )
    $argStr = "-v error -select_streams v:0 -count_packets -show_entries stream=nb_read_packets -of csv=p=0 `"$Path`""
    $res = Invoke-ExternalWithTimeout -FilePath $FfprobePath -Arguments $argStr -TimeoutSeconds 30
    if ($res.ExitCode -eq 0) {
        $n = 0
        if ([int]::TryParse($res.StdOut.Trim(), [ref]$n) -and $n -gt 0) {
            return $n
        }
    }
    return 0
}

function Resolve-SampleIndices {
    param(
        [Parameter(Mandatory = $true)][int]$TotalCount,
        [string]$CustomFrames = ''
    )
    $list = New-Object System.Collections.Generic.List[int]
    if (-not [string]::IsNullOrWhiteSpace($CustomFrames)) {
        foreach ($tok in ($CustomFrames -split ',')) {
            $parsed = 0
            if ([int]::TryParse($tok.Trim(), [ref]$parsed)) {
                $idx = [Math]::Max(0, [Math]::Min($TotalCount - 1, $parsed - 1))
                if (-not $list.Contains($idx)) {
                    [void]$list.Add($idx)
                }
            }
        }
    }
    if ($list.Count -eq 0) {
        $pcts = @(0.0, 0.25, 0.5, 0.75, 1.0)
        foreach ($p in $pcts) {
            $idx = [int][Math]::Round(($TotalCount - 1) * $p)
            $idx = [Math]::Max(0, [Math]::Min($TotalCount - 1, $idx))
            if (-not $list.Contains($idx)) {
                [void]$list.Add($idx)
            }
        }
    }
    return @($list.ToArray())
}

if ($Mode -eq 'AudioProbe') {
    $probeTarget = if (-not [string]::IsNullOrWhiteSpace($AudioFile)) { $AudioFile } else { $InputPath }
    if ([string]::IsNullOrWhiteSpace($probeTarget) -or -not (Test-Path -LiteralPath $probeTarget)) {
        Write-Host "ERROR: Audio file not found: '$probeTarget'" -ForegroundColor Red
        exit 2
    }
    $ffprobe = Require-FfmpegTool -ToolName 'ffprobe'
    try {
        $dur = Get-AudioDurationSeconds -FfprobePath $ffprobe -Path (Resolve-Path -LiteralPath $probeTarget).Path
        $exactFrames = [Math]::Round(($dur * $Fps), 2)
        $ceilFrames = [int][Math]::Ceiling($dur * $Fps)
        $roundFrames = [int][Math]::Round($dur * $Fps)
        $out = [PSCustomObject]@{
            audioFile        = (Resolve-Path -LiteralPath $probeTarget).Path
            fps              = $Fps
            durationSeconds  = [Math]::Round($dur, 4)
            exactFrames      = $exactFrames
            roundedFrames    = $roundFrames
            ceilingFrames    = $ceilFrames
        }
        if ($Json) {
            $out | ConvertTo-Json -Depth 4
        } else {
            Write-Host ("Audio    : {0}" -f $out.audioFile) -ForegroundColor Cyan
            Write-Host ("Duration : {0} s" -f $out.durationSeconds)
            Write-Host ("FPS      : {0}" -f $out.fps)
            Write-Host ("Frames   : {0} (exact {1}, ceil {2})" -f $out.roundedFrames, $out.exactFrames, $out.ceilingFrames) -ForegroundColor Green
        }
        exit 0
    } catch {
        Write-Host ("ERROR: {0}" -f $_.Exception.Message) -ForegroundColor Red
        exit 2
    }
}

if ($Mode -eq 'ContactSheet') {
    if ([string]::IsNullOrWhiteSpace($InputPath) -or -not (Test-Path -LiteralPath $InputPath)) {
        Write-Host "ERROR: Input video or PNG folder not found: '$InputPath'" -ForegroundColor Red
        exit 2
    }
    $ffmpeg = Require-FfmpegTool -ToolName 'ffmpeg'
    $ffprobe = Require-FfmpegTool -ToolName 'ffprobe'
    $resolvedIn = (Resolve-Path -LiteralPath $InputPath).Path
    if ([string]::IsNullOrWhiteSpace($OutFile)) {
        $OutFile = Join-Path -Path 'frames' -ChildPath 'contact_sheet.png'
    }
    $outFull = [System.IO.Path]::GetFullPath($OutFile)
    $outParent = Split-Path -Parent $outFull
    if (-not [string]::IsNullOrWhiteSpace($outParent) -and -not (Test-Path -LiteralPath $outParent)) {
        New-Item -ItemType Directory -Path $outParent -Force | Out-Null
    }

    $tempDir = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('cbs_sheet_' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
    try {
        $samplePaths = New-Object System.Collections.Generic.List[string]
        if ((Get-Item -LiteralPath $resolvedIn).PSIsContainer) {
            $pngs = @(Get-ChildItem -LiteralPath $resolvedIn -Filter '*.png' -File | Sort-Object -Property Name)
            if ($pngs.Count -eq 0) {
                Write-Host "ERROR: No .png frames found in folder: $resolvedIn" -ForegroundColor Red
                exit 2
            }
            $indices = Resolve-SampleIndices -TotalCount $pngs.Count -CustomFrames $Frames
            $n = 0
            foreach ($idx in $indices) {
                $dst = Join-Path -Path $tempDir -ChildPath ('tile_{0:D3}.png' -f $n)
                $src = $pngs[$idx].FullName
                $scaleArgs = "-y -i `"$src`" -vf `"scale=$($TileWidth):-2`" `"$dst`""
                $r = Invoke-ExternalWithTimeout -FilePath $ffmpeg -Arguments $scaleArgs -TimeoutSeconds 30
                if ($r.ExitCode -ne 0) {
                    Write-Host "ERROR: ffmpeg failed scaling frame $src" -ForegroundColor Red
                    exit 2
                }
                [void]$samplePaths.Add($dst)
                $n++
            }
        } else {
            $totalFrames = Get-VideoStreamFrameCount -FfprobePath $ffprobe -Path $resolvedIn
            if ($totalFrames -gt 0) {
                $indices = Resolve-SampleIndices -TotalCount $totalFrames -CustomFrames $Frames
                $n = 0
                foreach ($idx in $indices) {
                    $dst = Join-Path -Path $tempDir -ChildPath ('tile_{0:D3}.png' -f $n)
                    $extArgs = "-y -i `"$resolvedIn`" -vf `"select=eq(n\,$idx),scale=$($TileWidth):-2`" -frames:v 1 `"$dst`""
                    $r = Invoke-ExternalWithTimeout -FilePath $ffmpeg -Arguments $extArgs -TimeoutSeconds 30
                    if ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $dst)) {
                        [void]$samplePaths.Add($dst)
                        $n++
                    }
                }
            } else {
                $dur = Get-AudioDurationSeconds -FfprobePath $ffprobe -Path $resolvedIn
                $pcts = @(0.0, 0.25, 0.5, 0.75, 0.98)
                $n = 0
                foreach ($p in $pcts) {
                    $ts = [Math]::Max(0.0, $dur * $p).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
                    $dst = Join-Path -Path $tempDir -ChildPath ('tile_{0:D3}.png' -f $n)
                    $extArgs = "-y -ss $ts -i `"$resolvedIn`" -vf `"scale=$($TileWidth):-2`" -frames:v 1 `"$dst`""
                    $r = Invoke-ExternalWithTimeout -FilePath $ffmpeg -Arguments $extArgs -TimeoutSeconds 30
                    if ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $dst)) {
                        [void]$samplePaths.Add($dst)
                        $n++
                    }
                }
            }
        }

        $count = $samplePaths.Count
        if ($count -eq 0) {
            Write-Host 'ERROR: No sample frames could be extracted for contact sheet.' -ForegroundColor Red
            exit 2
        }
        $cols = [Math]::Min($count, 3)
        $rows = [int][Math]::Ceiling($count / [double]$cols)
        $seqPattern = Join-Path -Path $tempDir -ChildPath 'tile_%03d.png'
        $tileArgs = "-y -framerate 1 -start_number 0 -i `"$seqPattern`" -vf `"tile=$($cols)x$($rows):padding=8:margin=8:color=0x16161a`" -frames:v 1 `"$outFull`""
        $tileRes = Invoke-ExternalWithTimeout -FilePath $ffmpeg -Arguments $tileArgs -TimeoutSeconds 30
        if ($tileRes.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $outFull)) {
            Write-Host "ERROR: ffmpeg failed creating contact sheet: $($tileRes.StdErr)" -ForegroundColor Red
            exit 2
        }
        Write-Host ("Contact sheet created ({0} frame(s), {1}x{2}): {3}" -f $count, $cols, $rows, $outFull) -ForegroundColor Green
        exit 0
    } finally {
        if (Test-Path -LiteralPath $tempDir) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

if ($Mode -eq 'Encode') {
    if ([string]::IsNullOrWhiteSpace($InputPath) -or -not (Test-Path -LiteralPath $InputPath)) {
        Write-Host "ERROR: Sequence folder not found: '$InputPath'" -ForegroundColor Red
        exit 2
    }
    if ([string]::IsNullOrWhiteSpace($OutFile)) {
        $OutFile = Join-Path -Path 'renders' -ChildPath 'shot_final.mp4'
    }
    $ffmpeg = Require-FfmpegTool -ToolName 'ffmpeg'
    $resolvedIn = (Resolve-Path -LiteralPath $InputPath).Path
    $outFull = [System.IO.Path]::GetFullPath($OutFile)
    $outParent = Split-Path -Parent $outFull
    if (-not [string]::IsNullOrWhiteSpace($outParent) -and -not (Test-Path -LiteralPath $outParent)) {
        New-Item -ItemType Directory -Path $outParent -Force | Out-Null
    }

    $ext = 'png'
    $files = @(Get-ChildItem -LiteralPath $resolvedIn -Filter '*.png' -File | Sort-Object -Property Name)
    if ($files.Count -eq 0) {
        $files = @(Get-ChildItem -LiteralPath $resolvedIn -Filter '*.exr' -File | Sort-Object -Property Name)
        $ext = 'exr'
    }
    if ($files.Count -eq 0) {
        Write-Host "ERROR: No .png or .exr sequence files found in: $resolvedIn" -ForegroundColor Red
        exit 2
    }

    $listFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('cbs_concat_' + [Guid]::NewGuid().ToString('N') + '.txt')
    $frameDur = (1.0 / [Math]::Max(1, $Fps)).ToString('0.######', [System.Globalization.CultureInfo]::InvariantCulture)
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($f in $files) {
        $safePath = $f.FullName.Replace("'", "'\\''")
        [void]$lines.Add("file '$safePath'")
        [void]$lines.Add("duration $frameDur")
    }
    # FFmpeg concat demuxer requires repeating the final file entry
    $lastSafe = $files[$files.Count - 1].FullName.Replace("'", "'\\''")
    [void]$lines.Add("file '$lastSafe'")
    Write-Utf8NoBom -Path $listFile -Content (($lines.ToArray()) -join "`n")

    try {
        $encArgs = "-y -f concat -safe 0 -i `"$listFile`""
        if (-not [string]::IsNullOrWhiteSpace($AudioFile)) {
            if (-not (Test-Path -LiteralPath $AudioFile)) {
                Write-Host "ERROR: Audio file not found: '$AudioFile'" -ForegroundColor Red
                exit 2
            }
            $audioFull = (Resolve-Path -LiteralPath $AudioFile).Path
            $encArgs = "$encArgs -i `"$audioFull`" -c:a aac -b:a 192k -shortest"
        }
        $encArgs = "$encArgs -r $Fps -c:v libx264 -pix_fmt yuv420p -crf $Crf -movflags +faststart `"$outFull`""
        $res = Invoke-ExternalWithTimeout -FilePath $ffmpeg -Arguments $encArgs -TimeoutSeconds 600
        if ($res.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $outFull)) {
            Write-Host "ERROR: ffmpeg encode failed (exit $($res.ExitCode)): $($res.StdErr)" -ForegroundColor Red
            exit 2
        }
        Write-Host ("Encoded {0} {1} frame(s) @ {2}fps -> {3}" -f $files.Count, $ext.ToUpperInvariant(), $Fps, $outFull) -ForegroundColor Green
        exit 0
    } finally {
        if (Test-Path -LiteralPath $listFile) {
            Remove-Item -LiteralPath $listFile -Force -ErrorAction SilentlyContinue
        }
    }
}

