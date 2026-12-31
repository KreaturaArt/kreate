@tool
extends Node
## M0.6, in the editor: what opens a .krt from the file dock and from the script editor's own menu,
## what saving it there does, and the dock's place.

const EXTENSIONS = "docks/filesystem/textfile_extensions"

## New at each run: the editor opens again what the last one left open.
var path := "res://many/ui_%x.krt" % Time.get_unix_time_from_system()
var frame := 0
var right := true
var extensions: String
var imported: PackedStringArray

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string("area ui\nend area\n")
	file.close()

func _process(_delta: float) -> void:
	var files := EditorInterface.get_resource_filesystem()
	if files.is_scanning():
		return
	frame += 1
	match frame:
		20:
			files.scan()
			var settings := EditorInterface.get_editor_settings()
			extensions = settings.get_setting(EXTENSIONS)
			settings.set_setting(EXTENSIONS, extensions + ",krt")
			# As the settings' own dialog does.
			get_tree().root.propagate_notification(EditorSettings.NOTIFICATION_EDITOR_SETTINGS_CHANGED)
		60:
			activate_in_file_dock()
		80:
			var edited := EditorInterface.get_inspector().get_edited_object()
			print("from the file dock: the inspector shows ", edited, ", texts ", texts_open())
			right = right and edited is SpikeUnit and texts_open() == 0
			open_in_script_editor()
		100:
			print("from the script editor: texts ", texts_open(), ", load gives ", load(path))
			right = right and texts_open() == 1 and not load(path) is SpikeUnit
			files.resources_reimported.connect(func(paths: PackedStringArray) -> void: imported = paths)
			save_from_script_editor()
		160:
			files.scan_sources()
		220:
			print("saved there: ", bytes_count(), " bytes, the unit has ", unit().length())
			right = right and imported.is_empty() and bytes_count() != unit().length()
			files.reimport_files([path])
		280:
			print("reimport_files: ", imported, ", the unit has ", unit().length())
			right = right and bytes_count() == unit().length()
			show_dock()
			clean_up()
			print("ok" if right else "FAIL")
			get_tree().quit(0 if right else 1)

## As a double click does.
func activate_in_file_dock() -> void:
	var dock := EditorInterface.get_file_system_dock()
	dock.navigate_to_path(path)
	for tree: Tree in dock.find_children("*", "Tree", true, false):
		if tree.get_selected() and str(tree.get_selected().get_metadata(0)) == path:
			tree.item_activated.emit()

## File > Open..., and the choice of the file: no method of the script editor opens a text.
func open_in_script_editor() -> void:
	var editor := EditorInterface.get_script_editor()
	for menu: PopupMenu in editor.find_children("*", "PopupMenu", true, false):
		for i in menu.item_count:
			if menu.get_item_text(i) == "Open...":
				menu.id_pressed.emit(menu.get_item_id(i))
	for dialog: Node in editor.find_children("*", "EditorFileDialog", true, false):
		if dialog.filters.has("*.krt ; KRT"):
			dialog.hide()
			dialog.file_selected.emit(path)

func save_from_script_editor() -> void:
	var editor := EditorInterface.get_script_editor()
	var text: TextEdit = editor.get_current_editor().get_base_editor()
	text.text += "// more\n"
	editor.save_all_scripts()

func texts_open() -> int:
	return EditorInterface.get_script_editor().get_open_script_editors().size()

func bytes_count() -> int:
	return FileAccess.get_file_as_bytes(path).size()

func unit() -> SpikeUnit:
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)

func show_dock() -> void:
	var all := EditorInterface.get_base_control().find_children("*", "EditorDock", true, false)
	for dock: EditorDock in all:
		if dock.title == "Kreate":
			print("the dock is in ", dock.get_parent().name)

func clean_up() -> void:
	EditorInterface.get_script_editor().close_file(path)
	EditorInterface.get_editor_settings().set_setting(EXTENSIONS, extensions)
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(path + ".import")
