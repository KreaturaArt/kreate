extends Node
## M0.4: what the director does at the start of a game. It walks the story's folder and loads every
## unit there. Run in an exported game, and from the project.

const STORY = "res://story"
const FOLDERS_MAX = 1024
## The sizes of the files as they are in the project.
const EXPECTED = {
	"res://story/story.krt": 103,
	"res://story/pier/pier.krt": 43,
	"res://story/pier/deep/deep.krt": 37,
}

func _ready() -> void:
	print("exported: ", OS.has_feature("template"), ", editor: ", OS.has_feature("editor"))
	var found := {}
	var folders := [STORY]
	while not folders.is_empty() and found.size() < FOLDERS_MAX:
		var folder: String = folders.pop_back()
		for entry: String in ResourceLoader.list_directory(folder):
			if entry.ends_with("/"):
				folders.push_back(folder.path_join(entry.trim_suffix("/")))
			elif entry.ends_with(".krt"):
				var path := folder.path_join(entry)
				var unit: SpikeUnit = load(path)
				found[path] = unit.length()
				var source := FileAccess.file_exists(path)
				print("%s: %d bytes, its source is there: %s" % [path, unit.length(), source])
	var right := found == EXPECTED
	print("ok" if right else "FAIL")
	get_tree().quit(0 if right else 1)
