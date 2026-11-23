extends Node

const EchoIslesOpening = preload("res://app/match/echo_isles_opening.gd")

var old_game: Node
var packed: PackedScene
var settings: Dictionary = {}
var players: Array = []
var opening: EchoIslesOpening

func _ready() -> void:
	call_deferred("_replace")

func _replace() -> void:
	if not is_instance_valid(old_game) or packed == null:
		queue_free()
		return
	var replacement: Node = packed.instantiate()
	if replacement is GameMain:
		var game: GameMain = replacement as GameMain
		game.configure_match(settings)
		if opening != null:
			game.configure_echo_isles(opening,
				int(settings["local_player"]), bool(settings["enable_opponent_economy"]))
			# The replacement has no loading screen. Reveal it after fog is installed.
			game.hide()
			game.session_ready.connect(game.show, CONNECT_ONE_SHOT)
		game.wire_external_hooks()
	else:
		var director: Node = replacement.get_node_or_null("GameDirector")
		if director != null:
			for key in settings:
				director.set(key, settings[key])
	var parent: Node = old_game.get_parent()
	var tree: SceneTree = get_tree()
	var was_current: bool = tree.current_scene == old_game
	var game_name: StringName = old_game.name
	# 先完成旧场景清理，再允许新场景初始化；避免旧节点清理污染新局。
	old_game.free()
	for player in players:
		HeroDeathRegistry.clear_owner(int(player))
	replacement.name = game_name
	parent.add_child(replacement)
	if was_current:
		tree.current_scene = replacement
	queue_free()
