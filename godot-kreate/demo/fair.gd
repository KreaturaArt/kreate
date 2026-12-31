extends Node2D
## The level `fair` of the story, as a scene of the same name. The nodes of its actors are in the
## groups that the story names (`actor "Fenn"`); all that the game adds is here: the player's bag,
## and the clock that sets off the fireworks.

## What the player carries. The story asks for changes with the routines `give` and `take`.
var bag: Array[StringName] = []

@onready var player: Player = $Player
@onready var box: KreateDialogBox = $KreateDialogBox
@onready var bag_row: HBoxContainer = %Bag
@onready var coins: Label = %Coins
@onready var hint: Label = %Hint

func _ready() -> void:
	Kreate.bind_routine("give")
	Kreate.bind_routine("take")
	Kreate.host_call.connect(_on_host_call)
	Kreate.unanswered.connect(_on_unanswered)
	Kreate.run_started.connect(func(_area: String) -> void: say(""))
	bag = Kreate.get_items("carrying")
	show_bag()
	say("")
	if OS.get_cmdline_user_args().has("--walk-through"):
		add_child(load("res://walk_through.gd").new())

func _process(_delta: float) -> void:
	player.held = Kreate.is_running() or box.is_reading()
	coins.text = "%d coins" % Kreate.get_value("coins")

## The story does something that is the game's: it comes before the story goes on.
func _on_host_call(routine: String, arguments: Array, _waits: bool) -> void:
	var item: StringName = arguments[0]
	match routine:
		"give":
			if not bag.has(item):
				bag.append(item)
		"take":
			bag.erase(item)
	# The story reads it: `carrying has .lantern`.
	Kreate.set_value("carrying", bag)
	show_bag()

func show_bag() -> void:
	for button in bag_row.get_children():
		button.queue_free()
	for item in bag:
		var button := Button.new()
		button.text = String(item).capitalize()
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(use_item.bind(item))
		bag_row.add_child(button)

## Holds `item` out to whoever, or whatever, is nearest.
func use_item(item: StringName) -> void:
	var node := player.nearest()
	if node == null:
		say("There is nobody here to give it to.")
	elif not player.held:
		Kreate.use(node, item)

func _on_unanswered(event: StringName, _actor: Node, _item: StringName) -> void:
	# A zone that has nothing to say is no news.
	if event in [&"talk", &"use"]:
		say("Nothing comes of it.")

func say(text: String) -> void:
	hint.text = text if not text.is_empty() else \
		"Arrow keys walk, Enter talks. A click on something in the bag uses it."

## The clock strikes: whatever is going on goes on, as the story answers with a bark.
func _on_fireworks_timeout() -> void:
	$Rockets.restart()
	Kreate.happen(&"fireworks")
