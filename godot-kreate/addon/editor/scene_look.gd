@tool
extends RefCounted
## The story's actors in the scene that is open: which nodes are whose, and what is wrong.

## The scene's root, or null.
var root: Node
## The level that the scene loads: its file's name (spec §8.9.1).
var level := ""
## By an actor's handle, its nodes in the tree's order, as an [code]Array[Node][/code].
var nodes: Dictionary[String, Array] = {}

func _init(scene: Node, actors: Array[Dictionary]) -> void:
	root = scene
	for actor in actors:
		if not actor.handle.is_empty():
			nodes[actor.handle] = [] as Array[Node]
	if root == null:
		return
	level = root.scene_file_path.get_file().get_basename()
	if level.is_empty():
		level = root.name
	for node in _all():
		for group in node.get_groups():
			if nodes.has(String(group)):
				nodes[String(group)].append(node)

## The node, and every node below it.
func _all() -> Array[Node]:
	var all: Array[Node] = [root]
	all.append_array(root.find_children("*", "", true, false))
	return all

## The actor of [param node], or an empty dictionary.
func actor_of(node: Node, actors: Array[Dictionary]) -> Dictionary:
	for actor in actors:
		if not actor.handle.is_empty() and node.is_in_group(actor.handle):
			return actor
	return {}

## What is wrong, each with its [code]text[/code] and either a [code]node[/code] or the actor's
## [code]file[/code] and [code]line[/code].
func problems(actors: Array[Dictionary]) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	# Without an actor there is no story, or none that links.
	if root == null or actors.is_empty():
		return found
	for actor in actors:
		if actor.handle.is_empty():
			continue
		var own := nodes[actor.handle]
		var kind := "prop" if actor.is_prop else "character"
		if own.is_empty() and actor.level == level:
			found.append({"text": "the %s %s has no node in this scene: no node is in the group %s" % [
				kind, actor.path, actor.handle], "file": actor.file, "line": actor.line})
		if actor.is_prop and own.size() > 1:
			found.append({"text": "%d nodes are in the group of the prop %s: one is meant" % [
				own.size(), actor.path], "node": own[1]})
		for node: Node in own:
			found.append_array(_missing_animations(actor, node))
	for node in _all():
		if not node.is_in_group("kreate_near"):
			continue
		var parent := node.get_parent() if node != root else null
		var owned := actor_of(parent, actors) if parent != null else {}
		if owned.is_empty() or owned.is_prop:
			found.append({"text": "the zone %s is in kreate_near, and its parent is no character's" %
				root.get_path_to(node), "node": node})
	return found

func _missing_animations(actor: Dictionary, node: Node) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var players := node.find_children("*", "AnimationPlayer", false, false)
	if players.is_empty():
		return found
	for tone: String in actor.tones:
		if not players.any(func(player: AnimationPlayer) -> bool: return player.has_animation(tone)):
			found.append({"text": "%s speaks (%s), and its AnimationPlayer has no such animation" % [
				actor.path, tone], "node": players[0]})
	return found
