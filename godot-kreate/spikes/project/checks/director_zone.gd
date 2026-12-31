extends Node2D
## M0.5, the second scene: the actors are found again, and the zones around them.

var barks := 0

func _ready() -> void:
	print("the second level is ready; talk: ", SpikeHost.talk($Wren))
	SpikeHost.pick(0)
	SpikeHost.bark.connect(func(_text: StringName) -> void: barks += 1)
	await get_tree().physics_frame
	await visit($Crate)
	var crate := barks
	await visit($Player)
	var once := barks
	await visit($Player)
	var at_once_again := barks
	await get_tree().create_timer(0.3).timeout
	await visit($Player)
	print("barks: crate %d, player %d, soon again %d, later %d" % [crate, once, at_once_again, barks])
	var found: int = SpikeHost.measure_items(&"item_63")
	var right: bool = get_tree().root.get_meta("right")
	right = right and [crate, once, at_once_again, barks] == [0, 1, 1, 2] and found == 63
	print("ok" if right else "FAIL")
	get_tree().quit(0 if right else 1)

func visit(body: Node2D) -> void:
	var home := body.position
	body.position = Vector2.ZERO
	await wait()
	body.position = home
	await wait()

func wait() -> void:
	for i in 3:
		await get_tree().physics_frame
