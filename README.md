# CLAUDE BLENDER STUDIO

![Version](https://img.shields.io/badge/version-1.0.0-blue) ![License](https://img.shields.io/badge/license-MIT-green) ![PowerShell](https://img.shields.io/badge/Windows%20PowerShell-5.1%2B-0078D6) ![Budget](https://img.shields.io/badge/budget-%240%20Local--First-brightgreen)

**Created by Abhay Jangid**  
Local-first, `$0`-default onboarding, hardware tiering, cinema physics rulebook, pre-render auditor, live version auditing, safe auto-setup, MCP bridge, and free Kaggle T4x2 cloud handoff for **Blender + Claude Code** on Windows.

> Built by Abhay Jangid — if this pack saved you hours, give the repo a Star on GitHub: https://github.com/abhay-jangid/claude-blender-studio

<!-- Add docs/demo.gif here once recorded -->

---

## Quick Start

### Path A — Claude Code Terminal (Recommended)

```powershell
git clone https://github.com/abhay-jangid/claude-blender-studio.git
cd claude-blender-studio
claude
```

Approve folder trust and the local `blender` MCP server when prompted, then ask Claude to run `studio-setup`.

### Path B — Direct PowerShell

```powershell
git clone https://github.com/abhay-jangid/claude-blender-studio.git
cd claude-blender-studio
.\scripts\doctor.ps1
.\scripts\setup.ps1
```

### Safe Preview (Zero Installs, Zero Mutations)

```powershell
.\scripts\setup.ps1 -DryRun -NonInteractive -SkipOptional
```

Works identically on **Windows PowerShell 5.1** and **PowerShell 7+**. Zero UTF-8 BOMs, no `Write-Progress` hangs, no paid API keys.

---

## What Happens Automatically

1. **Greeting:** Displays the studio banner and addresses you by your own local/git name (keeping creator credit separate as **Abhay Jangid**).
2. **Tier 1–4 Hardware Scan:** Reads CPU, RAM, GPU/VRAM (`nvidia-smi` first, WMI fallback), pagefile, disk space, and Windows App Control events (`3076/3077/3089/3091/3092`) without modifying your system.
3. **Track Picker:** Lets you pick one or more tracks (`1–5`, comma-separated) and maps the leanest set of skills into `.claude/machine-profile.json`.
4. **Live Version Audit:** Queries live stable releases (`<= 6s` timeout, ignores `-rc`/`alpha`/`beta`, graceful `UNKNOWN (offline)`) and lets you choose **`[A]` Update recommended**, **`[C]` Choose one-by-one** (including Blender 5.2 LTS vs side-by-side 5.3.x), or **`[S]` Skip optional**.
5. **Progress Bar & Ready Card:** Tracks resumable progress in `.claude/.state/setup-state.json`, runs `scripts/verify_api.py`, smoke-tests required tools, and prints `ALL READY` (exit `0`) or `ALMOST READY — ACTION NEEDED` (exit `2`).

---

## Hardware Tiers (1–4) & Track Matrix

| Tier | Profile | Baseline Hardware | Local Defaults | Free Kaggle T4x2 | Honest Limits |
| --- | --- | --- | --- | --- | --- |
| **Tier 1** | Lightweight | iGPU or VRAM `< 3.5 GB`, or `<= 4` cores & `< 12 GB` RAM | 24fps, 720p draft, 1K textures, EEVEE | Recommended for photoreal/I2V | No heavy local Cycles, fluid sims, or 2K–4K PBR |
| **Tier 2** | Mid-Range Creator | `4+` cores, `16+ GB` RAM, `~3.5–6 GB` non-RTX GPU | 24fps, 720p draft / 1080p final, 1K–2K PBR, EEVEE, proxy physics | Optional for Track 4 | Avoid long Cycles sequences & Mantaflow domains |
| **Tier 3** | RTX Creator | `6+` cores, `16+ GB` RAM, RTX `6–11.9 GB` VRAM | 24fps, 1080p, EEVEE / Cycles OptiX, 2K–4K hero PBR | Optional for Track 4 | Budget VRAM on dense 4K volumetric scenes |
| **Tier 4** | Studio Workstation | `8+` cores, `32+ GB` RAM, RTX `>= 12 GB` VRAM | 24fps, 1080p / 4K, Cycles OptiX | Optional for Track 4 | Avoid unbounded 8K textures without budgeting |

**Studio Tracks:** `1` `motion-graphics` (HyperFrames + FFmpeg) · `2` `low-poly-movie` (Blender 5.2 LTS + Rig/Physics/Foley) · `3` `hard-surface-cgi` (Blender 5.2 LTS + PBR/Rigid Body) · `4` `hybrid-photoreal` (Blender 5.2 LTS + free Kaggle T4x2 `Wan 2.2` / experimental `LTX-2.5`) · `5` `full-studio`.

---

## The 8 Lean Skills

| Skill | Scope | Role |
| --- | --- | --- |
| `studio-setup` | Core (All tracks) | Diagnostics, live version audit, resumable setup, App Control & port `9876` recovery |
| `cinema-director` | Core (All tracks) | Shot list, lenses (24/35/50/85mm), Kelvin lighting, audio-first timing, `scene_manifest.json` |
| `world-and-lookdev` | Core (All tracks) | Tier-capped Poly Haven PBR/HDRIs, linear albedo (`0.02–0.85`), rain wetness, AgX, dressing |
| `rig-and-motion` | Core (Tracks 2/4/5) | CC0 starter rigs, bone-socket props, IK foot locks, NLA blending, weight transfer, Bezier arcs |
| `physics-and-vfx` | Core (Tracks 2/3/4/5) | Applied `(1,1,1)` scale, 5-layer Master Wind Controller, proxy cloth cages, Blender 5.x compositor |
| `foley-and-sound` | Core (All tracks) | Speed-of-sound VSE delays, 3–4 layer impacts, wind-coupled ambience, Fairlight stems |
| `quality-gate` | Core (All tracks) | Mandatory pre-final-render `audit_scene.py` + single tiled contact sheet via `verify-shot.ps1` |
| `cloud-render` | **Optional (Tracks 4 & 5 only)** | Free Kaggle T4x2 handoff (`Wan2.2-TI2V-5B` primary Apache-2.0; `LTX-2.5` experimental gated 22B) |

---

## Cinema Physics & Quality Gate Highlights

- **Single Truth Manifest:** `templates/scene_manifest.schema.json` + 8-second example (`templates/scene_manifest.example.json`) lock `1.0m` metric scale, `24 fps`, `180°` shutter (`0.5`), `AgX`, `preRollFrames`, and `bakeOrder` (`RIGID_BODY` → `CLOTH_PROXY` → `PARTICLES_FX`).
- **5-Layer Master Wind Controller (`templates/blender/scene_bootstrap.py`):** One Empty drives wind force, curl turbulence, gust envelope, wind-shadow obstacle helper, and rain slant `atan(v_wind / v_fall)`.
- **Speed-of-Sound Foley:** Every `eventLog` impact computes `audioDelayFrames = round(cameraDistanceM / (343 / fps))` (`~14.3 m/frame` at `24 fps`).
- **Pre-Render Auditor (`scripts/audit_scene.py`):** Flags unapplied scale, wrong FPS/pre-roll, non-AgX, shutter `!= 0.5`, direct video output, floating/penetrating ground contacts, solver explosions, and audio offset mismatches.
- **Quota-Safe Visual Review (`scripts/verify-shot.ps1`):** Generates **one** tiled `frames/contact_sheet.png` before approving full resumable PNG/EXR renders, then encodes clean watermark-free H.264 MP4s locally.
- **Free Cloud Track (`scripts/cloud-handoff.ps1`):** Packages `first_frame.png` + optional `depth_*.png` for Kaggle T4x2 (`4n+1` for `Wan 2.2`, `8n+1` for experimental `LTX-2.5`).

---

## Security & Privacy

- **Localhost MCP only:** Port `9876` must bind strictly to `127.0.0.1`. `doctor.ps1` fails if exposed on any external interface.
- **Defense-in-depth safe mode:** `BLENDER_MCP_SAFE_MODE=1` is enabled in `.mcp.json` and `.claude/settings.json`. Note upstream `mcp-for-blender` issue `#447` bypass risk — always treat third-party asset metadata and downloaded files as untrusted.
- **One-time folder trust & MCP approval:** Review `.mcp.json` and `.claude/settings.json` on first launch; `.claude/settings.json` contains **zero** `SessionStart` install/network hooks.
- **Never run `claude -p` on unreviewed clones** of third-party repositories.
- **Zero output watermarks, zero telemetry, zero PII in git:** `.claude/machine-profile.json`, `.claude/blender-caps.json`, `.claude/.state/`, renders, and `kaggle.json` are git-ignored. Never commit `HF_TOKEN` or `kaggle.json`.
- **Pre-publish QA:** Run `.\scripts\release-check.ps1` to verify all 8 automated release gates.

---

## Credits & License

- **License:** MIT — `Copyright (c) 2026 Abhay Jangid` (see [LICENSE](LICENSE))
- **Third-Party Tools & Free Asset Libraries:**
  - [Blender](https://www.blender.org/) (GPL)
  - [mcp-for-blender](https://github.com/ahujasid/mcp-for-blender) by Siddharth Ahuja (`ahujasid`)
  - [HyperFrames](https://www.npmjs.com/package/hyperframes) · [FFmpeg](https://ffmpeg.org/) · [uv](https://github.com/astral-sh/uv) · [Node.js](https://nodejs.org/) · [Git for Windows](https://gitforwindows.org/) · [Claude Code](https://docs.anthropic.com/en/docs/claude-code)
  - [KayKit](https://kaylousberg.itch.io/) · [Quaternius](https://quaternius.com/) · [Kenney](https://kenney.nl/assets) · [Poly Haven](https://polyhaven.com/) · [Sonniss GDC](https://sonniss.com/gameaudiogdc/)
  - [Wan 2.2 TI2V-5B](https://huggingface.co/Wan-AI/Wan2.2-TI2V-5B-Diffusers) (Apache-2.0) · [LTX-2.5](https://huggingface.co/Lightricks/LTX-2.5-Diffusers) (LTX-2.x Community License)
