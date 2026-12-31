@tool
extends VBoxContainer
## The dock's tab Events: every answer line of the story with the areas it reaches, and a story
## apart from the game's to try an event on.

const Dock := preload("dock.gd")
const Source := preload("source.gd")
## How much of what the trial said stays.
const LINES_MAX := 500

var dock: Dock
var tree := Tree.new()
var said := TextEdit.new()
var command := LineEdit.new()

func _init(own_dock: Dock) -> void:
	dock = own_dock
	name = "Events"
	var split := VSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	var above := VBoxContainer.new()
	above.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(above)
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.columns = 2
	tree.hide_root = true
	tree.column_titles_visible = true
	tree.set_column_title(0, "Event")
	tree.set_column_title(1, "Reaches, the first that has something to show")
	tree.item_activated.connect(try_selected)
	above.add_child(tree)
	var buttons := HBoxContainer.new()
	above.add_child(buttons)
	_add_button(buttons, "Try", "Plays the event on a new story, from its start.", try_selected)
	_add_button(buttons, "Open", "", _open)
	var below := VBoxContainer.new()
	below.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(below)
	said.editable = false
	said.size_flags_vertical = Control.SIZE_EXPAND_FILL
	said.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	below.add_child(said)
	command.placeholder_text = "A number picks an option, 'help' lists the commands"
	command.keep_editing_on_text_submit = true
	command.text_submitted.connect(_submitted)
	below.add_child(command)

func _add_button(row: Control, text: String, tooltip: String, pressed: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.tooltip_text = tooltip
	button.pressed.connect(pressed)
	row.add_child(button)

func show_story(answers: Array[Dictionary]) -> void:
	if not said.text.is_empty():
		_write("The story was saved: Try starts it anew.\n")
	tree.clear()
	var root := tree.create_item()
	for answer in answers:
		var item := tree.create_item(root)
		item.set_text(0, text_of(answer))
		item.set_text(1, ", ".join(answer.areas))
		item.set_metadata(0, answer)

## [code]use(fair.fenn, .herring)[/code].
static func text_of(answer: Dictionary) -> String:
	var keys: PackedStringArray = []
	if not answer.path.is_empty():
		keys.append(answer.path)
	if not answer.item.is_empty():
		keys.append("." + answer.item)
	return answer.event if keys.is_empty() else "%s(%s)" % [answer.event, ", ".join(keys)]

func try_selected() -> void:
	var item := tree.get_selected()
	if item != null:
		try_answer(item.get_metadata(0))

## Plays the event of [param answer] on a new story, in the level that has the line.
func try_answer(answer: Dictionary) -> void:
	said.text = ""
	if answer.command.is_empty() or not dock.plugin.begin_trial():
		return _write("There is nothing to try.\n")
	if not answer.level.is_empty():
		run("level " + answer.level)
	run(answer.command)

func _submitted(text: String) -> void:
	command.clear()
	if text.strip_edges().is_empty():
		return
	if said.text.is_empty() and not dock.plugin.begin_trial():
		return _write("There is no story to try.\n")
	run(text)

func run(line: String) -> void:
	_write("> %s\n" % line)
	_write(dock.plugin.run_trial(line))

func _write(text: String) -> void:
	said.text += text
	var surplus := said.get_line_count() - LINES_MAX
	if surplus > 0:
		said.text = "\n".join(said.text.split("\n").slice(surplus))
	said.set_caret_line(said.get_line_count() - 1)

func _open() -> void:
	var item := tree.get_selected()
	if item != null:
		var answer: Dictionary = item.get_metadata(0)
		Source.open(answer.file, answer.line)
