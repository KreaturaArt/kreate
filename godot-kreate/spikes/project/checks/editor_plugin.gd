@tool
extends Node
## M0.3, in the editor: what the plugin written in Zig added, and that it can go and come back.

var frame := 0
var right := true

## By frames, without 'await': Godot reloads the scripts when an extension comes back, and drops
## the functions that wait.
func _process(_delta: float) -> void:
	if EditorInterface.get_resource_filesystem().is_scanning():
		return
	frame += 1
	match frame:
		20:
			right = there("at the start", 1) and right
			print("autoload: ", ProjectSettings.get_setting("autoload/SpikeHost", "none"))
			right = right and ProjectSettings.has_setting("autoload/SpikeHost")
			print("unload: ", GDExtensionManager.unload_extension("res://spikes.gdextension"))
			# The editor's next scan would load it again by itself, as its file is there.
			right = there("unloaded", 0) and right
			GDExtensionManager.load_extension("res://spikes.gdextension")
		400:
			right = there("loaded again", 1) and right
			print("ok" if right else "FAIL")
			get_tree().quit(0 if right else 1)

func there(when: String, expected: int) -> bool:
	var docks := EditorInterface.get_base_control().find_children("*", "EditorDock", true, false)
	var titles := docks.map(func(dock: Node) -> String: return dock.title)
	var plugins := get_tree().root.find_children("*", "SpikeEditorPlugin", true, false)
	print("%s: plugins %d, docks %d" % [when, plugins.size(), titles.count("Kreate")])
	return plugins.size() == expected and titles.count("Kreate") == expected
