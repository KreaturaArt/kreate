@tool
extends EditorPlugin
## M0.2, plan A: the shell that hands Godot the import plugin written in Zig.

var importer: EditorImportPlugin

func _enter_tree() -> void:
	importer = SpikeUnitImporter.new()
	add_import_plugin(importer)
	# A check that needs the editor runs in it, named on the command line after '--'.
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("res://checks/editor_"):
			add_child(load(argument).new())

func _exit_tree() -> void:
	remove_import_plugin(importer)
	importer = null
