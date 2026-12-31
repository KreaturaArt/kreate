@tool
extends EditorInspectorPlugin
## The box on a node in an actor's group (spec §12.5.3): which character or prop it is, and what its
## events reach. It is for reading only.

const Dock := preload("dock.gd")
const Events := preload("events_tab.gd")

var dock: Dock

func _can_handle(object: Object) -> bool:
	return object is Node and not text_of(object).is_empty()

func _parse_begin(object: Object) -> void:
	var box := PanelContainer.new()
	var label := Label.new()
	label.text = text_of(object)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(label)
	add_custom_control(box)

## What the box says of [param node], or nothing for one that is no actor's.
func text_of(node: Node) -> String:
	if dock == null or dock.look == null:
		return ""
	var actor := dock.look.actor_of(node, dock.actors)
	if actor.is_empty():
		return ""
	var lines: PackedStringArray = ["%s %s, group %s" % [
		"Prop" if actor.is_prop else "Character", actor.path, actor.handle]]
	for answer in dock.answers:
		if answer.path != actor.path:
			continue
		var text := Events.text_of(answer)
		# A visiting character has lines of its own in another level (spec §8.9).
		if answer.level != actor.level:
			text += " in %s" % (answer.level if not answer.level.is_empty() else "every level")
		lines.append("%s: %s" % [text, ", ".join(answer.areas)])
	if lines.size() == 1:
		lines.append("No line of the story answers its events.")
	return "\n".join(lines)
