# Changelog

All notable changes to **claude-blender-studio** are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-24

### Added (Phase 4 — QA, Launch Docs & Release Prep)
- `.gitattributes` for clean LF/CRLF line-ending normalization and binary protection on Windows.
- `scripts/release-check.ps1`: one-command 8-gate pre-publish QA & security sanitizer (PS 5.1 AST, banned syntax, Python `py_compile`, JSON/notebook NO-BOM, notebook cell compile, 8-skill YAML frontmatter, PII/secret/hook audit, version consistency, and live read-only `doctor.ps1` + `setup.ps1 -DryRun`).
- `CONTRIBUTING.md` documenting Windows PowerShell 5.1 rules, zero-BOM JSON requirements, `$0` local-first policy, and third-party asset licensing boundaries.
- Polished GitHub launch `README.md` with hero badges, quick-start paths, honest Tier 1–4 hardware & track matrix, 8-skill table, physics/quality-gate overview, security policy, and credits.

## [0.3.0] - 2026-12-24

### Added (Phase 3 — Free Cloud Photoreal Track)
- `notebooks/wan22_kaggle_t4x2.ipynb`: primary free Kaggle T4x2 notebook for `Wan-AI/Wan2.2-TI2V-5B-Diffusers` (Apache-2.0, `torch.float16`, CPU offload, VAE tiling/slicing, `4n+1` frame check, MP4 + contact sheet).
- `notebooks/ltx25_kaggle_t4x2.ipynb`: experimental joint audio+video notebook for gated `Lightricks/LTX-2.5-Diffusers` (22B, Kaggle Secret `HF_TOKEN`, distilled unguided sigma defaults, `8n+1` frame check, vocoder sampling rate audio mux, OOM fallback notice).
- `notebooks/kernel-metadata.example.json`: placeholder Kaggle CLI metadata template (`YOUR_KAGGLE_USERNAME`).
- `scripts/cloud-handoff.ps1`: `Prepare`, `Push`, `Status`, `Pull`, and `-DryRun` automation for Track 4 (`hybrid-photoreal`).
- `.claude/skills/cloud-render/SKILL.md`: 8th optional skill gated strictly to `hybrid-photoreal` and `full-studio` tracks.

## [0.2.0] - 2026-12-24

### Added (Phase 2 — Cinema Rulebook, Auditor & Core Skills)
- `templates/scene_manifest.schema.json` and `templates/scene_manifest.example.json` (8s armored knight rooftop landing with exact speed-of-sound `audioDelayFrames`).
- `assets/manifest.json` indexing official free `$0` CC0/royalty-free asset libraries (zero bundled binaries) plus `.gitkeep` markers under `assets/`.
- `scripts/audit_scene.py`: headless Blender 4.5 / 5.2 / 5.3 PASS/WARN/FAIL pre-render auditor (scale, FPS, pre-roll, AgX, shutter `0.5`, sequence output, raycast contact check, solver explosion check, linear albedo/roughness, Tier texture cap, VSE speed-of-sound check).
- `scripts/verify-shot.ps1`: local FFmpeg/FFprobe `ContactSheet`, `Encode`, and `AudioProbe` utility.
- `templates/blender/scene_bootstrap.py` (including 5-layer Master Wind Controller & rain slant `atan(v_wind / v_fall)`), `templates/blender/depth_and_firstframe.py`, and `templates/hyperframes/{16x9,9x16}/index.html`.
- 6 core production skills (`cinema-director`, `world-and-lookdev`, `rig-and-motion`, `physics-and-vfx`, `foley-and-sound`, `quality-gate`) and track-aware `activeSkills` mapping in `scripts/user-profile.ps1`.

## [0.1.0] - 2026-12-24

### Added (Phase 1 — Onboarding, Hardware Scanner, Version Auditor & MCP Bridge)
- Locked project identity, MIT `LICENSE` (`Copyright (c) 2026 Abhay Jangid`), `.gitignore`, `.mcp.json` (`mcp-for-blender` + `BLENDER_MCP_SAFE_MODE=1`), `.claude/settings.json` (no unsafe `SessionStart` hooks), `CLAUDE.md`, and `.claude/skills/studio-setup/SKILL.md`.
- `scripts/ui-helpers.ps1`: shared UTF-8 no-BOM writers, ASCII progress bar, hardware card, ready/action-needed screens, and timeout-guarded subprocess runner with Windows `.cmd`/`.ps1` shim support.
- `scripts/user-profile.ps1`, `scripts/doctor.ps1`, `scripts/version-check.ps1`, `scripts/verify_api.py`, and resumable `scripts/setup.ps1` with `-DryRun` and App Control (`4551`) signed-Python fallback.

