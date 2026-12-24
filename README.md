<div align="center">

<img src="docs/hero-banner.svg" alt="Claude Blender Studio 3D VFX Banner" width="100%" />

<br />

<p>
  <a href="https://github.com/abhay-jangid/claude-blender-studio/releases">
    <img src="https://img.shields.io/badge/VERSION-1.0.0-EA7600?style=for-the-badge&amp;labelColor=0D1117" alt="Version 1.0.0" />
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/LICENSE-MIT-00E5FF?style=for-the-badge&amp;labelColor=0D1117" alt="MIT License" />
  </a>
  <a href="https://www.blender.org/download/lts/">
    <img src="https://img.shields.io/badge/BLENDER-5.2_LTS-EA7600?style=for-the-badge&amp;logo=blender&amp;logoColor=EA7600&amp;labelColor=0D1117" alt="Blender 5.2 LTS" />
  </a>
  <img src="https://img.shields.io/badge/POWERSHELL-5.1%2B-00E5FF?style=for-the-badge&amp;labelColor=0D1117" alt="Windows PowerShell 5.1+" />
  <img src="https://img.shields.io/badge/BUDGET-%240_LOCAL--FIRST-FFB703?style=for-the-badge&amp;labelColor=0D1117" alt="$0 Local-First" />
  <a href="https://github.com/abhay-jangid/claude-blender-studio/stargazers">
    <img src="https://img.shields.io/github/stars/abhay-jangid/claude-blender-studio?style=for-the-badge&amp;color=FFB703&amp;labelColor=0D1117" alt="GitHub Stars" />
  </a>
</p>

<p><strong>Direct 3D animations, physically grounded VFX, and frame-locked foley inside Blender with Claude Code — zero paid APIs, zero watermarks, zero guesswork.</strong></p>

<p>
  <a href="#quick-start">Quick Start</a> &nbsp;·&nbsp;
  <a href="#vfx-pipeline">VFX Pipeline</a> &nbsp;·&nbsp;
  <a href="#feature-showcase">Features</a> &nbsp;·&nbsp;
  <a href="#hardware-tiers">Hardware Tiers</a> &nbsp;·&nbsp;
  <a href="#the-8-lean-skills">8 Studio Skills</a> &nbsp;·&nbsp;
  <a href="#security--privacy">Security</a>
</p>

</div>

> [!TIP]
> **Built by Abhay Jangid** — if this studio pack saved you hours of Blender debugging, MCP setup, and physics blow-ups, give the repo a ⭐ **[Star on GitHub](https://github.com/abhay-jangid/claude-blender-studio)**!

<p align="center"><img src="docs/vfx-divider.svg" alt="" width="100%" /></p>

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

Works identically on **Windows PowerShell 5.1** and **PowerShell 7+** — zero UTF-8 BOMs, no `Write-Progress` hangs, no paid keys, and automatic signed-Python fallback if Windows App Control blocks `uvx`.

<p align="center"><img src="docs/vfx-divider.svg" alt="" width="100%" /></p>

## VFX Pipeline

```mermaid
flowchart LR
    A["Prompt Idea"] --> B["cinema-director<br/>(scene_manifest.json)"]
    B --> C["world-and-lookdev<br/>(AgX + 1K/2K PBR)"]
    C --> D["rig-and-motion<br/>(Low-Poly IK + NLA)"]
    D --> E["physics-and-vfx<br/>(5-Layer Wind + Proxy Cloth)"]
    E --> F["foley-and-sound<br/>(Speed-of-Sound VSE)"]
    F --> G["quality-gate<br/>(audit_scene.py + Contact Sheet)"]
    G --> H["PNG / EXR Sequence"]
    H --> I["H.264 MP4 / HyperFrames<br/>/ Free Kaggle T4x2"]

    style A fill:#111827,stroke:#00E5FF,color:#F8FAFC
    style B fill:#111827,stroke:#EA7600,color:#F8FAFC
    style C fill:#111827,stroke:#EA7600,color:#F8FAFC
    style D fill:#111827,stroke:#FFB703,color:#F8FAFC
    style E fill:#111827,stroke:#EA7600,color:#F8FAFC
    style F fill:#111827,stroke:#00E5FF,color:#F8FAFC
    style G fill:#111827,stroke:#FFB703,color:#F8FAFC
    style H fill:#111827,stroke:#00E5FF,color:#F8FAFC
    style I fill:#0D1117,stroke:#EA7600,color:#FFB703
```

<p align="center"><img src="docs/vfx-divider.svg" alt="" width="100%" /></p>

## Feature Showcase

| | |
| :--- | :--- |
| **🖥️ Adaptive Hardware Tiering**<br/>Read-only CPU/RAM/GPU/VRAM (`nvidia-smi` first, WMI fallback), pagefile, disk, and App Control scan automatically locks **Tier 1–4** defaults inside `.claude/machine-profile.json` and addresses you by name. | **🌬️ 5-Layer Real Wind & Physics**<br/>One `MasterWind_Controller` Empty drives wind force, curl turbulence, sinusoidal gust envelopes, leeward obstacle shelter, and exact rain slant `atan(v_wind / v_fall)` with proxy cloth cages and pre-roll warmup. |
| **🦴 Low-Poly Movie Rigs**<br/>Zero-cost CC0 starter pipeline (KayKit, Quaternius, Kenney, Mixamo) with bone-socket props, IK foot locks, pole targets, NLA blending, weight transfer, and Bezier arcs — zero sliding feet. | **🔊 Speed-of-Sound Foley**<br/>Every `eventLog` impact computes `audioDelayFrames = round(cameraDistanceM / (343 / fps))` (`~14.3 m/frame` at `24 fps`) with 3–4 layer transients, wind-coupled ambience, and Fairlight stem routing. |
| **🛡️ Pre-Render Physics Auditor**<br/>`scripts/audit_scene.py` catches unapplied scale, wrong FPS/pre-roll, non-AgX, shutter `!= 0.5`, direct video output, floating/penetrating contacts, solver explosions, and audio offset drift *before* rendering. | **☁️ Free Kaggle T4x2 Photoreal**<br/>Optional `cloud-handoff.ps1` packages `first_frame.png` + `depth_*.png` for **`Wan2.2-TI2V-5B`** (Apache-2.0, primary) or **`LTX-2.5`** (experimental 22B gated joint A/V) at `$0`. |

<p align="center"><img src="docs/vfx-divider.svg" alt="" width="100%" /></p>

## Showcase

<!-- Add docs/demo.gif here once recorded -->

> *Single-sheet contact verification (`scripts/verify-shot.ps1 -Mode ContactSheet`) inspects start, 25%, 50%, 75%, and end frames in one image before full resumable PNG/EXR rendering — protecting Claude Pro 5-hour/weekly quotas.*

<p align="center"><img src="docs/vfx-divider.svg" alt="" width="100%" /></p>

## Hardware Tiers

| Tier | Profile | Baseline Hardware | Local Defaults | Free Kaggle T4x2 | Honest Limits |
| :---: | :--- | :--- | :--- | :--- | :--- |
| **1** | **Lightweight** | iGPU or `< 3.5 GB` VRAM, or `≤ 4` cores & `< 12 GB` RAM | `24 fps` · `720p` draft · `1K` · EEVEE | Recommended for I2V | No heavy local Cycles, fluids, or 2K–4K PBR |
| **2** | **Mid-Range Creator** | `4+` cores · `16+ GB` RAM · `~3.5–6 GB` non-RTX | `24 fps` · `720p / 1080p` · `1K–2K` · EEVEE | Optional (Track 4) | Avoid long Cycles & Mantaflow domains |
| **3** | **RTX Creator** | `6+` cores · `16+ GB` RAM · RTX `6–11.9 GB` VRAM | `24 fps` · `1080p` · EEVEE / Cycles OptiX | Optional (Track 4) | Budget VRAM on dense 4K volumetrics |
| **4** | **Studio Workstation** | `8+` cores · `32+ GB` RAM · RTX `≥ 12 GB` VRAM | `24 fps` · `1080p / 4K` · Cycles OptiX | Optional (Track 4) | Avoid unbounded 8K texture packs |

**Tracks:** `[1] motion-graphics` · `[2] low-poly-movie` · `[3] hard-surface-cgi` · `[4] hybrid-photoreal` · `[5] full-studio`

<p align="center"><img src="docs/vfx-divider.svg" alt="" width="100%" /></p>

## The 8 Lean Skills

| Skill | Scope | Responsibility |
| :--- | :--- | :--- |
| `studio-setup` | Core · All tracks | Diagnostics, live version audit, resumable setup, App Control & port `9876` recovery |
| `cinema-director` | Core · All tracks | Shot list, lenses (24/35/50/85mm), Kelvin lighting, audio-first timing, `scene_manifest.json` |
| `world-and-lookdev` | Core · All tracks | Tier-capped Poly Haven PBR/HDRIs, linear albedo (`0.02–0.85`), rain wetness, AgX, dressing |
| `rig-and-motion` | Core · Tracks 2/4/5 | CC0 starter rigs, bone-socket props, IK foot locks, NLA blending, Bezier motion |
| `physics-and-vfx` | Core · Tracks 2/3/4/5 | `(1,1,1)` scale, 5-layer Master Wind Controller, proxy cloth cages, Blender 5.x compositor |
| `foley-and-sound` | Core · All tracks | Speed-of-sound VSE delays, 3–4 layer impacts, wind-coupled ambience, Fairlight stems |
| `quality-gate` | Core · All tracks | Mandatory `audit_scene.py` + single tiled contact sheet via `verify-shot.ps1` |
| `cloud-render` | **Optional · Tracks 4 & 5** | Free Kaggle T4x2 handoff (`Wan2.2-TI2V-5B` primary; `LTX-2.5` experimental gated 22B) |

<p align="center"><img src="docs/vfx-divider.svg" alt="" width="100%" /></p>

<details>
<summary><strong>📡 Live Version Audit &amp; Safe Auto-Setup Details</strong></summary>

<br />

- Queries live stable endpoints (`≤ 6s` timeout per request, ignoring `-rc`, `alpha`, and `beta` prereleases). If offline or rate-limited, gracefully reports `UNKNOWN (offline)` without hanging.
- **Blender:** Scans `PATH`, `Program Files\Blender Foundation\*`, and `LocalAppData\Programs\Blender*`; defaults Tier 1–2 to **5.2 LTS** (`blender-5.2.*-windows-x64.msi` fallback if absent from WinGet) and supports side-by-side **5.3.x**.
- **Update choices:** `[A]` Update all recommended (skips risky Python major/minor jumps), `[C]` Choose one-by-one, `[S]` Skip optional updates.
- **MCP Bridge (`ahujasid/mcp-for-blender`):** Uses `uvx mcp-for-blender` and automatically falls back to signed Python (`py -m pip install --upgrade mcp-for-blender` + `py -m blender_mcp install-addon`) if Smart App Control / OS error `4551` blocks `uvx`.
- **Single-command QA:** Run `.\scripts\release-check.ps1` to verify all 8 automated pre-publish gates.

</details>

<details>
<summary><strong>🔒 Security &amp; Privacy Details</strong></summary>

<br />

- **Localhost MCP socket only:** Port `9876` must bind strictly to `127.0.0.1`. `doctor.ps1` fails if exposed on any external interface.
- **Defense-in-depth safe mode:** `BLENDER_MCP_SAFE_MODE=1` is enabled in `.mcp.json` and `.claude/settings.json`. Note upstream `mcp-for-blender` issue `#447` bypass risk — always treat third-party asset metadata and downloaded files as untrusted.
- **No unsafe hooks:** `.claude/settings.json` contains **zero** `SessionStart` install or network-fetching hooks.
- **Never run `claude -p` on unreviewed clones** of third-party repositories.
- **Zero watermarks, zero telemetry, zero PII in git:** `.claude/machine-profile.json`, `.claude/blender-caps.json`, `.claude/.state/`, renders, and `kaggle.json` are git-ignored. Never commit `HF_TOKEN` or `kaggle.json`.

</details>

<details>
<summary><strong>📜 Credits &amp; MIT License</strong></summary>

<br />

- **License:** MIT — `Copyright (c) 2026 Abhay Jangid` (see [LICENSE](LICENSE)) · [CHANGELOG](CHANGELOG.md) · [CONTRIBUTING](CONTRIBUTING.md)
- **Open-Source Tools & Free Asset Libraries:**
  - [Blender](https://www.blender.org/) (GPL) · [mcp-for-blender](https://github.com/ahujasid/mcp-for-blender) (`ahujasid`) · [HyperFrames](https://www.npmjs.com/package/hyperframes) · [FFmpeg](https://ffmpeg.org/) · [uv](https://github.com/astral-sh/uv) · [Node.js](https://nodejs.org/) · [Git for Windows](https://gitforwindows.org/) · [Claude Code](https://docs.anthropic.com/en/docs/claude-code)
  - [KayKit](https://kaylousberg.itch.io/) · [Quaternius](https://quaternius.com/) · [Kenney](https://kenney.nl/assets) · [Poly Haven](https://polyhaven.com/) · [Sonniss GDC](https://sonniss.com/gameaudiogdc/)
  - [Wan 2.2 TI2V-5B](https://huggingface.co/Wan-AI/Wan2.2-TI2V-5B-Diffusers) (Apache-2.0) · [LTX-2.5](https://huggingface.co/Lightricks/LTX-2.5-Diffusers) (LTX-2.x Community License)

</details>

<p align="center">
  <img src="docs/vfx-divider.svg" alt="" width="100%" />
  <br />
  <sub>CLAUDE BLENDER STUDIO v1.0.0 · Crafted by <strong>Abhay Jangid</strong> · MIT License</sub>
</p>
