@tool
extends Node
## The debugger's tab Kreate, while a game runs from the editor: `debugged/fair.tscn`.

const DebuggerTabs := preload("res://addons/kreate/editor/debugger.gd")
const Dock := preload("res://addons/kreate/editor/dock.gd")

const EXPECTED: Array[String] = [
	"level fair",
	"talk(fair.fenn): square answers",
	"  fair.rumours has nothing to show",
	"  fair.rumours.ghost isn't playable: its 'needs' in line 33 doesn't hold",
	"run ended: nothing left in square",
	"talk(fair.fenn): fair.rumours answers",
	"run ended: nothing left in fair.rumours",
	"run started: stall",
	"use(fair.fenn, .herring) waits for the run to end",
	"happen(.curfew) was dropped: a run is active",
	"the game does fight()",
	"resume",
	"run ended: finished in stall",
	"use(fair.fenn, .herring): square answers",
	"run ended: nothing left in square",
	"happen(.dawn): no line answers it here",
	"run started: stall",
	"run ended: the game stopped it",
]

func _ready() -> void:
	while EditorInterface.get_resource_filesystem().is_scanning():
		await get_tree().process_frame
	var debugger: DebuggerTabs
	for found in EditorInterface.get_base_control().find_children("*", "EditorDock", true, false):
		if found is Dock:
			debugger = found._debugger
	EditorInterface.play_custom_scene("res://debugged/fair.tscn")
	for frame in 2000:
		await get_tree().create_timer(0.01).timeout
		if frame > 100 and not EditorInterface.is_playing_scene():
			break
	var rows: Array[String] = []
	for log in debugger.logs.values():
		for item: TreeItem in log.tree.get_root().get_children():
			rows.append(item.get_text(0))
			for child in item.get_children():
				rows.append("  " + child.get_text(0))
	var right := rows == EXPECTED
	if not right:
		printerr("the log\n  is        \n%s\n  should be \n%s" % ["\n".join(rows),
			"\n".join(EXPECTED)])
	print("debugger: ", "ok" if right else "failed")
	get_tree().quit(0 if right else 1)
