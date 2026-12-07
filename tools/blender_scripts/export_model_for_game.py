"""Export one model source to the game, without a Blender window: what the Asset TurnTable's "To export" list runs.

The .blend is opened, never saved. The export is the add-on's own (Export for Dying Star: the project's glTF
preset, library materials by name, the credit written beside the model), with the repository and the model
sources named here instead of in the artist's preferences. What happened is left in a small JSON file for the
Godot editor that asked:

    {"ok": true, "path": "res://assets/x/crate.glb", "message": "..."}
    {"ok": false, "needs_credit": true, "path": "res://assets/x/crate.glb", "message": "..."}

usage:
    blender -b --factory-startup <source.blend> --python tools/blender_scripts/export_model_for_game.py -- \
        <repository root> <model sources> <result.json> [<credit.txt>]

<credit.txt>: the credit lines to give a model the file says nothing about (the TurnTable's credit window wrote
them); they are written beside the model with the export, the .blend is left as it is.
"""

import json
import sys
from pathlib import Path

import bpy

ADDON = "dyingstar_material_library"


def _result(file: Path, **said) -> None:
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(json.dumps(said), encoding="utf-8")


def main() -> None:
    arguments = sys.argv[sys.argv.index("--") + 1:]
    root, sources, result = Path(arguments[0]), Path(arguments[1]), Path(arguments[2])
    given_credit = Path(arguments[3]) if len(arguments) > 3 else None
    try:
        # The repository's copy of the add-on, first on the path: the one that knows this repository's rules.
        sys.path.insert(0, str(Path(__file__).resolve().parent / "addons"))
        import addon_utils
        if addon_utils.enable(ADDON, default_set=True) is None:
            raise RuntimeError("the Dying Star add-on could not be enabled")
        preferences = bpy.context.preferences.addons[ADDON].preferences
        preferences.repository_root, preferences.model_sources = str(root), str(sources)
        import dyingstar_material_library.model_export as model_export

        target = model_export.current_target()
        resource = model_export.resource_path(target, root)
        scene = bpy.context.scene
        if given_credit is not None and given_credit.is_file():
            scene.dyingstar_model.author = given_credit.read_text(encoding="utf-8")
        trouble = model_export.credit_problem(scene, target, root)
        if trouble:
            _result(result, ok=False, needs_credit=True, path=resource,
                    message=f"{target.name} is not exported without a credit. {trouble}")
            return
        bpy.ops.dyingstar.export_model()
        _result(result, ok=True, path=resource, message=f"Exported {resource}")
    except Exception as error:  # noqa: BLE001 - whatever went wrong is what the editor has to show
        _result(result, ok=False, needs_credit=False, path="", message=str(error).strip().removeprefix("Error: "))


main()
