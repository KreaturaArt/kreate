@tool
extends VBoxContainer
## The dock's tab Problems: the story's errors, what is wrong in the open scene, and the notes on
## the story, which can be dismissed.

const Dock := preload("dock.gd")
const Source := preload("source.gd")

var dock: Dock
var tree := Tree.new()
var dismiss := Button.new()
var all := CheckBox.new()
var _errors: Array[Dictionary] = []
var _scene: Array[Dictionary] = []
var _notes: Array[Dictionary] = []
## The texts of the notes that someone has dismissed: the editor keeps them for the project.
var _dismissed: Array = []

func _init(own_dock: Dock) -> void:
	dock = own_dock
	name = "Problems"
	_dismissed = EditorInterface.get_editor_settings().get_project_metadata("kreate", "dismissed",
		[])
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.hide_root = true
	tree.item_activated.connect(open_selected)
	tree.item_selected.connect(_selected)
	add_child(tree)
	var buttons := HBoxContainer.new()
	add_child(buttons)
	var open := Button.new()
	open.text = "Open"
	open.pressed.connect(open_selected)
	buttons.add_child(open)
	dismiss.text = "Dismiss"
	dismiss.disabled = true
	dismiss.pressed.connect(dismiss_selected)
	buttons.add_child(dismiss)
	all.text = "Show dismissed"
	all.toggled.connect(func(_on: bool) -> void: _show())
	buttons.add_child(all)

func show_story(errors: String, notes: Array[Dictionary]) -> void:
	_errors.clear()
	for line in errors.split("\n", false):
		var error := _error_of(line)
		# A note is about the error above it.
		if error.get("what", "").begins_with("note: ") and not _errors.is_empty():
			_errors[-1].text += " (%s)" % error.what.trim_prefix("note: ")
		else:
			_errors.append(error)
	_notes = notes
	_show()

func show_scene(problems: Array[Dictionary]) -> void:
	_scene = problems
	_show()

## An error's place, from [code]fair/fair.krt:3:5: what is wrong[/code].
func _error_of(text: String) -> Dictionary:
	var error := {"text": text}
	var parts := text.split(":", true, 3)
	if parts.size() == 4 and parts[1].is_valid_int() and parts[2].is_valid_int():
		error.file = dock.plugin.get_story_folder().path_join(parts[0])
		error.line = parts[1].to_int()
		error.what = parts[3].strip_edges()
	return error

func _show() -> void:
	tree.clear()
	dismiss.disabled = true
	var root := tree.create_item()
	_show_group(root, "Errors", _errors, "StatusError")
	_show_group(root, "This scene", _scene, "StatusWarning")
	var notes := _notes
	if not all.button_pressed:
		notes = _notes.filter(func(note: Dictionary) -> bool: return not _dismissed.has(note.text))
	_show_group(root, "To know", notes, "NodeInfo")
	var count := _errors.size() + _scene.size()
	name = "Problems" if count == 0 else "Problems (%d)" % count

func _show_group(root: TreeItem, title: String, rows: Array[Dictionary], icon: String) -> void:
	if rows.is_empty():
		return
	var group := tree.create_item(root)
	group.set_text(0, title)
	group.set_selectable(0, false)
	for row in rows:
		var item := tree.create_item(group)
		item.set_text(0, row.text)
		item.set_tooltip_text(0, "%s:%d" % [row.file, row.line] if row.has("file") else row.text)
		item.set_autowrap_mode(0, TextServer.AUTOWRAP_WORD_SMART)
		item.set_metadata(0, row)
		if has_theme_icon(icon, "EditorIcons"):
			item.set_icon(0, get_theme_icon(icon, "EditorIcons"))
		if _dismissed.has(row.text):
			item.set_custom_color(0, Color(0.5, 0.5, 0.5))

func _selected() -> void:
	var row: Dictionary = tree.get_selected().get_metadata(0)
	# Only a note of the story has a kind.
	dismiss.disabled = not row.has("kind")
	dismiss.text = "Restore" if _dismissed.has(row.text) else "Dismiss"

## Opens the file of the selected problem, or selects its node.
func open_selected() -> void:
	var item := tree.get_selected()
	if item == null or item.get_metadata(0) == null:
		return
	var row: Dictionary = item.get_metadata(0)
	if row.has("node"):
		Dock.select(row.node)
	elif row.has("file"):
		Source.open(row.file, row.line)

func dismiss_selected() -> void:
	var item := tree.get_selected()
	if item == null:
		return
	var text: String = item.get_metadata(0).text
	if _dismissed.has(text):
		_dismissed.erase(text)
	else:
		_dismissed.append(text)
	EditorInterface.get_editor_settings().set_project_metadata("kreate", "dismissed", _dismissed)
	_show()
