#!/usr/bin/env python3
"""
Unit tests for tools/ci/pack_build.py and tools/ci/release_files.py -- the client's archive that the
launcher can update from in part, its index, and the files of a GitHub release.

Pure stdlib, no Godot:

    python3 test/unit/test_pack_build_py.py
"""
import gzip
import hashlib
import json
import os
import random
import struct
import sys
import tempfile
import unittest
import zipfile
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "ci"))
import pack_build  # noqa: E402
import release_files  # noqa: E402

ALIGN = 32


def make_pck(resources, flags=2, version=3):
    """A .pck as Godot 4.8 writes it: header, resources aligned with zeros, directory."""
    def padded(data):
        return data + bytes(-len(data) % ALIGN)

    header_size = 104
    base = header_size + (-header_size % ALIGN)
    body, directory = b"", struct.pack("<I", len(resources))
    for name, data in resources.items():
        raw = name.encode()
        raw += bytes(-len(raw) % 4)
        directory += struct.pack("<I", len(raw)) + raw
        directory += struct.pack("<QQ", len(body), len(data)) + hashlib.md5(data).digest() + struct.pack("<I", 0)
        body = padded(body + data)
    header = b"GDPC" + struct.pack("<5I2Q", version, 4, 8, 0, flags, base, base + len(body))
    return header.ljust(base, b"\0") + body + directory


class Build(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.build = self.root / "build"
        (self.build / "data").mkdir(parents=True)
        noise = random.Random(1)
        self.resources = {
            "project.binary": b"settings" * 40,
            "empty.txt": b"",
            "a/texture.ctex": noise.randbytes(70000),
            "a/script.gdc": b"func _ready" * 500,
            "aligned.bin": b"x" * 64,
        }
        self.pck = make_pck(self.resources)
        (self.build / "DyingStar.pck").write_bytes(self.pck)
        (self.build / "DyingStar.x86_64").write_bytes(b"\x7fELF" + bytes(3000))
        (self.build / "DyingStar.x86_64").chmod(0o755)
        (self.build / "data" / "é.dll").write_bytes(b"MZ" * 900)
        (self.build / "data" / "nothing").write_bytes(b"")
        (self.build / "version.json").write_text('{"version":"1.2.3","releaseDate":"2027-01-01"}')
        self.zip = self.root / "build-linux.zip"

    def pack(self):
        return pack_build.pack(self.build, self.zip, threads=2)

    def entry(self, index, path):
        return next(entry for entry in index["files"] if entry["path"] == path)


class PackBuildTest(Build):
    def test_any_zip_tool_reads_it(self):
        self.pack()
        with zipfile.ZipFile(self.zip) as archive:
            self.assertIsNone(archive.testzip())
            files = {info.filename: archive.read(info) for info in archive.infolist()}
            mode = archive.getinfo("DyingStar.x86_64").external_attr >> 16
        expected = {path.relative_to(self.build).as_posix(): path.read_bytes()
                    for path in self.build.rglob("*") if path.is_file()}
        self.assertEqual(files, expected)
        self.assertEqual(mode & 0o777, 0o755, "the execute permission is kept")

    def test_a_file_is_rebuilt_from_its_segments_alone(self):
        index = self.pack()
        archive = self.zip.read_bytes()
        for entry in index["files"]:
            data = b""
            for size, sha256, offset, packed_size, *_ in entry["segments"]:
                piece = zlib.decompressobj(-15).decompress(archive[offset:offset + packed_size])
                self.assertEqual((len(piece), hashlib.sha256(piece).hexdigest()), (size, sha256))
                data += piece
            self.assertEqual(data, (self.build / entry["path"]).read_bytes())
            self.assertEqual((entry["size"], entry["sha256"]), (len(data), hashlib.sha256(data).hexdigest()))

    def test_a_resource_is_named_by_the_md5_of_the_pck_directory(self):
        segments = self.entry(self.pack(), "DyingStar.pck")["segments"]
        named = {line[5]: line[4] for line in segments if len(line) > 4}
        self.assertEqual(named, {hashlib.md5(data).hexdigest(): len(data) for data in self.resources.values() if data})
        self.assertEqual(len(segments), len(named) + 2, "and the header and the directory")

    def test_one_changed_resource_changes_its_segment_and_the_directory_only(self):
        before = {line[1] for line in self.entry(self.pack(), "DyingStar.pck")["segments"]}
        self.resources["a/script.gdc"] = b"func _exit!" * 500
        (self.build / "DyingStar.pck").write_bytes(make_pck(self.resources))
        after = [line[1] for line in self.entry(self.pack(), "DyingStar.pck")["segments"]]
        self.assertEqual(sum(sha256 not in before for sha256 in after), 2)

    def test_the_index_beside_the_archive_describes_it(self):
        index = self.pack()
        read = json.loads(gzip.decompress(Path(f"{self.zip}.index.json.gz").read_bytes()))
        self.assertEqual(read, index)
        self.assertEqual((read["format"], read["version"]), (1, "1.2.3"))
        self.assertEqual(read["archive"], {"size": self.zip.stat().st_size,
                                           "sha256": hashlib.sha256(self.zip.read_bytes()).hexdigest()})

    def test_padding_that_is_not_zeros_keeps_its_bytes(self):
        at = self.pck.index(b"x" * 64) - 1
        self.assertEqual(self.pck[at], 0)
        (self.build / "DyingStar.pck").write_bytes(self.pck[:at] + b"!" + self.pck[at + 1:])
        segments = self.entry(self.pack(), "DyingStar.pck")["segments"]
        self.assertEqual(sum(len(line) > 4 for line in segments), 3, "one of the four is not looked for locally")

    def test_a_pck_it_does_not_know_is_refused(self):
        damaged = self.pck.replace(b"func _ready", b"func _READY", 1)
        for data in (b"not a pck" * 9, make_pck(self.resources, version=2), make_pck(self.resources, flags=3), damaged):
            (self.build / "DyingStar.pck").write_bytes(data)
            with self.assertRaises(pack_build.PackError):
                self.pack()

    def test_a_symbolic_link_is_refused(self):
        (self.build / "link").symlink_to("version.json")
        with self.assertRaises(pack_build.PackError):
            self.pack()

    def test_a_file_over_the_32_bit_limit(self):
        # Its headers alone: a real 4 GiB file is too slow for a unit test.
        header = pack_build.ZipWriter.central_header((b"big", 8, 1, 1, 7, 5 << 30, 6 << 30), 7 << 30, 0o644)
        self.assertEqual(struct.unpack("<HHQQQ", header[-28:]), (1, 24, 6 << 30, 5 << 30, 7 << 30))
        local = pack_build.ZipWriter.local_header((b"big", 8, 1, 1, 7, 5 << 30, 6 << 30), True)
        self.assertEqual(struct.unpack("<HHQQ", local[-20:]), (1, 16, 6 << 30, 5 << 30))


class ReleaseFilesTest(Build):
    def release(self, limit):
        self.pack()
        self.archive = self.zip.read_bytes()
        out = self.root / "release"
        out.mkdir()
        entry = release_files.release_platform(self.zip, "DyingStar-linux-v1.2.3.zip", out, "https://x/v1.2.3",
                                               part_bytes=30000, limit=limit)
        return out, entry

    def test_the_parts_put_end_to_end_are_the_archive(self):
        out, entry = self.release(limit=1000)
        names = [part["url"].rsplit("/", 1)[1] for part in entry["parts"]]
        self.assertEqual(names, [f"DyingStar-linux-v1.2.3.zip.part{i:03d}" for i in range(len(names))])
        self.assertGreater(len(names), 1)
        self.assertEqual(b"".join((out / name).read_bytes() for name in names), self.archive)
        self.assertEqual(sum(part["size"] for part in entry["parts"]), entry["size"])
        self.assertEqual(entry["sha256"], hashlib.sha256(self.archive).hexdigest())
        for described in [*entry["parts"], entry["index"]]:
            data = (out / described["url"].rsplit("/", 1)[1]).read_bytes()
            self.assertEqual((described["size"], described["sha256"]), (len(data), hashlib.sha256(data).hexdigest()))
        self.assertFalse((out / "DyingStar-linux-v1.2.3.zip").exists(), "GitHub would refuse it")

    def test_an_archive_github_takes_is_there_whole_as_well(self):
        out, _entry = self.release(limit=1 << 30)
        self.assertEqual((out / "DyingStar-linux-v1.2.3.zip").read_bytes(), self.archive)

    def test_an_archive_that_is_not_the_one_of_its_index_is_refused(self):
        self.pack()
        with open(self.zip, "r+b") as file:
            file.seek(-1, os.SEEK_END)
            file.write(b"!")
        with self.assertRaises(SystemExit):
            release_files.release_platform(self.zip, "a.zip", self.root, "https://x")

    def test_the_notes_say_how_to_join_the_parts(self):
        parts = [{"url": f"https://x/a.zip.part00{i}"} for i in range(2)]
        text = release_files.notes({"windows": {"archive": "a.zip", "sha256": "0", "parts": parts}})
        self.assertIn("copy /b a.zip.part000 + a.zip.part001 a.zip", text)
        text = release_files.notes({"linux": {"archive": "a.zip", "sha256": "0", "parts": parts}})
        self.assertIn("cat a.zip.part000 a.zip.part001 > a.zip", text)


if __name__ == "__main__":
    unittest.main()
