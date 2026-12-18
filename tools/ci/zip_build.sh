#!/bin/bash
#
# Zips a build folder without apt-get on the runner: its image has no zip, and its apt-get update took up
# to 4 min 30 on a slow Ubuntu mirror (2026-12-01). The bake image (tools/ci/bake), loaded by
# tools/ci/export_client.sh in the same job, has one; apt-get stays the last resort (a headless export
# without Docker).
#
# Usage: tools/ci/zip_build.sh <build folder> <zip file>
#   RUNNER_WORKSPACE   from the workflow: the folder above it is what the Docker daemon shares with us

set -euo pipefail

dir="$(realpath "${1:?usage: zip_build.sh <build folder> <zip file>}")"
zip_file="$(realpath -m "${2:?usage: zip_build.sh <build folder> <zip file>}")"
image=dyingstar-export-bake
rm -f "$zip_file"

if command -v zip > /dev/null; then
    (cd "$dir" && zip -r "$zip_file" .)
elif docker image inspect "$image" > /dev/null 2>&1; then
    shared="$(dirname "$RUNNER_WORKSPACE")"
    docker run --rm -u "$(id -u):$(id -g)" -v "$shared:$shared" -w "$dir" "$image" zip -r "$zip_file" .
else
    echo "::warning::No zip on the runner nor bake image: installing it"
    sudo apt-get update && sudo apt-get install -y zip
    (cd "$dir" && zip -r "$zip_file" .)
fi
ls -la "$zip_file"
