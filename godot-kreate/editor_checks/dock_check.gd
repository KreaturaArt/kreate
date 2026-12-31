@tool
extends Node
## The Kreate dock: the cast in the open scene, linking a node, the events and trying one, and the
## problems. It works on a copy of the story, as it writes to it.

const FENN := "res://story/fair/fair.krt"
const Dock := preload("res://addons/kreate/editor/dock.gd")
const Source := preload("res://addons/kreate/editor/source.gd")

const TALKED := """> level fair
ok
> send talk(fair.fenn)
started
| The stalls stood empty.
fair.fenn: | Nothing left.
ended: nothing left in square
"""
const PICKED := """> start stall
fair.fenn: | A roll for 2, and your luck is 1.
  1 "Buy"
  2 "Fight"
  3 "Leave"
> 1
fair.fenn: | A roll for 2, and your luck is 1.
  1 "Buy"
  2 "Fight"
  3 "Leave"
"""

var dock: Dock
var failures := 0

func _ready() -> void:
	var files := EditorInterface.get_resource_filesystem()
	while files.is_scanning():
		await get_tree().process_frame
	for found in EditorInterface.get_base_control().find_children("*", "EditorDock", true, false):
		if found is Dock:
			dock = found
	expect("the dock", dock != null, true)
	if dock != null:
		await until(func() -> bool: return not dock.actors.is_empty())
		EditorInterface.open_scene_from_path("res://fair.tscn")
		await until(func() -> bool: return dock.look.level == "fair")
		check_cast()
		await check_inspector()
		await check_link()
		check_events()
		check_problems()
		await check_errors()
	check_open()
	print("dock: ", "ok" if failures == 0 else "%d failures" % failures)
	get_tree().quit(1 if failures > 0 else 0)

func rows_of(tree: Tree, columns: int) -> Array[String]:
	var rows: Array[String] = []
	for item in tree.get_root().get_children():
		var texts: PackedStringArray = []
		for column in columns:
			texts.append(item.get_text(column))
		rows.append(" | ".join(texts))
		for child in item.get_children():
			rows.append("  " + child.get_text(0))
	return rows

func check_cast() -> void:
	expect("the cast", rows_of(dock.cast.tree, 2), [
		"fair.fenn | Fenn and 1 more", "fair.mole | offstage", "fair.gate | Gate and 1 more",
		"fair.wheel | "] as Array[String])

func check_inspector() -> void:
	var root := EditorInterface.get_edited_scene_root()
	var inspector := dock._inspector
	expect("no actor's", inspector._can_handle(root.get_node("Old Mole")), false)
	expect("a character's box", inspector.text_of(root.get_node("Fenn")),
		"Character fair.fenn, group Fenn\ntalk(fair.fenn): fair.rumours, square\n" +
		"use(fair.fenn, .Goods): square")
	expect("a prop's box", inspector.text_of(root.get_node("GateAgain")),
		"Prop fair.gate, group Gate\nenter(fair.gate): fair.passage")
	EditorInterface.edit_node(root.get_node("Fenn"))
	await until(func() -> bool:
		return EditorInterface.get_inspector().find_children("*", "Label", true, false).any(
			func(label: Label) -> bool: return label.text.begins_with("Character fair.fenn")))

func check_link() -> void:
	var root := EditorInterface.get_edited_scene_root()
	var mole := root.get_node("Old Mole")
	var before := FileAccess.get_file_as_string(FENN)
	dock.cast.link_node(actor("fair.fenn"), root.get_node("Gate"))
	expect("another's node", dock.cast.status.text, "The node Gate is fair.gate already.")
	dock.cast.link_node(actor("fair.mole"), mole)
	expect("its group", mole.is_in_group("OldMole"), true)
	expect("its line", FileAccess.get_file_as_string(FENN), before.replace("# blind\n",
		"# blind\n    actor \"OldMole\"\n"))
	await until(func() -> bool: return actor("fair.mole").get("handle", "") == "OldMole")
	expect("linked", rows_of(dock.cast.tree, 2)[1], "fair.mole | Old Mole")
	var undo := dock.plugin.get_undo_redo()
	undo.get_history_undo_redo(undo.get_object_history_id(root)).undo()
	expect("no group", mole.is_in_group("OldMole"), false)
	expect("no line", FileAccess.get_file_as_string(FENN), before)
	await until(func() -> bool: return actor("fair.mole").handle.is_empty())

func check_events() -> void:
	expect("the events", rows_of(dock.events.tree, 2), ["happen(.curfew) | square",
		"talk(fair.fenn) | fair.rumours, square", "use(fair.fenn, .Goods) | square",
		"enter(fair.gate) | fair.passage"] as Array[String])
	dock.events.tree.get_root().get_child(1).select(0)
	dock.events.try_selected()
	expect("a trial", dock.events.said.text, TALKED)
	dock.events.run("start stall")
	dock.events.run("1")
	expect("a pick", dock.events.said.text, TALKED + PICKED)

func check_problems() -> void:
	expect("the problems", rows_of(dock.problems.tree, 1), [
		"This scene",
		"  fair.fenn speaks (sad), and its AnimationPlayer has no such animation",
		"  2 nodes are in the group of the prop fair.gate: one is meant",
		"  the prop fair.wheel has no node in this scene: no node is in the group Wheel",
		"  the zone Stray is in kreate_near, and its parent is no character's",
		"To know",
		"  no line answers .dawn of fair.Happening",
		"  no 'on' line names the prop fair.wheel",
		"  the character fair.mole has no actor: it is offstage",
		"  a run can end in fair.rumours by running out: it has no 'again' cue",
		"  the host binds the extern routine fight",
		"  the host binds the extern function luck"] as Array[String])
	expect("its title", dock.problems.name, &"Problems (4)")
	var notes := dock.problems.tree.get_root().get_child(1)
	notes.get_child(0).select(0)
	dock.problems.dismiss_selected()
	expect("dismissed", rows_of(dock.problems.tree, 1).size(), 11)
	dock.problems.all.button_pressed = true
	expect("shown", rows_of(dock.problems.tree, 1).size(), 12)
	dock.problems.tree.get_root().get_child(1).get_child(0).select(0)
	dock.problems.dismiss_selected()
	dock.problems.all.button_pressed = false
	expect("restored", rows_of(dock.problems.tree, 1).size(), 12)
	dock.problems.tree.get_root().get_child(0).get_child(0).select(0)
	dock.problems.open_selected()
	expect("a node", EditorInterface.get_selection().get_selected_nodes(),
		[EditorInterface.get_edited_scene_root().get_node("Fenn/AnimationPlayer")] as Array[Node])

func check_errors() -> void:
	var before := FileAccess.get_file_as_string(FENN)
	write(before.replace("or square\n", "or squares\n"))
	await until(func() -> bool: return not dock.plugin.get_story_errors().is_empty())
	expect("the errors", rows_of(dock.problems.tree, 1).slice(0, 2), ["Errors",
		"  fair/fair.krt:8:25: 'squares' is not declared (did you mean 'square'?)"] as Array[String])
	write(before)
	await until(func() -> bool: return dock.plugin.get_story_errors().is_empty())

func check_open() -> void:
	expect("arguments", Source.arguments_of("--line {line} \"{file}\" -p {project}x", "/a b.krt", 7),
		PackedStringArray(["--line", "7", "/a b.krt", "-p",
			ProjectSettings.globalize_path("res://") + "x"]))
	expect("a file", Source.arguments_of("-n", "/a", 7), PackedStringArray(["-n", "/a"]))

func actor(path: String) -> Dictionary:
	for row in dock.actors:
		if row.path == path:
			return row
	return {}

func write(text: String) -> void:
	var file := FileAccess.open(FENN, FileAccess.WRITE)
	file.store_string(text)
	file.close()

## Waits some seconds at most.
func until(is_so: Callable) -> void:
	for frame in 500:
		if is_so.call():
			return
		await get_tree().create_timer(0.01).timeout
	failures += 1
	printerr("it waited in vain: ", get_stack())

func expect(what: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		return
	failures += 1
	printerr("%s\n  is        %s\n  should be %s" % [what, actual, expected])
