class_name Check
extends Node
## A check of the plugin: it plays the story, writes down what it hears, and compares that with
## what it should have heard. Godot's exit code says whether everything was right.

## Keeps what the engine reports as an error or a warning, from any thread.
class Ear:
	extends Logger
	var reported: Array[String] = []
	var mutex := Mutex.new()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String,
			_editor_notify: bool, _type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		mutex.lock()
		reported.append(rationale if rationale else code)
		mutex.unlock()

var heard: Array[String] = []
var failures := 0
var ear := Ear.new()

func _init() -> void:
	OS.add_logger(ear)
	# The checks run in English, whatever this machine's language is.
	TranslationServer.set_locale("en")
	Kreate.run_started.connect(func(area: String) -> void: heard.append("start " + area))
	Kreate.run_finished.connect(func(area: String) -> void: heard.append("end " + area))
	Kreate.line.connect(func(line: KreateLine) -> void: heard.append(text_of(line)))
	Kreate.bark.connect(func(line: KreateLine) -> void: heard.append("bark " + text_of(line)))
	Kreate.options.connect(func(options: Array[KreateOption]) -> void: heard.append(menu_of(options)))

func text_of(line: KreateLine) -> String:
	if line.character.is_empty():
		return line.text
	return "%s (%s): %s" % [line.character, line.tone, line.text]

func menu_of(options: Array[KreateOption]) -> String:
	var titles: Array[String] = []
	for option in options:
		titles.append(option.title if option.available else "~" + option.title)
	return "menu " + ", ".join(titles)

## Compares what was heard since the last time.
func expect_heard(expected: Array[String]) -> void:
	expect("what was heard", heard, expected)
	heard.clear()

## Compares the errors and warnings since the last time with their beginnings.
func expect_errors(expected: Array[String]) -> void:
	expect("how many errors", ear.reported.size(), expected.size())
	for index in mini(ear.reported.size(), expected.size()):
		if not ear.reported[index].begins_with(expected[index]):
			expect("an error", ear.reported[index], expected[index])
	ear.reported.clear()

func expect(what: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		return
	failures += 1
	printerr("%s: %s\n  is        %s\n  should be %s" % [name, what, actual, expected])

func finish() -> void:
	OS.remove_logger(ear)
	if not ear.reported.is_empty():
		expect("errors that nobody expected", ear.reported, [])
	print("%s: %s" % [name, "ok" if failures == 0 else "%d failures" % failures])
	get_tree().quit(1 if failures > 0 else 0)
