#!/usr/bin/env python3
"""
Refuses a change to an asset the team validated.

The Asset TurnTable (the DyingStar plugin's TurnTable tab in the Godot editor) writes its decisions to
the Discord forum of asset reviews, through service-social: one post per asset, its status the post's
tag (Pending, Validated, To fix, Refused). This script asks the service which assets are Validated and
fails when the branch modifies or renames one of them. Deleting an asset is allowed.

To change a Validated asset, have it reopened first: a reviewer writes Pending or To fix in the
TurnTable, or changes the tag of its post in Discord; then run this check again.

    python3 tools/check_validated_assets.py --since origin/develop

The service is asked, never guessed: when it cannot be read the check fails (run it again later). A
service that keeps no reviews (no forum on that environment) has nothing Validated: the check passes
with a warning. Python 3 stdlib only.

Exit codes: 0 nothing validated is changed, 1 a validated asset is changed, 2 the service could not be read.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_URL = "https://services-preprod.dyingstar-game.space/social/api/asset-reviews"
VALIDATED = "VALIDATED"
# What the TurnTable reviews: models and scenes. A branch that changes none of them asks nothing, so a
# pull request of code alone never waits on the service.
REVIEWABLE_EXTENSIONS = {".glb", ".gltf", ".fbx", ".obj", ".blend", ".tscn", ".scn"}
TIMEOUT_SECONDS = 30
# A generic client name: the service needs nothing about who asks.
USER_AGENT = "dyingstar-asset-check"


def changed_paths(since: str, root: Path = REPO_ROOT) -> list[str]:
    """Models and scenes the branch modifies or renames (the old path of a rename) since it left [since]."""
    out = subprocess.run(
        ["git", "diff", "--name-status", "-M", "--diff-filter=MR", f"{since}...HEAD"],
        cwd=root, check=True, capture_output=True, text=True, encoding="utf-8",
    ).stdout
    paths = []
    for line in out.splitlines():
        fields = line.split("\t")
        # M: the file; R: the path it had, the one its review is under.
        if len(fields) >= 2 and Path(fields[1]).suffix.lower() in REVIEWABLE_EXTENSIONS:
            paths.append(fields[1])
    return paths


def fetch_reviews(url: str, timeout: float = TIMEOUT_SECONDS) -> dict:
    """The service's answer: {"enabled": bool, "reviews": [{"asset", "status", "url"}...]}. Raises OSError / ValueError."""
    request = urllib.request.Request(url, headers={"Accept": "application/json", "User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=timeout) as response:  # noqa: S310 (an https URL we set)
        answer = json.loads(response.read().decode("utf-8"))
    if not isinstance(answer, dict) or not isinstance(answer.get("reviews"), list):
        raise ValueError("the answer has no list of reviews")
    return answer


def violations(changed: list[str], reviews: list[dict]) -> list[tuple[str, str]]:
    """(path, post URL) of every changed path whose asset is Validated."""
    validated = {
        str(review.get("asset", "")): str(review.get("url", ""))
        for review in reviews
        if isinstance(review, dict) and review.get("status") == VALIDATED
    }
    return [(path, validated[f"res://{path}"]) for path in changed if f"res://{path}" in validated]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Refuse a change to a Validated asset.")
    parser.add_argument("--since", default="origin/develop", help="where the branch left (default origin/develop)")
    parser.add_argument("--url", default=os.environ.get("ASSET_REVIEWS_URL") or DEFAULT_URL,
                        help="the service's list of reviews (env ASSET_REVIEWS_URL)")
    args = parser.parse_args(argv)

    changed = changed_paths(args.since)
    if not changed:
        print("No model or scene modified or renamed since %s." % args.since)
        return 0
    try:
        answer = fetch_reviews(args.url)
    except (OSError, ValueError) as error:
        print(f"::error::The asset reviews could not be read ({error}): run this check again later. {args.url}")
        return 2
    if not answer.get("enabled", False):
        print(f"::warning::The service keeps no asset reviews: no asset is Validated there. {args.url}")
        return 0

    found = violations(changed, answer["reviews"])
    for path, post in found:
        print(f"::error file={path}::{path} is Validated: it cannot be changed. Have it reopened first "
              f"(Pending or To fix in the Asset TurnTable, or the tag of its post in Discord: {post}), "
              "then run this check again.")
    if found:
        print(f"{len(found)} Validated asset(s) changed.")
        return 1
    print(f"{len(changed)} model(s) or scene(s) changed, none of them a Validated asset.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
