extends Node
## Plays one ENet match from menu buttons; both seats act only through normal commands.
const ROOM = preload("res://app/match/lan_move_lab.gd")
const MENU = preload("res://client/match/match_mode_menu.gd")
const ECONOMY = preload("expedition_economy.gd")
const CAMP := Vector2(-3307, 4359)
var _winner: int = -1
var _results: int
var _picked: bool
var _creep_kills: int
var _turns: int
var _seconds: float
var _old_world: WeakRef

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var host: bool = "--p0-host" in OS.get_cmdline_user_args()
	var room: ROOM = await _open_room(host)
	if room == null or not await _wait_live(room, host):
		_fail("menu room failed to activate")
		return
	var slot: int = 0 if host else 1
	var hall_id: int = 90000 + slot * 100
	if not await _wait(func() -> bool: return room._board._units.has(hall_id) and room._board._units.has(hall_id + 1), 30000):
		_fail("first playable projection")
		return
	var initial: int = room._match_id
	var home: Vector2 = room._board._units[hall_id].position
	room._round.settled.connect(_result)
	if host:
		_old_world = weakref(room._game)
		_begin_host(room)
	else:
		if not await _guest_opening(room):
			_fail("guest economy")
			return
	var deadline: int = Time.get_ticks_msec() + 1800000
	while _results == 0 and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if host and room._active:
			_seconds += get_process_delta_time()
			if _seconds >= 4:
				_seconds = 0
				_host_decide(room)
	if _results != 1 or _winner != 0 or (host and (not _picked or _creep_kills == 0)):
		_fail("natural settlement or loot missing")
		return
	if host:
		(room.get_node("Layout/Restart") as Button).pressed.emit()
	else:
		if not await _wait(func() -> bool: return room._round._next > initial, 15000):
			_fail("no offer")
			return
		(room.get_node("Layout/Ready") as Button).pressed.emit()
	if not await _wait(func() -> bool: return room._active and room._match_id > initial and room._board._units.has(hall_id), 120000):
		_fail("new round unavailable")
		return
	var new_home: Vector2 = room._board._units[hall_id].position
	if home.distance_to(new_home) < 3000 or not room._ledger.text.begins_with("金 500   木 150   人口 5/12"):
		_fail("swapped opening")
		return
	if not await _order(room, "attack_move", hall_id + 1, 0, room._board._units[hall_id + 1].position, ""):
		_fail("first legal order")
		return
	if host and (_old_world.get_ref() != null or not await _wait(func() -> bool: return room._last_sequence[1] >= 1, 20000)):
		_fail("old world or guest acknowledgement")
		return
	print("EI_P0 LAN ", "HOST" if host else "GUEST", " PASS old=", initial, " new=", room._match_id, " home=", home, " -> ", new_home, " winner=", _winner, " notifications=", _results)
	await get_tree().create_timer(1.0 if host else 2.0).timeout
	get_tree().quit(0)

func _begin_host(room: ROOM) -> void:
	var game: GameMain = room._game
	var economy: Node = ECONOMY.new()
	economy.configure(room._routers[0], game.map_root.get_unit_layer(), game.lan_tree_registry(), 0)
	economy.stock = game.game_director.get_session().stocks[0]
	economy.pathing = game.map_root.get_pathing_map()
	economy.path_query = game.game_director._path_query_ref()
	economy.gold_workers = 5
	economy.desired_workers = 10
	economy.desired_footmen = 10
	game.game_director.add_child(economy)
	game.game_director._damage_pipeline.damage_applied.connect(_hit)

func _host_decide(room: ROOM) -> void:
	var units: Dictionary = room._board._units
	var troops: Array[int] = []
	var hero: int
	var loot: int
	var target: int
	for id: int in units:
		var unit: Dictionary = units[id]
		if unit.owner == 0 and unit.type in ["Hamg", "hfoo"]:
			troops.append(id)
			if unit.type == "Hamg":
				hero = id
		elif _picked and unit.owner == 1 and BuildingCatalog.is_building(unit.type):
			target = id
		elif not _picked and unit.owner == 12 and (unit.position as Vector2).distance_to(CAMP) < 700:
			target = id
	for resource: Dictionary in room._board._resources:
		if resource.kind == "ground_item":
			loot = resource.id
			break
	if not _picked and hero != 0:
		var actor: Node3D = room._game.map_root.find_unit_node(hero)
		var inv: Inventory = Inventory.of(actor)
		if inv != null and inv.item_at(0) != null:
			_picked = true
			target = 0
			print("EI_P0 LAN picked ", inv.item_at(0).type_id, " kills=", _creep_kills)
		elif loot != 0:
			room._request_economy("pickup", hero, loot, Vector2.ZERO, "", 0)
	if troops.size() < 4 or hero == 0 and not _picked:
		return
	var goal: Vector2 = CAMP
	if _picked:
		# The public enemy start is the occupied town-hall footprint. Scout its walkable perimeter.
		var center: Vector2 = Vector2(4672, 2944)
		goal = Vector2.INF
		for offset: Vector2 in [Vector2(-512, 0), Vector2(0, -512), Vector2(0, 512), Vector2(512, 0), Vector2(-768, -256)]:
			if room._game.is_lan_move_target_walkable(center + offset):
				goal = center + offset
				break
		if not goal.is_finite():
			_fail("no walkable scouting point near public start")
			return
	_turns += 1
	if _turns % 8 == 0:
		print("EI_P0 LAN troops=", troops.size(), " at=", units[troops[0]].position, " target=", target, " last=", room._status.text)
	for id: int in troops:
		if not _picked and id == hero and loot != 0:
			continue
		if target != 0:
			room._request_economy("attack", id, target, Vector2.ZERO, "", 0)
		else:
			room._request_economy("attack_move", id, 0, goal, "", 0)

func _guest_opening(room: ROOM) -> bool:
	var mine: int
	var tree_id: int
	for resource: Dictionary in room._board._resources:
		if resource.kind == "gold" and mine == 0:
			mine = resource.id
		elif resource.kind == "lumber" and tree_id == 0:
			tree_id = resource.id
	if mine == 0 or tree_id == 0:
		return false
	for id: int in range(90101, 90105):
		if not await _order(room, "gold" if id < 90104 else "lumber", id, mine if id < 90104 else tree_id, Vector2.ZERO, ""):
			return false
	var home: Vector2 = room._board._units[90100].position
	var built: bool
	for offset: Vector2 in [Vector2(-640, 0), Vector2(640, 0), Vector2(0, 640), Vector2(0, -640), Vector2(640, 640), Vector2(-640, -640)]:
		if await _order(room, "build", 90105, 0, home + offset, "hbar"):
			built = true
			break
	if not built or not await _order(room, "train", 90100, 0, Vector2.ZERO, "hpea"):
		return false
	var ready: bool = await _wait(func() -> bool:
		for unit: Dictionary in room._board._units.values():
			if unit.owner == 1 and unit.type == "hbar" and not unit.building:
				return true
		return false, 240000)
	if not ready:
		return false
	for id: int in room._board._units:
		if room._board._units[id].type == "hbar" and room._board._units[id].owner == 1:
			return await _order(room, "train", id, 0, Vector2.ZERO, "hfoo")
	return false

func _order(room: ROOM, action: String, actor: int, target: int, goal: Vector2, item: String) -> bool:
	room._request_economy(action, actor, target, goal, item, 0)
	return await _wait(func() -> bool: return not room._awaiting_result, 20000) and room._status.text.ends_with("accepted")

func _result(result: Dictionary) -> void:
	_winner = int(result.winner_team)
	_results += 1

func _hit(hit: Dictionary) -> void:
	if not hit.get("killed", false):
		return
	var actor: Node3D = hit.get("attacker") as Node3D
	var target: Node3D = hit.get("target") as Node3D
	if is_instance_valid(actor) and is_instance_valid(target) and CombatQuery.owner_of(actor) == 0 and CombatQuery.owner_of(target) == 12:
		_creep_kills += 1
		print("EI_P0 LAN creep kill ", CombatQuery.type_id_of(target))
func _open_room(host: bool) -> ROOM:
	if not await _wait(func() -> bool: return get_tree().current_scene is MENU, 120000):
		return null
	var menu: Control = get_tree().current_scene as Control
	(menu.get_node("%NewGame") as Button).pressed.emit()
	var mode: OptionButton = menu.get_node("%Mode") as OptionButton
	mode.select(1)
	mode.item_selected.emit(1)
	(menu.get_node("%Address") as LineEdit).text = "127.0.0.1"
	(menu.get_node("%Port") as LineEdit).text = "34772"
	var action: Button = menu.get_node("%Host" if host else "%Join") as Button
	if action.disabled:
		return null
	action.pressed.emit()
	if not await _wait(func() -> bool: return get_tree().current_scene is ROOM, 15000):
		return null
	return get_tree().current_scene as ROOM

func _wait_live(room: ROOM, host: bool) -> bool:
	if host:
		if not await _wait(func() -> bool: return room._guest > 0, 100000):
			return false
		var start: Button = room.get_node("Layout/Start") as Button
		if start.disabled:
			return false
		start.pressed.emit()
	return await _wait(func() -> bool: return room._active, 70000)

func _wait(condition: Callable, timeout_ms: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await get_tree().process_frame
	return false

func _fail(reason: String) -> void:
	push_error("EI_P0 LAN FAIL " + reason)
	get_tree().quit(1)
