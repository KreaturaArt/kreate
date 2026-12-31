@tool
class_name Person
extends StaticBody2D
## Someone at the fair. Who it is, the node's group says: the handle of a character of the story.

@export var color := Color.WHITE:
	set(value):
		color = value
		queue_redraw()

func _draw() -> void:
	draw_circle(Vector2(0, 2), 18.0, Color(0, 0, 0, 0.3))
	draw_colored_polygon(PackedVector2Array([Vector2(-16, 0), Vector2(-9, -38), Vector2(9, -38),
		Vector2(16, 0)]), color)
	draw_circle(Vector2(0, -46), 11.0, Color(0.95, 0.8, 0.65))
