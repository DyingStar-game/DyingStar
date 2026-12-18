#!/usr/bin/env python3
"""Write scenes/level_design/ld_catalog.json, the models the level design library offers as files.

The level designers' library (LdLibrary) shows a hand-written list of decors (LdDecor.ENTRIES), each
with a translated name; its "Files" filter shows every model of the game besides, browsed folder by
folder under their file names. An exported game cannot list its own folders reliably, so this script
does it and writes the list the game reads -- and the server checks a placed file against: a client
can only put down a model of this list.

Nobody edits the list by hand: a pull request that touches a model gets it rewritten by
.github/workflows/ld-catalog.yml. Locally:

    python3 tools/generate_ld_catalog.py           # rewrite the list
    python3 tools/generate_ld_catalog.py --check   # exit 1 when it is not up to date

What counts as a model, under ROOTS:
  * every .glb / .gltf but a collision model (only volumes never drawn: Platform_Colliders.glb), told by its
    name as the Asset TurnTable does (addons/dyingstar/turntable/material_source.gd, is_collision_model);
  * a .tscn that shows something -- a mesh, a CSG node or another scene of its own -- and whose root is
    no 2D or interface node (a menu, a HUD). A scene's scripts never run in the library: it is copied
    as its meshes, collision and decals only (LdDecor.inert_copy).
Python 3 standard library only.
"""

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "scenes" / "level_design" / "ld_catalog.json"
# The folders searched, from the project's root.
ROOTS = ["assets", "scenes/_universe"]
# Folders never searched (third-party tools, tests).
SKIP_PARTS = {"addons", "test", "tests", ".godot"}
MODEL_EXTENSIONS = {".glb", ".gltf"}
# A collision model's file name: Col_…, or ending _Collider(s), _AreaDetection, -col, -colonly, -convcol(only).
COLLISION_MODEL = re.compile(r"(^col_|[-_](coll?iders?|colilders?|areadetection|(conv)?col(only)?)$)", re.I)

# A root node of these types is a 2D scene or an interface, not a model.
UI_TYPES = {
    "Control", "CanvasLayer", "Window", "SubViewport", "Panel", "PanelContainer", "MarginContainer",
    "VBoxContainer", "HBoxContainer", "GridContainer", "CenterContainer", "ScrollContainer", "Label",
    "RichTextLabel", "Button", "TextureRect", "ColorRect", "TextureButton", "LineEdit", "Node2D",
    "AudioStreamPlayer", "Timer", "AnimationPlayer", "WorldEnvironment",
}
ROOT_NODE = re.compile(r'^\[node name="[^"]*"(?P<rest>[^\]]*)\]', re.M)
TYPE = re.compile(r'\btype="(?P<type>[^"]+)"')
SHOWS = re.compile(r'^(mesh = |\[node [^\]]*type="CSG|\[node [^\]]*instance=)', re.M)


def is_model_scene(text: str) -> bool:
    """True for a .tscn that shows something and whose root is no 2D or interface node."""
    root = ROOT_NODE.search(text)
    if root is None or "parent=" in root.group("rest"):
        return False
    kind = TYPE.search(root.group("rest"))
    if kind is not None:
        name = kind.group("type")
        if name in UI_TYPES or name.endswith("2D") or name.endswith("Container"):
            return False
    return SHOWS.search(text) is not None


def catalog() -> list:
    """Every model under ROOTS, as res:// paths, sorted."""
    out = []
    for folder in ROOTS:
        for path in (ROOT / folder).rglob("*"):
            if not path.is_file() or SKIP_PARTS.intersection(path.relative_to(ROOT).parts):
                continue
            suffix = path.suffix.lower()
            if suffix in MODEL_EXTENSIONS:
                if COLLISION_MODEL.search(path.stem):
                    continue
            elif suffix == ".tscn":
                if not is_model_scene(path.read_text(encoding="utf-8", errors="replace")):
                    continue
            else:
                continue
            out.append("res://" + path.relative_to(ROOT).as_posix())
    return sorted(out, key=str.lower)


def render(files: list) -> str:
    return json.dumps({
        "_generated": "by tools/generate_ld_catalog.py -- do not edit by hand",
        "files": files,
    }, indent=1, ensure_ascii=False) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="exit 1 when the list is not up to date")
    parser.add_argument("--root", type=Path, help="another copy of the project to read (default: this one)")
    args = parser.parse_args()
    global ROOT, OUT
    if args.root is not None:
        ROOT = args.root.resolve()
        OUT = ROOT / "scenes" / "level_design" / "ld_catalog.json"
    text = render(catalog())
    current = OUT.read_text(encoding="utf-8") if OUT.exists() else ""
    if args.check:
        if current.replace("\r\n", "\n") != text:
            print(f"{OUT.relative_to(ROOT)} is out of date: run python3 tools/generate_ld_catalog.py")
            return 1
        print(f"{OUT.relative_to(ROOT)} is up to date")
        return 0
    if current.replace("\r\n", "\n") != text:
        OUT.write_text(text, encoding="utf-8", newline="\n")
        print(f"wrote {OUT.relative_to(ROOT)} ({len(json.loads(text)['files'])} models)")
    else:
        print(f"{OUT.relative_to(ROOT)} already up to date")
    return 0


if __name__ == "__main__":
    sys.exit(main())
