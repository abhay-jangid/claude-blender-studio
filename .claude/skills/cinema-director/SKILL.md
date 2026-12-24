---
name: cinema-director
description: Plan shot lists, lenses, Kelvin lighting, audio-first timing, 3-tier detail budgets, and write scene_manifest.json before building a Blender shot.
---

# Cinema Director

Turn a story idea into a single-truth `scene_manifest.json` (schema: `templates/scene_manifest.schema.json`). Always read `.claude/machine-profile.json` and `.claude/blender-caps.json` first.

## Workflow

1. **Lock Format & Audio-First Timing:**
   - Default `fps: 24`, `metricScale: 1.0`, `outputFormat: "PNG_SEQUENCE"`, `shutterAngleDeg: 180` (`0.5`), `preRollFrames: 24-48`.
   - When voiceover or music exists, measure exact duration & frame count first:
     ```powershell
     .\scripts\verify-shot.ps1 -Mode AudioProbe -AudioFile <path> -Fps 24
     ```
2. **Choose Optics & Rig:**
   - Sensor: `36` mm (full frame) or `24.89` mm (Super35).
   - Lenses: **24mm** establishing/scale, **35mm** heroic action/rooftops, **50mm** natural human perspective, **85mm** tight emotion/portrait compression.
   - Rig: `tripod` (locked tension), `dolly` (motivated push/track), `crane` (reveal), `handheld` (subtle impulse). Always set `focusTargetObject`.
3. **Plan Motivated Kelvin Lighting:**
   - Pair contrasting color temperatures (e.g., `6500K` storm sky key vs `3200K–4200K` practical/city fill). Keep `useAgX: true`.
4. **Enforce 3-Tier Detail Budget:**
   - **Hero (`0–5m`):** bevels, silhouette detail, Tier-capped hero PBR (`1K` Tier 1, `1K–2K` Tier 2, `2K–4K` Tier 3–4).
   - **Midground (`5–25m`):** clean modular geometry, `1K` max textures.
   - **Background (`25m+`):** silhouette cards, fog/mist separation, low-poly skyline.
5. **Write `scene_manifest.json`:**
   - Populate `masterWind` (one global direction/speed/gust/rain fall speed), `bakeOrder: ["RIGID_BODY", "CLOTH_PROXY", "PARTICLES_FX"]`, and `eventLog` with exact `audioDelayFrames = round(cameraDistanceM / (343 / fps))`.
   - Hand off to `world-and-lookdev`, `rig-and-motion`, `physics-and-vfx`, `foley-and-sound`, and finally `quality-gate`.

