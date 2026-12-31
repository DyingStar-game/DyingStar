#!/usr/bin/env bash
#
# Plays on the PRODUCTION server with this checkout's code, through the launcher.
#
# The launcher starts <game dir>/DyingStar.x86_64 with a fresh `--token=`. `install` puts a small wrapper there
# (the release is kept beside it as DyingStar.x86_64.release); the wrapper starts either the release or this
# checkout, and hands the arguments over as they came: the token is never read, printed nor written here.
#
#   tools/dev/prod_client.sh install     put the wrapper in (starts the release until `on`)
#   tools/dev/prod_client.sh on | off    the launcher's Play starts this checkout | the release
#   tools/dev/prod_client.sh status
#   tools/dev/prod_client.sh uninstall   put the release back
#
# After a game update by the launcher (it overwrites the wrapper), run `install` again.
#
# The game only sees, for its own process (bwrap), the installed client.ini in place of the repository's, with
# debug_perf on, and a user folder of its own (DyingStar-local-prod) in place of DyingStar-dev, whose terrain
# cache belongs to the dev channel. Its log: DyingStar-local-prod/logs/godot.log. Any other key set in the
# installed client.ini (debug_rocks_hidden...) reaches both clients.
#
# It is the real account in the real world: whatever is mined or moved there stays so.
#
# Environment: DS_GAME_DIR (the launcher's game folder), GODOT (the engine).

set -euo pipefail

REPO="$(cd "$(dirname "$(realpath "$0")")/../.." && pwd)"
GAME_DIR="${DS_GAME_DIR:-$HOME/Games/DyingStar/DyingStar}"
GODOT="${GODOT:-$HOME/developpement/godot-engines/4.8-stable-ds1/Godot_v4.8-stable_mono_linux_x86_64/Godot_v4.8-stable_mono_linux.x86_64}"
APPDATA="${XDG_DATA_HOME:-$HOME/.local/share}/godot/app_userdata"
EXE="$GAME_DIR/DyingStar.x86_64"
RELEASE="$EXE.release"
SWITCH="$GAME_DIR/.local_client"
USER_DIR="$APPDATA/DyingStar-local-prod"
MARK="dyingstar-local-client-wrapper"

die() {
	echo "[prod_client] $*" >&2
	# Started by the launcher there is no terminal to read this in.
	[ -t 2 ] || notify-send "DyingStar (client local)" "$*" 2>/dev/null || true
	exit 1
}

is_wrapper() { head -c 200 "$EXE" 2>/dev/null | grep -aq "$MARK"; }

# A running game reads its data by path, out of its .pck (its own executable up to v0.1.0): moving it would
# break its next loads.
not_running() {
	if pgrep -f "^$EXE" >/dev/null; then
		die "the game is running: quit it first"
	fi
}

install_wrapper() {
	[ -f "$EXE" ] || die "no game in $GAME_DIR (DS_GAME_DIR?)"
	not_running
	if ! is_wrapper; then
		mv -f "$EXE" "$RELEASE"
	fi
	# Godot looks for its data beside the executable, under the executable's name: here DyingStar.x86_64.pck.
	if [ -f "$GAME_DIR/DyingStar.pck" ]; then
		ln -sfn DyingStar.pck "$EXE.pck"
	fi
	cat > "$EXE" <<WRAPPER
#!/bin/sh
# $MARK
here="\$(dirname "\$(realpath "\$0")")"
if [ -e "\$here/.local_client" ] && [ -x "$REPO/tools/dev/prod_client.sh" ]; then
	DS_GAME_DIR="\$here" exec "$REPO/tools/dev/prod_client.sh" run "\$@"
fi
exec "\$here/DyingStar.x86_64.release" "\$@"
WRAPPER
	chmod 755 "$EXE" "$RELEASE"
	status
}

uninstall_wrapper() {
	not_running
	rm -f "$SWITCH"
	if [ -L "$EXE.pck" ]; then
		rm -f "$EXE.pck"
	fi
	if is_wrapper; then
		[ -f "$RELEASE" ] || die "the release is missing: repair the game from the launcher"
		mv -f "$RELEASE" "$EXE"
	elif [ -f "$RELEASE" ]; then
		echo "[prod_client] the launcher updated the game since: $RELEASE is the previous release, you can delete it"
	fi
	status
}

status() {
	if ! is_wrapper; then
		echo "[prod_client] not installed: the launcher starts the release"
	elif [ -e "$SWITCH" ]; then
		echo "[prod_client] ON: the launcher starts $REPO ($(git -C "$REPO" branch --show-current))"
	else
		echo "[prod_client] installed, OFF: the launcher starts the release"
	fi
}

# First run: the release's settings, character and downloaded tiles; not its logs nor its compiled shaders.
seed_user_dir() {
	[ -d "$USER_DIR" ] && return
	mkdir -p "$USER_DIR"
	local item
	for item in "$APPDATA/DyingStar-prod"/*; do
		case "$(basename "$item")" in
			logs | vulkan | shader_cache | shaders_ready.cfg) ;;
			*) [ -e "$item" ] && cp -r --reflink=auto "$item" "$USER_DIR/" ;;
		esac
	done
}

run() {
	local dll="$REPO/.godot/mono/temp/bin/Debug/DyingStar.dll" stale ini="$USER_DIR/client.ini"
	command -v bwrap >/dev/null || die "bwrap is missing (package bubblewrap)"
	[ -x "$GODOT" ] || die "engine not found: $GODOT"
	[ -f "$dll" ] || die "C# not built: dotnet build DyingStar.csproj -c Debug"
	stale="$(find "$REPO" -path "$REPO/.godot" -prune -o -name '*.cs' -newer "$dll" -print -quit)"
	[ -z "$stale" ] || die "C# older than ${stale#"$REPO"/}: dotnet build DyingStar.csproj -c Debug"
	seed_user_dir
	mkdir -p "$APPDATA/DyingStar-dev"
	sed -E 's/^[[:space:]]*debug_perf[[:space:]]*=.*/debug_perf=true/' "$GAME_DIR/client.ini" > "$ini"
	grep -q '^debug_perf=true' "$ini" || printf '\n[debug]\ndebug_perf=true\n' >> "$ini"
	exec bwrap --dev-bind / / \
		--ro-bind "$ini" "$REPO/client.ini" \
		--bind "$USER_DIR" "$APPDATA/DyingStar-dev" \
		--chdir "$REPO" \
		"$GODOT" --path "$REPO" "$@"
}

case "${1:-}" in
	install) install_wrapper ;;
	uninstall) uninstall_wrapper ;;
	on)
		is_wrapper || die "not installed: $0 install"
		touch "$SWITCH"
		status
		;;
	off)
		rm -f "$SWITCH"
		status
		;;
	status) status ;;
	run)
		shift
		run "$@"
		;;
	*)
		sed -n '3,24p' "$0" | sed -E 's/^# ?//'
		exit 2
		;;
esac
