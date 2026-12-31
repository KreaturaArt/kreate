extends Node
## The evening of docs/concepts.md, played by the keys and the mouse that a player has:
##
##     godot --headless --path demo -- --walk-through
##
## It writes down what the story said, and fails with exit code 1 when that isn't what it should be.

@onready var fair: Node2D = get_parent()

var heard: Array[String] = []
var failures := 0

func _ready() -> void:
	# The same puppets are called out every time.
	Kreate.seed(7)
	Kreate.line.connect(func(line: KreateLine) -> void: heard.append(text_of(line)))
	Kreate.bark.connect(func(line: KreateLine) -> void: heard.append("bark " + text_of(line)))
	Kreate.options.connect(_on_options)
	Kreate.run_finished.connect(func(area: String) -> void: heard.append("end " + area))
	Kreate.unanswered.connect(func(event: StringName, _node: Node, _item: StringName) -> void:
		heard.append("unanswered %s" % event))
	Kreate.host_call.connect(func(routine: String, arguments: Array, _waits: bool) -> void:
		heard.append("call %s%s" % [routine, arguments]))
	# The clock strikes when this script says so.
	fair.get_node("Fireworks").stop()
	if DisplayServer.get_name() == "headless":
		# A window that isn't there is 64 pixels wide, and a click needs a place.
		get_window().size = Vector2i(1152, 648)
	await get_tree().physics_frame
	await play()
	print("walk-through: ", "ok" if failures == 0 else "%d failures" % failures)
	get_tree().quit(1 if failures > 0 else 0)

func play() -> void:
	await walk_by()
	await talk_to_ada()
	await buy_a_lantern()
	# 6. Later, back through the gate: the fair empties.
	await walk(&"ui_up", func() -> bool: return at().y < 425)
	await walk(&"ui_left", func() -> bool: return fair.box.is_reading())
	await read()
	expect("homeward", ["The fair was emptying toward the harbour.", "end fair.gate_walk"])

func walk_by() -> void:
	# Through the gate, and through it again: then there is nothing left to show.
	await walk(&"ui_right", func() -> bool: return fair.box.is_reading())
	await read()
	expect("the gate", [
		"The gate was two poles and a rope of paper lanterns. Beyond it, the square glowed.",
		"end fair.gate_walk"])
	await walk(&"ui_right", func() -> bool: return at().x > 330)
	await walk(&"ui_left", func() -> bool: return at().x < 200)
	await walk(&"ui_right", func() -> bool: return at().x > 420)
	expect("the gate again", [
		"unanswered enter",
		"unanswered enter"])
	# 1. The player walks past Tam: a bark.
	await walk(&"ui_right", func() -> bool: return not heard.is_empty())
	expect("past Tam", [
		"bark Tam: The dragon bites at nine!"])

func talk_to_ada() -> void:
	# 2. The player talks to Ada: a run.
	await walk(&"ui_left", func() -> bool: return at().x < 430)
	await walk(&"ui_down", func() -> bool: return at().y > 465)
	await press(&"ui_accept")
	await read()
	expect("Ada", [
		"Ada: Gate closes at the last firework. Not a minute after.",
		"? Ask about the permit / Leave"])
	# 3. The fireworks go off while her menu is open: a bark mid-conversation.
	fair._on_fireworks_timeout()
	await read()
	expect("the fireworks", [
		"bark The first rocket went up over the harbour with a thump you felt in your teeth.",
		"? Ask about the permit / Ask if the gate is closing / Leave"])
	# 4. The player clicks Tam while Ada still waits: the queue.
	await click(fair.get_node("Tam"))
	expect("Tam has to wait", [])
	# 5. The player picks "Leave": the queue drains.
	await choose("Leave")
	expect("then Tam", [
		"end fair.ada_gate",
		"? Pay two coins for the show / Not now"])
	await choose("Not now")
	expect("not now", [
		"end fair.tam_show"])

## What the game does for the story: it keeps the bag.
func buy_a_lantern() -> void:
	await walk(&"ui_up", func() -> bool: return at().y < 385)
	await walk(&"ui_right", func() -> bool: return at().x > 470)
	await press(&"ui_accept")
	await read()
	expect("Fenn", [
		"Fenn: Lanterns! Paper lanterns, one wish each!",
		"Fenn: You're new. Everyone's new at the fair, I suppose.",
		"Fenn: Take your time. Every lantern is different, if you look closely.",
		"? Buy a lantern for 3 coins / Haggle / Ask what's on tonight / Ask about her brother / Leave"])
	await choose("Buy a lantern for 3 coins")
	expect("a lantern", [
		"call give[&\"lantern\"]",
		"You paid 3 coins and kept 4.",
		"? Buy a lantern for 3 coins / Haggle / Ask what's on tonight / Ask about her brother / Leave"])
	expect_value("the bag", fair.bag, [&"ribbon", &"lantern"])
	await choose("Leave")
	expect("goodbye", [
		"Fenn: Mind the candles.",
		"end fair.fenn_stall"])
	await walk(&"ui_down", func() -> bool: return at().y > 500)
	await walk(&"ui_right", func() -> bool: return at().x > 580)
	await use("Lantern")
	expect("the board", [
		"The notice board read: LANTERNS, 3 COINS. NO OPEN FLAMES.",
		"? Pin a wish to the board / Leave it"])
	await choose("Pin a wish to the board")
	expect("a wish", [
		"call take[&\"lantern\"]",
		"You tied the lantern to a nail. It turned slowly in the wind.",
		"end fair.board_read"])
	expect_value("the bag without it", fair.bag, [&"ribbon"])

func at() -> Vector2:
	return fair.player.position

static func text_of(line: KreateLine) -> String:
	var speaker := line.character_name + ": " if not line.character_name.is_empty() else ""
	return speaker + line.text

func _on_options(options: Array[KreateOption]) -> void:
	var titles: PackedStringArray = []
	for option in options:
		titles.append(option.title if option.available else "~" + option.title)
	heard.append("? " + " / ".join(titles))

# What a player does.

## Holds the key of `action` down until `is_there`.
func walk(action: StringName, is_there: Callable) -> void:
	Input.action_press(action)
	for frame in 600:
		await get_tree().physics_frame
		if is_there.call():
			Input.action_release(action)
			await get_tree().physics_frame
			return
	Input.action_release(action)
	fail("the walk with %s leads nowhere: the player is at %s" % [action, fair.player.position])

func press(action: StringName) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventAction.new()
		event.action = action
		event.pressed = pressed
		Input.parse_input_event(event)
		await get_tree().process_frame

## Reads every line that waits.
func read() -> void:
	await get_tree().process_frame
	for line in 100:
		if not fair.box.is_reading():
			return
		await press(&"ui_accept")
	fail("the box never ends")

## Presses the button of the option `title`.
func choose(title: String) -> void:
	for button: Button in fair.box.options_list.get_children():
		if button.text == title:
			button.pressed.emit()
			await read()
			return
	fail("no option '%s'" % title)

## Presses the button of the item `title` in the bag.
func use(title: String) -> void:
	for button: Button in fair.bag_row.get_children():
		if button.text == title:
			button.pressed.emit()
			await read()
			return
	fail("no '%s' in the bag" % title)

func click(node: Node2D) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = (get_viewport().get_final_transform()
			* node.get_global_transform_with_canvas() * Vector2(0, -20))
		event.global_position = event.position
		Input.parse_input_event(event)
		await get_tree().physics_frame
		await get_tree().physics_frame

func fail(what: String) -> void:
	failures += 1
	printerr(what)

func expect(what: String, expected: Array) -> void:
	expect_value(what, heard, expected)
	heard.clear()

func expect_value(what: String, actual: Array, expected: Array) -> void:
	# A typed array is no other type's, whatever is in them.
	if Array(actual, TYPE_NIL, &"", null) != expected:
		fail("%s\n  is        %s\n  should be %s" % [what, actual, expected])
