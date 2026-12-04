"""Long actions of the add-on, run step by step with a progress bar in Blender's status bar.

Single responsibility: run a list of steps, one per timer tick so Blender draws
between them, show which one is running, and say how it ended. Knows nothing
about materials, exports or Godot.

A step is a callable. It returns None when it is done, or a poll: a callable
asked again at every tick until it returns True, for what happens outside
Blender (a library rebuilt by another Blender, the Godot editor taking a
request). Blender stays usable while a poll waits; a step that is bpy work
(a bake, a glTF export) still holds Blender for its own time, with the bar
saying which.

Without a window (a script, the tests), the steps run at once, in order, and
the caller gets their outcome directly.
"""

from __future__ import annotations

import time
import traceback

import bpy

# Seconds between two ticks: short enough for a quick action, long enough to let Blender draw.
_TICK = 0.05
# How long the last message stays in the status bar.
_LINGER_SECONDS = 6.0

_task = None
_last = {"text": "", "until": 0.0, "error": False}


class Task:
    """The steps of one action, as they run."""

    def __init__(self, title: str, steps: list, done=None):
        self.title = title
        self.steps = list(steps)  # (label, callable)
        self.done = done  # called with the list of messages once every step ran
        self.index = 0
        self.poll = None
        self.messages: list[str] = []

    @property
    def label(self) -> str:
        return self.steps[self.index][0] if self.index < len(self.steps) else self.title

    @property
    def factor(self) -> float:
        return self.index / max(len(self.steps), 1)


def interactive() -> bool:
    """Whether the steps can run on ticks: Blender has a window to draw progress in."""
    return not bpy.app.background and bool(bpy.context.window_manager.windows)


def busy() -> bool:
    return _task is not None


def run(title: str, steps: list, done=None) -> list:
    """Run steps ((label, callable), …): on ticks with a progress bar, or at once without a window.

    Returns the messages the steps returned when run at once; [] when run on ticks.

    Raises:
        RuntimeError: when another action is still running (on ticks).
        Exception: what a step raised, when run at once.
    """
    global _task
    task = Task(title, steps, done)
    if not interactive():
        for _label, step in task.steps:
            outcome = step()
            while callable(outcome):
                if outcome():
                    break
                time.sleep(_TICK)
            else:
                if isinstance(outcome, str):
                    task.messages.append(outcome)
        if done is not None:
            done(task.messages)
        return task.messages
    if _task is not None:
        raise RuntimeError(f"Dying Star is still busy: {_task.title}")
    _task = task
    _redraw()
    bpy.app.timers.register(_tick, first_interval=_TICK)
    return []


def _tick():
    global _task
    task = _task
    if task is None:
        return None
    try:
        if task.poll is not None:
            if not task.poll():
                return _TICK
            task.poll = None
            task.index += 1
        elif task.index < len(task.steps):
            outcome = task.steps[task.index][1]()
            if callable(outcome):
                task.poll = outcome
            else:
                if isinstance(outcome, str):
                    task.messages.append(outcome)
                task.index += 1
        if task.index >= len(task.steps):
            _task = None
            _finish(task)
            return None
    except Exception as error:  # noqa: BLE001 - a step's failure ends the action, said to the artist
        _task = None
        traceback.print_exc()
        _say(f"{task.title}: {error}", error=True)
        _popup(str(error))
        return None
    _redraw()
    return _TICK


def _finish(task: Task) -> None:
    if task.done is not None:
        try:
            task.done(task.messages)
        except Exception as error:  # noqa: BLE001
            traceback.print_exc()
            _say(f"{task.title}: {error}", error=True)
            return
    text = task.messages[-1] if task.messages else f"{task.title}: done"
    for message in task.messages:
        print(f"[Dying Star] {message}")
    _say(text)


def _say(text: str, error: bool = False) -> None:
    _last.update(text=text, until=time.monotonic() + _LINGER_SECONDS, error=error)
    _redraw()
    if bpy.app.timers.is_registered(_clear):
        bpy.app.timers.unregister(_clear)
    bpy.app.timers.register(_clear, first_interval=_LINGER_SECONDS)


def _clear():
    _last["text"] = ""
    _redraw()
    return None


def _popup(text: str) -> None:
    """Say an error where it cannot be missed: a small popup at the mouse."""
    def draw(menu, _context):
        for line in text.splitlines() or [text]:
            menu.layout.label(text=line)

    manager = bpy.context.window_manager
    if not manager.windows:
        return
    with bpy.context.temp_override(window=manager.windows[0]):
        manager.popup_menu(draw, title="Dying Star", icon="ERROR")


def _redraw() -> None:
    for window in bpy.context.window_manager.windows:
        for area in window.screen.areas:
            if area.type in ("STATUSBAR", "VIEW_3D", "PROPERTIES"):
                area.tag_redraw()


def draw_status(self, context) -> None:
    """In the status bar: the running action's bar, or how the last one ended, for a few seconds."""
    layout = self.layout
    if _task is not None:
        row = layout.row()
        row.ui_units_x = 18
        if hasattr(row, "progress"):
            row.progress(factor=_task.factor, type="BAR", text=f"Dying Star: {_task.label}…")
        else:
            row.label(text=f"Dying Star: {_task.label}…", icon="SORTTIME")
    elif _last["text"] and time.monotonic() < _last["until"]:
        layout.label(text=f"Dying Star: {_last['text']}", icon="ERROR" if _last["error"] else "CHECKMARK")


def register() -> None:
    bpy.types.STATUSBAR_HT_header.prepend(draw_status)


def unregister() -> None:
    global _task
    _task = None
    bpy.types.STATUSBAR_HT_header.remove(draw_status)
    for timer in (_tick, _clear):
        if bpy.app.timers.is_registered(timer):
            bpy.app.timers.unregister(timer)
