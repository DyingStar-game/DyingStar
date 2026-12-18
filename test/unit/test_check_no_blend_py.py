#!/usr/bin/env python3
"""
Unit tests for tools/check_no_blend.py -- which tracked files are Blender files the repository may not
hold (the models' sources live on the team's Nextcloud; the material library is the one exception).

Pure stdlib, no Godot, no Blender:

    python3 test/unit/test_check_no_blend_py.py
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
import check_no_blend  # noqa: E402

LIBRARY = "assets_blender/_universe/_shared/materials/materials_library.blend"


class NoBlendTest(unittest.TestCase):
    def test_a_model_source_is_refused(self):
        self.assertEqual(check_no_blend.offenders(["assets/x/crate.glb", "assets/x/crate.blend"]),
                         ["assets/x/crate.blend"])

    def test_the_material_library_is_the_one_exception(self):
        self.assertEqual(check_no_blend.offenders([LIBRARY]), [])
        self.assertEqual(check_no_blend.offenders(["elsewhere/materials_library.blend"]),
                         ["elsewhere/materials_library.blend"], "only at its own place")

    def test_blenders_backups_and_any_case(self):
        found = check_no_blend.offenders(["a/truck.blend1", "a/truck.blend12", "a/Truck.BLEND", "a/notes.blender.txt",
                                          "a/x.blendx"])
        self.assertEqual(found, ["a/Truck.BLEND", "a/truck.blend1", "a/truck.blend12"])


if __name__ == "__main__":
    unittest.main()
