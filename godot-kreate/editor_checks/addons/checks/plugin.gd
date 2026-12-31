@tool
extends EditorPlugin
## Runs the check that the command line names after `--`, in the editor.

func _enter_tree() -> void:
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("res://"):
			add_child(load(argument).new())
