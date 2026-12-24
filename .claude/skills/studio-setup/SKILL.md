---
name: studio-setup
description: Bootstrap, diagnose, audit live versions, and repair CLAUDE BLENDER STUDIO on Windows 10/11 (PowerShell 5.1 & 7 compatible).
---

# Studio Setup Skill

Use this skill when the user wants to set up, diagnose, verify, or repair `claude-blender-studio` on Windows 10/11.

## Core Commands

1. **Read-only diagnostics:**
   ```powershell
   .\scripts\doctor.ps1
   .\scripts\doctor.ps1 -Json
   ```
2. **Preview setup (zero installs, zero file/system mutations):**
   ```powershell
   .\scripts\setup.ps1 -DryRun -NonInteractive -SkipOptional
   ```
3. **Full interactive setup (resumable):**
   ```powershell
   .\scripts\setup.ps1
   ```
   Useful flags: `-NonInteractive`, `-SkipOptional`, `-Track 1,2` (or `5` for `full-studio`), `-ResetState`.
4. **Live version audit only (<=6s timeout per request, offline-safe):**
   ```powershell
   .\scripts\version-check.ps1
   .\scripts\version-check.ps1 -Json
   ```
5. **Hardware & profile refresh:**
   ```powershell
   .\scripts\user-profile.ps1
   ```
6. **Verify Blender API capabilities after Blender is installed:**
   ```powershell
   blender --background --factory-startup --python scripts/verify_api.py -- .claude/blender-caps.json
   ```

## Recovery Playbook

- **Exit code `2` (`ALMOST READY — ACTION NEEDED`):** Follow the exact fix command printed under each numbered issue, then rerun `.\scripts\setup.ps1` (resume state is saved in `.claude/.state/setup-state.json`).
- **Windows App Control / Smart App Control (OS error `4551` / Event ID `3077`):** `setup.ps1` automatically falls back from `uvx mcp-for-blender` to signed Python (`py -m pip install --upgrade mcp-for-blender` + `py -m blender_mcp install-addon`) and updates `.mcp.json` to run `py -m blender_mcp`.
- **Port `9876` bound to non-`127.0.0.1`:** Stop the offending process immediately and configure the Blender MCP addon host strictly to `127.0.0.1`. Do not run MCP tools until `.\scripts\doctor.ps1` reports `Port 9876` as `PASS`.
- **Legacy `blender-mcp` conflict:** Remove or stop using the legacy `blender-mcp` package and migrate to `ahujasid/mcp-for-blender`.
- **BOM or broken JSON errors:** Rewrite JSON files using `Write-JsonFile` / `Write-Utf8NoBom` from `scripts/ui-helpers.ps1` so UTF-8 has no BOM.
- **Claude Code update available:** Do **not** restart Claude Code mid-session. Finish setup first, then update after closing the session.

## Verification Checklist

- Confirm `.claude/machine-profile.json` and `.claude/blender-caps.json` exist and match the user's Tier (1-4) and Blender version.
- Confirm `.mcp.json` uses `mcp-for-blender` (or `py -m blender_mcp` on App Control fallback) with `BLENDER_MCP_SAFE_MODE=1` and zero UTF-8 BOM.
- Confirm `.claude/settings.json` has no `SessionStart` install/network hooks.

