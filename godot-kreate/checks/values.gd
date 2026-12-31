extends Check
## Values by their paths, and what the game does for the story: extern functions and routines.

func _ready() -> void:
	Kreate.host_call.connect(func(routine: String, arguments: Array, waits: bool) -> void:
		heard.append("%s %s %s" % [routine, arguments, waits]))
	read_and_set()
	refuse()
	leave_unbound()
	bind()
	send_from_a_routine()
	set_during_a_menu()
	outlive_an_object()
	finish()

func read_and_set() -> void:
	expect("a number", Kreate.get_value("coins"), 7)
	expect("a history", Kreate.get_value("stall.welcome"), false)
	expect("an item", Kreate.get_value("carrying"), &"herring")
	expect("an item's type", typeof(Kreate.get_value("carrying")), TYPE_STRING_NAME)
	expect("nothing", Kreate.get_value("coin"), null)
	expect("data", Kreate.get_value("wares.rope.name"), "Rope")
	expect("a data number", Kreate.get_value("wares.rope.price"), 4)
	expect("one", Kreate.plural_of(1, "wares.rope.plural"), "coil of rope")
	expect("more", Kreate.plural_of(3, "wares.rope.plural"), "coils of rope")

	expect("sets a number", Kreate.set_value("coins", 9), true)
	expect("the number", Kreate.get_value("coins"), 9)
	expect("sets items", Kreate.set_value("carrying", [&"roll", &"herring"]), true)
	var items: Array[StringName] = Kreate.get_items("carrying")
	expect("the items", items, [&"herring", &"roll"] as Array[StringName])
	expect("the set", Kreate.get_value("carrying"), items)
	expect("sets one item", Kreate.set_value("carrying", &"roll"), true)
	expect("the one item", Kreate.get_items("carrying"), [&"roll"] as Array[StringName])
	expect("sets none", Kreate.set_value("carrying", []), true)
	expect("no items", Kreate.get_value("carrying"), [] as Array[StringName])

func refuse() -> void:
	print("-- errors follow, on purpose")
	expect("no variable", Kreate.set_value("coin", 1), false)
	expect("another type", Kreate.set_value("coins", 1.5), false)
	expect("no item", Kreate.set_value("carrying", &"rol"), false)
	expect("no value of the story's", Kreate.set_value("coins", Vector2.ZERO), false)
	expect("no single value", Kreate.get_value("wares.rope"), null)
	expect("no items", Kreate.get_items("coins"), [] as Array[StringName])
	expect("no plural", Kreate.plural_of(1, "wares.rope.name"), "")
	expect("no extern function", Kreate.bind_function("coins", func() -> int: return 1), false)
	expect("no function", Kreate.bind_function("give", func() -> int: return 1), false)
	expect("no routine", Kreate.bind_routine("health"), false)
	expect("no callable", Kreate.bind_function("health", Callable()), false)
	expect_errors([
		"kreate: set_value: no variable is called 'coin'",
		"kreate: set_value: coins: TypeMismatch",
		"kreate: set_value: carrying: ValueUnknown",
		"kreate: set_value: coins: ValueUnknown",
		"kreate: get_value: 'wares.rope' is no single value",
		"kreate: get_items: 'coins' holds no items",
		"kreate: plural_of: wares.rope.name: TypeMismatch",
		"kreate: bind_function: no extern function or routine is called 'coins'",
		"kreate: bind_function: a routine is bound with bind_routine",
		"kreate: bind_routine: a function is bound with bind_function",
		"kreate: bind_function: the callable is of no method that exists",
	])
	expect("nothing was set", Kreate.get_value("coins"), 9)

func leave_unbound() -> void:
	Kreate.start("bargain")
	expect_heard([
		"start bargain",
		"You have 10 left, and 9 coins.",
		"Nothing changes hands.",
		"Now 9 coins.",
		"They let it be.",
		"It is over.",
		"menu Leave",
	])
	Kreate.stop()
	heard.clear()

func luck(what: StringName, by: int) -> float:
	return 0.9 if what == &"herring" and by == 3 else 0.0

## The game does its part: the next line reads what it set, and the story waits for its fight.
func bind() -> void:
	expect("binds", Kreate.bind_function("health", func() -> int: return 3), true)
	expect("binds a method", Kreate.bind_function("luck", luck), true)
	expect("binds a routine", Kreate.bind_routine("give"), true)
	expect("binds a waiting one", Kreate.bind_routine("fight"), true)
	var pay := func(routine: String, arguments: Array, _waits: bool) -> void:
		if routine == "give":
			Kreate.set_value("coins", Kreate.get_value("coins") - arguments[1])
	Kreate.host_call.connect(pay)
	Kreate.start("bargain")
	expect_heard([
		"start bargain",
		"You have 3 left, and 9 coins.",
		"give [&\"roll\", 2] false",
		"Now 7 coins.",
		"Lucky.",
		"fight [\"a brute\"] true",
	])
	expect("resumes", Kreate.resume(), true)
	expect_heard(["It is over.", "menu Leave"])
	expect("resumes no more", Kreate.resume(), false)
	Kreate.stop()
	heard.clear()

	# A fight that is over at once.
	var win := func(_routine: String, _arguments: Array, waits: bool) -> void:
		if waits:
			expect("resumes at once", Kreate.resume(), true)
	Kreate.host_call.connect(win)
	Kreate.start("bargain")
	expect("goes on", heard.slice(-3), ["fight [\"a brute\"] true", "It is over.", "menu Leave"])
	Kreate.stop()
	Kreate.host_call.disconnect(win)
	Kreate.host_call.disconnect(pay)
	heard.clear()

## Its handler runs in the middle of a step: what it sends waits until the step is over.
func send_from_a_routine() -> void:
	Kreate.unbind("fight")
	var answers: Array[Variant] = []
	var call := func(_routine: String, _arguments: Array, _waits: bool) -> void:
		answers.append(Kreate.happen(&"fireworks"))
		answers.append(Kreate.happen(&"rain", {}, null, true))
		answers.append(Kreate.happen(&"rain"))
	Kreate.host_call.connect(call)
	Kreate.start("bargain")
	expect("answers", answers, [KreateDirector.QUEUED, KreateDirector.DROPPED,
		KreateDirector.QUEUED])
	expect("the bark comes after the step", heard.slice(-3),
		["It is over.", "menu Leave", "bark wren (): Oh!"])
	heard.clear()
	Kreate.pick(0)
	expect_heard(["end bargain", "start rain", "It rained.", "end rain"])
	Kreate.host_call.disconnect(call)

	var leave := func(_routine: String, _arguments: Array, _waits: bool) -> void: Kreate.stop()
	Kreate.host_call.connect(leave)
	Kreate.start("bargain")
	# The menu went before its signal was sent.
	expect("stops after the step", heard.slice(-2), ["It is over.", "end bargain"])
	expect("nothing runs", Kreate.is_running(), false)
	Kreate.host_call.disconnect(leave)
	heard.clear()

func set_during_a_menu() -> void:
	Kreate.set_value("coins", 1)
	Kreate.start("stall")
	expect("too dear", heard.slice(-1), ["menu ~Buy a roll for 3 coins, Leave"])
	heard.clear()
	Kreate.set_value("coins", 5)
	expect_heard(["menu Buy a roll for 3 coins, Leave"])
	Kreate.set_value("coins", 6)
	expect_heard([])
	Kreate.stop()
	heard.clear()

func outlive_an_object() -> void:
	var meter := Meter.new()
	Kreate.bind_function("health", meter.value)
	Kreate.start("bargain")
	expect("a meter's", heard.slice(1, 2), ["You have 1 left, and 6 coins."])
	Kreate.stop()
	expect_errors(["kreate: set_value: not from a bound function, which may only read"])
	heard.clear()
	meter.free()
	Kreate.start("bargain")
	expect("the fallback", heard.slice(1, 2), ["You have 10 left, and 6 coins."])
	Kreate.stop()
	expect_errors(["kreate: the extern function 'health' has its fallback"])
	heard.clear()
	Kreate.bind_function("health", func() -> String: return "a lot")
	Kreate.start("bargain")
	expect("the run stops", heard, ["start bargain", "end bargain"])
	expect_errors(["kreate: the story: TypeMismatch in 'bargain.deal'"])
	Kreate.unbind("health")
	heard.clear()

class Meter:
	extends Object

	func value() -> int:
		if Kreate.set_value("coins", 100):
			return 0
		return Kreate.get_value("coins") - 5
