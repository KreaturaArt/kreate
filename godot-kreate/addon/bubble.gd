class_name KreateBubble
extends PanelContainer
## A text over a node of the scene, in two or three dimensions. KreateDialogBox makes them.

## The widest it gets before its text wraps.
const WIDTH := 320.0

## What it hangs over. Once that is gone, the bubble stays where it was.
var over: Node
var label := RichTextLabel.new()

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.custom_minimum_size.x = WIDTH
	add_child(label)

func _process(_delta: float) -> void:
	if not is_instance_valid(over) or not over.is_inside_tree():
		return
	var place := Vector2.ZERO
	if over is CanvasItem:
		var item: CanvasItem = over
		place = item.get_global_transform_with_canvas().origin
	else:
		var body: Node3D = over
		var camera := get_viewport().get_camera_3d()
		visible = camera != null and not camera.is_position_behind(body.global_position)
		if not visible:
			return
		place = camera.unproject_position(body.global_position)
	var space := get_viewport_rect().size - size
	position = (place - Vector2(size.x / 2.0, size.y)).clamp(Vector2.ZERO, space.max(Vector2.ZERO))
