extends Node

## Exercises Boot, the mode menu, and the settlement-driven swap on the real map.

const EchoIslesOpening = preload("res://app/match/echo_isles_opening.gd")
const MatchModeMenu = preload("res://client/match/match_mode_menu.gd")
const DropModelChecks: GDScript = preload("res://tests/integration/echo_isles/drop_model_checks.gd")

var _failures: int = 0
var _checks: int = 0


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var packed: PackedScene = load("res://boot.tscn") as PackedScene
	var boot: Node = packed.instantiate()
	var tree: SceneTree = get_tree()
	tree.root.add_child(boot)
	tree.current_scene = boot

	_check_invalid_starts()
	var with_restart: bool = "--restart-swapped" in OS.get_cmdline_user_args()
	# Cache verification hashes all map and scene data. Give it its own budget.
	var menu_deadline: int = Time.get_ticks_msec() + 360000
	var next_status: int = Time.get_ticks_msec() + 30000
	while not tree.current_scene is MatchModeMenu and Time.get_ticks_msec() < menu_deadline:
		await tree.process_frame
		if Time.get_ticks_msec() >= next_status and is_instance_valid(tree.current_scene):
			var status: Label = tree.current_scene.get_node_or_null("%Status") as Label
			if status != null:
				print("EI asset preparation: " + status.text)
			next_status += 30000
	var menu: MatchModeMenu = tree.current_scene as MatchModeMenu
	if not _check(menu != null, "normal Boot reaches mode menu after asset preparation"):
		tree.quit(1)
		return
	var new_game: Button = menu.get_node("%NewGame") as Button
	new_game.pressed.emit()
	var side: OptionButton = menu.get_node("%Side") as OptionButton
	var play: Button = menu.get_node("%Play") as Button
	if not _check(play.is_visible_in_tree() and not play.disabled, "New Game exposes the single-player start button"):
		tree.quit(1)
		return
	var seats: GridContainer = menu.get_node("%Seats") as GridContainer
	if not _check(seats.get_child_count() == 15, "map supplies two rows with five columns"):
		tree.quit(1)
		return
	var opponent: OptionButton = seats.get_child(11) as OptionButton
	opponent.select(1)
	opponent.item_selected.emit(1)
	play.pressed.emit()
	_check(play.disabled and tree.current_scene == menu, "closed opponent prevents single-player start")
	opponent.select(0)
	opponent.item_selected.emit(0)
	_check(not play.disabled, "reopening the computer seat enables single-player start")
	side.select(1)
	side.item_selected.emit(1)
	play.pressed.emit()

	var game: GameMain = await _wait_for_game()
	if not _check(game != null, "normal menu and Loading reach a playable match"):
		tree.quit(1)
		return
	_check_opening(game, 1)
	DropModelChecks.verify(game, _check)
	var loading_deadline: int = Time.get_ticks_msec() + 5000
	while is_instance_valid(boot) and Time.get_ticks_msec() < loading_deadline:
		await tree.process_frame
	_check(not is_instance_valid(boot), "normal Loading finishes and releases Boot")

	if with_restart:
		var restarted: GameMain = await _check_restart(game, false, 1)
		if restarted != null:
			await _check_restart(restarted, true, 0)
	print("selftest_normal_startup: %s (%d checks)" % ["PASS" if _failures == 0 else "FAIL", _checks])
	tree.quit(0 if _failures == 0 else 1)


func _wait_for_game() -> GameMain:
	var tree: SceneTree = get_tree()
	var deadline: int = Time.get_ticks_msec() + 180000
	while Time.get_ticks_msec() < deadline:
		await tree.process_frame
		var game: GameMain = tree.current_scene as GameMain
		if game != null and game.is_session_ready() and game.has_playable_match():
			return game
	return null


func _check_opening(game: GameMain, expected_local_start: int) -> void:
	var session: GameSession = game.game_director.get_session()
	var opening: EchoIslesOpening = game.get_echo_isles_opening()
	var markers: Array[Dictionary] = MeleeBootstrap.collect_slocs(session.map_dir)
	var starts: Array[Dictionary] = EchoIslesOpening.new().resolve_starts(markers)
	_check(starts.size() == 2, "loaded map supplies distinct starts")
	if starts.size() != 2:
		return
	_check(session.local_player == 0 and opening.start_owner_for(0) == expected_local_start
		and session.start_marker_owners == Vector2i(expected_local_start, 1 - expected_local_start),
		"local slot is fixed while the start marker changes")
	var economy: Node = game.game_director.get_node_or_null("OpponentEconomy")
	_check(economy != null and int(economy.get("player_owner_id")) == 1
		and game.game_director.has_node("OpponentArmy"), "strategic AI owns only the opponent slot")
	for slot: int in range(2):
		var hall: Node3D = _hall_for(game, slot)
		var expected_start: int = expected_local_start if slot == 0 else 1 - expected_local_start
		var position: Dictionary = starts[expected_start]["position"]
		var expected: Vector2 = Vector2(float(position["x"]), float(position["y"]))
		_check(hall != null and Wc3Coords.godot_to_wc3_xy(hall.global_position).is_equal_approx(expected),
			"slot %d owns its hall at the expected map marker" % slot)
		var workers: int = 0
		for unit: Node in game.map_root.get_unit_layer().get_children():
			if CombatQuery.owner_of(unit) == slot and CombatQuery.type_id_of(unit) == "hpea":
				workers += 1
		var stock: PlayerStock = session.stocks.get(slot) as PlayerStock
		_check(workers == 5 and stock != null and stock.gold == PlayerStock.MELEE_GOLD
			and stock.lumber == PlayerStock.MELEE_LUMBER and stock.food_used == 5
			and stock.food_cap == PlayerStock.MELEE_TOWN_HALL_FOOD,
			"slot %d starts with five farmers and a fresh normal ledger" % slot)
	_check(session.stocks[0] != session.stocks[1], "player ledgers are separate instances")


func _check_restart(game: GameMain, swap_starts: bool, expected_start: int) -> GameMain:
	var session: GameSession = game.game_director.get_session()
	var home: Node3D = _hall_for(game, 0)
	var enemy: Node3D = _hall_for(game, 1)
	if not _check(home != null and enemy != null, "both halls exist before settlement"):
		return null
	# Use the actual damage/death path to reach the real result buttons quickly.
	var hit: Dictionary = game.game_director._damage_pipeline.apply({
		"attacker": enemy, "target": home, "dmgplus": 100000, "dice": 0, "sides": 1})
	if not _check(bool(hit.get("killed", false)), "fixture kills the final local building"):
		return null
	await get_tree().process_frame
	await get_tree().process_frame
	var result: Dictionary = session.get_match_result()
	var screen: Node = game.get_node_or_null("MatchResultScreen")
	var title: Label = screen.get("title_label") as Label if screen != null else null
	if not _check(result.get("winner_team", -1) == 1 and screen != null
		and title != null and title.text == "失败" and screen.can_process()
		and not game.can_process(), "settlement shows defeat and freezes the old match"):
		return null
	var button_name: String = "SwapStarts" if swap_starts else "Restart"
	var restart: Button = (screen.find_child(button_name, true, false) if swap_starts
		else screen.get("restart_button")) as Button
	if not _check(restart != null and not restart.disabled, "settlement offers " + button_name):
		return null
	restart.pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	var fresh: GameMain = await _wait_for_game()
	if not _check(fresh != null and not is_instance_valid(game), "old scene is replaced by a fresh playable match"):
		return null
	_check_opening(fresh, expected_start)
	var new_session: GameSession = fresh.game_director.get_session()
	_check(new_session != session and new_session.get_match_result().is_empty()
		and fresh.get_node_or_null("MatchResultScreen") == null, "new session has no previous result")
	var fresh_enemy: Node3D = _hall_for(fresh, 1)
	var fresh_home: Node3D = _hall_for(fresh, 0)
	_check(fresh.visible and fresh_home != null and fresh_home.is_visible_in_tree(),
		"restart reveals the ready local base")
	_check(fresh_enemy != null and not fresh_enemy.is_visible_in_tree(),
		"restart hides the enemy base before input can select it")
	return fresh


func _hall_for(game: GameMain, slot: int) -> Node3D:
	for unit: Node in game.map_root.get_unit_layer().get_children():
		if CombatQuery.owner_of(unit) == slot and CombatQuery.type_id_of(unit) == "htow":
			return unit as Node3D
	return null


func _check_invalid_starts() -> void:
	var opening: EchoIslesOpening = EchoIslesOpening.new()
	var first: Dictionary = {"owner": 0, "position": {"x": 10, "y": 20}}
	var overlapping: Dictionary = {"owner": 1, "position": {"x": 10, "y": 20}}
	_check(opening.resolve_starts([first]).is_empty(), "missing start has no random fallback")
	_check(opening.resolve_starts([first, overlapping]).is_empty(), "overlapping starts are rejected")


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures += 1
		push_error("EI normal startup: " + label)
	return ok
