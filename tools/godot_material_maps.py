"""What a material made by hand in Godot ("godot": "handmade" in its material.json) shows, read from its .tres, so
Blender's library previews it with its own textures instead of a flat colour, without moving nor copying a file.

A StandardMaterial3D / ORMMaterial3D gives its texture slots (albedo_texture, normal_texture...) and its values
(albedo_color as the tint of the albedo map, roughness, metallic). A ShaderMaterial gives the textures of its
uniforms, told by their names (albedo, normal, rough, metal, orm, ao, emission) and its values the same way;
a painted metal's paint_color is its colour.

Pure Python: unit-tested by test/unit/test_godot_material_maps_py.py.
"""
from __future__ import annotations

import re
from pathlib import Path

# A StandardMaterial3D slot -> the library's map name (material.schema.json).
SLOTS = {
    "albedo_texture": "albedo",
    "normal_texture": "normal",
    "orm_texture": "orm",
    "roughness_texture": "roughness",
    "metallic_texture": "metallic",
    "ao_texture": "ao",
    "emission_texture": "emissive",
}
# A shader uniform's name -> map name: the first word found in it wins.
UNIFORM_WORDS = (
    ("normal", "normal"),
    ("orm", "orm"),
    ("rough", "roughness"),
    ("metal", "metallic"),
    ("ao", "ao"),
    ("occlusion", "ao"),
    ("emission", "emissive"),
    ("albedo", "albedo"),
    ("diffuse", "albedo"),
    ("color", "albedo"),
    ("base", "albedo"),
)
IMAGE_SUFFIXES = (".png", ".jpg", ".jpeg", ".webp", ".tga")

_EXT = re.compile(r'\[ext_resource [^\]]*path="(res://[^"]+)" id="([^"]+)"\]')
_LINE = re.compile(r"^([\w/]+) = (.+)$", re.M)
_COLOUR = re.compile(r"Color\(([^)]+)\)")
_REFERENCE = re.compile(r'ExtResource\("([^"]+)"\)')


def _role_of_uniform(name: str) -> str | None:
    lowered = name.lower()
    for word, role in UNIFORM_WORDS:
        if word in lowered:
            return role
    return None


def _colour(value: str) -> list[float] | None:
    found = _COLOUR.search(value)
    return [round(float(part), 4) for part in found.group(1).split(",")[:3]] if found else None


def preview_of(tres_text: str, repo_root: Path) -> dict:
    """The library fields the .tres gives: maps (map name -> absolute path of an existing image), and when found
    albedo_color (sRGB, the tint of the albedo map, or the colour itself), roughness and metallic."""
    paths = {resource_id: path for path, resource_id in _EXT.findall(tres_text)}
    maps: dict[str, str] = {}
    out: dict = {}
    for key, value in _LINE.findall(tres_text):
        uniform = key[len("shader_parameter/"):] if key.startswith("shader_parameter/") else None
        reference = _REFERENCE.search(value)
        if reference:
            role = SLOTS.get(key) if uniform is None else _role_of_uniform(uniform)
            path = paths.get(reference.group(1), "")
            image = repo_root / path[len("res://"):] if path.startswith("res://") else None
            if role and role not in maps and image is not None and image.suffix.lower() in IMAGE_SUFFIXES \
                    and image.is_file():
                maps[role] = str(image)
            continue
        name = uniform if uniform is not None else key
        if name in ("albedo_color", "paint_color") and _colour(value) is not None:
            out["albedo_color"] = _colour(value)
        elif name in ("roughness", "paint_roughness", "metallic", "paint_metallic"):
            try:
                out["roughness" if "rough" in name else "metallic"] = round(min(max(float(value), 0.0), 1.0), 4)
            except ValueError:
                pass
    out["maps"] = maps
    return out


def handmade_manifest(manifest: dict, folder: Path, repo_root: Path) -> dict:
    """[manifest] as Blender's library builds it when it is made by hand in Godot: the maps and values its .tres
    gives replace the preview colour. A manifest that is not handmade, or whose .tres is missing, is left as it is."""
    tres = folder / f"{manifest.get('id', '')}.tres"
    if manifest.get("godot") != "handmade" or not tres.is_file():
        return manifest
    found = preview_of(tres.read_text(encoding="utf-8"), repo_root)
    built = dict(manifest)
    built["maps"] = found["maps"]
    for key in ("roughness", "metallic"):
        if key in found:
            built[key] = found[key]
    if "albedo" in found["maps"]:
        # The map is the colour; the .tres' albedo_color only tints it (white when it has none).
        built["albedo_color"] = found.get("albedo_color", [1.0, 1.0, 1.0])
    return built
