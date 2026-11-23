extends Node

## Two-seat LAN session with a lightweight board for the authoritative match.

signal return_requested
const Opening = preload("res://app/match/echo_isles_opening.gd")
const Board = preload("res://client/match/lan_move_board.gd")
const Economy = preload("res://app/match/lan_economy.gd")
const EconomyProbe = preload("res://app/match/lan_economy_probe.gd")
const HostProbe = preload("res://app/match/lan_host_probe.gd")
const CombatProbe = preload("res://app/match/lan_combat_probe.gd")
const VisionProjection = preload("res://app/match/lan_vision_projection.gd")
const Round = preload("res://app/match/lan_round_lifecycle.gd")
const Preferences = preload("res://app/asset_import_preferences.gd")
const ContentIdentity = preload("res://app/match/lan_content_identity.gd")
const GAME: String = "res://scenes/game_main.tscn"
const PORT: int = 24681
const UPDATE_SECONDS: float = 0.1
const TIMEOUT_MS: int = 180000
const PROBE_OFFSETS: Array[Vector2] = [
	Vector2(-512, 0), Vector2(512, 0), Vector2(0, 512), Vector2(0, -512),
	Vector2(-384, 384), Vector2(384, 384), Vector2(-384, -384), Vector2(384, -384),
]

@onready var _simulation: SubViewport = $Simulation
@onready var _status: Label = $Layout/Status
@onready var _board: Board = $Layout/Board
@onready var _actions: OptionButton = $Layout/Action
@onready var _ledger: Label = $Layout/Ledger
@onready var _round: Round = $Round

var _host: bool
var _smoke: bool
var _game: GameMain
var _routers: Array[CommandRouter] = []
var _economy: Economy
var _economy_probe: EconomyProbe
var _economy_smoke: bool
var _host_bot: bool
var _host_probe: HostProbe = HostProbe.new()
var _combat_smoke: bool
var _combat_probe: CombatProbe
var _rematch: bool
var _move_probe_done: bool
var _guest: int
var _match_id: int
var _version: int
var _deadline: int
var _elapsed: float
var _sequence: int
var _last_sequence: Array[int] = [0, 0]
var _identity: String
var _active: bool
var _awaiting_result: bool
var _pending_match: int
var _finished: bool
var _probe_phase: int
var _probe_unit: int
var _probe_origin: Vector2
var _probe_enemy: int
var _probe_goal: Vector2
var _probe_attempt: int
var _reported_arrival: bool
var _menu_args: PackedStringArray


func configure_menu(host: bool, address: String, port: int, swap_starts: bool) -> void:
	_menu_args = PackedStringArray(["--lan-dev-host"] if host else ["--lan-dev-join", address])
	_menu_args.append_array(PackedStringArray(["--lan-dev-port", str(port)]))
	if swap_starts:
		_menu_args.append("--lan-dev-swap")

func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args() if _menu_args.is_empty() else _menu_args
	$Layout/Return.visible = not _menu_args.is_empty()
	_host = args.has("--lan-dev-host")
	_smoke = _menu_args.is_empty() and args.has("--lan-dev-smoke")
	_combat_smoke = _smoke and args.has("--lan-combat-smoke")
	_economy_smoke = _smoke and not _combat_smoke and args.has("--lan-economy-smoke")
	_host_bot = _host and _economy_smoke and args.has("--lan-bot-host")
	_round.configure(_host, $Layout/Restart, $Layout/Ready, args.has("--lan-dev-swap"))
	_round.settled.connect(_on_settled)
	_round.advance_match.connect(_advance_match)
	if _combat_smoke and not _host:
		_combat_probe = CombatProbe.new()
		_combat_probe.order.connect(_send_combat_probe)
		_combat_probe.finished.connect(_finish_economy_probe)
		_round.restart_offered.connect(_round.confirm_ready)
	_deadline = Time.get_ticks_msec() + TIMEOUT_MS
	_identity = ContentIdentity.fingerprint()
	if _identity.is_empty():
		_finish("missing_content")
		return
	var port: String = Preferences.argument(args, "--lan-dev-port", str(PORT))
	if not port.is_valid_int() or int(port) < 1024 or int(port) > 65535:
		_finish("invalid_port")
		return
	var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var error: Error
	if _host:
		error = peer.create_server(int(port), 1)
	else:
		error = peer.create_client(Preferences.argument(args, "--lan-dev-join", "127.0.0.1"), int(port))
	if error != OK:
		_finish("transport_%d" % error)
		return
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.server_disconnected.connect(_finish.bind("host_disconnected"))
	multiplayer.connection_failed.connect(_finish.bind("connection_failed"))
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.multiplayer_peer = peer
	_board.move_requested.connect(_request_move)
	_board.economy_requested.connect(_request_economy)
	_board.configure_actions(_actions)
	if _host:
		_match_id = int(Time.get_unix_time_from_system() * 1000000.0)
		_round.prepare_first_start($Layout/Start, _spawn_match, _menu_args.is_empty())
		_status.text = "Echo Isles LAN · 房主等待客机 · UDP %s" % port
		print("EI_LAN listening port=%s match=%d content=%s" % [port, _match_id, _identity])
	else:
		_status.text = "Echo Isles LAN · 正在连接"


func _process(delta: float) -> void:
	if _round.is_settled():
		if _smoke and Time.get_ticks_msec() >= _deadline:
			_finish("restart_timeout")
		return
	if not _active and Time.get_ticks_msec() >= _deadline:
		_finish("startup_timeout")
		return
	if not _host:
		if _smoke and Time.get_ticks_msec() >= _deadline:
			_finish("smoke_timeout")
		return
	if _guest == 0 or not is_instance_valid(_game) or not _game.is_session_ready():
		return
	if not _active:
		if not _game.has_playable_match():
			_finish("opening_failed")
			return
		_routers = [_game.create_lan_command_router(0), _game.create_lan_command_router(1)]
		_economy = Economy.new(_game)
		for router: CommandRouter in _routers:
			_economy.bind_router(router)
		_active = true
		_status.text = "Echo Isles LAN · 房主 · 左键选择农民，右键移动"
		if _host_bot and not _rematch and not _host_probe.train(_game, _host_order):
			_finish("host_bot_train_rejected")
			return
		if _combat_smoke and not _rematch and not _host_probe.seed_battle(_game, _host_order):
			_finish("host_battle_fixture")
			return
	var result: Dictionary = _game.game_director.get_session().get_match_result()
	if not result.is_empty():
		_publish()
		_round.finish_round(result)
		return
	_elapsed += delta
	if _elapsed >= UPDATE_SECONDS:
		_elapsed = 0.0
		_publish()


func _on_connected() -> void:
	var identity: String = _identity
	if OS.is_debug_build() and _smoke and "--lan-dev-content-mismatch" in OS.get_cmdline_user_args():
		# Exercise the real handshake without changing the local asset cache.
		identity = "diagnostic-mismatched-content"
	_join.rpc_id(1, identity)


@rpc("any_peer", "call_remote", "reliable")
func _join(identity: String) -> void:
	if not _host or _guest != 0:
		return
	var sender: int = multiplayer.get_remote_sender_id()
	if identity != _identity:
		_reject_join.rpc_id(sender, "content_mismatch")
		return
	_guest = sender
	_round.track(_match_id, _guest)
	print("EI_LAN joined peer=%d slot=1 match=%d" % [_guest, _match_id])


@rpc("authority", "call_remote", "reliable")
func _reject_join(reason: String) -> void:
	_finish(reason)


func _publish() -> void:
	var vision: MatchVision = MatchVision.of(_game)
	var snapshot: Dictionary = VisionProjection.collect(_game.map_root.get_unit_layer())
	if not snapshot.valid or vision == null:
		_finish("invalid_projection")
		return
	var units: Dictionary = snapshot.units
	var guest_units: Dictionary = VisionProjection.for_seat(1, units, vision)
	_version += 1
	if _host and _smoke and _probe_unit != 0 and guest_units.has(_probe_unit) and not _reported_arrival:
		var position: Vector2 = guest_units[_probe_unit].position
		if position.distance_to(_probe_goal) < 48.0:
			_reported_arrival = true
			print("EI_LAN authoritative arrival match=%d version=%d id=%d position=%s" %
				[_match_id, _version, _probe_unit, position])
	var host_units: Dictionary = VisionProjection.for_seat(0, units, vision)
	var host_stock: Dictionary = _economy.snapshot(0, host_units)
	if _economy_smoke and not _rematch and not _host_probe.check_ledger(host_units, host_stock, _host_bot, _match_id, _version):
		_finish("unexpected_host_ledger")
		return
	var projection: Dictionary = guest_units
	var guest_stock: Dictionary = _economy.snapshot(1, projection)
	host_stock["fog"] = VisionProjection.terrain_for(0, vision)
	guest_stock["fog"] = VisionProjection.terrain_for(1, vision)
	_show_projection(host_units, host_stock, 0)
	_projection.rpc_id(_guest, _match_id, _version, projection, guest_stock)


@rpc("authority", "call_remote", "reliable", 1)
func _projection(match_id: int, version: int, units: Dictionary, stock: Dictionary) -> void:
	if _host or _round.is_settled() or (_match_id != 0 and match_id != _match_id) or version <= _version:
		return
	_match_id = match_id
	_version = version
	if not _active:
		_round.track(match_id, 1)
		_status.text = "Echo Isles LAN · 客机 · 左键选择农民，右键移动"
		_active = true
		print("EI_LAN projection match=%d version=%d entities=%d" % [match_id, version, units.size()])
	_show_projection(units, stock, 1)
	if _combat_probe != null:
		_combat_probe.observe(match_id, units, stock)
	elif _smoke:
		# Probe sends a known opening ID to verify ownership rejection without
		# receiving an enemy ID or any hidden state from the host.
		var host_probe_id: int = EntityId.from_creation_number(90001).value
		if _move_probe_done:
			_economy_probe.observe(version, units, stock, host_probe_id, _probe_goal)
		else:
			_run_probe(units, host_probe_id)


func _request_move(id: int, goal: Vector2) -> void:
	if not _active or _awaiting_result:
		return
	_sequence += 1
	if _host:
		_status.text = "MOVE · " + _apply_move(0, _match_id, _sequence, id, goal)
	else:
		_awaiting_result = true
		_pending_match = _match_id
		_status.text = "MOVE · 等待房主确认"
		_move.rpc_id(1, _match_id, _sequence, id, goal)


@rpc("any_peer", "call_remote", "reliable")
func _move(match_id: int, sequence: int, id: int, goal: Vector2) -> void:
	var sender: int = multiplayer.get_remote_sender_id()
	if not _host or sender != _guest:
		return
	var result: String = _apply_move(1, match_id, sequence, id, goal)
	if _smoke and result == "accepted":
		_probe_unit = id
		_probe_goal = goal
	print("EI_LAN MOVE match=%d peer=%d slot=1 seq=%d id=%d version=%d result=%s" %
		[_match_id, sender, sequence, id, _version, result])
	_move_result.rpc_id(sender, match_id, sequence, result)


func _apply_move(slot: int, match_id: int, sequence: int, id: int, goal: Vector2) -> String:
	var rejected: String = _check_command(slot, match_id, sequence)
	if not rejected.is_empty():
		return rejected
	var unit: Node3D = _game.map_root.find_unit_node(id)
	if not CombatQuery.is_alive_in_world(unit) or not CombatQuery.is_controllable(unit, slot):
		return "forbidden_entity"
	if not _game.is_lan_move_target_walkable(goal):
		return "invalid_goal"
	var request: CommandRequest = CommandRequest.move_to([unit], goal, UnitOrder.Source.SMART_RMB, slot)
	var result: CommandResult = _routers[slot].submit_request(request)
	return "accepted" if result.moved == 1 else "unreachable"


func _check_command(slot: int, match_id: int, sequence: int) -> String:
	if match_id != _match_id:
		return "wrong_match"
	if _round.is_settled() or (_active and not _game.game_director.get_session().get_match_result().is_empty()):
		return "match_finished"
	if not _active:
		return "not_ready"
	if sequence <= _last_sequence[slot]:
		return "stale_sequence"
	_last_sequence[slot] = sequence
	return ""


func _show_projection(units: Dictionary, stock: Dictionary, slot: int) -> void:
	_board.show_projection(units, stock.resources, slot, stock.get("fog", {}), stock.get("dead_heroes", []))
	_ledger.text = "金 %d   木 %d   人口 %d/%d   %s" % [
		stock.gold, stock.lumber, stock.food_used, stock.food_cap, _board.selection_summary()]


func _request_economy(action: String, id: int, target: int, goal: Vector2, item: String, revision: int) -> void:
	if not _active or _awaiting_result:
		return
	_sequence += 1
	if _host:
		_status.text = action + " · " + _apply_economy(0, _match_id, _sequence, action, id, target, goal, item, revision)
	else:
		_awaiting_result = true
		_pending_match = _match_id
		_status.text = action + " · 等待房主确认"
		_economy_order.rpc_id(1, _match_id, _sequence, action, id, target, goal, item, revision)


@rpc("any_peer", "call_remote", "reliable")
func _economy_order(match_id: int, sequence: int, action: String, id: int, target: int,
		goal: Vector2, item: String, revision: int) -> void:
	var sender: int = multiplayer.get_remote_sender_id()
	if not _host or sender != _guest:
		return
	var result: String = _apply_economy(1, match_id, sequence, action, id, target, goal, item, revision)
	print("EI_LAN economy match=%d seq=%d action=%s id=%d result=%s" %
		[_match_id, sequence, action.left(24), id, result])
	_economy_result.rpc_id(sender, match_id, sequence, action.left(24), result, _version)


func _apply_economy(slot: int, match_id: int, sequence: int, action: String, id: int,
		target: int, goal: Vector2, item: String, revision: int) -> String:
	var rejected: String = _check_command(slot, match_id, sequence)
	if not rejected.is_empty():
		return rejected
	return _economy.apply(slot, _routers[slot], action, id, target, goal, item, revision)


@rpc("authority", "call_remote", "reliable")
func _economy_result(match_id: int, sequence: int, action: String, result: String, version: int) -> void:
	if match_id == _pending_match and sequence == _sequence and _awaiting_result:
		_awaiting_result = false
		_status.text = action + " · " + result
		if _combat_probe != null:
			_combat_probe.receive(result)
		elif _economy_probe != null:
			_economy_probe.receive(result, version)


func _host_order(action: String, id: int, target: int, goal: Vector2, item: String, revision: int) -> String:
	_sequence += 1
	return _apply_economy(0, _match_id, _sequence, action, id, target, goal, item, revision)


func _send_combat_probe(match_id: int, action: String, id: int, target: int, goal: Vector2) -> void:
	_sequence += 1
	_awaiting_result = true
	_pending_match = match_id
	_economy_order.rpc_id(1, match_id, _sequence, action, id, target, goal, "", 0)


func _spawn_match(swap_starts: bool) -> void:
	_game = load(GAME).instantiate() as GameMain
	_game.configure_echo_isles(Opening.new(swap_starts), 0, false)
	_simulation.add_child(_game)


func _on_settled(result: Dictionary) -> void:
	_active = false
	_awaiting_result = false
	var outcome: String = "平局" if result.draw else ("胜利" if result.winner_team == (0 if _host else 1) else "失败")
	_status.text = "Echo Isles LAN · " + outcome
	print("EI_LAN settlement match=%d winner=%d outcome=%s" % [_match_id, result.winner_team, outcome])
	if _combat_probe != null:
		_combat_probe.settle(result)
	elif _host and _combat_smoke:
		if result.winner_team != 1 or not _host_probe.battle_passed():
			_finish("battle_damage_not_confirmed")
			return
		_round.offer_restart()


func _advance_match(match_id: int, swap_starts: bool) -> void:
	_match_id = match_id
	_rematch = true
	_version = 0
	_sequence = 0
	_last_sequence = [0, 0]
	_elapsed = 0.0
	_deadline = Time.get_ticks_msec() + TIMEOUT_MS
	_board.reset_view()
	_ledger.text = ""
	_status.text = "Echo Isles LAN · 正在准备新一局"
	print("EI_LAN rematch match=%d swap=%s" % [_match_id, swap_starts])
	if _host:
		_routers.clear()
		_economy = null
		_game.free()
		for slot: int in [0, 1]:
			HeroDeathRegistry.clear_owner(slot)
		_spawn_match(swap_starts)
	elif _combat_probe != null:
		_combat_probe.restart(match_id)


@rpc("authority", "call_remote", "reliable")
func _move_result(match_id: int, sequence: int, result: String) -> void:
	if match_id != _pending_match or sequence != _sequence or not _awaiting_result:
		return
	_awaiting_result = false
	_status.text = "MOVE · " + result
	if not _smoke:
		return
	if _probe_phase == 5 and result in ["invalid_goal", "unreachable"] and _probe_attempt + 1 < PROBE_OFFSETS.size():
		_probe_attempt += 1
		_probe_goal = _probe_origin + PROBE_OFFSETS[_probe_attempt]
		_probe_send(_match_id, _sequence + 1, _probe_unit, _probe_goal)
		return
	var expected: Array[String] = ["forbidden_entity", "stale_sequence", "wrong_match", "invalid_goal", "accepted"]
	if result != expected[_probe_phase - 1]:
		_finish("unexpected_%s_expected_%s" % [result, expected[_probe_phase - 1]])
		return
	_probe_phase += 1
	match _probe_phase:
		2: _probe_send(_match_id, 1, _probe_unit, _probe_goal)
		3: _probe_send(_match_id - 1, 2, _probe_unit, _probe_goal)
		4: _probe_send(_match_id, 2, _probe_unit, Vector2.INF)
		5: _probe_send(_match_id, 3, _probe_unit, _probe_goal)


func _run_probe(units: Dictionary, host_probe_id: int) -> void:
	if _probe_phase == 0:
		for id: int in units:
			if units[id].owner == 1 and units[id].type == "hpea":
				_probe_unit = id
				_probe_origin = units[id].position
				_probe_goal = _probe_origin + PROBE_OFFSETS[0]
				_probe_enemy = host_probe_id
				_probe_phase = 1
				_probe_send(_match_id, 1, _probe_enemy, _probe_goal)
				return
	elif _probe_phase == 6 and units.has(_probe_unit):
		var position: Vector2 = units[_probe_unit].position
		if position.distance_to(_probe_origin) > 64.0 and position.distance_to(_probe_goal) < 48.0:
			print("EI_LAN_SMOKE PASS match=%d version=%d id=%d from=%s to=%s" %
				[_match_id, _version, _probe_unit, _probe_origin, position])
			if _economy_smoke:
				_move_probe_done = true
				_deadline = Time.get_ticks_msec() + 420000
				_economy_probe = EconomyProbe.new()
				_economy_probe.order.connect(_request_economy)
				_economy_probe.finished.connect(_finish_economy_probe)
			else:
				get_tree().quit()


func _finish_economy_probe(reason: String) -> void:
	if reason.is_empty():
		get_tree().quit()
	else:
		_finish(reason)


func _probe_send(match_id: int, sequence: int, id: int, goal: Vector2) -> void:
	_sequence = sequence
	_awaiting_result = true
	_pending_match = match_id
	_move.rpc_id(1, match_id, sequence, id, goal)


func _on_peer_disconnected(peer: int) -> void:
	if _host and peer == _guest:
		var incomplete: bool = (_host_bot and not _host_probe.economy_passed) or (_combat_smoke and not _rematch)
		_finish("host_bot_incomplete" if incomplete else "guest_disconnected")


func _finish(reason: String) -> void:
	if _finished:
		return
	_finished = true
	_status.text = "Echo Isles LAN · " + reason
	_round.close()
	print("EI_LAN stopped reason=%s" % reason)
	set_process(false)
	_active = false
	if is_instance_valid(_game):
		_game.queue_free()
	multiplayer.multiplayer_peer = null
	if _smoke:
		get_tree().quit(0 if _host and reason == "guest_disconnected" else 1)

func _on_return_pressed() -> void:
	_finish("left_room")
	return_requested.emit()
