"""Blender 4.5 / 5.2 / 5.3-safe Depth Pass & Frame-1 Exporter for CLAUDE BLENDER STUDIO.

Usage:
    blender --background <file.blend> --python templates/blender/depth_and_firstframe.py -- \
        --caps .claude/blender-caps.json \
        --out-dir renders/handoff

Reads blender-caps.json to choose CompositorNodeGroupOutput (Blender 5.x) vs
CompositorNodeComposite (Blender 4.5) and exports normalized depth + frame-1 PNG.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from typing import Any, Dict, List, Optional


def _parse_args(argv: List[str]) -> argparse.Namespace:
    tail = argv[argv.index("--") + 1 :] if "--" in argv else []
    parser = argparse.ArgumentParser(description="Build depth compositor graph and export frame 1.")
    parser.add_argument(
        "--caps",
        default=os.path.join(".claude", "blender-caps.json"),
        help="Path to .claude/blender-caps.json",
    )
    parser.add_argument("--out-dir", default=os.path.join("renders", "handoff"), help="Output directory")
    parser.add_argument("--frame", type=int, default=1, help="Frame number to export as matching first frame")
    parser.add_argument("--skip-render", action="store_true", help="Build compositor graph without rendering")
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


def _pick_output_node_type(bpy: Any, caps: Optional[Dict[str, Any]]) -> str:
    if caps and isinstance(caps.get("compositorOutputNode"), str):
        val = caps["compositorOutputNode"].strip()
        if val in ("CompositorNodeGroupOutput", "CompositorNodeComposite"):
            return val
    scene = bpy.context.scene
    if hasattr(scene, "compositing_node_group") and hasattr(bpy.types, "CompositorNodeGroupOutput"):
        return "CompositorNodeGroupOutput"
    if hasattr(bpy.types, "CompositorNodeComposite"):
        return "CompositorNodeComposite"
    return "CompositorNodeGroupOutput"


def build_depth_compositor(bpy: Any, out_dir: str, caps: Optional[Dict[str, Any]]) -> str:
    scene = bpy.context.scene
    view_layer = bpy.context.view_layer
    if hasattr(view_layer, "use_pass_z"):
        view_layer.use_pass_z = True

    out_node_type = _pick_output_node_type(bpy, caps)
    os.makedirs(out_dir, exist_ok=True)
    depth_dir = os.path.abspath(os.path.join(out_dir, "depth"))
    os.makedirs(depth_dir, exist_ok=True)

    # Acquire compositor node tree safely for Blender 5.x or 4.5
    tree = None
    if out_node_type == "CompositorNodeGroupOutput" and hasattr(scene, "compositing_node_group"):
        tree = getattr(scene, "compositing_node_group", None)
        if tree is None:
            tree = bpy.data.node_groups.new("CBS_Compositor_Depth", "CompositorNodeTree")
            scene.compositing_node_group = tree
            try:
                tree.interface.new_socket(name="Image", in_out="OUTPUT", socket_type="NodeSocketColor")
            except Exception:
                pass
    else:
        scene.use_nodes = True
        tree = getattr(scene, "node_tree", None)

    if tree is None:
        raise RuntimeError("Unable to initialize compositor node tree on this Blender version.")

    nodes = tree.nodes
    links = tree.links
    nodes.clear()

    rl_node = nodes.new("CompositorNodeRLayers")
    rl_node.location = (-400, 0)

    out_node = nodes.new(out_node_type)
    out_node.location = (350, 120)

    norm_node = nodes.new("CompositorNodeNormalize")
    norm_node.location = (-80, -140)

    file_out = nodes.new("CompositorNodeOutputFile")
    file_out.location = (280, -180)
    if hasattr(file_out, "base_path"):
        file_out.base_path = depth_dir
    if hasattr(file_out, "format") and hasattr(file_out.format, "file_format"):
        file_out.format.file_format = "PNG"

    # Link main image output
    if "Image" in rl_node.outputs and len(out_node.inputs) > 0:
        links.new(rl_node.outputs["Image"], out_node.inputs[0])

    # Link normalized depth output (support Z or Depth socket naming)
    depth_sock = rl_node.outputs.get("Depth") or rl_node.outputs.get("Z")
    if depth_sock is not None:
        links.new(depth_sock, norm_node.inputs[0])
        if hasattr(file_out, "file_slots") and len(file_out.file_slots) > 0:
            file_out.file_slots[0].path = "depth_####"
            links.new(norm_node.outputs[0], file_out.inputs[0])
        elif hasattr(file_out, "inputs") and len(file_out.inputs) > 0:
            links.new(norm_node.outputs[0], file_out.inputs[0])

    return out_node_type


def main() -> int:
    args = _parse_args(sys.argv)
    try:
        import bpy  # type: ignore
    except Exception as exc:
        sys.stderr.write(f"depth_and_firstframe.py must run inside Blender (bpy unavailable: {exc})\n")
        return 1

    caps = _read_json(args.caps)
    out_node_type = build_depth_compositor(bpy, args.out_dir, caps)
    scene = bpy.context.scene
    scene.render.image_settings.file_format = "PNG"

    first_frame_path = os.path.abspath(os.path.join(args.out_dir, "frame_0001.png"))
    scene.render.filepath = first_frame_path
    scene.frame_set(int(args.frame))

    print(f"Depth compositor ready (output node: {out_node_type}).")
    if not args.skip_render:
        bpy.ops.render.render(write_still=True)
        print(f"Exported frame {args.frame} -> {first_frame_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

