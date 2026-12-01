@tool
extends VBoxContainer

## The TurnTable's right column: what the asset is made of, from its report (asset_report.gd), in tabs:
## Geometry (counts, size, pivot, scales, levels of detail, skeletons, animations), Materials (one row a
## material, its values and maps; picking one picks it out in the view), Textures (one row a texture, its size
## and kind; picking one shows it below). Read-only: nothing here edits the asset or its resources.

const Units := preload("res://addons/dyingstar/turntable/turntable_units.gd")

## A material row was picked (null: none, every surface shown again).
signal material_picked(material: Material)

## Width of the column, pixels at 100 % editor scale.
const WIDTH := 330
## Height of a picked texture's preview, pixels at 100 % editor scale.
const PREVIEW_HEIGHT := 150

const IMAGE_FORMATS := {
	Image.FORMAT_RGB8: "RGB8", Image.FORMAT_RGBA8: "RGBA8", Image.FORMAT_L8: "L8", Image.FORMAT_LA8: "LA8",
	Image.FORMAT_R8: "R8", Image.FORMAT_RG8: "RG8", Image.FORMAT_RGBH: "RGBH", Image.FORMAT_RGBAH: "RGBAH",
	Image.FORMAT_RGBF: "RGBF", Image.FORMAT_RGBAF: "RGBAF", Image.FORMAT_DXT1: "BC1 (DXT1)",
	Image.FORMAT_DXT3: "BC2 (DXT3)", Image.FORMAT_DXT5: "BC3 (DXT5)", Image.FORMAT_RGTC_R: "BC4",
	Image.FORMAT_RGTC_RG: "BC5", Image.FORMAT_BPTC_RGBA: "BC7", Image.FORMAT_ETC2_RGB8: "ETC2 RGB",
	Image.FORMAT_ETC2_RGBA8: "ETC2 RGBA", Image.FORMAT_ASTC_4x4: "ASTC 4x4",
}

## Gives the colour the "one colour per material" view uses for a material (the swatches match it).
var colour_of: Callable

var _tabs: TabContainer
var _geometry: Tree
var _materials: Tree
var _textures: Tree
var _preview: TextureRect
var _texture_info: Label
var _show_all: Button


func _init() -> void:
	name = "Inspector"
	var scale := EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	custom_minimum_size.x = WIDTH * scale
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_tabs)
	_geometry = _tree("Geometry", 2)
	_tabs.add_child(_geometry)
	var material_box := VBoxContainer.new()
	material_box.name = "Materials"
	_materials = _tree("", 2)
	_materials.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_materials.item_selected.connect(_on_material_selected)
	material_box.add_child(_materials)
	_show_all = Button.new()
	_show_all.text = "Show every surface"
	_show_all.tooltip_text = "Stop picking a material out."
	_show_all.pressed.connect(func() -> void:
		_materials.deselect_all()
		material_picked.emit(null))
	material_box.add_child(_show_all)
	_tabs.add_child(material_box)
	var texture_box := VBoxContainer.new()
	texture_box.name = "Textures"
	_textures = _tree("", 2)
	_textures.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_textures.item_selected.connect(_on_texture_selected)
	texture_box.add_child(_textures)
	_preview = TextureRect.new()
	_preview.custom_minimum_size.y = PREVIEW_HEIGHT * scale
	_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	texture_box.add_child(_preview)
	_texture_info = Label.new()
	_texture_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_texture_info.modulate.a = 0.75
	texture_box.add_child(_texture_info)
	_tabs.add_child(texture_box)


## The tab container, for another column to add its own tab (the quality check).
func tabs() -> TabContainer:
	return _tabs


## Show [param report] (asset_report.read), or nothing for an empty one.
func show_report(report: Dictionary) -> void:
	_fill_geometry(report)
	_fill_materials(report.get("materials", []))
	_fill_textures(report.get("textures", []))
	_preview.texture = null
	_texture_info.text = ""


func _fill_geometry(report: Dictionary) -> void:
	_geometry.clear()
	var root := _geometry.create_item()
	if report.is_empty():
		return
	var geometry: Dictionary = report["geometry"]
	var counts := _section(root, "Counts")
	_row(counts, "Meshes", str(geometry["mesh_count"]))
	_row(counts, "Surfaces", str(geometry["surfaces"]))
	_row(counts, "Vertices", _thousands(geometry["vertices"]))
	_row(counts, "Triangles", _thousands(geometry["triangles"]))
	_row(counts, "Polygons", "not stored (glTF keeps triangles)")
	_row(counts, "Nodes", str(report["nodes"]))
	var size: Vector3 = geometry["size"]
	var dims := _section(root, "Size  (%s)" % Units.UNIT_NOTE)
	_row(dims, "Width (X)", Units.length_text(size.x))
	_row(dims, "Height (Y)", Units.length_text(size.y))
	_row(dims, "Depth (Z)", Units.length_text(size.z))
	var bounds: AABB = geometry["bounds"]
	_row(dims, "Box from", _vector(bounds.position))
	_row(dims, "Box to", _vector(bounds.end))
	var pivot := _section(root, "Pivot and scale")
	_row(pivot, "Origin", _vector(geometry["pivot"]))
	_row(pivot, "Origin from base centre", _vector(geometry["pivot_offset"]))
	_row(pivot, "Root scale", _vector(geometry["root_scale"], false))
	var odd: Array = geometry["odd_scales"]
	var scales := _row(pivot, "Nodes not at scale 1", str(odd.size()))
	for entry: Dictionary in odd:
		_row(scales, entry["node"], _vector(entry["scale"], false))
	var lods: Dictionary = report["lods"]
	var lod_item := _section(root, "Levels of detail (named _LOD0…)")
	if lods.is_empty():
		_row(lod_item, "Named levels", "none")
	for level: int in lods.keys():
		_row(lod_item, "LOD%d" % level, "%s triangles" % _thousands(lods[level]))
	var ranges: Array = report["visibility_ranges"]
	if not ranges.is_empty():
		var range_item := _section(root, "Visibility ranges")
		for entry: Dictionary in ranges:
			_row(range_item, entry["node"], "%s → %s" % [Units.length_text(entry["begin"]),
					Units.length_text(entry["end"]) if float(entry["end"]) > 0.0 else "∞"])
	var rig := _section(root, "Skeletons and animations")
	var skeletons: Array = report["skeletons"]
	_row(rig, "Skeletons", "none" if skeletons.is_empty() else ", ".join(skeletons.map(
			func(entry: Dictionary) -> String: return "%s (%d bones)" % [entry["node"], entry["bones"]])))
	var animations: Array = report["animations"]
	var anim_item := _row(rig, "Animations", str(animations.size()))
	for entry: Dictionary in animations:
		_row(anim_item, entry["name"], "%.2f s" % float(entry["length"]))
	var meshes := _section(root, "Meshes")
	meshes.collapsed = true
	for mesh: Dictionary in report["meshes"]:
		var item := _row(meshes, mesh["node"], "%s tris" % _thousands(mesh["triangles"]))
		_row(item, "Vertices", _thousands(mesh["vertices"]))
		_row(item, "Surfaces", str(mesh["surfaces"]))
		if mesh.has("instances"):
			_row(item, "Instances", str(mesh["instances"]))
		if mesh.has("materials"):
			_row(item, "Materials", ", ".join(PackedStringArray(mesh["materials"])))
		item.collapsed = true


func _fill_materials(materials: Array) -> void:
	_materials.clear()
	var root := _materials.create_item()
	for entry: Dictionary in materials:
		var item := _materials.create_item(root)
		item.set_text(0, entry["name"])
		item.set_tooltip_text(0, entry["path"] if entry["path"] != "" else "Inside the model file")
		item.set_text(1, "shared" if entry["shared"] else "own")
		item.set_metadata(0, entry["material"])
		if colour_of.is_valid():
			item.set_icon(0, _swatch(colour_of.call(entry["material"])))
		_row(item, "Shader", entry["shader"])
		_row(item, "Surfaces", str(entry["surfaces"]))
		var pbr: Dictionary = entry["pbr"]
		for key: String in pbr:
			_row(item, key, _value_text(pbr[key]))
		var maps: Dictionary = entry["maps"]
		for map_name: String in maps:
			var texture: Texture2D = maps[map_name]
			var row := _row(item, "map: %s" % map_name, _texture_text(texture))
			if texture == null:
				row.set_custom_color(1, Color(1.0, 0.45, 0.4))
		item.collapsed = true


func _fill_textures(textures: Array) -> void:
	_textures.clear()
	var root := _textures.create_item()
	for entry: Dictionary in textures:
		var item := _textures.create_item(root)
		item.set_text(0, entry["name"])
		var size: Vector2i = entry["size"]
		item.set_text(1, "missing" if entry["missing"] else "%d × %d" % [size.x, size.y])
		if entry["missing"]:
			item.set_custom_color(1, Color(1.0, 0.45, 0.4))
		item.set_tooltip_text(0, "\n".join(PackedStringArray(entry["uses"])))
		item.set_metadata(0, entry)


func _on_material_selected() -> void:
	var item := _materials.get_selected()
	while item != null and item.get_parent() != _materials.get_root():
		item = item.get_parent()
	if item != null:
		material_picked.emit(item.get_metadata(0))


func _on_texture_selected() -> void:
	var item := _textures.get_selected()
	if item == null:
		return
	var entry: Dictionary = item.get_metadata(0)
	var texture: Texture2D = entry["texture"]
	_preview.texture = texture
	if texture == null:
		_texture_info.text = "A map is switched on with no texture: %s" % ", ".join(PackedStringArray(entry["uses"]))
		return
	var size: Vector2i = entry["size"]
	var lines := PackedStringArray(["%d × %d px, %s" % [size.x, size.y, entry["class"]]])
	var image := texture.get_image()  # read only on demand: a large texture is decoded once, when asked
	if image != null:
		lines.append("Format: %s%s" % [IMAGE_FORMATS.get(image.get_format(), "format %d" % image.get_format()),
				", mipmaps" if image.has_mipmaps() else ", no mipmaps"])
	lines.append("Embedded in the model" if entry["embedded"] else entry["path"])
	lines.append("Used by: %s" % ", ".join(PackedStringArray(entry["uses"])))
	_texture_info.text = "\n".join(lines)


func _tree(tab_name: String, columns: int) -> Tree:
	var tree := Tree.new()
	if tab_name != "":
		tree.name = tab_name
	tree.columns = columns
	tree.hide_root = true
	tree.column_titles_visible = false
	tree.set_column_expand_ratio(0, 3)
	tree.set_column_expand_ratio(1, 2)
	tree.select_mode = Tree.SELECT_ROW
	return tree


func _section(parent: TreeItem, title: String) -> TreeItem:
	var item := parent.get_tree().create_item(parent)
	item.set_text(0, title)
	item.set_selectable(0, false)
	item.set_selectable(1, false)
	item.set_custom_color(0, Color(1.0, 0.73, 0.03))
	return item


func _row(parent: TreeItem, key: String, value: String) -> TreeItem:
	var item := parent.get_tree().create_item(parent)
	item.set_text(0, key)
	item.set_text(1, value)
	item.set_tooltip_text(1, value)
	return item


static func _thousands(value: Variant) -> String:
	var digits := str(int(value))
	var out := ""
	while digits.length() > 3:
		out = " " + digits.right(3) + out
		digits = digits.left(digits.length() - 3)
	return digits + out


static func _vector(value: Vector3, metres: bool = true) -> String:
	if metres:
		return "%s, %s, %s" % [Units.length_text(value.x), Units.length_text(value.y), Units.length_text(value.z)]
	return "%s, %s, %s" % [_number(value.x), _number(value.y), _number(value.z)]


static func _value_text(value: Variant) -> String:
	if value is Color:
		var colour: Color = value
		return "#%s" % colour.to_html(colour.a < 1.0)
	if value is float:
		return _number(value)
	return str(value)


## [param value] to three decimals at most, trailing zeros dropped (GDScript's % has no %g).
static func _number(value: float) -> String:
	var text := "%.3f" % value
	text = text.rstrip("0").trim_suffix(".")
	return "0" if text == "-0" else text


static func _texture_text(texture: Texture2D) -> String:
	if texture == null:
		return "switched on, no texture"
	return "%s (%d × %d)" % [texture.resource_path.get_file() if texture.resource_path != "" else "embedded",
			texture.get_width(), texture.get_height()]


static func _swatch(colour: Color) -> ImageTexture:
	var image := Image.create(12, 12, false, Image.FORMAT_RGBA8)
	image.fill(colour)
	return ImageTexture.create_from_image(image)
