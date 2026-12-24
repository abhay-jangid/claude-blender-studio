"""Headless Blender Pre-Render Scene Auditor for CLAUDE BLENDER STUDIO.

Usage:
    blender --background <file.blend> --python scripts/audit_scene.py -- \
        --manifest <scene_manifest.json> \
        --profile .claude/machine-profile.json \
        --out <audit_report.json>

Writes a UTF-8 (no BOM) JSON report and prints a concise PASS/WARN/FAIL summary.
Exit code: 0 on PASS/WARN, 2 on any FAIL.
Compiles cleanly outside Blender (bpy is imported inside main()).
"""

from __future__ import annotations

import argparse
import json
import math
import os
import sys
from typing import Any, Dict, List, Optional, Tuple


SPEED_OF_SOUND_MS = 343.0
SCALE_TOLERANCE = 0.001
MOTION_BLUR_SHUTTER_TARGET = 0.5
VIDEO_FORMATS = {"FFMPEG", "AVI_JPEG", "AVI_RAW", "H264", "MPEG", "XVID", "THEORA"}
SEQUENCE_FORMATS = {"PNG", "OPEN_EXR", "OPEN_EXR_MULTILAYER"}


def _parse_args(argv: List[str]) -> argparse.Namespace:
    if "--" in argv:
        tail = argv[argv.index("--") + 1 :]
    else:
        tail = []
    parser = argparse.ArgumentParser(description="Pre-render Blender scene auditor.")
    parser.add_argument("--manifest", default="", help="Path to scene_manifest.json")
    parser.add_argument(
        "--profile",
        default=os.path.join(".claude", "machine-profile.json"),
        help="Path to .claude/machine-profile.json",
    )
    parser.add_argument("--out", default="audit_report.json", help="Output JSON report path")
    parser.add_argument(
        "--max-jump-meters",
        type=float,
        default=15.0,
        help="Max realistic object jump per frame before flagging solver explosion.",
    )
    return parser.parse_args(tail)


def _read_json(path: str) -> Optional[Dict[str, Any]]:
    if not path or not os.path.isfile(path):
        return None
    try:
        with open(path, "r", encoding="utf-8-sig") as fh:
            data = json.load(fh)
        return data if isinstance(data, dict) else None
    except Exception:
        return None


def _write_json(path: str, payload: Dict[str, Any]) -> None:
    abs_path = os.path.abspath(path)
    parent = os.path.dirname(abs_path)
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(abs_path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(payload, fh, indent=2)
        fh.write("\n")


def _add_check(
    checks: List[Dict[str, str]],
    category: str,
    name: str,
    status: str,
    message: str,
    fix: str = "",
) -> None:
    checks.append(
        {
            "category": category,
            "name": name,
            "status": status,
            "message": message,
            "fix": fix,
        }
    )


def _tier_max_texture_size(profile: Optional[Dict[str, Any]]) -> Tuple[int, int]:
    tier_level = 1
    if profile and isinstance(profile.get("tier"), dict):
        try:
            tier_level = int(profile["tier"].get("level", 1))
        except Exception:
            tier_level = 1
    if tier_level <= 1:
        return tier_level, 1024
    if tier_level == 2:
        return tier_level, 2048
    return tier_level, 4096


def _has_physics_modifiers(obj: Any) -> bool:
    if getattr(obj, "rigid_body", None) is not None:
        return True
    if getattr(obj, "collision", None) is not None:
        return True
    phys_types = {"CLOTH", "SOFT_BODY", "FLUID", "COLLISION", "PARTICLE_SYSTEM", "DYNAMIC_PAINT"}
    for mod in getattr(obj, "modifiers", []):
        if str(getattr(mod, "type", "")) in phys_types:
            return True
    return False


def _is_agx_available(scene: Any) -> bool:
    try:
        prop = scene.view_settings.bl_rna.properties["view_transform"]
        return any(str(item.identifier).lower() == "agx" for item in prop.enum_items)
    except Exception:
        return False


def _get_vse_strips(scene: Any) -> List[Any]:
    seq_ed = getattr(scene, "sequence_editor", None)
    if seq_ed is None:
        return []
    # Blender 5.x may expose strips alongside or replacing sequences
    for attr in ("strips_all", "strips", "sequences_all", "sequences"):
        items = getattr(seq_ed, attr, None)
        if items is not None:
            try:
                return list(items)
            except Exception:
                continue
    return []


def _audit_transforms(bpy: Any, checks: List[Dict[str, str]]) -> None:
    bad: List[str] = []
    for obj in bpy.data.objects:
        is_target = obj.type in ("MESH", "ARMATURE") or _has_physics_modifiers(obj)
        if not is_target:
            continue
        sx, sy, sz = (float(obj.scale[0]), float(obj.scale[1]), float(obj.scale[2]))
        if (
            abs(sx - 1.0) > SCALE_TOLERANCE
            or abs(sy - 1.0) > SCALE_TOLERANCE
            or abs(sz - 1.0) > SCALE_TOLERANCE
        ):
            bad.append(f"{obj.name} ({sx:.3f}, {sy:.3f}, {sz:.3f})")

    if bad:
        sample = ", ".join(bad[:8])
        extra = f" (+{len(bad) - 8} more)" if len(bad) > 8 else ""
        _add_check(
            checks,
            "Transforms",
            "Applied Scale (1,1,1)",
            "FAIL",
            f"{len(bad)} object(s) have unapplied scale: {sample}{extra}",
            "Apply scale in Object Mode (Ctrl+A -> Scale) before baking physics or rendering.",
        )
    else:
        _add_check(
            checks,
            "Transforms",
            "Applied Scale (1,1,1)",
            "PASS",
            "All mesh, armature, and collider objects have scale (1,1,1).",
        )


def _audit_timeline_and_render(
    scene: Any,
    manifest: Optional[Dict[str, Any]],
    checks: List[Dict[str, str]],
) -> None:
    scene_fps = float(scene.render.fps) / max(1.0, float(scene.render.fps_base))
    target_fps = float(manifest.get("fps", 24)) if manifest else 24.0
    if abs(scene_fps - target_fps) > 0.05:
        _add_check(
            checks,
            "Timeline",
            "Locked FPS",
            "FAIL",
            f"Scene FPS ({scene_fps:.2f}) != manifest FPS ({target_fps:.2f}).",
            f"Set scene.render.fps = {int(round(target_fps))} and fps_base = 1.0.",
        )
    else:
        _add_check(
            checks,
            "Timeline",
            "Locked FPS",
            "PASS",
            f"Scene FPS matches target ({scene_fps:.2f} fps).",
        )

    # Pre-roll check when physics modifiers exist
    pre_roll = int(manifest.get("preRollFrames", 24)) if manifest else 24
    phys_objs = [o for o in scene.objects if _has_physics_modifiers(o)]
    if phys_objs:
        event_frames = []
        if manifest:
            for ev in manifest.get("eventLog", []):
                try:
                    event_frames.append(int(ev.get("frame", 1)))
                except Exception:
                    pass
        first_action_frame = min(event_frames) if event_frames else 1
        required_start = first_action_frame - pre_roll
        if int(scene.frame_start) > required_start:
            _add_check(
                checks,
                "Physics",
                "Pre-Roll Warmup",
                "FAIL",
                f"{len(phys_objs)} physics object(s) present, but frame_start ({scene.frame_start}) > required warmup start ({required_start}) for {pre_roll}-frame pre-roll.",
                f"Extend frame_start (and point caches) back by {pre_roll} frames so cloth/rigid bodies settle before action.",
            )
        else:
            _add_check(
                checks,
                "Physics",
                "Pre-Roll Warmup",
                "PASS",
                f"Pre-roll warmup satisfied (frame_start={scene.frame_start}, preRoll={pre_roll}).",
            )
    else:
        _add_check(
            checks,
            "Physics",
            "Pre-Roll Warmup",
            "PASS",
            "No physics modifiers detected requiring warmup.",
        )

    # AgX color management check
    use_agx_req = True
    if manifest and isinstance(manifest.get("lighting"), dict):
        use_agx_req = bool(manifest["lighting"].get("useAgX", True))
    if use_agx_req and _is_agx_available(scene):
        vt = str(getattr(scene.view_settings, "view_transform", ""))
        if vt.lower() != "agx":
            _add_check(
                checks,
                "Color",
                "AgX View Transform",
                "FAIL",
                f"View transform is '{vt}', expected 'AgX'.",
                "Set scene.view_settings.view_transform = 'AgX'.",
            )
        else:
            _add_check(checks, "Color", "AgX View Transform", "PASS", "AgX is active.")
    else:
        _add_check(
            checks,
            "Color",
            "AgX View Transform",
            "WARN",
            "AgX not available or disabled in manifest.",
        )

    # Motion blur shutter = 0.5 (180-deg shutter) when enabled
    if bool(getattr(scene.render, "use_motion_blur", False)):
        shutter = float(getattr(scene.render, "motion_blur_shutter", 0.0))
        if abs(shutter - MOTION_BLUR_SHUTTER_TARGET) > 0.01:
            _add_check(
                checks,
                "Camera",
                "Motion Blur Shutter",
                "FAIL",
                f"Motion blur shutter is {shutter:.3f}, expected 0.500 (180 deg).",
                "Set scene.render.motion_blur_shutter = 0.5.",
            )
        else:
            _add_check(
                checks,
                "Camera",
                "Motion Blur Shutter",
                "PASS",
                "Motion blur shutter locked at 0.500 (180 deg).",
            )
    else:
        _add_check(
            checks,
            "Camera",
            "Motion Blur Shutter",
            "PASS",
            "Motion blur disabled (enable with shutter=0.5 for final renders).",
        )

    # Image sequence vs direct video check
    file_fmt = str(getattr(scene.render.image_settings, "file_format", "")).upper()
    if file_fmt in VIDEO_FORMATS:
        _add_check(
            checks,
            "Output",
            "Resumable Image Sequence",
            "FAIL",
            f"Direct video output detected ({file_fmt}). Crashes lose entire renders.",
            "Set output format to PNG or OPEN_EXR image sequence and encode MP4 via scripts/verify-shot.ps1 -Mode Encode.",
        )
    elif file_fmt in SEQUENCE_FORMATS:
        _add_check(
            checks,
            "Output",
            "Resumable Image Sequence",
            "PASS",
            f"Output format is resumable sequence ({file_fmt}).",
        )
    else:
        _add_check(
            checks,
            "Output",
            "Resumable Image Sequence",
            "WARN",
            f"Unusual output format '{file_fmt}'; prefer PNG or OPEN_EXR.",
        )


def _audit_contacts_and_explosions(
    bpy: Any,
    scene: Any,
    manifest: Optional[Dict[str, Any]],
    max_jump: float,
    checks: List[Dict[str, str]],
) -> None:
    try:
        from mathutils import Vector  # type: ignore
    except Exception:
        _add_check(
            checks,
            "Physics",
            "Contact & Explosion Probes",
            "WARN",
            "mathutils unavailable; skipped raycast and jump checks.",
        )
        return

    depsgraph = None
    try:
        depsgraph = bpy.context.evaluated_depsgraph_get()
    except Exception:
        pass

    orig_frame = int(scene.frame_current)

    # Contact check at eventLog impact frames
    contact_issues: List[str] = []
    contact_checked = 0
    if manifest and depsgraph is not None:
        for ev in manifest.get("eventLog", []):
            ev_id = str(ev.get("id", "event"))
            mat_pair = str(ev.get("materialPair", "")).lower()
            impulse = ev.get("impulseVector", [0, 0, 0])
            # Skip purely atmospheric events (e.g. thunder/lightning)
            if "atmospheric" in mat_pair or "thunder" in ev_id.lower():
                continue
            if not isinstance(impulse, list) or len(impulse) < 3:
                continue
            if abs(float(impulse[2])) < 0.1 and "impact" not in ev_id.lower() and "land" not in ev_id.lower():
                continue
            xyz = ev.get("worldXyz", [0, 0, 0])
            if not isinstance(xyz, list) or len(xyz) < 3:
                continue

            frame = int(ev.get("frame", orig_frame))
            scene.frame_set(frame)
            depsgraph.update()
            origin = Vector((float(xyz[0]), float(xyz[1]), float(xyz[2]) + 0.5))
            direction = Vector((0.0, 0.0, -1.0))
            hit, loc, _norm, _idx, _hit_obj, _mat = scene.ray_cast(depsgraph, origin, direction, distance=5.0)
            contact_checked += 1
            if hit:
                gap = float(xyz[2]) - float(loc.z)
                if gap > 0.02:
                    contact_issues.append(f"{ev_id}@f{frame}: floating {gap:.3f}m above surface")
                elif gap < -0.05:
                    contact_issues.append(f"{ev_id}@f{frame}: penetrates {abs(gap):.3f}m below surface")
            else:
                _add_check(
                    checks,
                    "Physics",
                    f"Contact ({ev_id})",
                    "WARN",
                    f"No ground geometry found below worldXyz at frame {frame}.",
                )

    if contact_issues:
        _add_check(
            checks,
            "Physics",
            "Ground Contact Check",
            "FAIL",
            "; ".join(contact_issues),
            "Snap contact feet/props cleanly to the floor mesh (gap <= 0.02m, penetration <= 0.05m).",
        )
    elif contact_checked > 0:
        _add_check(
            checks,
            "Physics",
            "Ground Contact Check",
            "PASS",
            f"All {contact_checked} contact event(s) within tolerance.",
        )

    # Solver explosion check: consecutive frame delta on simulated/animated objects
    targets = [
        o
        for o in scene.objects
        if o.type in ("MESH", "ARMATURE", "EMPTY")
        and (_has_physics_modifiers(o) or getattr(o, "animation_data", None) is not None)
    ]
    explosions: List[str] = []
    if targets:
        start = int(scene.frame_start)
        end = int(scene.frame_end)
        total = max(1, end - start)
        step = max(1, total // 60)
        prev_pos: Dict[str, Any] = {}
        for f in range(start, end + 1, step):
            scene.frame_set(f)
            for o in targets:
                pos = o.matrix_world.translation.copy()
                if o.name in prev_pos:
                    dist = (pos - prev_pos[o.name]).length
                    # Scale threshold proportionally by frame step
                    if dist > max_jump * step:
                        explosions.append(f"{o.name}@f{f} jumped {dist:.2f}m")
                prev_pos[o.name] = pos

    scene.frame_set(orig_frame)

    if explosions:
        sample = "; ".join(explosions[:6])
        _add_check(
            checks,
            "Physics",
            "Solver Explosion Check",
            "FAIL",
            f"Unrealistic frame-to-frame jump(s): {sample}",
            "Increase Rigid Body substeps/solver iterations, verify applied scale (1,1,1), and bake in manifest bakeOrder.",
        )
    else:
        _add_check(
            checks,
            "Physics",
            "Solver Explosion Check",
            "PASS",
            f"No solver explosions across {len(targets)} tracked object(s).",
        )


def _audit_materials_and_tier_budget(
    bpy: Any,
    profile: Optional[Dict[str, Any]],
    checks: List[Dict[str, str]],
) -> None:
    tier_level, max_tex = _tier_max_texture_size(profile)

    # Hero Principled BSDF albedo & roughness checks
    albedo_warns: List[str] = []
    rough_warns: List[str] = []
    for mat in bpy.data.materials:
        if not getattr(mat, "use_nodes", False) or getattr(mat, "node_tree", None) is None:
            continue
        for node in mat.node_tree.nodes:
            if getattr(node, "type", "") != "BSDF_PRINCIPLED":
                continue
            bc = node.inputs.get("Base Color")
            if bc is not None and not bc.is_linked:
                vals = list(bc.default_value)[:3]
                lum = 0.2126 * float(vals[0]) + 0.7152 * float(vals[1]) + 0.0722 * float(vals[2])
                if lum < 0.02 or max(float(vals[0]), float(vals[1]), float(vals[2])) > 0.88:
                    albedo_warns.append(f"{mat.name} (lum={lum:.3f})")
            rg = node.inputs.get("Roughness")
            if rg is not None and not rg.is_linked:
                rv = float(rg.default_value)
                if rv <= 0.001 or rv >= 0.999:
                    rough_warns.append(f"{mat.name} (rough={rv:.2f})")

    if albedo_warns:
        _add_check(
            checks,
            "Lookdev",
            "Physical Linear Albedo",
            "WARN",
            f"{len(albedo_warns)} unlinked material(s) outside [0.02, 0.88]: {', '.join(albedo_warns[:6])}",
            "Keep linear albedo inside 0.02-0.85 for AgX highlights and realistic bounces.",
        )
    else:
        _add_check(
            checks,
            "Lookdev",
            "Physical Linear Albedo",
            "PASS",
            "Unlinked Principled BSDF albedos within physical range.",
        )

    if rough_warns:
        _add_check(
            checks,
            "Lookdev",
            "Roughness Variation",
            "WARN",
            f"{len(rough_warns)} material(s) have flat extreme roughness (0 or 1): {', '.join(rough_warns[:6])}",
            "Add subtle procedural noise/wear variation into Roughness.",
        )
    else:
        _add_check(
            checks,
            "Lookdev",
            "Roughness Variation",
            "PASS",
            "No extreme zero-variation roughness materials found.",
        )

    # Image texture resolution vs Tier cap
    oversized: List[str] = []
    for img in bpy.data.images:
        try:
            w, h = int(img.size[0]), int(img.size[1])
            if w > max_tex or h > max_tex:
                oversized.append(f"{img.name} ({w}x{h})")
        except Exception:
            continue
    if oversized:
        _add_check(
            checks,
            "Budget",
            "Tier Texture Resolution",
            "WARN",
            f"Tier {tier_level} cap is {max_tex}px; found {len(oversized)} larger texture(s): {', '.join(oversized[:6])}",
            f"Downscale or re-pull {max_tex}px Poly Haven maps for smooth VRAM/RAM headroom.",
        )
    else:
        _add_check(
            checks,
            "Budget",
            "Tier Texture Resolution",
            "PASS",
            f"All loaded textures fit Tier {tier_level} cap ({max_tex}px).",
        )

    # Heavy Mantaflow fluid domains on Tier 1-2
    fluid_objs = []
    for obj in bpy.data.objects:
        for mod in getattr(obj, "modifiers", []):
            if str(getattr(mod, "type", "")) == "FLUID" and str(getattr(mod, "fluid_type", "")) == "DOMAIN":
                fluid_objs.append(obj.name)
    if tier_level <= 2 and fluid_objs:
        _add_check(
            checks,
            "Budget",
            "Mantaflow Fluid Domain",
            "WARN",
            f"Heavy Mantaflow domain(s) on Tier {tier_level}: {', '.join(fluid_objs)}",
            "Replace with animated smoke/dust cards or low-res baked proxy volume on Tier 1-2.",
        )
    else:
        _add_check(
            checks,
            "Budget",
            "Mantaflow Fluid Domain",
            "PASS",
            "No excessive fluid domains for detected Tier.",
        )


def _audit_audio_and_sos(
    scene: Any,
    manifest: Optional[Dict[str, Any]],
    checks: List[Dict[str, str]],
) -> None:
    if not manifest:
        return
    events = manifest.get("eventLog", [])
    if not events:
        return

    fps = float(scene.render.fps) / max(1.0, float(scene.render.fps_base))
    strips = _get_vse_strips(scene)
    sound_strips = [s for s in strips if str(getattr(s, "type", "")).upper() == "SOUND"]

    if not sound_strips:
        _add_check(
            checks,
            "Audio",
            "VSE Foley & Speed-of-Sound",
            "WARN",
            f"No VSE SOUND strips found for {len(events)} manifest eventLog entry(ies).",
            "Place frame-locked foley WAV strips in VSE offset by round(cameraDistanceM / (343 / fps)).",
        )
        return

    # Verify speed-of-sound delay for any strip whose name matches an event ID
    mismatches: List[str] = []
    matched = 0
    for ev in events:
        ev_id = str(ev.get("id", ""))
        if not ev_id:
            continue
        ev_frame = int(ev.get("frame", 1))
        dist_m = float(ev.get("cameraDistanceM", 0.0))
        expected_delay = int(round(dist_m / (SPEED_OF_SOUND_MS / max(1.0, fps))))
        expected_start = ev_frame + expected_delay

        for s in sound_strips:
            if ev_id.lower() in str(getattr(s, "name", "")).lower():
                matched += 1
                actual_start = int(getattr(s, "frame_start", 0))
                if abs(actual_start - expected_start) > 2:
                    mismatches.append(
                        f"{s.name}: starts f{actual_start}, expected f{expected_start} (+{expected_delay}f SoS delay)"
                    )

    if mismatches:
        _add_check(
            checks,
            "Audio",
            "VSE Speed-of-Sound Offset",
            "FAIL",
            "; ".join(mismatches),
            "Shift sound strips to event.frame + round(cameraDistanceM / (343 / fps)).",
        )
    else:
        _add_check(
            checks,
            "Audio",
            "VSE Speed-of-Sound Offset",
            "PASS",
            f"Found {len(sound_strips)} sound strip(s) ({matched} event-matched within +/-2 frames).",
        )


def main() -> int:
    args = _parse_args(sys.argv)
    try:
        import bpy  # type: ignore
    except Exception as exc:
        sys.stderr.write(f"audit_scene.py must run inside Blender (bpy unavailable: {exc})\n")
        return 1

    manifest = _read_json(args.manifest)
    profile = _read_json(args.profile)
    scene = bpy.context.scene
    checks: List[Dict[str, str]] = []

    if manifest is None and args.manifest:
        _add_check(
            checks,
            "Manifest",
            "scene_manifest.json",
            "WARN",
            f"Manifest not found or invalid JSON: {args.manifest}",
            "Provide a valid scene_manifest.json conforming to templates/scene_manifest.schema.json.",
        )

    _audit_transforms(bpy, checks)
    _audit_timeline_and_render(scene, manifest, checks)
    _audit_contacts_and_explosions(bpy, scene, manifest, float(args.max_jump_meters), checks)
    _audit_materials_and_tier_budget(bpy, profile, checks)
    _audit_audio_and_sos(scene, manifest, checks)

    pass_cnt = sum(1 for c in checks if c["status"] == "PASS")
    warn_cnt = sum(1 for c in checks if c["status"] == "WARN")
    fail_cnt = sum(1 for c in checks if c["status"] == "FAIL")

    report: Dict[str, Any] = {
        "schemaVersion": 1,
        "blenderVersion": str(getattr(bpy.app, "version_string", "unknown")),
        "blendFile": str(getattr(bpy.data, "filepath", "")),
        "manifestPath": args.manifest,
        "profilePath": args.profile,
        "summary": {
            "pass": pass_cnt,
            "warn": warn_cnt,
            "fail": fail_cnt,
            "result": "FAIL" if fail_cnt > 0 else ("WARN" if warn_cnt > 0 else "PASS"),
        },
        "checks": checks,
    }
    _write_json(args.out, report)

    print("=== CLAUDE BLENDER STUDIO :: PRE-RENDER AUDIT ===")
    for c in checks:
        print(f"  [{c['status']:<4}] {c['name']:<28} {c['message']}")
        if c["status"] != "PASS" and c["fix"]:
            print(f"         -> {c['fix']}")
    print(f"Summary: {pass_cnt} PASS | {warn_cnt} WARN | {fail_cnt} FAIL -> {os.path.abspath(args.out)}")
    return 2 if fail_cnt > 0 else 0


if __name__ == "__main__":
    raise SystemExit(main())

