#!/usr/bin/env python3
"""
Unit tests for tools/godot_material_maps.py -- what Blender's library previews of a material made by hand in Godot
("godot": "handmade"), read from its .tres: the texture slots of a StandardMaterial3D, the textures of a shader's
uniforms told by their names, the tint and values, and the manifest the library builder then builds.

Pure stdlib, no Godot, no Blender:

    python3 test/unit/test_godot_material_maps_py.py
"""
import os
import sys
import tempfile
import unittest
from pathlib import Path

_REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(_REPO, "tools"))

from godot_material_maps import handmade_manifest, preview_of  # noqa: E402

STANDARD = """[gd_resource type="StandardMaterial3D" format=3 uid="uid://x"]

[ext_resource type="Texture2D" path="res://assets/food/biscuit_albedo.png" id="1"]
[ext_resource type="Texture2D" path="res://assets/food/biscuit_normal.png" id="2"]
[ext_resource type="Texture2D" path="res://assets/food/gone.png" id="3"]

[resource]
albedo_color = Color(0.9, 0.8, 0.7, 1)
albedo_texture = ExtResource("1")
roughness = 0.19
normal_enabled = true
normal_texture = ExtResource("2")
ao_texture = ExtResource("3")
"""

SHADER = """[gd_resource type="ShaderMaterial" format=3]

[ext_resource type="Shader" path="res://assets/shaders/painted.gdshader" id="1"]
[ext_resource type="Texture2D" path="res://assets/grunge/scratch_tile.png" id="2"]
[ext_resource type="Texture2D" path="res://assets/rock/rock_normal.png" id="3"]

[resource]
shader = ExtResource("1")
shader_parameter/paint_color = Color(0.6666667, 0.5338638, 0.069797836, 1)
shader_parameter/paint_roughness = 0.21
shader_parameter/scratch_texture = ExtResource("2")
shader_parameter/detail_normal_map = ExtResource("3")
"""


class TestPreview(unittest.TestCase):
    def setUp(self) -> None:
        self._dir = tempfile.TemporaryDirectory()
        self.root = Path(self._dir.name)
        for relative in ("assets/food/biscuit_albedo.png", "assets/food/biscuit_normal.png",
                         "assets/grunge/scratch_tile.png", "assets/rock/rock_normal.png"):
            (self.root / relative).parent.mkdir(parents=True, exist_ok=True)
            (self.root / relative).write_bytes(b"png")

    def tearDown(self) -> None:
        self._dir.cleanup()

    def test_a_standard_material_gives_its_slots_and_values(self) -> None:
        found = preview_of(STANDARD, self.root)
        self.assertEqual(sorted(found["maps"]), ["albedo", "normal"], "a missing image is left out")
        self.assertTrue(found["maps"]["albedo"].endswith("biscuit_albedo.png"))
        self.assertEqual(found["albedo_color"], [0.9, 0.8, 0.7])
        self.assertEqual(found["roughness"], 0.19)

    def test_a_shader_gives_the_uniforms_it_names(self) -> None:
        found = preview_of(SHADER, self.root)
        self.assertEqual(sorted(found["maps"]), ["normal"], "a scratch texture is no map of the library")
        self.assertEqual(found["albedo_color"], [0.6667, 0.5339, 0.0698], "the paint is the colour")
        self.assertEqual(found["roughness"], 0.21)

    def test_the_library_builds_a_handmade_material_from_its_tres(self) -> None:
        folder = self.root / "mat_organic_biscuit"
        folder.mkdir()
        (folder / "mat_organic_biscuit.tres").write_text(STANDARD, encoding="utf-8")
        manifest = {"id": "mat_organic_biscuit", "godot": "handmade", "maps": {}, "albedo_color": [0.3, 0.2, 0.1]}
        built = handmade_manifest(manifest, folder, self.root)
        self.assertEqual(sorted(built["maps"]), ["albedo", "normal"])
        self.assertEqual(built["albedo_color"], [0.9, 0.8, 0.7], "with a map, the colour is its tint")
        self.assertEqual(manifest["maps"], {}, "the manifest itself is left alone")

    def test_a_material_built_from_its_manifest_is_left_as_it_is(self) -> None:
        manifest = {"id": "mat_metal_plain", "maps": {}, "albedo_color": [0.5, 0.5, 0.5]}
        self.assertIs(handmade_manifest(manifest, self.root, self.root), manifest)


if __name__ == "__main__":
    unittest.main()
