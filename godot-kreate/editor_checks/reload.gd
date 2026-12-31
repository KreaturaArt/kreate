extends Node
## A game that runs from the editor: the story is saved while it plays.

const STORY := "res://story/story.krt"

@onready var kreate := get_node("/root/Kreate")
var heard: Array[String] = []
var speakers: Array[Node] = []
var failures := 0
var written := FileAccess.get_file_as_string(STORY)

func _ready() -> void:
	kreate.run_started.connect(func(area: String) -> void: heard.append("start " + area))
	kreate.run_finished.connect(func(area: String) -> void: heard.append("end " + area))
	kreate.line.connect(func(line: Object) -> void:
		heard.append(line.text)
		speakers.append(line.speaker))
	kreate.options.connect(func(options: Array) -> void:
		heard.append(", ".join(options.map(func(option: Object) -> String: return option.title))))
	kreate.host_call.connect(func(routine: String, _a: Array, _w: bool) -> void:
		heard.append("call " + routine))
	kreate.bind_function("luck", func() -> int: return 7)
	kreate.bind_routine("fight")
	await get_tree().process_frame
	await in_a_menu()
	await while_a_use_waits()
	await with_an_error()
	await without_the_area()
	print("reload: ", "ok" if failures == 0 else "%d failures" % failures)
	get_tree().quit(1 if failures > 0 else 0)

func in_a_menu() -> void:
	kreate.start("stall")
	kreate.set_value("coins", 9)
	expect("a mod's data", kreate.set_data("prices", '{ "roll": 5 }'), true)
	expect_heard(["start stall", "A roll for 2, and your luck is 7.", "Buy, Fight, Leave"])
	# The records move: another extern and another character come before.
	await save(written.replace("? Buy", "? Buy a roll")
		.replace("extern function luck", "extern function aim = 0\nextern function luck")
		.replace("enum Goods: ", "enum Goods: .bell, "))
	expect_heard(["Buy a roll, Fight, Leave"])
	expect("the state", kreate.get_value("coins"), 9)
	expect("the mod's data", kreate.get_value("prices.roll"), 5)
	expect("another mod's", kreate.set_data("prices", '{ "roll": 6 }'), true)
	expect("an item", kreate.get_value("carrying"), &"herring")
	speakers.clear()
	heard.clear()
	kreate.pick(0)
	expect("goes on", kreate.get_value("coins"), 7)
	expect_heard(["A roll for 2, and your luck is 7.", "Buy a roll, Fight, Leave"])
	expect("the speaker", speakers, [get_node("../Fenn")])

func while_a_use_waits() -> void:
	kreate.pick(1)
	expect_heard(["call fight"])
	await save(written.replace("A roll for", "One roll for"))
	expect_heard([])
	kreate.resume()
	expect_heard(["A roll for 2, and your luck is 7.", "Buy a roll, Fight, Leave"])
	# The signal comes before the frame's own work.
	await get_tree().process_frame
	await get_tree().process_frame
	expect_heard(["Buy, Fight, Leave"])
	kreate.pick(0)
	expect_heard(["One roll for 2, and your luck is 7.", "Buy, Fight, Leave"])

func with_an_error() -> void:
	print("-- an error follows, on purpose")
	await save(written.replace("finish", "finnish"))
	expect("plays on", kreate.pick(0), true)
	expect_heard(["One roll for 2, and your luck is 7.", "Buy, Fight, Leave"])
	await save(written)
	heard.clear()

func without_the_area() -> void:
	print("-- a warning follows, on purpose")
	await save(written.replace("area stall", "area booth"))
	expect_heard(["end stall"])
	expect("nothing runs", kreate.is_running(), false)
	expect("what was dropped", kreate.get_dropped().size() > 0, true)
	expect("the mod's data", kreate.get_value("prices.roll"), 6)
	await save(written)

func save(text: String) -> void:
	var file := FileAccess.open(STORY, FileAccess.WRITE)
	file.store_string(text)
	file.close()
	await get_tree().create_timer(0.6).timeout

func expect_heard(expected: Array) -> void:
	expect("what was heard", heard, expected)
	heard.clear()

func expect(what: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		return
	failures += 1
	printerr("%s\n  is        %s\n  should be %s" % [what, actual, expected])
