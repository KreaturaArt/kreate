extends Node
## The exported game: it plays the story, and says so in its exit code.

func _ready() -> void:
	# By its name in the tree: the project's own file has no autoload until the plugin adds it.
	var kreate := get_node("/root/Kreate")
	var said: Array[String] = []
	kreate.line.connect(func(line: Object) -> void: said.append(line.text))
	kreate.start("square")
	var right := said == Array(["The stalls stood empty.", "Nothing left."], TYPE_STRING, "", null) \
		and not ResourceLoader.exists("res://addons/kreate/editor/dock.gd")
	print("exported game: ", "ok" if right else "said %s" % [said])
	get_tree().quit(0 if right else 1)
