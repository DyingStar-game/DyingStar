#!/usr/bin/env python3
"""
Unit tests for tools/check_validated_assets.py -- which files a branch changes, which of them are
Validated assets, and what the check answers when the service is down or keeps no reviews.

Pure stdlib, no Godot, no network (the service is a local HTTP server):

    python3 test/unit/test_check_validated_assets_py.py

The git part runs in a throwaway repository: what a branch changes is git's answer, so a fixture that
IS a repository is the honest one.
"""
import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from unittest import mock

_REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(_REPO, "tools"))

import check_validated_assets as check  # noqa: E402

CRATE = "assets/x/crate.glb"
TRUCK = "assets/x/truck.glb"
REVIEWS = [
    {"asset": f"res://{CRATE}", "status": "VALIDATED", "post_id": "1", "url": "https://discord.com/channels/9/1"},
    {"asset": f"res://{TRUCK}", "status": "TO_FIX", "post_id": "2", "url": "https://discord.com/channels/9/2"},
]


def git(root: Path, *args: str) -> None:
    subprocess.run(["git", *args], cwd=root, check=True, capture_output=True)


class TestViolations(unittest.TestCase):
    def test_only_validated_assets_count(self) -> None:
        found = check.violations([CRATE, TRUCK, "scenes/x/garage.tscn"], REVIEWS)
        self.assertEqual(found, [(CRATE, "https://discord.com/channels/9/1")])

    def test_a_reopened_asset_passes(self) -> None:
        reopened = [{**REVIEWS[0], "status": "PENDING"}]
        self.assertEqual(check.violations([CRATE], reopened), [])

    def test_a_malformed_entry_is_ignored(self) -> None:
        self.assertEqual(check.violations([CRATE], ["not a review", {"status": "VALIDATED"}]), [])


class TestChangedPaths(unittest.TestCase):
    def setUp(self) -> None:
        self._dir = tempfile.TemporaryDirectory()
        self.root = Path(self._dir.name)
        git(self.root, "init", "-q", "-b", "develop")
        git(self.root, "config", "user.email", "test@example.invalid")
        git(self.root, "config", "user.name", "test")
        (self.root / "assets/x").mkdir(parents=True)
        for name in ("crate.glb", "truck.glb", "lamp.glb", "old.glb"):
            (self.root / "assets/x" / name).write_text(name * 40)
        git(self.root, "add", ".")
        git(self.root, "commit", "-q", "-m", "base")
        git(self.root, "checkout", "-q", "-b", "feature")

    def tearDown(self) -> None:
        self._dir.cleanup()

    def test_modified_and_renamed_count_deleted_and_added_do_not(self) -> None:
        (self.root / "assets/x/crate.glb").write_text("changed")
        git(self.root, "mv", "assets/x/truck.glb", "assets/x/truck_v2.glb")
        git(self.root, "rm", "-q", "assets/x/old.glb")
        (self.root / "assets/x/new.glb").write_text("new")
        git(self.root, "add", ".")
        git(self.root, "commit", "-q", "-m", "work")
        self.assertEqual(sorted(check.changed_paths("develop", self.root)), [CRATE, TRUCK])

    def test_code_alone_is_not_an_asset(self) -> None:
        (self.root / "assets/x/crate.gd").write_text("extends Node")
        git(self.root, "add", ".")
        git(self.root, "commit", "-q", "-m", "script")
        (self.root / "assets/x/crate.gd").write_text("extends Node3D")
        git(self.root, "commit", "-q", "-am", "script changed")
        self.assertEqual(check.changed_paths("develop", self.root), [])

    def test_only_what_the_branch_did(self) -> None:
        # develop moves on after the branch left: its changes are not the branch's.
        git(self.root, "checkout", "-q", "develop")
        (self.root / "assets/x/lamp.glb").write_text("changed on develop")
        git(self.root, "commit", "-q", "-am", "develop")
        git(self.root, "checkout", "-q", "feature")
        self.assertEqual(check.changed_paths("develop", self.root), [])


class _Service(BaseHTTPRequestHandler):
    answer: bytes = b"{}"
    status = 200

    def do_GET(self) -> None:  # noqa: N802 (http.server's name)
        self.send_response(self.status)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(self.answer)

    def log_message(self, *args) -> None:
        pass


class TestMain(unittest.TestCase):
    def setUp(self) -> None:
        self.server = HTTPServer(("127.0.0.1", 0), _Service)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_port}/api/asset-reviews"

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()

    def run_check(self, answer: object, status: int = 200, changed: list[str] | None = None) -> tuple[int, str]:
        _Service.answer = json.dumps(answer).encode()
        _Service.status = status
        out = io.StringIO()
        with mock.patch.object(check, "changed_paths", return_value=[CRATE] if changed is None else changed), \
                contextlib.redirect_stdout(out):
            code = check.main(["--since", "develop", "--url", self.url])
        return code, out.getvalue()

    def test_a_validated_asset_changed_fails_with_its_post(self) -> None:
        code, out = self.run_check({"enabled": True, "reviews": REVIEWS})
        self.assertEqual(code, 1)
        self.assertIn(f"::error file={CRATE}::", out)
        self.assertIn("https://discord.com/channels/9/1", out)

    def test_nothing_validated_changed_passes(self) -> None:
        code, _ = self.run_check({"enabled": True, "reviews": REVIEWS}, changed=[TRUCK])
        self.assertEqual(code, 0)

    def test_a_service_down_fails_and_says_to_run_again(self) -> None:
        code, out = self.run_check({"error": "ASSET_REVIEWS_UPSTREAM"}, status=502)
        self.assertEqual(code, 2)
        self.assertIn("run this check again later", out)

    def test_an_answer_without_a_list_fails(self) -> None:
        code, _ = self.run_check({"enabled": True})
        self.assertEqual(code, 2)

    def test_a_service_without_reviews_passes_with_a_warning(self) -> None:
        code, out = self.run_check({"enabled": False, "reviews": []})
        self.assertEqual(code, 0)
        self.assertIn("::warning::", out)

    def test_no_change_asks_nothing(self) -> None:
        self.server.shutdown()  # nobody answers: it must not be asked
        code, _ = self.run_check({}, changed=[])
        self.assertEqual(code, 0)


if __name__ == "__main__":
    unittest.main()
