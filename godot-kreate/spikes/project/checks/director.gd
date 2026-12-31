extends Node2D
## M0.5: a game that calls the director from inside its signals, and frees an actor while it speaks.

## One listener of every signal, and what it heard.
class Ear:
	var heard: Array[String] = []

	func _init() -> void:
		SpikeHost.line.connect(hear_line)
		SpikeHost.bark.connect(hear_bark)
		SpikeHost.options.connect(hear_options)
		SpikeHost.run_finished.connect(hear_end)

	func hear_line(speaker: Node, text: String) -> void:
		heard.append("%s: %s" % [speaker.name if speaker else &"nobody", text])

	func hear_bark(text: StringName) -> void:
		heard.append("bark " + text)

	func hear_options(titles: String) -> void:
		heard.append("menu " + titles)

	func hear_end() -> void:
		heard.append("end")

var first: Ear
var second: Ear
var answers: Array[String] = []
var right := true

func _ready() -> void:
	print("the level is ready")
	# The game's own handlers stand between two listeners: the box, say, connected last.
	first = Ear.new()
	SpikeHost.line.connect(answer_line)
	SpikeHost.options.connect(answer_options)
	second = Ear.new()

	print("-- signals sent at once")
	SpikeHost.at_once = true
	talk()
	right = right and first.heard != second.heard
	print("-- signals sent in order")
	SpikeHost.at_once = false
	talk()
	right = right and first.heard == second.heard

	print("-- an actor that is freed while it speaks")
	SpikeHost.line.connect(free_wren)
	talk()
	right = right and second.heard[0] == "Wren: Morning."
	right = right and second.heard[1] == "nobody: Tea or fish?"

	get_tree().root.set_meta("right", right)
	get_tree().change_scene_to_file.call_deferred("res://checks/director_zone.tscn")

func answer_line(_speaker: Node, text: String) -> void:
	if text == "Morning.":
		answers.append("happen: %s" % SpikeHost.happen(&"gust"))
		answers.append("pick before the menu: %s" % SpikeHost.pick(0))

func answer_options(_titles: String) -> void:
	answers.append("pick: %s" % SpikeHost.pick(0))

func free_wren(_speaker: Node, text: String) -> void:
	if text == "Morning.":
		$Wren.queue_free()

func talk() -> void:
	first.heard.clear()
	second.heard.clear()
	answers.clear()
	print("talk below the actor: ", SpikeHost.talk($Wren/Sprite))
	print("first:  ", first.heard)
	print("second: ", second.heard)
	print("answers: ", answers)
