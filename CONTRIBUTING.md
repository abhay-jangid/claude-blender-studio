# Contributing to CLAUDE BLENDER STUDIO

Thank you for helping improve **claude-blender-studio**! Before opening a pull request, please follow the repository rules below.

## Engineering Rules

1. **Windows PowerShell 5.1 Compatibility (Mandatory):**
   - Every `scripts/*.ps1` script must use `Set-StrictMode -Version Latest` and run on both **Windows PowerShell 5.1** and **PowerShell 7+**.
   - Do **not** use PS 7-only syntax: null-coalescing (`??`, `??=`), bash chaining (`&&`, `||`), ternary operators, `ConvertFrom-Json -AsHashtable`, or multi-argument `Join-Path`.
   - Always pass `-Depth 8` to `ConvertTo-Json`.
   - Use `[AllowEmptyCollection()]` on mandatory collection parameters, and save caller parameters before dot-sourcing helper scripts.
   - Check `$LASTEXITCODE` explicitly on external CLI calls.

2. **Zero UTF-8 BOM on JSON, Notebooks, and `VERSION`:**
   - Never use `Set-Content -Encoding UTF8` in PowerShell 5.1.
   - Always write JSON/text outputs via `Write-Utf8NoBom` / `Write-JsonFile` from `scripts/ui-helpers.ps1`.

3. **Zero PII & Zero Hardcoded Paths:**
   - Never commit personal usernames, machine hostnames, absolute drive paths, `kaggle.json`, `HF_TOKEN`, or API keys.
   - Derive paths dynamically via `$PSScriptRoot`, `$env:USERPROFILE`, and `$env:SystemDrive`.

4. **`$0` Local-First Policy & Asset Licensing:**
   - Keep all defaults strictly free (`$0`) and local-first. Never wire paid APIs, keys, or credit-burning tools into default workflows.
   - **Never commit third-party copyrighted binary asset packs** (`.fbx`, `.wav`, `.mp3`, `.blend`, `.hdr`, `.exr`, `.mp4`, or `.zip` bundles). Instead, link official free sources with clear license notes in `assets/manifest.json`.

5. **Safe Hooks & MCP Security:**
   - Never place auto-installing or network-fetching commands inside `.claude/settings.json` `SessionStart` hooks.
   - Keep Blender MCP bound to `127.0.0.1:9876` with `BLENDER_MCP_SAFE_MODE=1`.

## Required Pre-PR Verification

Run the single-command QA gate before submitting any PR:

```powershell
.\scripts\release-check.ps1
```

All **8 gates** must pass with exit code `0`.

## License

By contributing, you agree that your contributions will be licensed under the repository's **MIT License** (`Copyright (c) 2026 Abhay Jangid`).

