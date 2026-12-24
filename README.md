# CLAUDE BLENDER STUDIO

![Version](https://img.shields.io/badge/version-0.2.0-blue) ![Platform](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D6) ![License](https://img.shields.io/badge/license-MIT-green)

**Created by Abhay Jangid**
Local-first, `$0`-default onboarding, hardware tiering, live version auditing, safe auto-setup, and MCP bridge for Blender + Claude Code on Windows.
**Phase 2 Complete (`v0.2.0`):** Cinema Rulebook (`scene_manifest.schema.json`), `audit_scene.py`, `verify-shot.ps1`, 7 lean studio skills, `$0` asset manifest, and Blender/HyperFrames starter templates.

> Built by Abhay Jangid — if this pack saved you hours, give the repo a Star on GitHub: https://github.com/abhay-jangid/claude-blender-studio

---

## Quick Start

### Path A — Claude Code (Recommended)

```powershell
git clone https://github.com/abhay-jangid/claude-blender-studio.git
cd claude-blender-studio
claude
```

Approve folder trust and the local `blender` MCP server when prompted, then ask Claude to run `studio-setup` (or run `.\scripts\setup.ps1 -DryRun` first).

### Path B — PowerShell (Direct, Zero Auto-Commit)

```powershell
git clone https://github.com/abhay-jangid/claude-blender-studio.git
cd claude-blender-studio
.\scripts\doctor.ps1
.\scripts\setup.ps1 -DryRun -NonInteractive -SkipOptional
.\scripts\setup.ps1
```

Works on **Windows PowerShell 5.1** and **PowerShell 7+**. No BOMs, no `Write-Progress` hangs, no paid API keys.

---

## Hardware Tiers (1–4)

`scripts/user-profile.ps1` inspects CPU, RAM, GPU/VRAM (`nvidia-smi` with `Win32_VideoController` fallback), pagefile, disk space, and Windows Code Integrity events read-only, then writes `.claude/machine-profile.json`:

| Tier | Profile | Hardware Baseline | Defaults | Best Fit |
| --- | --- | --- | --- | --- |
| **Tier 1** | Lightweight | iGPU or VRAM < 3.5 GB, or <= 4 cores & < 12 GB RAM | 24fps, 720p draft, 1K textures, EEVEE | HyperFrames motion graphics, low-poly drafts, hybrid Kaggle offloads |
| **Tier 2** | Mid-Range Creator | 4+ cores, 16+ GB RAM, ~3.5–6 GB non-RTX GPU | 24fps, 720p draft / 1080p final, 1K–2K PBR, EEVEE, proxy physics | Low-poly movies, clean hard-surface CGI, HyperFrames |
| **Tier 3** | RTX Creator | 6+ cores, 16+ GB RAM, RTX 6–11.9 GB VRAM | 24fps, 1080p, EEVEE / Cycles OptiX, 2K–4K hero PBR | 1080p Cycles hero shots, hard-surface CGI, low-poly shorts |
| **Tier 4** | Studio Workstation | 8+ cores, 32+ GB RAM, RTX >= 12 GB VRAM | 24fps, 1080p / 4K, Cycles OptiX | Heavy Cycles animations, dense PBR & simulations |

### Studio Tracks

1. `motion-graphics` — HyperFrames + FFmpeg
2. `low-poly-movie` — Blender 5.2 LTS + Rig/Physics/Foley
3. `hard-surface-cgi` — Blender 5.2 LTS + PBR/Rigid Body
4. `hybrid-photoreal` — Blender 5.2 LTS + free Kaggle T4x2 LTX-2.5 / Wan 2.2
5. `full-studio` — All Tier-matched tools

---

## Live Version Audit

`scripts/version-check.ps1` queries live stable releases (`<= 6s` timeout per request, ignoring `-rc`, `alpha`, and `beta` prereleases). If you are offline or rate-limited, checks gracefully report `UNKNOWN (offline)` without hanging:

- **Blender:** scans `PATH`, `Program Files\Blender Foundation\*`, and `LocalAppData\Programs\Blender*`; recommends **5.2 LTS** on Tier 1–2 and supports side-by-side **5.3.x** installs.
- **`mcp-for-blender`:** checks latest stable release and never auto-downgrades.
- **Node.js LTS** (requires `>= 22.19` for HyperFrames; accepts active LTS 22/24/26), **Git**, **Python** (warns & skips risky major/minor jumps in `[A]`), **uv / uvx**, **FFmpeg**, **HyperFrames CLI**, and **Claude Code** (warns not to restart mid-session).
- **Optional:** **Kaggle CLI** (Track 4 only) and **DaVinci Resolve Free** (detect only: `MANUAL - Backup project library first`).

---

## Security & Privacy

- **Zero watermarks, zero telemetry, zero PII in git:** `.claude/machine-profile.json`, `.claude/blender-caps.json`, `.claude/settings.local.json`, `.claude/.state/`, renders, and credentials are git-ignored.
- **Localhost MCP only:** Port `9876` must bind strictly to `127.0.0.1`. `doctor.ps1` fails if exposed on any non-localhost interface.
- **`BLENDER_MCP_SAFE_MODE=1`:** Enabled in both `.mcp.json` and `.claude/settings.json` as defense-in-depth (upstream issue `#447` notes bypass risks — always treat third-party asset metadata as untrusted).
- **App Control / Smart App Control fallback:** If unsigned `uvx` is blocked (OS error `4551` / Event ID `3077`), `setup.ps1` falls back automatically to signed Python (`py -m pip install --upgrade mcp-for-blender` + `py -m blender_mcp install-addon`).
- **No unsafe hooks:** `.claude/settings.json` contains no `SessionStart` auto-install or network-fetching hooks.
- **Safety warning:** Never run `claude -p` on unreviewed repository clones.

---

## License & Third-Party Credits

- **License:** MIT — `Copyright (c) 2026 Abhay Jangid` (see [LICENSE](LICENSE))
- **Third-Party Tools:**
  - [Blender](https://www.blender.org/) (GPL)
  - [mcp-for-blender](https://github.com/ahujasid/mcp-for-blender) by Siddharth Ahuja (`ahujasid`)
  - [uv](https://github.com/astral-sh/uv) by Astral
  - [FFmpeg](https://ffmpeg.org/) / [Gyan.FFmpeg](https://github.com/GyanD/codexffmpeg)
  - [Node.js](https://nodejs.org/), [Git for Windows](https://gitforwindows.org/), [HyperFrames](https://www.npmjs.com/package/hyperframes)
  - [Claude Code](https://docs.anthropic.com/en/docs/claude-code) by Anthropic

