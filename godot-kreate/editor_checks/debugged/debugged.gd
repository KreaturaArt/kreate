extends Node
## A game that the editor runs, for the debugger's tab: it sends events and quits.

func _ready() -> void:
	var kreate := get_node("/root/Kreate")
	kreate.bind_routine("fight")
	kreate.talk($Fenn)
	kreate.set_value("coins", 9)
	kreate.talk($Fenn)
	kreate.start("stall")
	kreate.use($Fenn, &"herring")
	kreate.happen(&"curfew", {}, null, true)
	kreate.pick(1)
	kreate.resume()
	kreate.pick(2)
	kreate.happen(&"dawn")
	kreate.start("stall")
	kreate.stop()
	await get_tree().create_timer(0.3).timeout
	get_tree().quit()
