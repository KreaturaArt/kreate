extends Check
## Actors and events: who answers what, who speaks, zones, clicks and the level.

const SAYS := "wren (): "

@onready var scene: Node = get_parent()
@onready var wren: StaticBody2D = scene.get_node("Wren")
@onready var brutes: Array[Node] = [scene.get_node("Brute1"), scene.get_node("Brute2")]
@onready var gate: Area2D = scene.get_node("Gate")
var speakers: Array[Node] = []
var body := CharacterBody2D.new()

func _ready() -> void:
	Kreate.line.connect(func(line: KreateLine) -> void: speakers.append(line.speaker))
	Kreate.bark.connect(func(line: KreateLine) -> void: speakers.append(line.speaker))
	Kreate.unanswered.connect(func(event: StringName, actor: Node, item: StringName) -> void:
		heard.append("unanswered %s %s %s" % [event, actor.name if actor else &"-", item]))
	# The scene's nodes can't be freed or added to before all are ready.
	await get_tree().process_frame
	talk()
	use_and_happen()
	wait_for_the_end()
	bark_during_a_menu()
	speak_as_a_copy()
	click()
	levels()
	await walk()
	finish()

func expect_speakers(expected: Array[Node]) -> void:
	expect("the speakers", speakers, expected)
	speakers.clear()

func talk() -> void:
	expect("no actor", Kreate.talk(scene.get_node("Tree")), KreateDirector.UNKNOWN)
	expect("no node", Kreate.talk(null), KreateDirector.UNKNOWN)
	expect("an ancestor's", Kreate.talk(scene.get_node("Wren/Look/Hat")), KreateDirector.STARTED)
	expect_heard(["start wren_chat", SAYS + "About herring?", "menu Go on, Leave"])
	Kreate.stop()
	expect("with a setting", Kreate.talk(wren, {about = &"roll"}), KreateDirector.STARTED)
	Kreate.stop()
	expect_heard(["end wren_chat", "start wren_chat", SAYS + "About roll?", "menu Go on, Leave",
		"end wren_chat"])
	expect_speakers([wren, wren])
	print("-- errors follow, on purpose")
	expect("no such setting", Kreate.talk(wren, {prise = 1}), KreateDirector.UNKNOWN)
	expect("another area's setting", Kreate.talk(wren, {price = 1}), KreateDirector.UNKNOWN)
	expect_errors(["kreate: talk: nothing in the story is called 'prise'", "kreate: talk: "])
	expect_heard([])

func use_and_happen() -> void:
	expect("uses", Kreate.use(wren, &"herring"), KreateDirector.STARTED)
	expect_heard(["start wren_herring", SAYS + "For me?", "end wren_herring"])
	expect("another item", Kreate.use(wren, &"roll"), KreateDirector.UNANSWERED)
	expect("nothing answers", Kreate.happen(&"nothing"), KreateDirector.UNANSWERED)
	expect_heard(["unanswered use Wren roll", "unanswered happen - nothing"])
	print("-- an error follows, on purpose")
	expect("no such item", Kreate.happen(&"thunder"), KreateDirector.UNKNOWN)
	expect_errors(["kreate: happen: no item is called 'thunder'"])
	speakers.clear()

func wait_for_the_end() -> void:
	Kreate.talk(wren)
	expect("waits", Kreate.use(wren, &"herring"), KreateDirector.QUEUED)
	expect("is dropped", Kreate.use(wren, &"herring", {}, null, true), KreateDirector.DROPPED)
	expect("no line has it", Kreate.happen(&"nothing"), KreateDirector.UNANSWERED)
	for index in 15:
		Kreate.happen(&"rain")
	expect("no more", Kreate.happen(&"rain"), KreateDirector.BUSY)
	heard.clear()
	Kreate.pick(1)
	expect("what came first", heard.slice(0, 4),
		["end wren_chat", "start wren_herring", SAYS + "For me?", "end wren_herring"])
	expect("nothing runs", Kreate.is_running(), false)
	heard.clear()
	speakers.clear()

func bark_during_a_menu() -> void:
	Kreate.talk(wren)
	heard.clear()
	expect("barks", Kreate.happen(&"fireworks"), KreateDirector.BARKED)
	expect_heard(["bark " + SAYS + "Oh!", "menu Go on, The sky, Leave"])
	expect("picks", Kreate.pick(1), true)
	expect_heard([SAYS + "So bright.", SAYS + "About herring?", "menu Go on, Leave"])
	Kreate.stop()
	heard.clear()
	speakers.clear()

func speak_as_a_copy() -> void:
	Kreate.talk(brutes[1])
	expect_speakers([brutes[1], wren])
	Kreate.talk(brutes[0], {}, brutes[1])
	expect_speakers([brutes[1], wren])
	# Its line waits for the end of another run; by then it is gone.
	Kreate.talk(wren)
	Kreate.talk(brutes[1])
	brutes[1].free()
	speakers.clear()
	Kreate.stop()
	expect_speakers([brutes[0], wren])
	heard.clear()

func click() -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_RIGHT
	event.pressed = true
	wren.input_event.emit(get_viewport(), event, 0)
	expect_heard([])
	event.button_index = MOUSE_BUTTON_LEFT
	wren.input_event.emit(get_viewport(), event, 0)
	expect("a click talks", heard.slice(0, 1), ["start wren_chat"])
	Kreate.stop()
	heard.clear()

	# An actor that comes later, and in three dimensions.
	var third := StaticBody3D.new()
	third.add_to_group("Brute")
	scene.add_child(third)
	speakers.clear()
	third.input_event.emit(null, event, Vector3.ZERO, Vector3.UP, 0)
	expect_speakers([third, wren])
	expect("the event is only borrowed", event.get_reference_count(), 1)
	third.free()
	heard.clear()

func levels() -> void:
	Kreate.happen(&"rain")
	expect_heard(["start events.rain_here", "It rained on the stalls.", "end events.rain_here"])
	var other := Node.new()
	other.name = "elsewhere"
	get_tree().root.add_child(other)
	get_tree().current_scene = other
	var second := Node.new()
	second.add_to_group("MarketGate")
	other.add_child(second)
	print("-- a warning follows, on purpose")
	Kreate.happen(&"rain")
	expect_errors(["kreate: 2 nodes of the scene are in the group of the prop 'MarketGate'"])
	expect_heard(["start rain", "It rained.", "end rain"])
	get_tree().current_scene = scene
	other.free()
	Kreate.happen(&"rain")
	expect_heard(["start events.rain_here", "It rained on the stalls.", "end events.rain_here"])

## The player's body goes near Wren, and through the gate.
func walk() -> void:
	var shape := CollisionShape2D.new()
	shape.shape = CircleShape2D.new()
	body.add_child(shape)
	body.position = Vector2(200, 200)
	scene.add_child(body)
	await go_to(Vector2.ZERO)
	expect_heard([])
	body.add_to_group("player")
	await go_to(Vector2(200, 200))
	await go_to(Vector2.ZERO)
	expect_heard(["bark wren (loud): Herring!"])
	await go_to(Vector2(200, 200))
	await go_to(Vector2.ZERO)
	expect_heard([])
	await get_tree().create_timer(0.35).timeout
	await go_to(gate.position)
	expect_heard(["start at_the_gate", "The gate creaked.", "end at_the_gate"])

func go_to(place: Vector2) -> void:
	body.position = place
	for frame in 4:
		await get_tree().physics_frame
