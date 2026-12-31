@tool
extends EditorPlugin
## Runs the checks that need the editor. What the spikes add to it, SpikeEditorPlugin does.

func _enter_tree() -> void:
	# A check is named on the command line after '--'.
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("res://checks/editor_"):
			add_child(load(argument).new())
