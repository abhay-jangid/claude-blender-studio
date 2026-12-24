"""Blender Scene Bootstrap & 5-Layer Master Wind Controller for CLAUDE BLENDER STUDIO.

Usage:
    blender --background --factory-startup --python templates/blender/scene_bootstrap.py -- \
        --manifest templates/scene_manifest.example.json \
        --profile .claude/machine-profile.json \
        --caps .claude/blender-caps.json \
        --save-blend projects/shot_010/shot_010_bootstrapped.blend

Degrades safely across Blender 4.5 / 5.2 LTS / 5.3.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import sys
from typing import Any, Dict, List, Optional


def _parse_args(argv: List[str]) -> argparse.Namespace:
    tail = argv[argv.index("--") + 1 :] if "--" in argv else []
    parser = argparse.ArgumentParser(description="Bootstrap a Blender shot from scene_manifest.json.")
    parser.add_argument("--manifest", required=True, help="Path to scene_manifest.json")
    parser.add_argument(
        "--profile",
        default=os.path.join(".claude", "machine-profile.json"),
        help="Path to .claude/machine-profile.json",
    )
    parser.add_argument(
        "--caps",
        default=os.path.join(".claude", "blender-caps.json"),
        help="Path to .claude/blender-caps.json",
    )
    parser.add_argument("--out-dir", default=os.path.join("renders", "frames"), help="Frame output folder")
    parser.add_argument("--save-blend", default="", help="Optional path to save bootstrapped .blend checkpoint")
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


def _tier_level(profile: Optional[Dict[str, Any]]) -> int:
    if profile and isinstance(profile.get("tier"), dict):
        try:
            return int(profile["tier"].get("level", 1))
        except Exception:
            return 1
    return 1


def _pick_eevee_engine(scene: Any, caps: Optional[Dict[str, Any]]) -> str:
    engines: List[str] = []
    if caps and isinstance(caps.get("renderEngines"), list):
        engines = [str(e) for e in caps["renderEngines"]]
    if not engines:
        try:
            prop = scene.render.bl_rna.properties["engine"]
            engines = [str(item.identifier) for item in prop.enum_items]
        except Exception:
            engines = []
    for candidate in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE"):
        if candidate in engines:
            return candidate
    return str(getattr(scene.render, "engine", "BLENDER_EEVEE"))


def _configure_scene_core(
    scene: Any,
    manifest: Dict[str, Any],
    profile: Optional[Dict[str, Any]],
    caps: Optional[Dict[str, Any]],
    out_dir: str,
) -> None:
    tier = _tier_level(profile)

    # 1. Locked metric scale: 1.0 = 1m
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = float(manifest.get("metricScale", 1.0))

    # 2. Locked FPS & pre-roll timeline
    fps = int(manifest.get("fps", 24))
    duration_sec = float(manifest.get("durationSeconds", 8.0))
    pre_roll = int(manifest.get("preRollFrames", 36))
    scene.render.fps = fps
    scene.render.fps_base = 1.0
    scene.frame_start = 1 - pre_roll if pre_roll > 0 else 1
    scene.frame_end = max(1, int(round(duration_sec * fps)))
    scene.frame_set(1)

    # 3. Aspect ratio & Tier-appropriate resolution
    aspect = str(manifest.get("aspectRatio", "16:9"))
    if tier <= 1:
        res_x, res_y = (720, 1280) if aspect == "9:16" else (1280, 720)
    else:
        res_x, res_y = (1080, 1920) if aspect == "9:16" else (1920, 1080)
    scene.render.resolution_x = res_x
    scene.render.resolution_y = res_y
    scene.render.resolution_percentage = 100

    # 4. AgX color management
    lighting = manifest.get("lighting", {}) if isinstance(manifest.get("lighting"), dict) else {}
    if bool(lighting.get("useAgX", True)):
        try:
            vt_prop = scene.view_settings.bl_rna.properties["view_transform"]
            if any(str(item.identifier).lower() == "agx" for item in vt_prop.enum_items):
                scene.view_settings.view_transform = "AgX"
        except Exception:
            pass

    # 5. 180-deg shutter -> motion blur shutter = 0.5
    cam_cfg = manifest.get("camera", {}) if isinstance(manifest.get("camera"), dict) else {}
    shutter_angle = float(cam_cfg.get("shutterAngleDeg", 180.0))
    scene.render.use_motion_blur = True
    scene.render.motion_blur_shutter = max(0.0, min(1.0, shutter_angle / 360.0))

    # 6. Tier-appropriate EEVEE settings (safe across 4.5 / 5.2 / 5.3)
    scene.render.engine = _pick_eevee_engine(scene, caps)
    eevee = getattr(scene, "eevee", None)
    if eevee is not None:
        if hasattr(eevee, "taa_render_samples"):
            eevee.taa_render_samples = 16 if tier <= 1 else (32 if tier == 2 else 64)
        if hasattr(eevee, "use_raytracing"):
            eevee.use_raytracing = tier >= 2
        if hasattr(eevee, "shadow_ray_count"):
            eevee.shadow_ray_count = 1 if tier <= 1 else 2
        if hasattr(eevee, "use_shadow_jitter_viewport"):
            eevee.use_shadow_jitter_viewport = True
        if hasattr(eevee, "use_shadows"):
            eevee.use_shadows = True

    # 7. Resumable image sequence (never direct video)
    out_fmt = str(manifest.get("outputFormat", "PNG_SEQUENCE")).upper()
    if out_fmt == "EXR_SEQUENCE":
        scene.render.image_settings.file_format = "OPEN_EXR"
    else:
        scene.render.image_settings.file_format = "PNG"
    scene.render.use_overwrite = False
    scene.render.use_placeholder = True
    os.makedirs(out_dir, exist_ok=True)
    shot_id = str(manifest.get("shotId", "shot"))
    scene.render.filepath = os.path.join(out_dir, f"{shot_id}_####")


def _ensure_collection(bpy: Any, name: str) -> Any:
    if name in bpy.data.collections:
        return bpy.data.collections[name]
    col = bpy.data.collections.new(name)
    bpy.context.scene.collection.children.link(col)
    return col


def build_master_wind_controller(bpy: Any, manifest: Dict[str, Any]) -> Optional[Any]:
    """Build the 5-Layer Master Wind Controller driven from scene_manifest.json."""
    wind = manifest.get("masterWind", {})
    if not isinstance(wind, dict) or not bool(wind.get("enabled", True)):
        return None

    col = _ensure_collection(bpy, "FX_MasterWind")
    fps = max(1, int(manifest.get("fps", 24)))
    direction_rad = math.radians(float(wind.get("directionDeg", 235.0)))
    elevation_rad = math.radians(float(wind.get("elevationDeg", 0.0)))
    base_speed = float(wind.get("baseSpeedMs", 6.5))
    gust_amp = float(wind.get("gustAmplitudeMs", 3.5))
    gust_period_sec = max(0.2, float(wind.get("gustPeriodSec", 4.2)))
    turb_strength = float(wind.get("turbulenceStrength", 1.4))
    turb_seed = int(wind.get("turbulenceSeed", 42))
    rain_fall = max(0.1, float(wind.get("rainFallSpeedMs", 8.5)))
    rain_slant_rad = math.atan(base_speed / rain_fall)
    rain_slant_deg = math.degrees(rain_slant_rad)

    # Layer 1: Master Empty with single-truth custom properties
    master = bpy.data.objects.new("MasterWind_Controller", None)
    master.empty_display_type = "ARROWS"
    master.empty_display_size = 1.5
    master.rotation_euler = (elevation_rad, 0.0, direction_rad)
    master["wind_speed_ms"] = base_speed
    master["gust_amplitude_ms"] = gust_amp
    master["gust_period_sec"] = gust_period_sec
    master["wind_direction_deg"] = float(wind.get("directionDeg", 235.0))
    master["turbulence_strength"] = turb_strength
    master["turbulence_seed"] = turb_seed
    master["rain_fall_speed_ms"] = rain_fall
    master["rain_slant_rad"] = rain_slant_rad
    master["rain_slant_deg"] = rain_slant_deg
    col.objects.link(master)

    # Layer 2: Primary Wind Force Field aligned to master direction
    wind_data = bpy.data.objects.new("Wind_Primary_Field", None)
    wind_data.parent = master
    wind_data.rotation_euler = (math.radians(90.0), 0.0, 0.0)
    col.objects.link(wind_data)
    bpy.ops.object.select_all(action="DESELECT")
    wind_data.select_set(True)
    bpy.context.view_layer.objects.active = wind_data
    try:
        bpy.ops.object.forcefield_toggle()
        wind_data.field.type = "WIND"
        wind_data.field.strength = base_speed
        wind_data.field.flow = 1.0
        wind_data.field.noise = 0.25
        wind_data.field.seed = turb_seed
    except Exception:
        pass

    # Layer 3: Curl Turbulence Force Field
    turb_obj = bpy.data.objects.new("Wind_Turbulence_Field", None)
    turb_obj.parent = master
    turb_obj.location = (0.0, 0.0, 1.5)
    col.objects.link(turb_obj)
    bpy.ops.object.select_all(action="DESELECT")
    turb_obj.select_set(True)
    bpy.context.view_layer.objects.active = turb_obj
    try:
        bpy.ops.object.forcefield_toggle()
        turb_obj.field.type = "TURBULENCE"
        turb_obj.field.strength = turb_strength
        turb_obj.field.size = 2.5
        turb_obj.field.flow = 0.5
        turb_obj.field.seed = turb_seed
    except Exception:
        pass

    # Layer 4: Height-gradient driver helper (sinusoidal gust envelope)
    grad_helper = bpy.data.objects.new("Wind_HeightGradient_Helper", None)
    grad_helper.parent = master
    grad_helper.location = (0.0, 0.0, 4.0)
    grad_helper["height_exponent"] = 0.28
    grad_helper["reference_height_m"] = 2.0
    col.objects.link(grad_helper)

    try:
        if getattr(wind_data, "field", None) is not None:
            fcurve = wind_data.field.driver_add("strength")
            drv = fcurve.driver
            drv.type = "SCRIPTED"
            v_base = drv.variables.new()
            v_base.name = "v_base"
            v_base.targets[0].id = master
            v_base.targets[0].data_path = '["wind_speed_ms"]'
            v_amp = drv.variables.new()
            v_amp.name = "v_amp"
            v_amp.targets[0].id = master
            v_amp.targets[0].data_path = '["gust_amplitude_ms"]'
            period_frames = max(6.0, gust_period_sec * fps)
            drv.expression = f"max(0.0, v_base + v_amp * sin(frame * 6.283185 / {period_frames:.2f}))"
    except Exception:
        pass

    # Layer 5: Wind-shadow obstacle helper + rain slant guide
    shadow_helper = bpy.data.objects.new("Wind_ShadowObstacle_Helper", None)
    shadow_helper.parent = master
    shadow_helper.location = (0.0, -2.0, 1.0)
    shadow_helper["shelter_length_multiplier"] = 4.0
    shadow_helper["notes"] = "Scale/place behind parapet walls to damp cloth/dust leeward of obstacles."
    col.objects.link(shadow_helper)

    rain_guide = bpy.data.objects.new("Rain_Direction_Guide", None)
    rain_guide.parent = master
    rain_guide.empty_display_type = "SINGLE_ARROW"
    rain_guide.rotation_euler = (math.pi - rain_slant_rad, 0.0, 0.0)
    rain_guide["slant_deg_from_vertical"] = rain_slant_deg
    rain_guide["formula"] = "atan(v_wind / v_fall)"
    col.objects.link(rain_guide)

    return master


def save_bake_checkpoint(bpy: Any, stage_name: str, out_dir: str, shot_id: str) -> str:
    """Save a staged bake checkpoint .blend following manifest bakeOrder."""
    os.makedirs(out_dir, exist_ok=True)
    safe_stage = str(stage_name).lower().replace(" ", "_")
    target = os.path.abspath(os.path.join(out_dir, f"{shot_id}_{safe_stage}.blend"))
    bpy.ops.wm.save_as_mainfile(filepath=target)
    return target


def main() -> int:
    args = _parse_args(sys.argv)
    try:
        import bpy  # type: ignore
    except Exception as exc:
        sys.stderr.write(f"scene_bootstrap.py must run inside Blender (bpy unavailable: {exc})\n")
        return 1

    manifest = _read_json(args.manifest)
    if manifest is None:
        sys.stderr.write(f"Failed to read manifest JSON: {args.manifest}\n")
        return 2
    profile = _read_json(args.profile)
    caps = _read_json(args.caps)
    scene = bpy.context.scene

    _configure_scene_core(scene, manifest, profile, caps, args.out_dir)
    build_master_wind_controller(bpy, manifest)

    print(
        f"Bootstrapped shot '{manifest.get('shotId', 'shot')}' "
        f"(FPS={scene.render.fps}, Frames={scene.frame_start}..{scene.frame_end}, "
        f"Res={scene.render.resolution_x}x{scene.render.resolution_y}, "
        f"Engine={scene.render.engine}, View={scene.view_settings.view_transform})"
    )

    if args.save_blend:
        save_path = os.path.abspath(args.save_blend)
        parent = os.path.dirname(save_path)
        if parent:
            os.makedirs(parent, exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=save_path)
        print(f"Saved checkpoint: {save_path}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())

