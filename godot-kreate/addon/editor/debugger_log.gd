@tool
extends VBoxContainer
## The events of one running game, the newest at the end, each with why other areas didn't answer.

const Source := preload("source.gd")
## The rows that stay, those below another not counted.
const ROWS_MAX := 1000
const COLORS := {"run": Color(0.6, 0.8, 0.6), "call": Color(0.6, 0.7, 0.9),
	"story": Color(0.7, 0.7, 0.7)}

var tree := Tree.new()
var _event: TreeItem

func _init() -> void:
	name = "Kreate"
	var buttons := HBoxContainer.new()
	var clears := Button.new()
	clears.text = "Clear"
	clears.pressed.connect(clear)
	buttons.add_child(clears)
	var hint := Label.new()
	hint.text = "A double click opens the line of the story."
	buttons.add_child(hint)
	add_child(buttons)
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.hide_root = true
	tree.item_activated.connect(_open)
	add_child(tree)
	clear()

func clear() -> void:
	tree.clear()
	tree.create_item()
	_event = null

## Adds the row [param row]: its kind, its text, and its file and line, if it has a place.
func add(row: Array) -> void:
	var kind: String = row[0]
	var root := tree.get_root()
	var parent := _event if kind == "why" and _event != null else root
	var item := tree.create_item(parent)
	item.set_text(0, row[1])
	item.set_metadata(0, row)
	if COLORS.has(kind):
		item.set_custom_color(0, COLORS[kind])
	if parent != root:
		return
	item.collapsed = true
	_event = item if kind == "event" else null
	if root.get_child_count() > ROWS_MAX:
		root.get_child(0).free()
	tree.scroll_to_item(item)

func _open() -> void:
	var row: Array = tree.get_selected().get_metadata(0)
	if not row[2].is_empty():
		Source.open(row[2], row[3])
