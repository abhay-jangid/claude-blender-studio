---
name: world-and-lookdev
description: Build Tier-capped Poly Haven lookdev, calibrated linear albedo, procedural micro-wear, rain wetness, Kelvin lighting, AgX, and lived-in dressing.
---

# World & Lookdev

Read `.claude/machine-profile.json`, `.claude/blender-caps.json`, and `scene_manifest.json` first. Keep strictly `$0` using CC0 assets listed in `assets/manifest.json`.

## Material & Texture Rules

- **Poly Haven via `mcp-for-blender`:** Cap pulls to `1K` on Tier 1, `1K–2K` on Tier 2, and `2K–4K` hero-only on Tier 3–4. Never exceed Tier `maxTextureSize`.
- **Calibrated Linear Albedo:** Keep Principled BSDF `Base Color` within `0.02–0.85` (never pure `0.0` black or `1.0` white) so `AgX` preserves rolloff and bounce light.
- **Zero Flat Surfaces:** Break up every unlinked `Roughness` with subtle procedural noise/micro-wear variation; add `Ambient Occlusion` dirt masks and `Bevel` edge highlights where supported.
- **Physical Wetness (Rain Scenes):** Darken wet `Base Color` (`x0.55–0.75`), lower upward-facing roughness (`0.08–0.22`) driven by `Geometry.Normal.Z`, layer animated puddle ripple normals, and add subtle horizon mist cards.

## Lighting, Color & Set Dressing

- **AgX First:** Always keep `scene.view_settings.view_transform = 'AgX'`.
- **Motivated Kelvin Lights:** Match `keyKelvin` / `fillKelvin` from `scene_manifest.json`. Never use unmotivated floating fill lights.
- **EEVEE Shadows:** Enable soft jittered shadows (`use_shadow_jitter_viewport` / `shadow_ray_count`) scaled to Tier; keep `volumetricEnabled: false` on Tier 1 unless budgeted.
- **Lived-In Dressing:** Cluster small debris, puddles, moss, brackets, and prop grime inside corners, seams, and crevices rather than scattering uniformly.

