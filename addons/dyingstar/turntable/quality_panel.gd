@tool
extends VBoxContainer

## The inspector's "Quality" tab: the automatic check's issues (quality_check.gd), most serious first. Picking one
## shows why it matters, how to fix it and which rule found it. Documented rules make the verdict; provisional
## ones (no written standard yet) are marked so and never make the asset fail.

const Rules := preload("res://addons/dyingstar/turntable/quality_rules.gd")
const Check := preload("res://addons/dyingstar/turntable/quality_check.gd")

## The team asked for the settings file to tune the rules (it does not exist yet).
signal rules_file_requested

const COLOURS := {Rules.ERROR: Color(0.95, 0.38, 0.35), Rules.WARNING: Color(0.98, 0.72, 0.25),
		Rules.INFO: Color(0.55, 0.75, 1.0)}

var _summary: Label
var _list: Tree
var _detail: RichTextLabel
var _rules_button: Button


func _init() -> void:
	name = "Quality"
	_summary = Label.new()
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_summary)
	_list = Tree.new()
	_list.columns = 2
	_list.hide_root = true
	_list.select_mode = Tree.SELECT_ROW
	_list.set_column_expand(0, false)
	_list.set_column_custom_minimum_width(0, 80)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_selected)
	add_child(_list)
	_detail = RichTextLabel.new()
	_detail.fit_content = true
	_detail.bbcode_enabled = true
	_detail.selection_enabled = true
	_detail.custom_minimum_size.y = 120
	add_child(_detail)
	_rules_button = Button.new()
	_rules_button.text = "Create the rules file (asset_reviews/rules.json)"
	_rules_button.tooltip_text = "Write every rule with its default threshold, for the team to tune without code."
	_rules_button.pressed.connect(func() -> void: rules_file_requested.emit())
	add_child(_rules_button)


## Show [param issues] (Check.check); [param has_rules_file] hides the button that creates the settings file.
func show_issues(issues: Array, has_rules_file: bool, asset_shown: bool = true) -> void:
	_list.clear()
	_detail.text = ""
	_rules_button.visible = not has_rules_file
	if not asset_shown:
		_summary.text = ""
		return
	var counts := Check.summary(issues)
	if issues.is_empty():
		_summary.text = "No issue found by the enabled rules."
	else:
		_summary.text = "Documented rules: %d error(s), %d warning(s), %d note(s).   Provisional: %d (never a fail)." % [
				counts["errors"], counts["warnings"], counts["infos"], counts["provisional"]]
	var root := _list.create_item()
	for issue: Dictionary in issues:
		var item := _list.create_item(root)
		var severity: StringName = issue["severity"]
		item.set_text(0, String(severity).to_upper() + (" ·P" if issue["provisional"] else ""))
		item.set_custom_color(0, COLOURS.get(severity, Color.WHITE))
		item.set_text(1, issue["title"])
		item.set_tooltip_text(1, issue["description"])
		item.set_metadata(0, issue)


func _on_selected() -> void:
	var item := _list.get_selected()
	if item == null:
		return
	var issue: Dictionary = item.get_metadata(0)
	var lines := PackedStringArray([
		"[b]%s[/b]" % issue["title"],
		issue["description"],
		"[i]Why:[/i] %s" % issue["explanation"],
		"[i]Fix:[/i] %s" % issue["fix"],
		"[i]Rule:[/i] %s — %s" % [issue["code"], issue["source"]],
	])
	if issue["provisional"]:
		lines.append("[color=#8fb8ff]Provisional: no standard is written down for this yet; the threshold is a first "
				+ "guess for the team to set. It never makes the asset fail.[/color]")
	_detail.text = "\n".join(lines)
