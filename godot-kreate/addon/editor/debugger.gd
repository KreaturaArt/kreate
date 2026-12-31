@tool
extends EditorDebuggerPlugin
## The debugger's tab Kreate (spec §12.5.4): what the story of the running game does. Its rows come
## in messages from the extension's [code]debug_log.zig[/code].

const Log := preload("debugger_log.gd")

## By a session's ID, its tab.
var logs: Dictionary[int, Log] = {}

func _setup_session(session_id: int) -> void:
	var log := Log.new()
	logs[session_id] = log
	var session := get_session(session_id)
	session.started.connect(log.clear)
	session.add_session_tab(log)

func _has_capture(capture: String) -> bool:
	return capture == "kreate"

func _capture(message: String, data: Array, session_id: int) -> bool:
	if message != "kreate:log" or not logs.has(session_id):
		return false
	for row: Array in data:
		logs[session_id].add(row)
	return true
