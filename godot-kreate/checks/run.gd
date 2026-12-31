extends Check
## A run: its signals and their order, a menu, and what a line and an option hand over.

var lines: Array[KreateLine] = []
var menu: Array[KreateOption] = []

func _ready() -> void:
	Kreate.line.connect(lines.append)
	Kreate.options.connect(func(options: Array[KreateOption]) -> void: menu = options)
	play()
	look_at_objects()
	refuse()
	call_from_handlers()
	never_end()
	finish()

func play() -> void:
	expect("would play", Kreate.would_play("stall"), true)
	expect("nothing runs", Kreate.is_running(), false)
	expect("starts", Kreate.start("stall"), true)
	expect_heard([
		"start stall",
		"The stall stood in the wind.",
		"wren (warm): Mind the wet step. It bites, Ünal.",
		"menu Buy a roll for 3 coins, Leave",
	])
	expect("runs", Kreate.is_running(), true)
	expect("picks", Kreate.pick(0), true)
	expect_heard(["You kept 4.", "menu Buy a roll for 3 coins, Leave"])
	expect("picks", Kreate.pick(menu[1].index), true)
	expect_heard(["end stall"])
	expect("nothing runs", Kreate.is_running(), false)

	var settings := {price = 6}
	expect("starts with a setting", Kreate.start("stall", settings), true)
	expect_heard(["start stall", "menu ~Buy a roll for 6 coins, Leave"])
	expect("picks a greyed one", Kreate.pick(0), true)
	expect_heard(["wren (stern): You are short.", "menu ~Buy a roll for 6 coins, Leave"])
	Kreate.stop()
	expect_heard(["end stall"])

func look_at_objects() -> void:
	var line := lines[1]
	expect("speaker", line.speaker, null)
	expect("name", line.character_name, "Wren")
	expect("spans", line.spans, [
		{start = 9, end = 12, style = &""},
		{start = 22, end = 27, style = &"shake"},
	])
	expect("pauses", line.pauses, [{at = 19, seconds = 0.5}])
	expect("tags", line.tags, PackedStringArray())
	expect("glue", line.glue, false)
	expect("line ID", line.line_id, "GA1VD")
	expect("take", line.take, "GA1VD")
	expect("the option's line", menu[0].line.text, "Buy a roll for 6 coins")
	expect("the option's class", menu[0].get_class(), "KreateOption")

	# Nobody else holds the objects.
	var held: WeakRef = weakref(line)
	lines.clear()
	line = null
	expect("the line is freed", held.get_ref(), null)
	held = weakref(menu[0])
	menu = []
	expect("the option is freed", held.get_ref(), null)
	expect("one made by a script", KreateLine.new().text, "")

func refuse() -> void:
	print("-- errors follow, on purpose")
	expect("no such area", Kreate.start("stal"), false)
	expect("no such variable", Kreate.start("stall", {prise = 3}), false)
	expect("a value of another type", Kreate.start("stall", {price = "three"}), false)
	expect("no menu", Kreate.pick(0), false)
	expect("no use waits", Kreate.resume(), false)
	expect("starts", Kreate.start("stall"), true)
	expect("runs already", Kreate.start("stall"), false)
	expect("no such option", Kreate.pick(2), false)
	expect_errors([
		"kreate: start: no area is called 'stal'",
		"kreate: start: the area stall has no variable 'prise'",
		"kreate: start: TypeMismatch",
		"kreate: start: RunActive",
	])
	Kreate.stop()
	heard.clear()

## Each listener hears the same order, whatever the ones before it call.
func call_from_handlers() -> void:
	var answers: Array[bool] = []
	var answer := func(options: Array[KreateOption]) -> void:
		answers.append(Kreate.pick(0 if options[0].available else 1))
	var early := func(_area: String) -> void: answers.append(Kreate.pick(1))
	Kreate.options.connect(answer)
	Kreate.run_started.connect(early)
	var second := Check.new()
	expect("starts", Kreate.start("stall"), true)
	var expected: Array[String] = [
		"start stall",
		"menu Buy a roll for 3 coins, Leave",
		"You kept 1.",
		"menu ~Buy a roll for 3 coins, Leave",
		"end stall",
	]
	expect("answers", answers, [false, true, true])
	expect("the second listener", second.heard, expected)
	expect_heard(expected)
	second.free()
	Kreate.options.disconnect(answer)
	Kreate.run_started.disconnect(early)

func never_end() -> void:
	var again := func(_area: String) -> void: Kreate.start("stall")
	var leave := func(_options: Array[KreateOption]) -> void: Kreate.pick(1)
	Kreate.run_finished.connect(again)
	Kreate.options.connect(leave)
	print("-- an error follows, on purpose")
	Kreate.start("stall")
	Kreate.run_finished.disconnect(again)
	Kreate.options.disconnect(leave)
	expect_errors(["kreate: 65536 signals from one call"])
	heard.clear()
	Kreate.stop()
