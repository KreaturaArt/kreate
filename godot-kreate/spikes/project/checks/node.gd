extends SceneTree
## M0.1: calls the method of a class written in Zig, and hears its signal.

func _initialize() -> void:
	var node := SpikeNode.new()
	var heard: Array[int] = []
	node.doubled.connect(func(result: int) -> void: heard.append(result))
	var result: int = node.double(21)
	print("double(21) = %d, the signal carried %s" % [result, heard])
	node.free()
	quit(0 if result == 42 and heard == [42] else 1)
