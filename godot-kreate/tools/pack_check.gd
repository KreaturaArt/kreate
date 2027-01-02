extends SceneTree
## What an exported pack holds of the story: its bundle, and none of its files.
##
##     godot --headless --main-pack Demo.pck --script /path/to/pack_check.gd

const BUNDLE := "res://story.kreate.bin"
const ENDINGS: Array[String] = ["krt", "ziggy", "ziggy-schema", "po", "pot"]
const FOLDERS_MAX := 1000

func _init() -> void:
	var failures: Array[String] = []
	if not FileAccess.file_exists(BUNDLE):
		failures.append("%s is missing" % BUNDLE)
	# The folder is gone when nothing but the story was in it.
	var folders: Array[String] = []
	if DirAccess.dir_exists_absolute("res://story"):
		folders.append("res://story")
	for index in FOLDERS_MAX:
		if index == folders.size():
			break
		for file in DirAccess.get_files_at(folders[index]):
			if file.get_extension() in ENDINGS:
				failures.append("%s is there" % folders[index].path_join(file))
		for folder in DirAccess.get_directories_at(folders[index]):
			folders.append(folders[index].path_join(folder))
	if folders.size() > FOLDERS_MAX:
		failures.append("the story has %d folders" % folders.size())
	print("exported pack: ", "ok" if failures.is_empty() else ", ".join(failures))
	quit(0 if failures.is_empty() else 1)
