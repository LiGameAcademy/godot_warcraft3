extends Node

## Exercises result and rematch entry points with short settlement fixtures.

## Includes peer startup and resource validation before the first join.
const PEER_STARTUP_MS: int = 500000
const MENU = preload("res://client/match/match_mode_menu.gd")
const LAN = preload("res://app/match/lan_move_lab.gd")
const CACHE_GUARD = preload("res://app/asset_import_guard.gd")
const HOST_HALL: int = 90000
const HOST_WORKER: int = 90001
const GUEST_WORKER: int = 90101

var _settlements: int
var _callbacks: int

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var lock_index: int = args.find("--closeout-cache-lock")
	if lock_index >= 0 and lock_index + 1 < args.size():
		_probe_cache_lock(args[lock_index + 1])
		return
	var mismatch: bool = "--closeout-mismatch" in args
	if mismatch:
		get_tree().node_added.connect(_prepare_bad_join)
	var is_lan: bool = "--lan-dev-host" in args or "--lan-dev-join" in args
	var deadline: int = Time.get_ticks_msec() + 120000
	while Time.get_ticks_msec() < deadline:
		var scene: Node = get_tree().current_scene
		if is_lan and scene is LAN:
			if mismatch:
				var room: LAN = scene as LAN
				if await _wait(func() -> bool: return room._status.text.ends_with("content_mismatch")) and room._match_id == 0:
					print("EI_RESTART LAN CONTENT_MISMATCH PASS")
					get_tree().quit(0)
				else:
					_fail("LAN content mismatch")
			elif "--lan-dev-host" in args:
				await _host(scene)
			else:
				await _guest(scene)
			return
		if not is_lan and scene is MENU:
			(scene.get_node("%NewGame") as Button).pressed.emit()
			(scene.get_node("%Play") as Button).pressed.emit()
			await _pve()
			return
		await get_tree().process_frame
	_fail("boot")

func _prepare_bad_join(node: Node) -> void:
	if node is LAN:
		node.ready.connect(_set_bad_identity.bind(node), CONNECT_ONE_SHOT)

func _set_bad_identity(room: LAN) -> void:
	# Only the join request is changed. The host and assets keep their original values.
	room._identity = "closeout-mismatched-content"

func _probe_cache_lock(path: String) -> void:
	var guard: RefCounted = CACHE_GUARD.new()
	if guard.acquire(path) != OK:
		_fail("cache fixture could not acquire lock")
		return
	var busy: Error = CACHE_GUARD.register_reader(path)
	guard.release()
	var retry: Error = CACHE_GUARD.register_reader(path)
	if busy != ERR_BUSY or retry != OK:
		_fail("cache lock exclusion or retry")
		return
	print("EI_RESTART CACHE_LOCK PASS busy_then_retry")
	get_tree().quit(0)

func _pve() -> void:
	var game: GameMain = await _wait_game(null)
	for index: int in range(4):
		if game == null:
			_fail("PvE game not ready")
			return
		var director: GameDirector = game.game_director
		var session: GameSession = director.get_session()
		var stock: PlayerStock = session.stocks[0]
		var start: int = game.get_echo_isles_opening().start_owner_for(0)
		var units: Node = game.map_root.get_unit_layer()
		var worker: Node3D = game.map_root.find_unit_node(HOST_WORKER)
		var mine: Node3D = _nearest_mine(units, worker)
		if not session.get_match_result().is_empty() or stock.gold != 500 or stock.lumber != 150 or stock.food_used != 5 or stock.food_cap != 12 or _callbacks != 0 or HeroDeathRegistry.dead_count(0) != 0 or start != (0 if index == 0 else 1):
			_fail("PvE opening state round %d" % index)
			return
		if worker == null or mine == null or game.create_lan_command_router(0).issue_harvest_gold([worker], mine) != 1:
			_fail("PvE first legal order round %d" % index)
			return
		print("EI_RESTART PVE opening index=", index, " start=", start, " stock=500/150 food=5/12 gather=accepted")
		if index == 3:
			print("EI_RESTART PVE PASS rematches=3")
			get_tree().quit(0)
			return
		var old: WeakRef = weakref(game)
		var expected: int = _settlements + 1
		session.match_finished.connect(_on_settlement)
		var delay: Timer = preload("res://packages/foundation/infra/scene_delay.gd").create_timer(worker, 0.5)
		delay.timeout.connect(_on_delayed)
		if not _settle(game, 0):
			_fail("PvE damage fixture")
			return
		if not await _wait(func() -> bool: return game.get_node_or_null("MatchResultScreen") != null):
			_fail("PvE result screen")
			return
		var screen: Node = game.get_node("MatchResultScreen")
		if _settlements != expected or director.can_process() or game.get_node("UnitSelector").can_process() or screen.title_label.text != "失败":
			_fail("PvE settlement / input")
			return
		HeroDeathRegistry.restore_dead({"type_id": "Hamg", "owner": 0, "level": 3})
		var button: Button = screen.find_child("SwapStarts", true, false) as Button if index == 0 else screen.restart_button
		if button == null:
			_fail("PvE restart action")
			return
		button.pressed.emit()
		game = await _wait_game(game)
		if old.get_ref() != null or is_instance_valid(delay):
			_fail("PvE old scene or delayed callback survived")
			return

func _host(room: LAN) -> void:
	room._round.settled.connect(_on_settlement)
	print("EI_RESTART HOST waiting for peer ms=", Time.get_ticks_msec())
	if not await _wait(func() -> bool: return room._guest > 0, PEER_STARTUP_MS):
		_fail("LAN peer did not join before startup deadline")
		return
	print("EI_RESTART HOST peer ready ms=", Time.get_ticks_msec())
	for index: int in range(4):
		if not await _wait(func() -> bool: return room._active and room._match_id > 0 and room._last_sequence[1] >= (3 if index == 0 else 2), 75000):
			_fail("LAN host commands round %d" % index)
			return
		var game: GameMain = room._game
		var session: GameSession = game.game_director.get_session()
		var stock: PlayerStock = session.stocks[0]
		var hall: Node3D = game.map_root.find_unit_node(HOST_HALL)
		if hall == null or stock.gold != 500 or stock.lumber != 150 or not session.get_match_result().is_empty():
			_fail("LAN host opening or rejected order changed stock")
			return
		print("EI_RESTART LAN host opening index=", index, " match=", room._match_id, " start=", game.get_echo_isles_opening().start_owner_for(0))
		if index == 3:
			print("EI_RESTART LAN HOST PASS rematches=3")
			get_tree().quit(0)
			return
		var old: WeakRef = weakref(game)
		var id: int = room._match_id
		if not _settle(game, 0) or not await _wait(func() -> bool: return room._round.is_settled()):
			_fail("LAN host settlement")
			return
		if _settlements != index + 1:
			_fail("LAN host duplicate settlement")
			return
		await get_tree().create_timer(0.7).timeout
		(room.get_node("Layout/Restart") as Button).pressed.emit()
		if not await _wait(func() -> bool: return room._match_id > id) or old.get_ref() != null:
			_fail("LAN old world or match survived")
			return

func _guest(room: LAN) -> void:
	room._round.settled.connect(_on_settlement)
	var previous: int = 0
	var first_home: Vector2 = Vector2.ZERO
	for index: int in range(4):
		if not await _wait(func() -> bool: return room._active and room._match_id > previous, 75000):
			_fail("LAN guest projection round %d" % index)
			return
		var id: int = room._match_id
		var units: Dictionary = room._board._units
		var home: Dictionary = units.get(90100, {})
		var worker: Dictionary = units.get(GUEST_WORKER, {})
		if home.is_empty() or worker.is_empty() or units.values().filter(func(unit: Dictionary) -> bool: return unit.owner in [0, 1]).size() != 6 or not room._ledger.text.begins_with("金 500   木 150   人口 5/12"):
			_fail("LAN fresh projection or stock")
			return
		var pos: Vector2 = home.position
		if index == 0:
			first_home = pos
			if not await _send(room, id, "attack", HOST_WORKER, GUEST_WORKER, Vector2.ZERO, "forbidden_entity"):
				return
			if not await _send(room, id, "cancel_train", HOST_HALL, 0, Vector2.ZERO, "forbidden_entity"):
				return
		elif (first_home.distance_to(pos) > 3000.0) != (index % 2 == 1):
			_fail("LAN alternate starts")
			return
		elif not await _send(room, previous, "attack_move", GUEST_WORKER, 0, worker.position, "wrong_match"):
			return
		if not await _send(room, id, "attack_move", GUEST_WORKER, 0, worker.position, "accepted"):
			return
		print("EI_RESTART LAN guest opening index=", index, " match=", id, " home=", pos, " stock=500/150 food=5/12 order=accepted")
		if index == 3:
			print("EI_RESTART LAN GUEST PASS rematches=3")
			get_tree().quit(0)
			return
		if not await _wait(func() -> bool: return room._round.is_settled()) or _settlements != index + 1:
			_fail("LAN guest settlement")
			return
		if not await _send(room, id, "attack_move", GUEST_WORKER, 0, worker.position, "match_finished"):
			return
		if not await _wait(func() -> bool: return room._round._next > id):
			_fail("LAN offer")
			return
		(room.get_node("Layout/Ready") as Button).pressed.emit()
		previous = id

func _send(room: LAN, id: int, action: String, actor: int, target: int, goal: Vector2, expected: String) -> bool:
	room._send_combat_probe(id, action, actor, target, goal)
	if not await _wait(func() -> bool: return not room._awaiting_result):
		_fail("LAN no acknowledgement for " + action)
		return false
	var actual: String = room._status.text.get_slice(" · ", 1)
	if actual != expected:
		_fail("LAN %s expected %s, got %s" % [action, expected, actual])
		return false
	print("EI_RESTART LAN guest ack ", action, " ", actual, " requested_match=", id)
	return true

func _settle(game: GameMain, victim_slot: int) -> bool:
	var target: Node3D = game.map_root.find_unit_node(HOST_HALL + 100 * victim_slot)
	var actor: Node3D = game.map_root.find_unit_node(HOST_WORKER + 100 * (1 - victim_slot))
	if target == null or actor == null:
		return false
	var hit: Dictionary = game.game_director._damage_pipeline.apply({"attacker": actor, "target": target, "dmgplus": 100000, "dice": 0, "sides": 1})
	return bool(hit.get("ok", false)) and bool(hit.get("killed", false))

func _nearest_mine(units: Node, worker: Node3D) -> Node3D:
	if worker == null:
		return null
	var closest: Node3D = null
	var distance: float = INF
	for unit: Node in units.get_children():
		if unit is Node3D and CombatQuery.type_id_of(unit) == "ngol":
			var candidate: Node3D = unit as Node3D
			var next: float = worker.global_position.distance_squared_to(candidate.global_position)
			if next < distance:
				closest = candidate
				distance = next
	return closest

func _wait_game(old: GameMain) -> GameMain:
	var old_id: int = old.get_instance_id() if is_instance_valid(old) else 0
	var ready: bool = await _wait(func() -> bool:
		var scene: Node = get_tree().current_scene
		return scene is GameMain and scene.get_instance_id() != old_id and scene.is_session_ready() and scene.visible, 120000)
	return get_tree().current_scene as GameMain if ready else null

func _wait(condition: Callable, timeout_ms: int = 12000) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await get_tree().process_frame
	return false

func _on_settlement(_result: Dictionary) -> void:
	_settlements += 1

func _on_delayed() -> void:
	_callbacks += 1

func _fail(reason: String) -> void:
	push_error("EI_RESTART FAIL " + reason)
	get_tree().quit(1)
