#!/usr/bin/env python3
"""
Zips a client build so that the launcher can update from it in part, and writes the index it needs.

The archive is an ordinary ZIP. Inside it, the data of each file is cut into segments, each compressed
on its own (a full flush ends it): a segment can be read from the middle of the archive with one HTTP
range request. A .pck has one segment per resource, its header and its directory; any other file is
one segment. Measured on a 1.43 GB .pck: 0.04 % larger than one compressed in a single run.

The index, <archive>.index.json.gz, says where every segment is and what it holds. The launcher takes
from the installed game the segments that did not change, whatever its version, and downloads the others:

    {"format": 1, "version": "<of version.json>",
     "archive": {"size": 0, "sha256": "<hex>"},
     "files": [{"path": "DyingStar.pck", "size": 0, "sha256": "<hex>",
                "segments": [[size, "<sha256>", offset, compressed size, data size, "<md5>"], ...]}]}

  size             bytes of the file this segment gives; the segments of a file, in order, are the file
  sha256           of these bytes
  offset, compressed size   where its raw deflate data is in the archive
  data size, md5   a resource of a .pck only: the size and MD5 the .pck's own directory gives it. The bytes
                   after `data size` are Godot's alignment padding, all zero.

Every segment is read back from the archive and checked before this script succeeds.

Usage: tools/ci/pack_build.py <build folder> <zip file>
Pure stdlib: it runs on the CI runner, which has no zip command.
"""
import argparse
import collections
import concurrent.futures
import gzip
import hashlib
import json
import os
import struct
import sys
import time
import zipfile
import zlib
from pathlib import Path

INDEX_SUFFIX = ".index.json.gz"
FORMAT = 1
LEVEL = 6
# An empty last block: it ends the deflate stream after the segments, none of which is marked last.
STREAM_END = b"\x03\x00"
READ_BYTES = 4 << 20
# What is read and not written yet, all threads together: a build has files of several GB.
MAX_PENDING_BYTES = 512 << 20
LIMIT_32 = 0xFFFFFFFF

PCK_MAGIC = b"GDPC"
# Version 3 (Godot 4.5) puts the directory at an offset the header gives.
PCK_MIN_VERSION = 3
PCK_DIR_ENCRYPTED = 1
PCK_REL_FILEBASE = 2
PCK_FILE_ENCRYPTED = 1

# One piece of a file: `data_size` and `md5` are None but for a resource of a .pck.
Piece = collections.namedtuple("Piece", "offset size data_size md5", defaults=(None, None))


class PackError(Exception):
    """The build cannot be archived as asked."""


def pck_pieces(path):
    """The pieces of a .pck, in order and end to end: header, each resource with its padding, directory."""
    size = os.path.getsize(path)
    with open(path, "rb") as file:
        header = file.read(40)
        if len(header) < 40 or header[:4] != PCK_MAGIC:
            raise PackError(f"{path}: not a .pck")
        version, _major, _minor, _patch, flags, file_base, dir_offset = struct.unpack("<5I2Q", header[4:])
        if version < PCK_MIN_VERSION:
            raise PackError(f"{path}: .pck format {version}, at least {PCK_MIN_VERSION} expected")
        if flags & PCK_DIR_ENCRYPTED:
            raise PackError(f"{path}: its directory is encrypted")
        if not flags & PCK_REL_FILEBASE:
            file_base = 0
        file.seek(dir_offset)
        directory = file.read()

    count = struct.unpack_from("<I", directory)[0]
    at = 4
    resources = []
    for _ in range(count):
        at += 4 + struct.unpack_from("<I", directory, at)[0]
        offset, data_size = struct.unpack_from("<QQ", directory, at)
        md5 = directory[at + 16:at + 32].hex()
        file_flags = struct.unpack_from("<I", directory, at + 32)[0]
        at += 36
        # An empty resource holds no bytes. An encrypted one has the MD5 of what is not in the file.
        if data_size > 0:
            resources.append((file_base + offset, data_size, None if file_flags & PCK_FILE_ENCRYPTED else md5))
    resources.sort()

    pieces = []
    first = resources[0][0] if resources else dir_offset
    pieces.append(Piece(0, first))
    for i, (offset, data_size, md5) in enumerate(resources):
        end = resources[i + 1][0] if i + 1 < len(resources) else dir_offset
        if offset + data_size > end:
            raise PackError(f"{path}: two resources overlap at {offset}")
        pieces.append(Piece(offset, end - offset, data_size if md5 else None, md5))
    pieces.append(Piece(dir_offset, size - dir_offset))
    return pieces


def file_pieces(path):
    """The pieces a file of the build is cut into."""
    if path.suffix == ".pck":
        return pck_pieces(path)
    size = path.stat().st_size
    return [Piece(0, size)] if size > 0 else []


def compress_piece(data, piece):
    """A piece's deflate data, readable on its own, and its line of the index (its offset still to come)."""
    packer = zlib.compressobj(LEVEL, zlib.DEFLATED, -15)
    packed = packer.compress(data) + packer.flush(zlib.Z_FULL_FLUSH)
    line = [len(data), hashlib.sha256(data).hexdigest(), 0, len(packed)]
    # The launcher finds the resource in the installed .pck and adds the padding back: only if it is zeros.
    if piece.md5 is not None and not any(data[piece.data_size:]):
        if hashlib.md5(data[:piece.data_size], usedforsecurity=False).hexdigest() != piece.md5:
            raise PackError(f"The resource at {piece.offset} does not have the MD5 of the directory")
        line += [piece.data_size, piece.md5]
    return packed, line


def dos_time(timestamp):
    """A date in the format of a ZIP: date and time words."""
    at = time.localtime(max(timestamp, 315619200))
    return (at.tm_year - 1980) << 9 | at.tm_mon << 5 | at.tm_mday, at.tm_hour << 11 | at.tm_min << 5 | at.tm_sec // 2


class ZipWriter:
    """Writes the archive: zipfile can neither end a segment nor take data compressed by other threads."""

    def __init__(self, file, pool):
        self.file = file
        self.pool = pool
        self.central = []

    def add(self, path, name):
        """Adds a file and returns its entry of the index."""
        stat = path.stat()
        pieces = file_pieces(path)
        start = self.file.tell()
        raw_name = name.encode()
        # Compressed data can be a little larger than the file: the margin is far more than it can add.
        zip64 = stat.st_size > LIMIT_32 - (64 << 20)
        header_size = 30 + len(raw_name) + (20 if zip64 else 0)
        self.file.write(bytes(header_size))

        whole = hashlib.sha256()
        crc = 0
        segments = []
        pending = collections.deque()
        pending_bytes = 0

        def write_oldest():
            nonlocal pending_bytes
            size, job = pending.popleft()
            packed, line = job.result()
            line[2] = self.file.tell()
            self.file.write(packed)
            segments.append(line)
            pending_bytes -= size

        with open(path, "rb") as source:
            for piece in pieces:
                while pending and pending_bytes + piece.size > MAX_PENDING_BYTES:
                    write_oldest()
                source.seek(piece.offset)
                data = source.read(piece.size)
                if len(data) != piece.size:
                    raise PackError(f"{path}: changed while it was read")
                whole.update(data)
                crc = zlib.crc32(data, crc)
                pending.append((piece.size, self.pool.submit(compress_piece, data, piece)))
                pending_bytes += piece.size
            while pending:
                write_oldest()
        if segments:
            self.file.write(STREAM_END)
        if sum(line[0] for line in segments) != stat.st_size:
            raise PackError(f"{path}: its segments are not the whole file")

        end = self.file.tell()
        self.file.seek(start)
        packed_size = end - start - header_size
        entry = (raw_name, 8 if segments else 0, *dos_time(stat.st_mtime), crc, packed_size, stat.st_size)
        self.file.write(self.local_header(entry, zip64))
        self.file.seek(end)
        self.central.append(self.central_header(entry, start, stat.st_mode))
        return {"path": name, "size": stat.st_size, "sha256": whole.hexdigest(), "segments": segments}

    @staticmethod
    def local_header(entry, zip64):
        """The header before a file's data."""
        name, method, date, clock, crc, packed_size, size = entry
        extra = struct.pack("<HHQQ", 1, 16, size, packed_size) if zip64 else b""
        sizes = (LIMIT_32, LIMIT_32) if zip64 else (packed_size, size)
        return struct.pack("<4s5H3I2H", b"PK\3\4", 45 if zip64 else 20, 0x800, method, clock, date,
                           crc, *sizes, len(name), len(extra)) + name + extra

    @staticmethod
    def central_header(entry, start, mode):
        """The entry of a file in the list at the end of the archive."""
        name, method, date, clock, crc, packed_size, size = entry
        large = [value for value in (size, packed_size, start) if value >= LIMIT_32]
        extra = struct.pack(f"<HH{len(large)}Q", 1, 8 * len(large), *large) if large else b""
        version = 45 if large else 20
        # Made on Unix (3): the file's mode, its execute permission included, is in the high half.
        return struct.pack("<4s6H3I5H2I", b"PK\1\2", 3 << 8 | version, version, 0x800, method, clock, date,
                           crc, min(packed_size, LIMIT_32), min(size, LIMIT_32), len(name), len(extra), 0, 0, 0,
                           mode << 16, min(start, LIMIT_32)) + name + extra

    def close(self):
        """Writes the list of files."""
        start = self.file.tell()
        for header in self.central:
            self.file.write(header)
        end = self.file.tell()
        count = len(self.central)
        if count >= 0xFFFF or start >= LIMIT_32 or end - start >= LIMIT_32:
            self.file.write(struct.pack("<4sQ2H2I4Q", b"PK\6\6", 44, 3 << 8 | 45, 45, 0, 0,
                                        count, count, end - start, start))
            self.file.write(struct.pack("<4sIQI", b"PK\6\7", 0, end, 1))
        self.file.write(struct.pack("<4s4H2IH", b"PK\5\6", 0, 0, min(count, 0xFFFF), min(count, 0xFFFF),
                                    min(end - start, LIMIT_32), min(start, LIMIT_32), 0))


def sha256_file(path):
    """SHA-256 of a file, in hexadecimal."""
    with open(path, "rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def check_segment(descriptor, line):
    """Reads a segment as the launcher does, from its place in the archive alone."""
    size, sha256, offset, packed_size = line[:4]
    unpacker = zlib.decompressobj(-15)
    data = unpacker.decompress(os.pread(descriptor, packed_size, offset))
    if len(data) != size or hashlib.sha256(data).hexdigest() != sha256:
        raise PackError(f"The segment at {offset} of the archive does not read back as it was")


def check_whole(zip_path):
    """Reads the archive as any ZIP tool does."""
    with zipfile.ZipFile(zip_path) as archive:
        wrong = archive.testzip()
    if wrong is not None:
        raise PackError(f"{wrong} does not read back from the archive")


def pack(build_dir, zip_path, threads=None):
    """Writes the archive of a build and its index, both checked; returns the index."""
    build_dir, zip_path = Path(build_dir), Path(zip_path)
    paths = sorted(path for path in build_dir.rglob("*") if not path.is_dir() or path.is_symlink())
    links = [str(path) for path in paths if path.is_symlink()]
    if links:
        raise PackError(f"Symbolic links cannot be installed by the launcher: {', '.join(links)}")
    version = json.loads((build_dir / "version.json").read_text())["version"]
    index_path = zip_path.with_name(zip_path.name + INDEX_SUFFIX)
    for path in (zip_path, index_path):
        path.unlink(missing_ok=True)

    threads = threads or min(8, len(os.sched_getaffinity(0)))
    with concurrent.futures.ThreadPoolExecutor(threads) as pool:
        with open(zip_path, "wb") as file:
            writer = ZipWriter(file, pool)
            files = [writer.add(path, path.relative_to(build_dir).as_posix()) for path in paths]
            writer.close()

        whole = pool.submit(check_whole, zip_path)
        sha256 = pool.submit(sha256_file, zip_path)
        descriptor = os.open(zip_path, os.O_RDONLY)
        try:
            for _ in pool.map(lambda line: check_segment(descriptor, line),
                              (line for entry in files for line in entry["segments"])):
                pass
        finally:
            os.close(descriptor)
        whole.result()
        index = {"format": FORMAT, "version": version,
                 "archive": {"size": zip_path.stat().st_size, "sha256": sha256.result()}, "files": files}
    raw = json.dumps(index, separators=(",", ":")).encode()
    index_path.write_bytes(gzip.compress(raw, mtime=0))
    return index


def main():
    """Command line."""
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0].strip())
    parser.add_argument("build_dir", type=Path)
    parser.add_argument("zip_file", type=Path)
    args = parser.parse_args()
    start = time.monotonic()
    try:
        index = pack(args.build_dir, args.zip_file)
    except PackError as error:
        print(f"::error::{error}")
        return 1
    segments = sum(len(entry["segments"]) for entry in index["files"])
    index_size = os.path.getsize(f"{args.zip_file}{INDEX_SUFFIX}")
    print(f"{args.zip_file}: {index['archive']['size'] / 1e6:.0f} MB, {len(index['files'])} files, "
          f"{segments} segments, index {index_size / 1e6:.2f} MB, in {time.monotonic() - start:.0f} s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
