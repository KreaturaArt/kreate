extends Check
## The story's language: Godot's, unless the game sets one.

func _ready() -> void:
	follow()
	set_one()
	change_during_a_menu()
	change_from_handlers()
	refuse()
	finish()

func follow() -> void:
	expect("the languages", Kreate.get_languages(), PackedStringArray(["en", "de", "de_AT"]))
	expect("the source's", Kreate.get_language(), "en")
	Kreate.start("show")
	expect_heard(["start show", "It shows Bell, and Rope.", "end show"])
	TranslationServer.set_locale("de_DE")
	expect("German", Kreate.get_language(), "de")
	Kreate.start("show")
	expect_heard(["start show", "Zu sehen: Glocke und Seil.", "end show"])
	expect("a value", Kreate.get_value("wares.rope.name"), "Seil")
	expect("a plural", Kreate.plural_of(2, "wares.rope.plural"), "Seilrollen")
	expect("a template", Kreate.render("wares.rope.label", {count = 1, rare = false}).text, "Noch 1 Rolle.")
	expect("its language", Kreate.render("wares.rope.label", {count = 1, rare = false}).language, "de")
	TranslationServer.set_locale("de_AT")
	expect("Austria's", Kreate.get_language(), "de_AT")
	TranslationServer.set_locale("fr")
	expect("one it doesn't have", Kreate.get_language(), "en")
	expect("its direction", Kreate.is_right_to_left(), false)

func set_one() -> void:
	expect("sets one", Kreate.set_language("de"), true)
	expect("the one set", Kreate.get_language(), "de")
	TranslationServer.set_locale("en")
	expect("it stays", Kreate.get_language(), "de")
	expect("follows again", Kreate.set_language(""), true)
	expect("Godot's", Kreate.get_language(), "en")

func change_during_a_menu() -> void:
	Kreate.start("stall")
	heard.clear()
	Kreate.set_language("de_AT")
	expect_heard(["menu Eine Semmel für 3 Münzen kaufen, Gehen"])
	var save := Kreate.save_state()
	Kreate.set_language("de")
	expect_heard(["menu Ein Brötchen für 3 Münzen kaufen, Gehen"])
	expect("a save knows no language", Kreate.save_state(), save)
	Kreate.pick(0)
	expect("a line", heard.slice(0, 1), ["Dir bleiben 4."])
	Kreate.stop()
	heard.clear()
	Kreate.set_language("")

## A pick that a handler made waits for its step, and the language for the pick.
func change_from_handlers() -> void:
	var change := func(_options: Array[KreateOption]) -> void:
		if Kreate.get_language() == "de":
			return
		expect("picks", Kreate.pick(0), true)
		expect("sets one", Kreate.set_language("de"), true)
		expect("not yet", Kreate.get_language(), "en")
	Kreate.options.connect(change)
	Kreate.start("stall")
	Kreate.options.disconnect(change)
	expect_heard(["start stall", "menu Buy a roll for 3 coins, Leave", "You kept 1.",
		"menu ~Ein Brötchen für 3 Münzen kaufen, Gehen"])
	Kreate.stop()

	# In the middle of a step.
	Kreate.set_language("")
	Kreate.bind_routine("give")
	var within := func(_routine: String, _arguments: Array, _waits: bool) -> void:
		Kreate.set_language("de")
		expect("not yet", Kreate.get_language(), "en")
	Kreate.host_call.connect(within)
	Kreate.start("bargain")
	expect("after the step", Kreate.get_language(), "de")
	expect("the menu", heard.slice(-1), ["menu Gehen"])
	Kreate.host_call.disconnect(within)
	Kreate.stop()
	heard.clear()
	Kreate.set_language("")

func refuse() -> void:
	print("-- an error follows, on purpose")
	expect("none of the story's", Kreate.set_language("fr"), false)
	expect_errors(["kreate: set_language: the story isn't in 'fr'"])
