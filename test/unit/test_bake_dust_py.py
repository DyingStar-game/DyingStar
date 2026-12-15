"""The dust sea's half of the QGIS plugin's « Recuire les profils des lignes »
(tools/planettech/qgis/bake_dust.py): its command line, the progress read from the bake's log, and
what becomes of the file. No QGIS, no Godot (a small script stands in for the bake):
`python3 test/unit/test_bake_dust_py.py`.
"""
import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..",
                                                "..", "tools", "planettech", "qgis")))

import bake_dust  # noqa: E402
import bake_lines  # noqa: E402
import link_modifiers  # noqa: E402

LOG = """[DustSeaBake] === tarsis_3 ===
[DustSeaBake] tarsis_3: 32000 export tile(s) under the map
[DustSeaBake] tarsis_3: 21000 tile(s) present after download (60 s)
[DustSeaBake] tarsis_3.mod: 9000 tile(s) present after download (30 s)
[DustSeaBake]   12/128 row(s) — 10 s
[DustSeaBake]   128/128 row(s) — 150 s
[DustSeaBake] tarsis_3: 32768 ground colour(s) read in 150 s
[DustSeaBake] tarsis_3: res://x/dust_sea_map.bin — map baked, 60.0 KiB, 250 s in all (modifiers=a)
[DustSeaBake] done — 1 planet(s), 0 failed
"""


class Progress(unittest.TestCase):

    def test_rises_to_one_and_never_back(self):
        shares = [s for s in map(bake_dust.progress_of, LOG.splitlines()) if s]
        self.assertEqual(shares, sorted(shares))
        self.assertEqual(shares[-1], 1.0)


class Command(unittest.TestCase):

    def test_reads_the_channel_and_leaves_the_publication_to_the_plugin(self):
        with mock.patch.dict(os.environ, {"GODOT_BIN": sys.executable}):
            cmd = bake_lines.command("tarsis_3", "unstable", "/tmp/x.log", bake_dust.SCENE)
        self.assertIn("res://tools/bake_dust_sea_map.tscn", cmd)
        for arg in ("--planet=tarsis_3", "--tile-channel=unstable", "--log=/tmp/x.log",
                    "--no-publish"):
            self.assertGreater(cmd.index(arg), cmd.index("--"))


class RunBake(unittest.TestCase):

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="bake_dust_")
        self.addCleanup(tmp.cleanup)
        self.repo = os.path.join(tmp.name, "repo")
        self.chunks = os.path.join(self.repo, "assets", "qgis", "export", "p_chunks")
        self.out = os.path.join(tmp.name, "out")
        os.makedirs(self.chunks)
        os.makedirs(self.out)
        self.log = os.path.join(self.out, "dust_sea_bake.log")
        patch = mock.patch.object(link_modifiers, "repo_root", return_value=self.repo)
        patch.start()
        self.addCleanup(patch.stop)

    def _run(self, script):
        seen = []
        got = bake_lines.run_bake([sys.executable, "-c", script], self.log, "p", self.out,
                                  bake_dust.BAKE_FILE, bake_dust.progress_of, seen.append)
        return got, seen

    def test_the_map_is_copied_into_the_export_folder(self):
        baked = os.path.join(self.chunks, bake_dust.BAKE_FILE)
        got, seen = self._run(f"open({baked!r}, 'wb').write(b'map'); "
                              f"open({self.log!r}, 'w', encoding='utf-8').write({LOG!r})")
        self.assertEqual(got, os.path.join(self.out, bake_dust.BAKE_FILE))
        with open(got, "rb") as fh:
            self.assertEqual(fh.read(), b"map")
        self.assertEqual(seen[-1], 1.0)

    def test_a_planet_without_a_dust_sea_gives_nothing(self):
        got, _ = self._run(f"open({self.log!r}, 'w').write('p: no dust sea - nothing to bake')")
        self.assertIsNone(got)

    def test_a_flood_of_warnings_does_not_stop_the_bake(self):
        got, _ = self._run("import sys; sys.stderr.write('warning\\n' * 100000); "
                           f"open({self.log!r}, 'w').write('nothing to bake')")
        self.assertIsNone(got)

    def test_a_failed_bake_is_an_error(self):
        with self.assertRaisesRegex(RuntimeError, "boom"):
            self._run("raise SystemExit('boom')")


if __name__ == "__main__":
    unittest.main()
