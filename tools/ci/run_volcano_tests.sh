#!/bin/bash
#
# The volcano and lava tests, all at once: each is its own Godot process, on about one core, with its own user://.
# Each is judged by the result line it prints (tools/ci/run_marked.py): the engine's exit code is not the test's (it
# aborts at shutdown here, exits 1 now and then on Windows).
#
# Usage: tools/ci/run_volcano_tests.sh <output dir>
#   GODOT   the Godot binary (default: godot)

set -uo pipefail

cd "$(dirname "$0")/../.."
out="$(realpath -m "${1:?usage: run_volcano_tests.sh <output dir>}")"
names=()
pids=()

# start <name> <result line> <Godot arguments...>
start() {
    local home="$out/$1/home"
    mkdir -p "$home/data" "$home/config" "$home/cache"
    XDG_DATA_HOME="$home/data" XDG_CONFIG_HOME="$home/config" XDG_CACHE_HOME="$home/cache" \
        python3 tools/ci/run_marked.py --pass "$2" -- "${GODOT:-godot}" --headless --path . "${@:3}" \
        > "$out/$1/log.txt" 2>&1 &
    names+=("$1")
    pids+=($!)
}

start policy-normal 'LAVA_POLICY mode=normal pass=true' res://test/lava/test_policy.tscn -- --volcano-view --authored-lava
start policy-simulated 'LAVA_POLICY mode=simulated pass=true' res://test/lava/test_policy.tscn -- --volcano-view
start tarsis 'VOLCANO TARSIS III: .* 0 failures' res://test/volcano/test_tarsis_volcano_vfx.tscn -- --volcano-view
start planet 'LAVA_PLANET_RESULT failures=0$' res://test/lava/test_planet_integration.tscn -- --volcano-view --lava-long-test
start server 'LAVA_SERVER failures=0$' res://test/lava/test_eruption_server.tscn -- --volcano-view
start week 'LAVA_WEEK pass=true' --script res://test/lava/test_sleep_week.gd

failed=()
for i in "${!pids[@]}"; do
    wait "${pids[$i]}" || failed+=("${names[$i]}")
    echo "::group::${names[$i]} (done after $SECONDS s)"
    cat "$out/${names[$i]}/log.txt"
    echo "::endgroup::"
done
echo "volcano and lava: ${#names[@]} tests, ${#failed[@]} failed ${failed[*]}"
[ ${#failed[@]} -eq 0 ]
