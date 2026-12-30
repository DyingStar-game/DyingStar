#!/bin/bash
#
# The runner's local cache: what a job would download, read from a disk of its host instead. The ARC runners mount
# it (kubernetes side: github-runner/ci-cache.yaml); elsewhere the folders do not exist, every restore answers
# hit=false and the workflow goes on with GitHub's cache.
#
#   /opt/ci-cache      read-only, filled by a CronJob: godot/<release>/{editor,templates}, dotnet/current (and a
#                      git mirror, which git finds by itself: GIT_ALTERNATE_OBJECT_DIRECTORIES)
#   /opt/ci-cache-rw   written here, by the builds that are not pull requests: imported/, bake/
#
# Usage: tools/ci/local_cache.sh <command>      (restore commands write hit=true|false to $GITHUB_OUTPUT)
#   engine-restore            the editor to ~/godot, the export templates to ~/.local/share/godot
#   dotnet-restore <folder>   the .NET SDK
#   import-restore            .godot/imported and the filesystem cache of the last build of develop
#   import-save
#   bake-restore <file> <key> the image of tools/ci/bake, a `docker save` archive
#   bake-save <file> <key>
#   GODOT_RELEASE             from the workflow

set -euo pipefail

ro=/opt/ci-cache
rw=/opt/ci-cache-rw
import_paths=(imported editor/filesystem_cache10)

hit() {
    echo "Local cache, $command: $1"
    echo "hit=$1" >> "${GITHUB_OUTPUT:-/dev/null}"
    exit 0
}
# Written beside its final name, then renamed: a job never reads a half-written archive.
publish() { mv -f "$1" "$2"; ls -la "$2"; }

command="${1:?usage: local_cache.sh <command>}"
case "$command" in
    engine-restore)
        src="$ro/godot/$GODOT_RELEASE"
        [ -d "$src/editor" ] && [ -d "$src/templates" ] || hit false
        mkdir -p ~/godot ~/.local/share/godot/export_templates
        cp -a "$src/editor/"* ~/godot/
        cp -a "$src/templates/"* ~/.local/share/godot/export_templates/
        hit true
        ;;
    dotnet-restore)
        dest="${2:?folder}"
        # Resolved once: the link moves to a newer SDK every week.
        src=$(readlink -e "$ro/dotnet/current") || hit false
        mkdir -p "$dest"
        cp -a "$src/"* "$dest/"
        hit true
        ;;
    import-restore)
        archive=$(ls -t "$rw/imported/$GODOT_RELEASE"-*.tar 2> /dev/null | sed -n 1p) || true
        [ -n "$archive" ] || hit false
        mkdir -p .godot
        tar -C .godot -xf "$archive"
        hit true
        ;;
    import-save)
        [ -d "$rw/imported" ] || hit false
        tmp=$(mktemp "$rw/imported/.tmp.XXXXXX")
        tar -C .godot -cf "$tmp" "${import_paths[@]}"
        publish "$tmp" "$rw/imported/$GODOT_RELEASE-$(git rev-parse HEAD).tar"
        ls -t "$rw/imported/"*.tar | tail -n +4 | xargs -r rm -fv
        hit true
        ;;
    bake-restore)
        [ -f "$rw/bake/${3:?key}.tar" ] || hit false
        cp "$rw/bake/$3.tar" "${2:?file}"
        hit true
        ;;
    bake-save)
        [ -d "$rw/bake" ] && [ -f "${2:?file}" ] || hit false
        if [ ! -f "$rw/bake/${3:?key}.tar" ]; then
            tmp=$(mktemp "$rw/bake/.tmp.XXXXXX")
            cp "$2" "$tmp"
            publish "$tmp" "$rw/bake/$3.tar"
        fi
        hit true
        ;;
    *) echo "::error::local_cache.sh: unknown command '$command'"; exit 2 ;;
esac
