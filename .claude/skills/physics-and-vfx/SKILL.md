---
name: physics-and-vfx
description: Build scale-locked physics, the 5-layer Master Wind Controller, proxy cloth cages, rigid-body impacts, VFX coupling, and Blender 5.x-safe compositing.
---

# Physics & VFX

Read `.claude/machine-profile.json`, `.claude/blender-caps.json`, and `scene_manifest.json` first. Run `templates/blender/scene_bootstrap.py` to initialize metric units, pre-roll, and wind.

## Non-Negotiable Physics Rules

- **Scale & Transforms:** Lock `metricScale = 1.0` (`1m` units). Apply scale `(1,1,1)` (`Ctrl+A -> Scale`) on every mesh, armature, and collider *before* adding physics.
- **5-Layer Master Wind Controller:** Drive every wind force, gust, turbulence field, cloth cage, particle emitter, and rain slant (`atan(v_wind / v_fall)`) from the single `MasterWind_Controller` Empty. Place `Wind_ShadowObstacle_Helper` leeward of walls/parapets to shelter secondary cloth/debris.
- **Proxy Cloth Cages:** Never simulate high-poly cloaks/garments directly. Simulate a low-poly proxy cage and bind the hero mesh via `Surface Deform` or `Mesh Deform`. Always include **24–48 frames of pre-roll warmup** so cloth settles before action.
- **Rigid Body Stability:** Use sleep-until-hit activation, convex hull/primitive colliders, and raised substeps/solver iterations to prevent tunneling or explosions. Bake strictly in `bakeOrder`: `RIGID_BODY` → `CLOTH_PROXY` → `PARTICLES_FX` (saving checkpoints between stages).
- **Scripted Impact Coupling:** At each `eventLog` contact frame, couple: (1) local debris bursts, (2) Geometry Nodes sparks/splashes, (3) subtle damped camera impulse, and (4) persistent aftermath marks/puddle displacement.
- **Tier Budget:** Use animated smoke/dust cards instead of heavy Mantaflow fluid domains on **Tier 1–2**.

## Blender 5.x-Safe Compositor

- Read `compositorOutputNode` from `.claude/blender-caps.json` (`CompositorNodeGroupOutput` on 5.x vs `CompositorNodeComposite` on 4.5); see `templates/blender/depth_and_firstframe.py`.
- Keep grading restrained: subtle `Glare` (fog glow), depth `Mist`, tiny `Lens Distortion` dispersion, and physical camera DOF tracked to `focusTargetObject`.

