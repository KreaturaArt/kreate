@tool
extends VBoxContainer
## The dock's tab Cast: the characters and props with their nodes in the open scene, and a button
## that makes the selected node an actor's.

const Dock := preload("dock.gd")
const SceneLook := preload("scene_look.gd")
const Source := preload("source.gd")

var dock: Dock
var tree := Tree.new()
var link := Button.new()
var open := Button.new()
var status := Label.new()

func _init(own_dock: Dock) -> void:
	dock = own_dock
	name = "Cast"
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.columns = 2
	tree.hide_root = true
	tree.column_titles_visible = true
	tree.set_column_title(0, "Actor")
	tree.set_column_title(1, "In this scene")
	tree.item_activated.connect(_activated)
	tree.item_selected.connect(_say.bind(""))
	add_child(tree)
	var buttons := HBoxContainer.new()
	link.text = "Link selected node"
	link.tooltip_text = "Puts the node selected in the scene into the group of the actor " + \
		"selected here. A character without an actor line gets one, in its file."
	link.pressed.connect(link_selected)
	open.text = "Open"
	open.pressed.connect(_open)
	buttons.add_child(link)
	buttons.add_child(open)
	add_child(buttons)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(status)

func show_scene(look: SceneLook, actors: Array[Dictionary]) -> void:
	var before := tree.get_selected()
	var path: String = before.get_metadata(0).path if before != null else ""
	tree.clear()
	var root := tree.create_item()
	for actor in actors:
		var item := tree.create_item(root)
		item.set_text(0, actor.path)
		item.set_metadata(0, actor)
		var kind := "Prop" if actor.is_prop else "Character"
		if actor.handle.is_empty():
			item.set_text(1, "offstage")
			item.set_tooltip_text(0, "Character without an actor line")
		else:
			var nodes := look.nodes[actor.handle]
			item.set_text(1, _nodes_text(nodes))
			item.set_tooltip_text(0, "%s, group %s" % [kind, actor.handle])
			item.set_metadata(1, nodes)
		if actor.path == path:
			item.select(0)

static func _nodes_text(nodes: Array) -> String:
	if nodes.is_empty():
		return ""
	var first: Node = nodes[0]
	return String(first.name) if nodes.size() == 1 else "%s and %d more" % [first.name,
		nodes.size() - 1]

func _activated() -> void:
	var nodes: Variant = tree.get_selected().get_metadata(1)
	if nodes != null and not nodes.is_empty():
		Dock.select(nodes[0])

func _open() -> void:
	var item := tree.get_selected()
	if item != null:
		var actor: Dictionary = item.get_metadata(0)
		Source.open(actor.file, actor.line)

func _say(text: String) -> void:
	status.text = text

## Makes the node selected in the scene the selected actor's.
func link_selected() -> void:
	var item := tree.get_selected()
	var selected := EditorInterface.get_selection().get_selected_nodes()
	if item == null or selected.size() != 1:
		return _say("Select an actor here, and one node in the scene.")
	link_node(item.get_metadata(0), selected[0])

## Puts [param node] into the group of [param actor], which gets an actor line where it has none.
## One step that can be taken back.
func link_node(actor: Dictionary, node: Node) -> void:
	var other := dock.look.actor_of(node, dock.actors)
	if not other.is_empty():
		return _say("The node %s is %s already." % [node.name, other.path])
	var handle: String = actor.handle
	var change := {}
	if handle.is_empty():
		change = dock.plugin.propose_actor(actor.path, node.name)
		if change.has("error"):
			return _say("%s can't be linked: %s" % [actor.path, change.error])
		handle = change.handle
	var undo := dock.plugin.get_undo_redo()
	undo.create_action("Link %s to %s" % [node.name, actor.path], UndoRedo.MERGE_DISABLE, node)
	undo.add_do_method(node, "add_to_group", handle, true)
	undo.add_undo_method(node, "remove_from_group", handle)
	if not change.is_empty():
		undo.add_do_method(self, "write", change.file, change.before, change.after)
		undo.add_undo_method(self, "write", change.file, change.after, change.before)
	undo.commit_action()
	_say("The node %s is %s." % [node.name, actor.path])

## Writes [param after] to [param file], if [param before] is still what it holds.
func write(file: String, before: String, after: String) -> void:
	if FileAccess.get_file_as_string(file) != before:
		push_error("kreate: %s has changed since: its actor line is yours to write" % file)
		return
	var target := FileAccess.open(file, FileAccess.WRITE)
	if target == null:
		push_error("kreate: %s can't be written" % file)
		return
	target.store_string(after)
