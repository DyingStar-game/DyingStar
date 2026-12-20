#!/bin/bash
#
# Exports the dedicated server on the runner, into the folder that is the whole Docker context of the server
# image (.docker/Dockerfile packs it, nothing more).
#
# The export used to run inside the `docker build`: the whole repository (~2.5 GB of assets) went into the
# context, then COPY and the snapshot of that layer took 3 min, and the project was imported from scratch at
# every build (2026-12-01: 7 min 54 for the image). Here it runs like the client's, from the workflow's Godot,
# .NET and import caches.
#
# Usage: tools/ci/export_server.sh <output folder>
#   GODOT_VERSION        from the workflow
#   GODOT_DIR            the editor's folder (default: ~/godot/Godot_v<version>-stable_mono_linux_x86_64)
#   GODOT_SHARP_NUPKGS   the double-precision GodotSharp packages of that editor (NuGet.Config reads it)
#
# Output:
#   <output>/app/          the binary, its .pck, the .NET assemblies, server.ini and run-server.sh  -> /app
#   <output>/user/<server user dir>/chunk_cache/  the chunk cache the export left in user:// (empty without one)
#                  -> /root/.local/share/<server user dir>/chunk_cache, the server's user://chunk_cache
#
# The user:// folders come from project.godot (tools/ci/set_user_dir.sh sets the channel's beforehand): the
# editor that exports runs without the dedicated_server feature, so it writes in the client's folder
# (custom_user_dir_name), while the exported server reads its own (custom_user_dir_name.dedicated_server).

set -euo pipefail

out="${1:?usage: export_server.sh <output folder>}"
godot_dir="${GODOT_DIR:-$HOME/godot/Godot_v${GODOT_VERSION}-stable_mono_linux_x86_64}"
godot="$godot_dir/Godot_v${GODOT_VERSION}-stable_mono_linux.x86_64"
# The value of a `key="value"` line of project.godot.
user_dir_setting() {
    local value
    value=$(sed -n -E "s|^$1=\"(.*)\"$|\1|p" project.godot)
    [ -n "$value" ] || { echo "::error::project.godot: no $1" >&2; exit 1; }
    echo "$value"
}
editor_user_dir=$(user_dir_setting 'config/custom_user_dir_name')
server_user_dir=$(user_dir_setting 'config/custom_user_dir_name\.dedicated_server')
chunk_cache="$HOME/.local/share/$editor_user_dir/chunk_cache"

rm -rf "$out"
mkdir -p "$out/app"
out="$(realpath "$out")"
# Only what this export leaves there goes into the image, as when it ran in a fresh container.
rm -rf "$chunk_cache"

# Cached single-precision GodotSharp/Godot.NET.Sdk from nuget.org: restored from GODOT_SHARP_NUPKGS instead
# (a single-precision assembly crashes against the double-precision engine).
rm -rf ~/.nuget/packages/godotsharp/"$GODOT_VERSION" \
       ~/.nuget/packages/godotsharpeditor/"$GODOT_VERSION" \
       ~/.nuget/packages/godot.net.sdk/"$GODOT_VERSION" \
       ~/.nuget/packages/godot.sourcegenerators/"$GODOT_VERSION"

# The LiveKit extension needs display and audio libraries the runner does not have; loading it fails, its
# GDScript types are missing and server/client.gd breaks the .NET build. The addon is not in the server's
# pack (exclude_filter of the dedicated_server preset), so the shipped server is the same.
sed -i '/^linux/d' addons/godot-livekit/godot-livekit.gdextension

# Its exit code says nothing: an autoload that needs the C# assemblies (not built yet) fails it, and the
# imports are done all the same.
"$godot" --headless --path . --import || echo "Headless import exited with $?, going on"
"$godot" --headless --path . --verbose --export-release dedicated_server "$out/app/dyingstar_server.x86_64"

echo "Verifying the export outputs..."
test -f "$out/app/dyingstar_server.x86_64"
test -d "$out/app/data_DyingStar_linuxbsd_x86_64"
# sed, not head: head would stop reading, and ls killed by SIGPIPE fails the script (pipefail).
ls "$out/app/data_DyingStar_linuxbsd_x86_64/" | sed -n '1,20p'

cp server.ini .docker/run-server.sh "$out/app/"
server_cache="$out/user/$server_user_dir/chunk_cache"
mkdir -p "$(dirname "$server_cache")"
if [ -d "$chunk_cache" ]; then mv "$chunk_cache" "$server_cache"; else mkdir -p "$server_cache"; fi
ls -la "$out/app" "$server_cache"
