@tool
extends RefCounted
## Opens a file of the story at a line, in the external editor of Godot's editor settings: its own
## script editor can't be told to open a text file.

## Opens [param file] at [param line]. Without an external editor, the file dock shows the file.
static func open(file: String, line: int) -> void:
	var settings := EditorInterface.get_editor_settings()
	var program: String = settings.get_setting("text_editor/external/exec_path")
	if program.is_empty():
		EditorInterface.select_file(file)
		print("kreate: %s:%d. An external editor of the editor's settings opens it there." % [
			file, line])
		return
	var flags: String = settings.get_setting("text_editor/external/exec_flags")
	var arguments := arguments_of(flags, ProjectSettings.globalize_path(file), line)
	if OS.create_process(program, arguments) == -1:
		push_error("kreate: the external editor can't be started: " + program)

## The arguments that [param flags] stands for, as Godot reads them: split at spaces outside
## quotes, with [code]{file}[/code], [code]{line}[/code], [code]{col}[/code] and
## [code]{project}[/code].
static func arguments_of(flags: String, file: String, line: int) -> PackedStringArray:
	var arguments: PackedStringArray = []
	var argument := ""
	var quoted := false
	for letter in flags + " ":
		if letter == "\"":
			quoted = not quoted
		elif letter == " " and not quoted:
			if not argument.is_empty():
				arguments.append(argument)
			argument = ""
		else:
			argument += letter
	var project := ProjectSettings.globalize_path("res://")
	var words := {"file": file, "line": line, "col": 1, "project": project}
	var has_file := false
	for index in arguments.size():
		has_file = has_file or arguments[index].contains("{file}")
		arguments[index] = arguments[index].format(words)
	if not has_file:
		arguments.append(file)
	return arguments
