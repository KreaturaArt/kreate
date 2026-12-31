@tool
extends Node
## M0.2, in the editor: many new files are imported at once, and a changed one again.

const MANY = 64
const FOLDER = "res://many"

var run := ""

func _ready() -> void:
	var files := EditorInterface.get_resource_filesystem()
	while files.is_scanning():
		await get_tree().process_frame
	get_tree().create_timer(30.0).timeout.connect(func() -> void: get_tree().quit(2))
	DirAccess.make_dir_recursive_absolute(FOLDER)
	# New names at each run, so that nothing Godot kept of the last one counts.
	run = "%x" % Time.get_ticks_usec()
	for i in MANY:
		write(path_of(i), "area many_%d\nend area\n" % i)
	files.scan()
	var imported: PackedStringArray = await files.resources_reimported
	print("imported %d of %d new files" % [imported.size(), MANY])
	var right := imported.size() == MANY
	for i in MANY:
		var unit: SpikeUnit = load(path_of(i))
		right = right and unit.length() == FileAccess.get_file_as_bytes(path_of(i)).size()

	# One unit is held while its file changes.
	var held: SpikeUnit = load(path_of(0))
	# A save outside of Godot, which the next scan sees by the file's time, in whole seconds.
	await get_tree().create_timer(1.1).timeout
	write(path_of(0), "area changed\n    | Longer than before.\nend area\n")
	files.scan()
	imported = await files.resources_reimported
	print("imported again: %s; the unit held has %d bytes" % [imported, held.length()])
	right = right and load(path_of(0)) == held
	right = right and held.bytes.get_string_from_utf8().begins_with("area changed")
	for name: String in DirAccess.get_files_at(FOLDER):
		DirAccess.remove_absolute(FOLDER.path_join(name))
	print("ok" if right else "FAIL")
	get_tree().quit(0 if right else 1)

func path_of(i: int) -> String:
	return FOLDER.path_join("%s_%d.krt" % [run, i])

func write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()
