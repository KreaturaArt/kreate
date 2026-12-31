@tool
extends Node
## What the plugin does to a project, and what it says of a story as its files are saved.

class Ear:
	extends Logger
	var heard: Array[String] = []
	var mutex := Mutex.new()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String,
			_editor_notify: bool, _type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		mutex.lock()
		heard.append(rationale if rationale else code)
		mutex.unlock()

	func _log_message(message: String, _error: bool) -> void:
		mutex.lock()
		heard.append(message)
		mutex.unlock()

const FENN := "res://story/fair/fair.krt"

var ear := Ear.new()
var failures := 0

func _ready() -> void:
	OS.add_logger(ear)
	var files := EditorInterface.get_resource_filesystem()
	while files.is_scanning():
		await get_tree().process_frame
	expect("the autoload", ProjectSettings.get_setting("autoload/Kreate", ""),
		"*res://addons/kreate/kreate.gd")
	expect("a setting", ProjectSettings.get_setting("kreate/bark_cooldown_ms"), 5000)
	expect("the story's in the dock", files.get_file_type(FENN), "TextFile")
	var good := FileAccess.get_file_as_string(FENN)
	write(FENN, good.replace("| Fenn", "| Fenn\n    actor Fenn"))
	expect("an error", await hears("kreate: the story in res://story has errors"), true)
	write(FENN, good)
	expect("no error", await hears("kreate: the story in res://story has no errors now"), true)
	OS.remove_logger(ear)
	print("editor: ", "ok" if failures == 0 else "%d failures" % failures)
	get_tree().quit(1 if failures > 0 else 0)

## Whether it is said within some seconds.
func hears(beginning: String) -> bool:
	for frame in 500:
		ear.mutex.lock()
		var found := ear.heard.any(func(text: String) -> bool: return text.begins_with(beginning))
		if found:
			ear.heard.clear()
		ear.mutex.unlock()
		if found:
			return true
		await get_tree().create_timer(0.01).timeout
	return false

func write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()

func expect(what: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		return
	failures += 1
	printerr("%s\n  is        %s\n  should be %s" % [what, actual, expected])
