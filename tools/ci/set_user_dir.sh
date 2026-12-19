#!/bin/bash
#
# Gives a build the user:// folder of its channel, before it is exported.
#
# Godot picks user:// at start-up, before any script, from project.godot (application/config/
# custom_user_dir_name, under the data folder: ~/.local/share on Linux, %APPDATA% on Windows). The
# repository holds the dev folders, used by the editor, its run instances, the tests and local exports:
#   godot/app_userdata/DyingStar-dev          the client
#   godot/app_userdata/DyingStar-server-dev   the server (override for the dedicated_server feature)
# A preprod or prod build gets DyingStar-<channel> and DyingStar-server-<channel> instead, so that the
# caches, settings and logs of one never meet another's on the same machine.
#
# Usage: tools/ci/set_user_dir.sh <preprod|prod>

set -euo pipefail

channel="${1:-}"
case "$channel" in
    preprod | prod) ;;
    *) echo "::error::set_user_dir.sh: channel must be preprod or prod, not '$channel'"; exit 1 ;;
esac

file=project.godot
sed -i -E \
    -e "s|^(config/custom_user_dir_name=\"godot/app_userdata/DyingStar)-dev\"$|\1-$channel\"|" \
    -e "s|^(config/custom_user_dir_name\.dedicated_server=\"godot/app_userdata/DyingStar-server)-dev\"$|\1-$channel\"|" \
    "$file"

# Each line is checked after the sed: a renamed key would otherwise ship the dev folder silently.
for line in \
    'config/use_custom_user_dir=true' \
    "config/custom_user_dir_name=\"godot/app_userdata/DyingStar-$channel\"" \
    "config/custom_user_dir_name.dedicated_server=\"godot/app_userdata/DyingStar-server-$channel\""; do
    grep -qxF "$line" "$file" || { echo "::error::$file: '$line' not found"; exit 1; }
done
grep -E '^config/(use_custom_user_dir|custom_user_dir_name)' "$file"
