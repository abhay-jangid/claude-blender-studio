"""Read-only Blender capability probe for CLAUDE BLENDER STUDIO.

Usage:
    blender --background --factory-startup --python scripts/verify_api.py -- <out_json>

Safely inspects Blender 4.5 / 5.2 / 5.3 API capabilities and writes UTF-8 (no BOM) JSON.
"""

from __future__ import annotations

import json
import os
import platform
import sys
from typing import Any, Dict, List


def _parse_output_path(argv: List[str]) -> str:
    if "--" in argv:
        idx = argv.index("--")
        tail = argv[idx + 1 :]
        if tail and tail[0].strip():
            return os.path.abspath(tail[0].strip())
    return os.path.abspath(os.path.join(".claude", "blender-caps.json"))


def _detect_render_engines(bpy_mod: Any, warnings: List[str]) -> List[str]:
    engines: List[str] = []
    try:
        prop = bpy_mod.types.RenderSettings.bl_rna.properties["engine"]
        for item in prop.enum_items:
            if item.identifier:
                engines.append(str(item.identifier))
    except Exception as exc:
        warnings.append(f"renderEngines probe failed: {exc}")
    # Also check common known engines if enum lookup returned sparse list
    try:
        for candidate in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE", "CYCLES", "BLENDER_WORKBENCH"):
            if candidate not in engines:
                scene = getattr(bpy_mod.context, "scene", None)
                if scene is not None and candidate in (
                    e.identifier
                    for e in scene.render.bl_rna.properties["engine"].enum_items
                ):
                    engines.append(candidate)
    except Exception:
        pass
    return engines


def _detect_agx(bpy_mod: Any, warnings: List[str]) -> bool:
    try:
        scene = getattr(bpy_mod.context, "scene", None)
        if scene is None:
            return False
        vt_prop = scene.view_settings.bl_rna.properties["view_transform"]
        names = [str(item.identifier) for item in vt_prop.enum_items]
        return any(name.lower() == "agx" for name in names)
    except Exception as exc:
        warnings.append(f"hasAgX probe failed: {exc}")
        return False


def _detect_compositor_output_node(bpy_mod: Any, warnings: List[str]) -> str:
    try:
        has_group_out = hasattr(bpy_mod.types, "CompositorNodeGroupOutput")
        has_legacy_comp = hasattr(bpy_mod.types, "CompositorNodeComposite")
        scene = getattr(bpy_mod.context, "scene", None)
        has_comp_node_group = scene is not None and hasattr(scene, "compositing_node_group")
        if has_comp_node_group and has_group_out:
            return "CompositorNodeGroupOutput"
        if has_group_out and not has_legacy_comp:
            return "CompositorNodeGroupOutput"
        if has_legacy_comp:
            return "CompositorNodeComposite"
        if has_group_out:
            return "CompositorNodeGroupOutput"
        return "UNKNOWN"
    except Exception as exc:
        warnings.append(f"compositorOutputNode probe failed: {exc}")
        return "UNKNOWN"


def _detect_cycles_devices(bpy_mod: Any, warnings: List[str]) -> List[Dict[str, Any]]:
    devices_out: List[Dict[str, Any]] = []
    try:
        prefs = getattr(bpy_mod.context, "preferences", None)
        if prefs is None:
            return devices_out
        cycles_addon = prefs.addons.get("cycles") if hasattr(prefs.addons, "get") else None
        if cycles_addon is None:
            return devices_out
        cprefs = cycles_addon.preferences
        try:
            cprefs.get_devices()
        except Exception:
            pass
        for dev in getattr(cprefs, "devices", []):
            devices_out.append(
                {
                    "name": str(getattr(dev, "name", "")),
                    "type": str(getattr(dev, "type", "")),
                    "use": bool(getattr(dev, "use", False)),
                }
            )
    except Exception as exc:
        warnings.append(f"cyclesDevices probe failed: {exc}")
    return devices_out


def _detect_mcp_addon(bpy_mod: Any, warnings: List[str]) -> bool:
    keywords = ("blender_mcp", "mcp_for_blender", "mcp-for-blender")
    try:
        prefs = getattr(bpy_mod.context, "preferences", None)
        if prefs is not None and hasattr(prefs, "addons"):
            for addon_name in prefs.addons.keys():
                lower = str(addon_name).lower()
                if any(k in lower for k in keywords):
                    return True
    except Exception as exc:
        warnings.append(f"mcpAddon enabled check failed: {exc}")

    try:
        import addon_utils  # type: ignore

        for mod in addon_utils.modules():
            mod_name = str(getattr(mod, "__name__", "")).lower()
            bl_info = getattr(mod, "bl_info", {}) or {}
            bl_name = str(bl_info.get("name", "")).lower()
            if any(k in mod_name for k in keywords) or "mcp" in bl_name and "blender" in bl_name:
                return True
    except Exception as exc:
        warnings.append(f"mcpAddon module scan failed: {exc}")

    return False


def main() -> int:
    out_path = _parse_output_path(sys.argv)
    warnings: List[str] = []

    try:
        import bpy  # type: ignore
    except Exception as exc:
        sys.stderr.write(
            f"verify_api.py must be run inside Blender (bpy unavailable: {exc})\n"
        )
        return 1

    blender_ver = "unknown"
    try:
        blender_ver = str(getattr(bpy.app, "version_string", "unknown"))
    except Exception as exc:
        warnings.append(f"blenderVersion probe failed: {exc}")

    payload: Dict[str, Any] = {
        "schemaVersion": 1,
        "blenderVersion": blender_ver,
        "pythonVersion": platform.python_version(),
        "platform": platform.platform(),
        "renderEngines": _detect_render_engines(bpy, warnings),
        "hasAgX": _detect_agx(bpy, warnings),
        "compositorOutputNode": _detect_compositor_output_node(bpy, warnings),
        "cyclesDevices": _detect_cycles_devices(bpy, warnings),
        "mcpAddonDetected": _detect_mcp_addon(bpy, warnings),
        "warnings": warnings,
    }

    parent = os.path.dirname(out_path)
    if parent:
        os.makedirs(parent, exist_ok=True)

    with open(out_path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(payload, fh, indent=2)
        fh.write("\n")

    print(f"Wrote Blender capabilities to: {out_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

