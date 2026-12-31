#!/usr/bin/env python3
"""
Unit tests for tools/ci/import_cache_md5.py -- what lets the next build use Godot's import cache.

Python 3 standard library and git, no Godot:

    python3 test/unit/test_import_cache_md5_py.py
"""
import hashlib
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

_REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(_REPO, "tools", "ci"))

import import_cache_md5  # noqa: E402


def _md5(text: str) -> str:
    return hashlib.md5(text.encode()).hexdigest()


def _line(name: str, md5: str) -> str:
    return f"{name}::CompressedTexture2D::123::10::20::1::::<><><>0<>0<>{md5}<>res://.godot/imported/{name}.ctex::a<>b::c"


class TestImportCacheMd5(unittest.TestCase):
    def setUp(self) -> None:
        self._dir = tempfile.TemporaryDirectory()
        self.project = Path(self._dir.name)
        for name, text in {"root.png.import": "old", "art/été.png.import": "old é\n", "art/same.png.import": "same"}.items():
            (self.project / name).parent.mkdir(exist_ok=True)
            (self.project / name).write_text(text, encoding="utf-8")
        for command in (["init", "-q"], ["add", "."],
                        ["-c", "user.name=t", "-c", "user.email=t@localhost", "commit", "-q", "-m", "t"]):
            subprocess.run(["git", *command], cwd=self.project, check=True)

    def tearDown(self) -> None:
        self._dir.cleanup()

    def test_the_rewritten_files_get_their_committed_md5(self) -> None:
        (self.project / "root.png.import").write_text("rewritten", encoding="utf-8")
        (self.project / "art/été.png.import").write_text("rewritten", encoding="utf-8")
        md5s = import_cache_md5.committed_md5s(self.project)
        self.assertEqual(md5s, {"root.png": _md5("old"), "art/été.png": _md5("old é\n")})

        new = _md5("rewritten")
        cache = "\n".join(["settings", "::res://::1", _line("root.png", new), "::res://art/::1",
                           _line("été.png", new), _line("same.png", _md5("same")), _line("root.png", new), ""])
        text, changed = import_cache_md5.with_md5s(cache, md5s)
        self.assertEqual(changed, 2)
        self.assertEqual(text.split("\n"), [
            "settings", "::res://::1", _line("root.png", _md5("old")), "::res://art/::1",
            _line("été.png", _md5("old é\n")), _line("same.png", _md5("same")), _line("root.png", new), ""],
            "the same name in another folder, and what was not rewritten, are left as they are")

    def test_nothing_rewritten_changes_nothing(self) -> None:
        self.assertEqual(import_cache_md5.committed_md5s(self.project), {})


if __name__ == "__main__":
    unittest.main()
