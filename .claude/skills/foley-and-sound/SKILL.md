---
name: foley-and-sound
description: Design frame-locked VSE foley with speed-of-sound delay, wind-coupled ambience, 3-4 layer impacts, distance rolloff, and Resolve Fairlight stems.
---

# Foley & Sound

Read `scene_manifest.json` and use only `$0` royalty-free / CC0 WAV assets indexed in `assets/manifest.json` (Sonniss GDC, Freesound CC0 filter). Probe durations with `.\scripts\verify-shot.ps1 -Mode AudioProbe`.

## Physical Acoustics Rules

- **Speed-of-Sound Delay:** Place every `eventLog` impact strip at:
  `strip_frame = event.frame + round(cameraDistanceM / (343 / fps))`
  (approx `14.3 m/frame` at `24 fps`). `audit_scene.py` fails mismatches `> 2` frames off when strip names include the event ID.
- **Distance Rolloff & Space Reverb:** Apply gentle high-frequency rolloff (LPF) as `cameraDistanceM` grows, and document space-matched reverb (short tight slap for alleys, wide low tail for open rooftops/storm horizons).
- **Wind-Coupled Ambience:** Tie continuous wind howl/gust swell envelopes directly to `masterWind` (`baseSpeedMs`, `gustAmplitudeMs`, `gustPeriodSec`) so audio peaks match cloth/rain gusts.

## Layering & VSE Stem Plan

- **3–4 Layer Impacts:** Never drop a single lonely hit sound. Stack:
  1. Crisp transient crack (first 20–60ms)
  2. Material resonance (armor ring, tin rattle, slate ping)
  3. Sub-thud (`50–90 Hz` weight)
  4. Trailing debris/splash tail
- **Continuous Room Tone:** Keep a low-level environmental bed across the entire cut so silences never drop to digital zero.
- **Export Stems (for DaVinci Resolve Fairlight finishing):** Organize VSE channels cleanly by stem — `VO` (dialogue), `FOLEY_IMPACTS`, `CLOTH_MOVEMENT`, `WIND_RAIN_AMB`, `ROOM_TONE`, `SUB_LFE` — with exact frame-locked start offsets.

