extends Check
## The state as a whole: saved, loaded, set back; data files replaced; text templates rendered.

const ROPE := """{
    "rope": .{
        .name = "Hawser",
        .plural = ["hawser", "hawsers"],
        .price = 7,
        .label = "{count} left",
    },
%s}"""
const BELL := """    "bell": .{
        .name = "Gong",
        .plural = ["gong", "gongs"],
        .price = 1,
        .label = "{note}",
    },
"""

func _ready() -> void:
	Kreate.host_call.connect(func(routine: String, arguments: Array, waits: bool) -> void:
		heard.append("%s %s %s" % [routine, arguments, waits]))
	load_an_idle_story()
	load_a_menu()
	load_a_use()
	refuse()
	set_back()
	render()
	replace_a_file()
	finish()

func load_an_idle_story() -> void:
	Kreate.set_value("coins", 30)
	var save := Kreate.save_state()
	expect("a save", save.is_empty(), false)
	Kreate.set_value("coins", 1)
	expect("loads", Kreate.load_state(save), true)
	expect("the coins", Kreate.get_value("coins"), 30)
	expect_heard([])
	expect("the same save", Kreate.save_state(), save)
	expect("nothing was dropped", Kreate.get_dropped(), PackedStringArray())

func load_a_menu() -> void:
	Kreate.start("stall")
	var save := Kreate.save_state()
	Kreate.pick(0)
	heard.clear()
	expect("loads", Kreate.load_state(save), true)
	expect_heard(["end stall", "start stall", "menu Buy a roll for 3 coins, Leave"])
	expect("the coins", Kreate.get_value("coins"), 30)
	expect("picks", Kreate.pick(1), true)
	expect_heard(["end stall"])

	# From a handler: what waited to be heard was the other state's.
	var loads := func(line: KreateLine) -> void:
		if line.text.begins_with("You kept"):
			expect("loads", Kreate.load_state(save), true)
	Kreate.line.connect(loads)
	Kreate.start("stall")
	heard.clear()
	Kreate.pick(0)
	expect_heard(["You kept 27.", "end stall", "start stall", "menu Buy a roll for 3 coins, Leave"])
	Kreate.line.disconnect(loads)
	Kreate.stop()
	heard.clear()

func load_a_use() -> void:
	Kreate.bind_routine("fight")
	Kreate.start("bargain")
	var save := Kreate.save_state()
	Kreate.stop()
	heard.clear()
	expect("loads", Kreate.load_state(save), true)
	expect_heard(["start bargain", "fight [\"a brute\"] true"])
	expect("resumes", Kreate.resume(), true)
	expect_heard(["It is over.", "menu Leave"])
	expect("the level is set again", Kreate.happen(&"rain"), KreateDirector.QUEUED)
	Kreate.stop()
	heard.clear()

func refuse() -> void:
	print("-- errors follow, on purpose")
	expect("no save", Kreate.load_state("no save".to_utf8_buffer()), false)
	expect("no folder", Kreate.reset(["evens"]), false)
	Kreate.start("stall")
	expect("a run is active", Kreate.reset(["events"]), false)
	Kreate.stop()
	heard.clear()
	var early := func(_options: Array[KreateOption]) -> void:
		Kreate.pick(1)
		expect("the pick waits", Kreate.save_state(), PackedByteArray())
	Kreate.options.connect(early)
	Kreate.start("stall")
	Kreate.options.disconnect(early)
	Kreate.bind_routine("give")
	var within := func(_routine: String, _arguments: Array, waits: bool) -> void:
		if not waits:
			expect("within a step", Kreate.save_state(), PackedByteArray())
	Kreate.host_call.connect(within)
	Kreate.start("bargain")
	Kreate.host_call.disconnect(within)
	Kreate.stop()
	Kreate.unbind("give")
	heard.clear()
	expect_errors([
		"kreate: load_state: SaveInvalid",
		"kreate: reset: UnknownPath",
		"kreate: reset: RunActive",
		"kreate: save_state: StepPending",
		"kreate: save_state: not from a handler of host_call",
	])

func set_back() -> void:
	Kreate.start("events.rain_here")
	expect("seen", Kreate.get_value("events.rain_here"), true)
	expect("resets", Kreate.reset(["events"]), true)
	expect("not seen", Kreate.get_value("events.rain_here"), false)
	expect("the coins stay", Kreate.get_value("coins"), 30)
	Kreate.seed(7)
	var save := Kreate.save_state()
	Kreate.seed(8)
	expect("another seed", Kreate.save_state() == save, false)
	Kreate.seed(7)
	expect("the same seed", Kreate.save_state(), save)
	heard.clear()

func render() -> void:
	var line := Kreate.render("wares.rope.label", {count = 2, rare = true})
	expect("the text", line.text, "2 coils left. Rare.")
	expect("the spans", line.spans, [{start = 14, end = 19, style = &""}])
	expect("the language", line.language, "en")
	expect("nobody says it", line.speaker, null)
	expect("one", Kreate.render("wares.rope.label", {count = 1, rare = false}).text, "1 coil left.")
	expect("a text", Kreate.render("wares.bell.label", {note = "Ünal's"}).text, "Ünal's")
	print("-- errors follow, on purpose")
	expect("no template", Kreate.render("wares.rope.name"), null)
	expect("no slot", Kreate.render("wares.rope.label", {coun = 1}), null)
	expect("no value for a slot", Kreate.render("wares.rope.label", {count = Vector2.ZERO}), null)
	expect_errors([
		"kreate: render: wares.rope.name: NoTextTemplate",
		"kreate: render: wares.rope.label: UnknownSlot: coun",
		"kreate: render: the slot 'count' takes a number",
	])

## A mod's file, and the bundle of its texts in German that `kreate build --mod` made of it.
func translate_a_mod(harbour: PackedByteArray) -> void:
	var file := FileAccess.get_file_as_string("res://mods/harbour/wares.ziggy")
	expect("the mod's file", Kreate.set_data("wares", file), true)
	Kreate.set_language("de")
	expect("not translated yet", Kreate.get_value("wares.rope.name"), "Tarred rope")
	expect("translates", Kreate.translate_data("wares", harbour), true)
	expect("in German", Kreate.get_value("wares.rope.name"), "Geteertes Seil")
	expect("the story's own", Kreate.get_value("wares.bell.name"), "Glocke")
	expect("no translations", Kreate.translate_data("wares", []), true)
	expect("not translated", Kreate.get_value("wares.rope.name"), "Tarred rope")
	Kreate.set_language("")

func replace_a_file() -> void:
	var harbour := FileAccess.get_file_as_bytes("res://mods/harbour.kreate.bin")
	Kreate.start("show")
	expect_heard(["start show", "It shows Bell, and Rope.", "end show"])
	expect("replaces", Kreate.set_data("wares", ROPE % BELL), true)
	expect("nothing was dropped", Kreate.get_dropped(), PackedStringArray())
	expect("replaces again", Kreate.set_data("wares", ROPE % BELL), true)
	Kreate.start("show")
	expect_heard(["start show", "It shows Gong, and Hawser.", "end show"])
	expect("the price", Kreate.get_value("wares.rope.price"), 7)
	expect("a template", Kreate.render("wares.rope.label", {count = 2}).text, "2 left")

	print("-- errors follow, on purpose")
	expect("not of the schema", Kreate.set_data("wares", "{ \"rope\": .{ .name = 1 } }"), false)
	expect("no such file", Kreate.set_data("ware", "{}"), false)
	expect("no pack", Kreate.translate_data("wares", [PackedByteArray([1, 2, 3])]), false)
	expect("no bytes", Kreate.translate_data("wares", ["de"]), false)
	expect("no bundle", Kreate.translate_data("wares", PackedByteArray([1, 2, 3])), false)
	expect("another file's", Kreate.translate_data("wares", harbour), false)
	expect("no packs", Kreate.translate_data("wares", "de"), false)
	expect("the one before stays", Kreate.get_value("wares.rope.price"), 7)
	expect_errors([
		"kreate: set_data: wares:1:",
		"kreate: set_data: ware: UnknownPath",
		"kreate: translate_data: pack 0: NotADataPack",
		"kreate: translate_data: each pack is a PackedByteArray",
		"kreate: translate_data: NotABundle",
		"kreate: translate_data: wares: PackOfAnotherFile",
		"kreate: translate_data: the packs are a mod's bundle, a PackedByteArray",
	])
	translate_a_mod(harbour)
	expect("clears", Kreate.clear_data("wares"), true)
	expect("the story's own", Kreate.get_value("wares.rope.price"), 4)
	print("-- an error follows, on purpose")
	expect("nothing to translate", Kreate.translate_data("wares", []), false)
	expect_errors(["kreate: translate_data: wares: DataNotReplaced"])

	# A variable holds an entry that only the replacement has.
	Kreate.set_data("wares", ROPE % (BELL + BELL.replace("bell", "net").replace("Gong", "Net")))
	Kreate.start("show_other", {key = "net"})
	var save := Kreate.save_state()
	expect_heard(["start show_other", "It shows Net.", "end show_other"])
	print("-- warnings follow, on purpose")
	expect("clears", Kreate.clear_data("wares"), true)
	expect("what was dropped", Kreate.get_dropped(), PackedStringArray(["variable shown"]))
	expect("its starting value", Kreate.get_value("shown.name"), "Bell")
	expect("loads", Kreate.load_state(save), true)
	expect("what was dropped", Kreate.get_dropped(), PackedStringArray(["value shown"]))
	expect_errors([
		"kreate: clear_data: dropped what the story no longer has, 1 in all",
		"kreate: load_state: dropped what the story no longer has, 1 in all",
	])
