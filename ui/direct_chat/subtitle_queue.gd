class_name SubtitleQueue
extends RefCounted
## What the people around us say, long enough to be read: one entry a speaker, its last lines (a long answer comes cut in
## several, faster than it is read), gone when read. Pure: times are given (s).

## Speakers on screen at once; past it the one shown the longest gives way, never somebody talking to us for a passer-by.
const MOST_SPEAKERS := 3
## Lines kept of one speaker.
const MOST_LINES := 3
## Reading: a start, then so many characters a second (a quiet 170 words a minute, the usual pace of subtitles).
const START_S := 1.2
const CHARS_PER_S := 15.0
const SHORTEST_S := 2.0
## Shown while an answer is awaited, and for how long at most (s).
const THINKING := "…"
const THINKING_S := 10.0


class Entry:
	extends RefCounted
	var speaker: String = ""  # who, a stable id
	var name: String = ""  # as shown
	var to_me: bool = false
	var lines: Array = []  # [text, read at (s)], the oldest first
	var since: float = 0.0


	func text() -> String:
		return " ".join(lines.map(func(l: Array) -> String: return l[0]))


var entries: Array[Entry] = []


## How long [param text] takes to read (s).
static func reading_s(text: String) -> float:
	return maxf(SHORTEST_S, START_S + text.length() / CHARS_PER_S)


## [param speaker], shown as [param name], has just been spoken to: they are thinking of an answer.
func expect(speaker: String, name: String, now: float) -> void:
	tick(now)
	if _of(speaker) != null or not _make_room(true):
		return
	var entry := Entry.new()
	entry.speaker = speaker
	entry.name = name
	entry.to_me = true
	entry.since = now
	entry.lines.append([THINKING, now + THINKING_S])
	entries.append(entry)


## [param speaker], shown as [param name], says [param text] at [param now]; [param to_me]: to us.
func say(speaker: String, name: String, text: String, to_me: bool, now: float) -> void:
	if text.strip_edges() == "":
		return
	tick(now)
	var entry := _of(speaker)
	if entry == null:
		if not _make_room(to_me):
			return
		entry = Entry.new()
		entry.speaker = speaker
		entry.since = now
		entries.append(entry)
	elif entry.lines[0][0] == THINKING:
		entry.lines.clear()
	elif entry.lines[-1][0] == text and entry.to_me == to_me:
		return  # the same words again, replicated twice
	elif entry.to_me != to_me:
		entry.lines.clear()  # turning to somebody else: another sentence
	entry.name = name
	entry.to_me = to_me
	var from: float = now if entry.lines.is_empty() else maxf(now, entry.lines[-1][1] - START_S)
	entry.lines.append([text.strip_edges(), from + reading_s(text)])
	while entry.lines.size() > MOST_LINES:
		entry.lines.pop_front()


## Drop what has been read by [param now]; true when something went.
func tick(now: float) -> bool:
	var changed := false
	for i in range(entries.size() - 1, -1, -1):
		var lines: Array = entries[i].lines
		while not lines.is_empty() and lines[0][1] <= now:
			lines.pop_front()
			changed = true
		if lines.is_empty():
			entries.remove_at(i)
	return changed


## [param speaker] has just given their [param name].
func rename(speaker: String, name: String) -> void:
	var entry := _of(speaker)
	if entry != null:
		entry.name = name


func _of(speaker: String) -> Entry:
	for e in entries:
		if e.speaker == speaker:
			return e
	return null


func _make_room(to_me: bool) -> bool:
	if entries.size() < MOST_SPEAKERS:
		return true
	for e in entries:  # the oldest first
		if not e.to_me:
			entries.erase(e)
			return true
	if to_me:
		entries.pop_front()
	return to_me
