---
name: cloud-render
description: Optional Track 4/5 workflow for free Kaggle T4x2 video generation (Wan2.2-TI2V-5B primary, LTX-2.5 experimental) from Blender handoff frames.
---

# Cloud Render (Optional — Track 4 `hybrid-photoreal` & Track 5 `full-studio`)

Use this skill only when offloading stylized/photoreal I2V clips to **Kaggle Free Tier GPU T4 x2** (`$0`). Never suggest paid GPU rentals or hosted inference APIs without explicit user opt-in and cost preview.

## Model Choice (Honest VRAM Guide)

- **Primary (Reliable on T4 x2):** `Wan-AI/Wan2.2-TI2V-5B-Diffusers` (`notebooks/wan22_kaggle_t4x2.ipynb`, Apache-2.0, **5B**, `torch.float16`, no HF gate or token required). Frame math: **`4n+1`** (`49`, `65`, `81`).
- **Experimental (Heavy on T4 x2):** `Lightricks/LTX-2.5-Diffusers` (`notebooks/ltx25_kaggle_t4x2.ipynb`, gated **22B** joint audio+video model; typically ~32 GB VRAM even in FP8). Requires accepting the LTX-2.x Community License on Hugging Face, adding **`HF_TOKEN`** in Kaggle **Add-ons → Secrets**, and aggressive CPU offload with short `480p`/`544p` clips. Frame math: **`8n+1`** (`49`, `73`).

## Step-by-Step Workflow

1. **Export Handoff Frames from Blender:**
   ```powershell
   blender --background <shot.blend> --python templates/blender/depth_and_firstframe.py -- --caps .claude/blender-caps.json --out-dir <shot_dir>/renders/handoff
   ```
2. **Verify Frame Math:**
   - Wan 2.2: `4n+1` (e.g., `49`, `65`, `81` @ 24fps).
   - LTX-2.5: `8n+1` (e.g., `49`, `73` @ 24fps).
3. **Prepare Handoff Bundle (git-ignored under `projects/`):**
   ```powershell
   .\scripts\cloud-handoff.ps1 -Mode Prepare -Model wan22 -ShotDir <shot_dir> -NumFrames 49 -DryRun
   .\scripts\cloud-handoff.ps1 -Mode Prepare -Model wan22 -ShotDir <shot_dir> -NumFrames 49
   ```
4. **Push / Run / Pull on Kaggle T4 x2:**
   - **Manual:** Import notebook on Kaggle → Accelerator **GPU T4 x2**, Internet **On** → upload `first_frame.png` → Run All.
   - **CLI (optional):**
     ```powershell
     .\scripts\cloud-handoff.ps1 -Mode Push   -Model wan22 -ShotDir <shot_dir> -KaggleUser <YOUR_HANDLE>
     .\scripts\cloud-handoff.ps1 -Mode Status -Model wan22 -ShotDir <shot_dir> -KaggleUser <YOUR_HANDLE>
     .\scripts\cloud-handoff.ps1 -Mode Pull   -Model wan22 -ShotDir <shot_dir> -KaggleUser <YOUR_HANDLE>
     ```
5. **Inspect & Finish:**
   - Run `quality-gate` single contact sheet via `.\scripts\verify-shot.ps1 -Mode ContactSheet -InputPath <shot_dir>\renders\cloud\output_wan22.mp4`.
   - Finish titles/captions in `templates/hyperframes/` or DaVinci Resolve Free.

## Credentials Rule

- Never commit `kaggle.json`, `HF_TOKEN`, or generated `kernel-metadata.json` containing personal handles. Keep secrets strictly in `%USERPROFILE%\.kaggle\kaggle.json` and Kaggle Secrets.

