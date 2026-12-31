class_name KreateDialogBox
extends CanvasLayer
## Shows what the story says: lines one at a time, menus, and bubbles over the actors.
##
## Put `res://addons/kreate/dialog_box.tscn` into a scene, or make it an autoload. It hears the
## signals of `Kreate` and calls `Kreate.pick`, as a box of your own would: copy it to start one.
##
## Every part is optional. A speaker's node may have a child [code]BubbleAnchor[/code], where its
## lines show in a bubble instead of the box; an [AnimationPlayer], which plays the animation named
## after the line's tone; and a child [code]Voice[/code], an [AudioStreamPlayer] of any kind, which
## plays the line's take, [code]res://voice/de/K7Q2M.ogg[/code]. Portraits, colours and voices come
## from the story's `cast.ziggy`.

## The player has read every line that the story has said so far. A game waits for it before it
## does what a `host_call` asks for: `if box.is_reading(): await box.read_all`.
signal read_all

## How fast a line appears; 0 shows it at once.
@export_range(0.0, 200.0, 1.0, "suffix:characters/s") var speed := 60.0
## Whether a line shows in a bubble over its speaker, where that has a `BubbleAnchor`.
@export var lines_in_bubbles := true
## How long a bark shows, and how much longer for each of its characters.
@export_range(0.0, 10.0, 0.1, "suffix:s") var bark_seconds := 1.5
@export_range(0.0, 1.0, 0.01, "suffix:s") var bark_seconds_per_character := 0.05
## The folder of the voice takes, one folder in it for each language.
@export_dir var voice_folder := "res://voice"
## The BBCode of each style that the story's `{@style(.x): text}` may name: `{"loud": "b"}`. A style
## named like one of Godot's text effects, such as `shake`, needs no entry; any other shows plain.
@export var styles: Dictionary[StringName, String] = {}
## How a greyed option looks.
@export var greyed := Color(1.0, 1.0, 1.0, 0.45)

const EFFECTS: Array[StringName] = [&"wave", &"tornado", &"shake", &"rainbow", &"pulse", &"fade"]

@onready var panel: Control = %Panel
@onready var portrait: TextureRect = %Portrait
@onready var name_label: Label = %Name
@onready var text_label: RichTextLabel = %Text
@onready var options_list: Container = %Options
@onready var voice: AudioStreamPlayer = %Voice

## What waits to be read, the first of it on the screen while `reading`.
var _lines: Array[KreateLine] = []
var _menu: Array[KreateOption] = []
var _reading := false
## Whether one is on the screen: the first one comes at the end of its frame.
var _showing := false
## The label that the line shows in: the box's or a bubble's.
var _label: RichTextLabel
var _bubble: KreateBubble
## How many characters of it show, and the pauses still to come, `{at, seconds}`.
var _shown := 0.0
var _pauses: Array[Dictionary] = []
var _pause_left := 0.0
## The player of the line's take: the box's or the speaker's.
var _voice: Node

func _ready() -> void:
	panel.hide()
	Kreate.line.connect(_on_line)
	Kreate.bark.connect(_on_bark)
	Kreate.options.connect(_on_options)
	Kreate.run_finished.connect(_on_run_finished)
	set_process(false)

## Whether lines wait to be read.
func is_reading() -> bool:
	return _reading

## Shows the rest of the line at once, or goes on to the next one.
func advance() -> void:
	if not _showing:
		return
	if _label.visible_characters >= 0:
		_show_whole()
	else:
		_go_on()

## Drops everything that waits to be read, as before the game loads a save.
func clear() -> void:
	_lines.clear()
	_close_menu()
	for child in get_children():
		if child is KreateBubble:
			child.queue_free()
	_go_on()

func _unhandled_input(event: InputEvent) -> void:
	if not _reading:
		return
	var click := event as InputEventMouseButton
	var clicked := click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT
	if clicked or event.is_action_pressed(&"ui_accept"):
		get_viewport().set_input_as_handled()
		advance()

func _process(delta: float) -> void:
	if not _showing or _label.visible_characters < 0:
		set_process(false)
		return
	if _pause_left > 0.0:
		_pause_left -= delta
		return
	_shown += delta * speed
	if not _pauses.is_empty() and _shown >= _pauses[0].at:
		var pause: Dictionary = _pauses.pop_front()
		_shown = pause.at
		_pause_left = pause.seconds
	_label.visible_characters = int(_shown)
	if _label.visible_characters >= _label.get_total_character_count() and _pauses.is_empty():
		_show_whole()

# What the story says.

func _on_line(line: KreateLine) -> void:
	# The story goes on, so no menu waits.
	_close_menu()
	_lines.append(line)
	_start_reading()

func _on_options(options: Array[KreateOption]) -> void:
	_close_menu()
	_menu = options
	if not _reading:
		_show_menu()

func _on_run_finished(_area: String) -> void:
	_close_menu()
	if not _reading:
		panel.hide()

## Over the speaker's node; what nobody there says is read as a line.
func _on_bark(line: KreateLine) -> void:
	var over := _anchor_of(line.speaker, true)
	if over == null:
		_lines.append(line)
		_start_reading()
		return
	_animate(line)
	var player := _player_of(line)
	if player != voice or not voice.playing:
		_play_takes(player, line, _takes_of([line]))
	var bubble := _add_bubble(over, line)
	bubble.label.text = bbcode_of(line)
	var seconds := bark_seconds + bark_seconds_per_character * line.text.length()
	get_tree().create_timer(seconds).timeout.connect(bubble.queue_free)

# Lines.

## A handler hears the lines of a step one by one, before any is on the screen: waiting for the
## frame's end puts glued ones together.
func _start_reading() -> void:
	_reading = true
	_show_first.call_deferred()

func _show_first() -> void:
	if not _showing and not _lines.is_empty():
		_show_line()

func _go_on() -> void:
	if is_instance_valid(_voice):
		_voice.stop()
	_voice = null
	if _bubble != null:
		_bubble.queue_free()
		_bubble = null
	if not _lines.is_empty():
		_show_line()
		return
	var was_reading := _reading
	_reading = false
	_showing = false
	if not _menu.is_empty():
		_show_menu()
	else:
		panel.hide()
	if was_reading:
		read_all.emit()

## The first line that waits, with those glued to it.
func _show_line() -> void:
	var line: KreateLine = _lines.pop_front()
	_showing = true
	var over: Node = _anchor_of(line.speaker, false) if lines_in_bubbles else null
	_label = text_label
	options_list.hide()
	panel.visible = over == null
	_show_speaker(line)
	if over != null:
		_bubble = _add_bubble(over, line)
		_label = _bubble.label
	var said: Array[KreateLine] = [line]
	while line.glue and not _lines.is_empty() and _lines[0].character == line.character:
		line = _lines.pop_front()
		said.append(line)
	_animate(said[0])
	_voice = _player_of(said[0])
	_play_takes(_voice, said[0], _takes_of(said))
	_show_text(said)

func _show_text(said: Array[KreateLine]) -> void:
	var text := ""
	var length := 0
	_pauses.clear()
	for line in said:
		text += bbcode_of(line)
		for pause: Dictionary in line.pauses:
			_pauses.append({at = pause.at + length, seconds = pause.seconds})
		length += line.text.length()
	_label.text_direction = (Control.TEXT_DIRECTION_RTL if Kreate.is_right_to_left()
			else Control.TEXT_DIRECTION_LTR)
	_label.text = text
	# The menu shows under the last line, also under one that was in a bubble.
	text_label.text = text
	_shown = 0.0
	_pause_left = 0.0
	if speed > 0.0:
		_label.visible_characters = 0
		set_process(true)
	else:
		_show_whole()

func _show_whole() -> void:
	_label.visible_characters = -1
	_pauses.clear()
	set_process(false)

func _show_speaker(line: KreateLine) -> void:
	var cast := Kreate.get_cast(line.character)
	name_label.text = line.character_name
	name_label.visible = not line.character_name.is_empty()
	name_label.modulate = color_of(cast)
	var path: Variant = cast.get("portrait")
	portrait.texture = load(path) if path is String and ResourceLoader.exists(path) else null
	portrait.visible = portrait.texture != null

# Menus.

## Under the last line, as the player may want to read it again.
func _show_menu() -> void:
	_drop_buttons()
	for option in _menu:
		var button := Button.new()
		button.text = option.title
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.disabled = not option.answers
		if not option.available:
			button.modulate = greyed
		button.pressed.connect(_pick.bind(option.index))
		options_list.add_child(button)
	options_list.show()
	panel.show()
	for button: Button in options_list.get_children():
		if not button.disabled:
			button.grab_focus()
			break

func _close_menu() -> void:
	_menu = []
	_drop_buttons()
	options_list.hide()

func _drop_buttons() -> void:
	for button in options_list.get_children():
		options_list.remove_child(button)
		button.queue_free()

func _pick(index: int) -> void:
	_close_menu()
	panel.hide()
	Kreate.pick(index)

# The speaker's node.

func _add_bubble(over: Node, line: KreateLine) -> KreateBubble:
	var bubble := KreateBubble.new()
	bubble.over = over
	bubble.self_modulate = color_of(Kreate.get_cast(line.character))
	add_child(bubble)
	return bubble

## Where a bubble of `speaker` shows: its anchor, or for a bark the speaker itself.
func _anchor_of(speaker: Node, or_itself: bool) -> Node:
	if speaker == null:
		return null
	var anchor := speaker.get_node_or_null(^"BubbleAnchor")
	if anchor is CanvasItem or anchor is Node3D:
		return anchor
	return speaker if or_itself and (speaker is CanvasItem or speaker is Node3D) else null

## Plays the animation of the line's tone on the speaker.
func _animate(line: KreateLine) -> void:
	if line.speaker == null or line.tone.is_empty():
		return
	for child in line.speaker.get_children():
		var player := child as AnimationPlayer
		if player != null and player.has_animation(line.tone):
			player.play(line.tone)
			return

# Voices.

## The speaker's own `Voice`, or the box's.
func _player_of(line: KreateLine) -> Node:
	var own := line.speaker.get_node_or_null(^"Voice") if line.speaker != null else null
	if own is AudioStreamPlayer or own is AudioStreamPlayer2D or own is AudioStreamPlayer3D:
		return own
	return voice

func _takes_of(said: Array[KreateLine]) -> Array[AudioStream]:
	var takes: Array[AudioStream] = []
	for line in said:
		var path := "%s/%s/%s.ogg" % [voice_folder, line.language, line.take]
		if not line.take.is_empty() and ResourceLoader.exists(path):
			takes.append(load(path))
	return takes

## Plays the takes one after the other. A voice in the cast is the name of an audio bus, which has
## its effects.
func _play_takes(player: Node, line: KreateLine, takes: Array[AudioStream]) -> void:
	if takes.is_empty():
		return
	var bus: Variant = Kreate.get_cast(line.character).get("voice")
	if bus is String and AudioServer.get_bus_index(bus) >= 0:
		player.bus = bus
	elif player == voice:
		player.bus = &"Master"
	if takes.size() == 1:
		player.stream = takes[0]
	else:
		var list := AudioStreamPlaylist.new()
		list.loop = false
		list.fade_time = 0.0
		list.stream_count = takes.size()
		for index in takes.size():
			list.set_list_stream(index, takes[index])
		player.stream = list
	player.play()

# Texts.

## The colour of a character in the cast, or white.
static func color_of(cast: Dictionary) -> Color:
	var color: Variant = cast.get("color")
	return Color.from_string(color, Color.WHITE) if color is String else Color.WHITE

## The line's text as BBCode: emphasis in italics, each style as `styles` says.
func bbcode_of(line: KreateLine) -> String:
	var opening: Dictionary[int, String] = {}
	var closing: Dictionary[int, String] = {}
	# Spans come in the order they start, an outer one before those in it.
	for span: Dictionary in line.spans:
		var code := _code_of(span.style)
		if code.is_empty() or span.end <= span.start:
			continue
		var tag := code.get_slice(" ", 0).get_slice("=", 0)
		opening[span.start] = opening.get(span.start, "") + "[%s]" % code
		closing[span.end] = "[/%s]" % tag + closing.get(span.end, "")
	var text := ""
	for index in line.text.length() + 1:
		text += closing.get(index, "") + opening.get(index, "")
		if index < line.text.length():
			var character := line.text[index]
			text += "[lb]" if character == "[" else character
	return text

func _code_of(style: StringName) -> String:
	if style.is_empty():
		return "i"
	if styles.has(style):
		return styles[style]
	return style if style in EFFECTS else &""
