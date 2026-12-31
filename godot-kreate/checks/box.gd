extends Check
## The dialog box: what it shows of a run, and what of the speakers' nodes it plays.

@onready var scene: Node = get_parent()
@onready var wren: Node2D = scene.get_node("Wren")
@onready var moves: AnimationPlayer = wren.get_node("Moves")
@onready var box: KreateDialogBox = scene.get_node("Box")
## Kept, or Godot would forget their paths.
var files: Array[Resource] = []

func _ready() -> void:
	# Without a window it is 64 pixels wide.
	get_tree().root.size = Vector2i(1152, 648)
	AudioServer.add_bus()
	AudioServer.set_bus_name(1, "Wrens")
	add_files()
	await get_tree().process_frame
	casts()
	expect("hides at first", box.panel.visible, false)
	await lines()
	await menu()
	await bubbles()
	await barks()
	await pauses()
	await clears()
	# Godot lets go of the last sounds a moment after they end.
	await get_tree().create_timer(0.2).timeout
	finish()

## The portrait and the takes that the story names, which the project doesn't have as files.
func add_files() -> void:
	var portrait := GradientTexture1D.new()
	portrait.take_over_path("res://portrait.tres")
	files.append(portrait)
	for take: String in takes():
		var stream := AudioStreamWAV.new()
		stream.data = PackedByteArray([0, 0, 0, 0])
		stream.take_over_path("res://voice/en/%s.ogg" % take)
		files.append(stream)

## Those of the first two lines, which are glued.
func takes() -> Array[String]:
	var found: Array[String] = []
	var hear := func(line: KreateLine) -> void:
		if found.size() < 2:
			found.append(line.take)
	Kreate.line.connect(hear)
	Kreate.start("boxed")
	Kreate.stop()
	Kreate.line.disconnect(hear)
	box.clear()
	heard.clear()
	return found

func casts() -> void:
	expect("a cast entry", Kreate.get_cast("wren"), {
		"portrait": "res://portrait.tres",
		"color": "#ff8000",
		"voice": "Wrens",
		"tones": ["warm", "stern", "loud"],
		"mood": {"grumpy": true, "steps": [1, 2.5], "note": "a \"b\""},
	})
	expect("an empty entry", Kreate.get_cast("brute"), {})
	expect("nobody's", Kreate.get_cast("nobody"), {})

func start() -> void:
	box.speed = 0.0
	Kreate.start("boxed")
	expect("reads", box.is_reading(), true)
	# It shows the first line at the end of the frame.
	await get_tree().process_frame

func lines() -> void:
	await start()
	expect("shows", box.panel.visible, true)
	expect("glued lines", box.text_label.text, "One [lb]two] three. Four.")
	expect("as read", box.text_label.get_parsed_text(), "One [two] three. Four.")
	expect("the name", box.name_label.text, "Wren")
	expect("its colour", box.name_label.modulate, Color("#ff8000"))
	expect("the portrait", box.portrait.texture, files[0])
	expect("the tone", moves.current_animation, "warm")
	expect("the takes", (box.voice.stream as AudioStreamPlaylist).stream_count, 2)
	expect("the voice", box.voice.bus, &"Wrens")
	click(box.panel.get_global_rect().get_center())
	expect("spans", box.text_label.text, "The wind [i]blew [shake]hard[/shake][/i].")
	expect("no name", box.name_label.visible, false)
	expect("no portrait", box.portrait.visible, false)
	expect("no voice", box.voice.playing, false)
	expect("no menu yet", box.options_list.visible, false)
	box.advance()
	expect("another speaker", box.name_label.text, "Brute")
	expect("no colour", box.name_label.modulate, Color.WHITE)

func menu() -> void:
	var read: Array[bool] = []
	var hear := func() -> void: read.append(box.is_reading())
	box.read_all.connect(hear)
	box.advance()
	box.read_all.disconnect(hear)
	expect("all is read", read, [false])
	expect("the last line stays", box.text_label.text, "Ow.")
	var buttons := box.options_list.get_children()
	expect("titles", buttons.map(func(button: Button) -> String: return button.text),
		["Buy", "Scold", "Leave"])
	expect("which do nothing", buttons.map(func(button: Button) -> bool: return button.disabled),
		[true, false, false])
	expect("which are greyed", buttons.map(func(button: Button) -> bool:
		return button.modulate == box.greyed), [true, true, false])
	expect("the first that answers", buttons[1].has_focus(), true)
	expect("nothing to say", Kreate.pick(0), false)
	buttons[1].pressed.emit()
	await get_tree().process_frame
	expect("a refusal", box.text_label.text, "No.")
	expect("no old menu", box.options_list.get_child_count(), 0)
	box.advance()
	expect("the menu again", box.options_list.get_child_count(), 3)
	box.options_list.get_child(2).pressed.emit()
	expect("the end", box.panel.visible, false)
	expect("nothing runs", Kreate.is_running(), false)
	heard.clear()

func bubbles() -> void:
	var anchor := Node2D.new()
	anchor.name = "BubbleAnchor"
	wren.add_child(anchor)
	var own := AudioStreamPlayer2D.new()
	own.name = "Voice"
	wren.add_child(own)
	await start()
	expect("no box", box.panel.visible, false)
	var bubble := bubble_of()
	expect("its text", bubble.label.get_parsed_text(), "One [two] three. Four.")
	expect("the speaker's own voice", own.stream is AudioStreamPlaylist, true)
	await two_frames()
	expect("over the anchor", absf(bubble.position.x + bubble.size.x / 2.0 - 400.0) < 1.0, true)
	wren.position.x = 500.0
	await two_frames()
	expect("goes along", absf(bubble.position.x + bubble.size.x / 2.0 - 500.0) < 1.0, true)
	anchor.free()
	own.free()
	await get_tree().process_frame
	expect("the text stays", bubble_of(), bubble)
	box.advance()
	await get_tree().process_frame
	expect("the next line's in the box", box.panel.visible, true)
	expect("no bubble", bubble_of(), null)
	box.clear()
	Kreate.stop()

func barks() -> void:
	box.bark_seconds = 0.05
	box.bark_seconds_per_character = 0.0
	expect("barks", Kreate.happen(&"fireworks"), KreateDirector.BARKED)
	expect("a bark", bubble_of().label.text, "Oh!")
	expect("is not read", box.is_reading(), false)
	expect("no box", box.panel.visible, false)
	await get_tree().create_timer(0.2).timeout
	expect("goes by itself", bubble_of(), null)
	wren.remove_from_group("Wren")
	Kreate.happen(&"fireworks")
	expect("of nobody there", box.is_reading(), true)
	await get_tree().process_frame
	expect("is a line", box.text_label.text, "Oh!")
	box.advance()
	expect("hides again", box.panel.visible, false)
	wren.add_to_group("Wren")

func pauses() -> void:
	await start()
	box.advance()
	box.clear()
	Kreate.stop()
	box.speed = 10000.0
	Kreate.start("boxed")
	for frame in 3:
		await get_tree().process_frame
	expect("waits in a pause", box.text_label.visible_characters, 16)
	await get_tree().create_timer(0.2).timeout
	expect("shows it all", box.text_label.visible_characters, -1)
	box.speed = 1.0
	box.advance()
	expect("begins the next", box.text_label.visible_characters, 0)
	box.advance()
	expect("which a click shows whole", box.text_label.visible_characters, -1)
	expect("and doesn't leave", box.text_label.get_parsed_text(), "The wind blew hard.")

func clears() -> void:
	box.clear()
	expect("reads nothing", box.is_reading(), false)
	expect("hides", box.panel.visible, false)
	Kreate.stop()
	# Before the first line shows, as a game that loads a save at once.
	await start()
	box.clear()
	Kreate.stop()
	Kreate.start("boxed")
	box.clear()
	Kreate.stop()
	Kreate.start("boxed")
	await get_tree().process_frame
	expect("the first line", box.text_label.get_parsed_text(), "One [two] three. Four.")
	Kreate.stop()
	box.clear()
	heard.clear()

func click(place: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.position = place
	get_viewport().push_input(event)

## The signal comes before the frame's own work.
func two_frames() -> void:
	await get_tree().process_frame
	await get_tree().process_frame

func bubble_of() -> KreateBubble:
	for child in box.get_children():
		if child is KreateBubble and not child.is_queued_for_deletion():
			return child
	return null
