@tool
extends EditorDock
## The Kreate dock (spec §12.5.2): the story's cast and events, and what is wrong with it and with
## the scene that is open.

const Cast := preload("cast_tab.gd")
const Events := preload("events_tab.gd")
const Problems := preload("problems_tab.gd")
const SceneLook := preload("scene_look.gd")

var plugin: KreateEditorPlugin
var tabs := TabContainer.new()
var cast: Cast
var events: Events
var problems: Problems
## The story's actors, and where they are in the open scene.
var actors: Array[Dictionary] = []
var look: SceneLook
var _asked := false

func _init(own_plugin: KreateEditorPlugin) -> void:
	plugin = own_plugin
	title = "Kreate"
	layout_key = "kreate"
	default_slot = EditorDock.DOCK_SLOT_RIGHT_UL
	custom_minimum_size = Vector2(260, 200) * EditorInterface.get_editor_scale()
	cast = Cast.new(self)
	events = Events.new(self)
	problems = Problems.new(self)
	for tab: Control in [cast, events, problems]:
		tabs.add_child(tab)
	add_child(tabs)

func _ready() -> void:
	plugin.story_linked.connect(_story_linked)
	plugin.scene_changed.connect(func(_root: Node) -> void: ask())
	# Every change of the scene that can be taken back.
	plugin.get_undo_redo().history_changed.connect(ask)
	_story_linked()

func _story_linked() -> void:
	actors = plugin.get_story_actors()
	events.show_story(plugin.get_story_answers())
	problems.show_story(plugin.get_story_errors(), plugin.get_story_notes())
	show_scene()

## Looks at the scene again, once however often it is asked in a frame.
func ask() -> void:
	if _asked:
		return
	_asked = true
	show_scene.call_deferred()

func show_scene() -> void:
	_asked = false
	look = SceneLook.new(EditorInterface.get_edited_scene_root(), actors)
	cast.show_scene(look, actors)
	problems.show_scene(look.problems(actors))

## Selects [param node] in the scene, as a click in the scene's dock does.
static func select(node: Node) -> void:
	if not is_instance_valid(node):
		return
	var selection := EditorInterface.get_selection()
	selection.clear()
	selection.add_node(node)
	EditorInterface.edit_node(node)
