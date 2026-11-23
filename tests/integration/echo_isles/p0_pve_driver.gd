extends Node

## Drives the normal menu and one player seat through existing game commands.

const ECONOMY = preload("expedition_economy.gd")
const ARMY = preload("res://packages/gameplay/features/ai/logic/player_army_ai.gd")
const MENU = preload("res://client/match/match_mode_menu.gd")
const DAMAGE_TYPES: Array[String] = ["htow", "hkee", "hcas", "hhou", "hbar", "halt", "hbla"]

const HERO_ROUTE = preload("hero_route.gd")
var _route: Node
var _army: Node
var _expect_ai: bool
var _results: int
var _router: CommandRouter
var _next_command: float = 2.0

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var deadline: int = Time.get_ticks_msec() + 300000
	while not get_tree().current_scene is MENU and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if not get_tree().current_scene is MENU:
		_fail("menu timeout")
		return
	var menu: Control = get_tree().current_scene
	var new_game: Button = menu.get_node("%NewGame") as Button
	new_game.pressed.emit()
	var play: Button = menu.get_node("%Play") as Button
	if play.disabled:
		_fail("normal menu PvE unavailable")
		return
	play.pressed.emit()
	var game: GameMain = await _wait_for_game(null)
	if game == null:
		_fail("normal opening timeout")
		return
	_expect_ai = "--p0-ai-win" in OS.get_cmdline_user_args()
	var session: GameSession = game.game_director.get_session()
	var stock: PlayerStock = session.stocks[0]
	if not _opening_stock(stock):
		_fail("normal initial stock")
		return
	var units: Node = game.map_root.get_unit_layer()
	var human_hall: Node3D = _find(units, 0, "htow")
	var enemy_hall: Node3D = _find(units, 1, "htow")
	if human_hall == null or enemy_hall == null:
		_fail("two halls missing")
		return
	print("EI_PVE natural opening slot=0 gold=", stock.gold, " lumber=", stock.lumber, " food=", stock.food_used, "/", stock.food_cap)
	session.match_finished.connect(_count_result)
	game.game_director._damage_pipeline.damage_applied.connect(_record_damage)
	if not _expect_ai:
		_install_seat_driver(game, units, stock, Wc3Coords.godot_to_wc3_xy(enemy_hall.global_position))
		_route = HERO_ROUTE.new()
		add_child(_route)
		_route.configure(game, _router, enemy_hall)
	var elapsed: float = 0.0
	var next_report: float = 30.0
	var max_hero_level: int = 0
	var started_ms: int = Time.get_ticks_msec()
	deadline = started_ms + 1250000
	while session.get_match_result().is_empty() and elapsed < 1500.0 and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		elapsed += get_process_delta_time()
		if elapsed >= _next_command and session.get_match_result().is_empty():
			_next_command = elapsed + 2.0
			if not _expect_ai:
				if _route.complete:
					_army.set_process(true)
					_follow_up(game, units, stock)
				else:
					_route.advance()
		var hero: Node3D = _find(units, 0, "Hamg")
		if hero != null:
			max_hero_level = maxi(max_hero_level, AbilityCatalog.hero_level_of(hero))
		if elapsed >= next_report:
			next_report += 30.0
			print("EI_PVE progress sim_s=", snappedf(elapsed, 0.1), " stock=", stock.gold, "/", stock.lumber, " food=", stock.food_used, "/", stock.food_cap, " units=", _counts(units), " hero_level=", max_hero_level)
	await get_tree().process_frame
	var screen: Node = game.get_node_or_null("MatchResultScreen")
	var title: String = screen.title_label.text if screen != null else ""
	var result: Dictionary = session.get_match_result()
	print("EI_PVE natural end result=", result, " notifications=", _results, " title=", title, " hero_level=", max_hero_level, " sim_s=", elapsed)
	var stop_reason: String = "settled"
	if result.is_empty():
		stop_reason = "simulation_limit" if elapsed >= 1500.0 else "wall_clock_limit"
	print("EI_P0 observation stop=", stop_reason, " wall_ms=", Time.get_ticks_msec() - started_ms, " route_complete=", not _expect_ai and _route.complete)
	var expected_team: int = 1 if _expect_ai else 0
	var expected_title: String = "失败" if _expect_ai else "胜利"
	if result.get("winner_team", -1) != expected_team or _results != 1 or title != expected_title or (not _expect_ai and not _route.complete):
		_fail("player-seat natural victory")
		return
	print("EI_P0 AI_NATURAL_WIN PASS" if _expect_ai else "EI_P0 HERO_NATURAL_WIN PASS")
	get_tree().quit(0)

func _wait_for_game(old: GameMain) -> GameMain:
	var deadline: int = Time.get_ticks_msec() + 300000
	while Time.get_ticks_msec() < deadline:
		if get_tree().current_scene is GameMain and (not is_instance_valid(old) or get_tree().current_scene != old):
			var game: GameMain = get_tree().current_scene as GameMain
			if game.is_session_ready() and game.has_playable_match() and game.visible:
				return game
		await get_tree().process_frame
	return null

func _install_seat_driver(game: GameMain, units: Node, stock: PlayerStock, public_start: Vector2) -> void:
	var router: CommandRouter = game.create_lan_command_router(0)
	_router = router
	var economy: Node = ECONOMY.new()
	economy.configure(router, units, game.lan_tree_registry(), 0)
	economy.stock = stock
	economy.pathing = game.map_root.get_pathing_map()
	economy.path_query = game.game_director._path_query_ref()
	economy.gold_workers = 5
	economy.desired_workers = 10
	economy.desired_footmen = 13
	economy.supply_buffer = 3
	game.game_director.add_child(economy)
	var army: Node = ARMY.new()
	army.router = router
	army.unit_host = units
	army.scout_position = public_start
	army.observe_enemies = game.game_director._opponent_ai.observe_enemies.bind(0)
	army.item_service = game.game_director._item_service
	army.launch_count = 7
	army.defense_radius = 2000.0
	game.game_director.add_child(army)
	_army = army
	_army.set_process(false)

func _opening_stock(stock: PlayerStock) -> bool:
	return stock.gold == 500 and stock.lumber == 150 and stock.food_used == 5 and stock.food_cap == 12

func _find(units: Node, owner: int, type_id: String) -> Node3D:
	for unit: Node in units.get_children():
		if unit is Node3D and CombatQuery.owner_of(unit) == owner and CombatQuery.type_id_of(unit) == type_id and CombatQuery.is_alive_in_world(unit):
			return unit as Node3D
	return null

func _counts(units: Node) -> Dictionary:
	var result: Dictionary = {}
	for unit: Node in units.get_children():
		var owner: int = CombatQuery.owner_of(unit)
		if owner not in [0, 1] or not CombatQuery.is_alive_in_world(unit):
			continue
		var key: String = "%d/%s" % [owner, CombatQuery.type_id_of(unit)]
		result[key] = int(result.get(key, 0)) + 1
	return result

func _count_result(_result: Dictionary) -> void:
	_results += 1

func _record_damage(hit: Dictionary) -> void:
	if not hit.get("killed", false):
		return
	var target: Node3D = hit.get("target") as Node3D
	var actor: Node3D = hit.get("attacker") as Node3D
	if is_instance_valid(target) and is_instance_valid(actor) and CombatQuery.type_id_of(target) in DAMAGE_TYPES:
		print("EI_PVE building kill target=", CombatQuery.type_id_of(target), " owner=", CombatQuery.owner_of(target), " attacker=", CombatQuery.type_id_of(actor), " attacker_owner=", CombatQuery.owner_of(actor))

func _fail(reason: String) -> void:
	push_error("EI_PVE FAIL " + reason)
	get_tree().quit(1)


## Revives a casualty through the paid production path and directs nearby troops to visible buildings.
func _follow_up(game: GameMain, units: Node, stock: PlayerStock) -> void:
	var director: GameDirector = game.game_director
	var altar: Node3D = _find(units, 0, "halt")
	if altar != null and not UnitLife.is_under_construction(altar) and HeroDeathRegistry.dead_count(0) > 0:
		var before_gold: int = stock.gold
		var before_lumber: int = stock.lumber
		if director._ensure_production_module().issue_revive(altar, "Hamg", 0):
			print("EI_PVE paid revive gold_delta=", stock.gold - before_gold, " lumber_delta=", stock.lumber - before_lumber)
	var troops: Array[Node3D] = []
	for unit: Node3D in _router.filter_controllable(units.get_children()):
		if CombatQuery.type_id_of(unit) in ["hfoo", "Hamg"] and CombatQuery.is_alive_in_world(unit):
			troops.append(unit)
	if troops.size() < 5:
		return
	var visible_enemies: Array[Node3D] = director._opponent_ai.observe_enemies(0)
	for enemy: Node3D in visible_enemies:
		if BuildingCatalog.is_building(CombatQuery.type_id_of(enemy)):
			continue
		for troop: Node3D in troops:
			if CombatQuery.distance_wc3(troop, enemy) < 750.0:
				return
	for enemy: Node3D in visible_enemies:
		if not BuildingCatalog.is_building(CombatQuery.type_id_of(enemy)):
			continue
		var nearby: Array[Node3D] = []
		for troop: Node3D in troops:
			if CombatQuery.distance_wc3(troop, enemy) < 1000.0:
				nearby.append(troop)
		if nearby.size() >= 2:
			_router.issue_attack_target(nearby, enemy, UnitOrder.Source.PLAYER_AI)
			return
