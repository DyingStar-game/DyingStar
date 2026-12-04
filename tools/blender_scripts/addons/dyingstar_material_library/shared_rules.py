"""Access to the shared validation rules from inside Blender.

Single responsibility: locate and load the repository's shared tools at runtime: tools/map_rules.py
(the map rules) and tools/generate_credits.py (the credit lines).

The addon cannot import it normally: it lives in Blender's script directories,
outside the repository's import path, and the repository location is only known
once the artist has set it in the preferences. Loading by file path keeps the
rules in one place rather than duplicating them here.
"""

from __future__ import annotations

import importlib.util
import sys
from types import ModuleType

from . import preferences

RULES_MODULE_NAME = "dyingstar_map_rules"
RULES_RELATIVE_PATH = ("tools", "map_rules.py")
CREDITS_MODULE_NAME = "dyingstar_generate_credits"
CREDITS_RELATIVE_PATH = ("tools", "generate_credits.py")

# Cached per resolved path, so changing the repository root reloads the rules.
_cache: dict[str, ModuleType] = {}


class RulesUnavailable(RuntimeError):
    """Raised when map_rules.py cannot be found or loaded."""


def load() -> ModuleType:
    """Return the shared rules module.

    Raises:
        RulesUnavailable: when the repository root is unset or the file is
            missing, so callers can degrade instead of crashing the panel.
    """
    return _load(RULES_MODULE_NAME, RULES_RELATIVE_PATH)


def load_credits() -> ModuleType:
    """Return tools/generate_credits.py: the one reader of the project's credit lines (parse_line).

    Raises:
        RulesUnavailable: as load() does.
    """
    return _load(CREDITS_MODULE_NAME, CREDITS_RELATIVE_PATH)


def _load(module_name: str, relative: tuple) -> ModuleType:
    root = preferences.resolve_root()
    if root is None:
        raise RulesUnavailable(
            "Repository root not set (Preferences > Add-ons > Dying Star)"
        )

    path = root.joinpath(*relative)
    key = str(path)
    if key in _cache:
        return _cache[key]

    if not path.is_file():
        raise RulesUnavailable(f"Not found: {path}")

    spec = importlib.util.spec_from_file_location(module_name, path)
    if spec is None or spec.loader is None:
        raise RulesUnavailable(f"Cannot load {path}")

    module = importlib.util.module_from_spec(spec)

    # Register before executing: dataclasses resolve their field types through
    # sys.modules[cls.__module__].__dict__, which is None for a module that was
    # created but never registered.
    sys.modules[module_name] = module

    try:
        spec.loader.exec_module(module)
    except Exception as error:  # noqa: BLE001 - surface any import-time failure
        sys.modules.pop(module_name, None)
        raise RulesUnavailable(f"Cannot load {path}: {error}") from error

    _cache[key] = module
    return module
