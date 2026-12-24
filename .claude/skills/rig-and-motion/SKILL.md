---
name: rig-and-motion
description: Assemble CC0 starter rigs, modular bone-socket props, IK foot locks, NLA animation blending, and physically grounded character motion.
---

# Rig & Motion

Read `.claude/machine-profile.json` and `scene_manifest.json` first. Default strictly to free `$0` starter rigs indexed in `assets/manifest.json` (never build full humanoids from scratch unless requested).

## Default Rig Pipeline

1. **Characters:** KayKit Adventurers (`CC0`), Quaternius Ultimate Animated Characters, Kenney Character Packs (`CC0`), or Mixamo (`FBX` fallback).
2. **Modular Attachments:** Parent helmets, pauldrons, shields, and props cleanly to bone sockets (`head`, `hand.L`, `hand.R`, `spine`) with applied `(1,1,1)` scale.
3. **Controls & Retargeting:** Use Rigify / IK foot locks with explicit knee and elbow pole targets. Blend base clips from Quaternius **Universal Animation Library 1 & 2** or KayKit animations via the **NLA editor** (keep keyframes additive on top of NLA strips).

## Motion Quality Rules

- **Anatomical Limits:** Respect natural joint ranges (no hyper-extended elbows/knees or snapped wrists).
- **Weight & Grounding:** Transfer center-of-mass (CoM) over the support foot *before* lifting the opposite foot. Zero sliding feet during planted frames (verify against floor mesh with `audit_scene.py`).
- **Timing & Polish:**
  - Offset secondary motion (head, cloak, weapon tip, shoulders) by **2–5 frames** for overlapping action.
  - Break T-pose symmetry with subtle hip/shoulder counter-tilt (**asymmetric poses**).
  - Add **moving holds** (subtle chest breathing, periodic eye blinks, eye-leads-head saccades).
  - Use **Bezier** interpolation with eased arcs — never leave robotic `LINEAR` keyframes on organic movement.

