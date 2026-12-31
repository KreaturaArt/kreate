class_name Player
extends CharacterBody2D
## The player: walks with the arrow keys, and talks to whoever is nearest with Enter or Space. It is
## in the group `player`, so that zones and gates notice it.

const SPEED := 220.0

## Whether a conversation holds the player.
var held := false

@onready var reach: Area2D = $Reach

func _physics_process(_delta: float) -> void:
	velocity = Vector2.ZERO
	if not held:
		velocity = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down") * SPEED
	move_and_slide()

func _unhandled_input(event: InputEvent) -> void:
	if held or not event.is_action_pressed(&"ui_accept"):
		return
	var node := nearest()
	if node != null:
		get_viewport().set_input_as_handled()
		Kreate.talk(node)

## What the player can reach, or null.
func nearest() -> Node2D:
	var found: Node2D = null
	for body in reach.get_overlapping_bodies():
		if body == self or body.get_groups().is_empty():
			continue
		if found == null or (global_position.distance_squared_to(body.global_position)
				< global_position.distance_squared_to(found.global_position)):
			found = body
	return found

func _draw() -> void:
	draw_circle(Vector2(0, 2), 16.0, Color(0, 0, 0, 0.3))
	draw_rect(Rect2(-11, -36, 22, 36), Color(0.35, 0.55, 0.9))
	draw_circle(Vector2(0, -44), 10.0, Color(0.95, 0.8, 0.65))
