"""Re-bake the colour of the rock under the planet's dust sea with Godot headless — the second half of
DyingStar ▸ Publication ▸ Recuire les profils des lignes.

The sea is tinted by the ground it lies on (scenes/weather/dust_sea_map.gd): 32 768 ground readings,
minutes of a core that every player's game paid until they were baked here. A planet without a dust
sea has nothing to bake. Same course as bake_lines.py: tools/bake_dust_sea_map.gd reads the tile
service on the publication channel, and the plugin publishes dust_sea_map.bin (body <planet>.dust)
from its export folder.

Unlike the line profiles, a map baked for an older modifier pack still serves: the game uses it and
says so in its log.
"""
import os
import re
import sys

_THIS_DIR = os.path.dirname(os.path.abspath(__file__))
if _THIS_DIR not in sys.path:
    sys.path.insert(0, _THIS_DIR)

import bake_lines      # noqa: E402
import ds_project      # noqa: E402
import link_modifiers  # noqa: E402

BAKE_FILE = "dust_sea_map.bin"
SCENE = "bake_dust_sea_map.tscn"

#: Set by the plugin's runner: callable(fraction); raises to cancel.
PROGRESS = None

#: The bake's phases, as its log names them, and the share of the run reached once seen. The rows
#: ("N/128 row(s)") move it between the last two.
_PHASES = [("export tile(s) under the map", 0.02), (".mod: ", 0.35), ("present after download", 0.25),
           ("map baked", 0.98), ("done —", 1.0)]
_ROWS_FROM, _ROWS_TO = 0.35, 0.97
_ROWS = re.compile(r"(\d+)/(\d+) row\(s\)")


def _progress(f):
    if PROGRESS is not None:
        PROGRESS(f)


def progress_of(line, _state=None):
    """The share of the bake done once [line] is logged (0 when it says nothing)."""
    for key, share in _PHASES:
        if key in line:
            return share
    rows = _ROWS.search(line)
    if rows:
        return _ROWS_FROM + (_ROWS_TO - _ROWS_FROM) * int(rows.group(1)) / int(rows.group(2))
    return 0.0


def prepare(channel=None):
    """Main thread: the planet of the open project, the channel, the command."""
    planet = ds_project.planet().name
    channel = channel or os.environ.get("DS_PUBLISH_CHANNEL", "").strip() or "unstable"
    out_dir = link_modifiers.chunks_dir_for(planet, link_modifiers.resolve_export_dir())
    os.makedirs(out_dir, exist_ok=True)
    log = os.path.join(out_dir, "dust_sea_bake.log")
    cmd = bake_lines.command(planet, channel, log, SCENE)

    def work():
        print("=" * 64)
        print(f"  Dust sea tint of {planet} — tiles of channel {channel}")
        print("  $ " + " ".join(cmd))
        target = bake_lines.run_bake(cmd, log, planet, out_dir, BAKE_FILE, progress_of, _progress)
        if target is None:
            print(f"  · {planet}: no dust sea — nothing to bake")
        elif link_modifiers.auto_publish(target):
            print(f"  ✓ {planet}: dust sea tint baked, being published (« Journal de "
                  f"publication »); then promote {planet}.dust with the modifier pack")
        else:
            print(f"  ✓ {planet}: dust sea tint baked — no publication target configured")
    return work
