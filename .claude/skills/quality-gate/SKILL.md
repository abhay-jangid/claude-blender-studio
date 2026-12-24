---
name: quality-gate
description: Mandatory pre-final-render gate running audit_scene.py, rendering key frames, generating ONE tiled contact sheet, and approving final encode.
---

# Quality Gate (Mandatory Before Final Render)

Never start a full-shot render until every check below passes. Generating **one** tiled contact sheet instead of opening many full frames protects Claude Pro 5-hour/weekly quotas.

## Gate Checklist

1. **Automated Scene Audit:**
   ```powershell
   blender --background <shot.blend> --python scripts/audit_scene.py -- --manifest <scene_manifest.json> --profile .claude/machine-profile.json --out <audit_report.json>
   ```
   - Fix **every `FAIL`** (unapplied scale, wrong FPS/pre-roll, non-AgX, shutter != 0.5, direct video output, floating/penetrating contacts, solver explosions, speed-of-sound audio offset) until exit code is `0`.
   - Review `WARN`s (albedo range, flat roughness, Tier texture cap, missing VSE audio strips, Mantaflow on Tier 1–2).
2. **Render 4–5 Key Frames (Draft PNG):**
   - Render start, 25%, 50% (main impact/action), 75%, and end into a draft frames folder.
3. **Build ONE Tiled Contact Sheet:**
   ```powershell
   .\scripts\verify-shot.ps1 -Mode ContactSheet -InputPath <video_or_png_dir> -OutFile frames\contact_sheet.png
   ```
4. **Inspect the Single Contact Sheet For:**
   - Floating feet or ground clipping/penetration
   - Intersecting armor/props/cloth cages
   - Blown highlights or crushed black silhouettes under AgX
   - Unmotivated/flat shadows or misaligned rain slant vs wind direction
   - Unreadable framing or cut-off title-safe margins
5. **Approve Full Resumable Render & Encode:**
   - Render full shot as resumable `PNG_SEQUENCE` (or `EXR_SEQUENCE`), never direct MP4 from Blender.
   - Encode final watermark-free H.264 MP4 + audio locally:
     ```powershell
     .\scripts\verify-shot.ps1 -Mode Encode -InputPath <frames_dir> -AudioFile <mix.wav> -OutFile renders\<shot>.mp4 -Fps 24
     ```

