class_name MatchBootstrapModule
extends Node

## 对局开局：会话创建、本地/对手基地刷兵、镜头落点。
## MeleeBootstrap / MeleeRacePreview 仍为静态规则；本模块协调对局装配。
## 不持有 GameDirector 类型。

const EchoIslesOpening = preload("res://app/match/echo_isles_opening.gd")
const EchoIslesMapRoot = preload("res://app/match/echo_isles_map_root.gd")

var _map_root: MapLoader
var _map_dir: String = ""
var _game_hud: Node
var _rts_camera: Node
var _rng: RandomNumberGenerator
var _apply_cursor_race: Callable
var _refresh_pathing: Callable
var _map_display_name: Callable
var _on_pathing_map: Callable


func configure(deps: Dictionary) -> void:
	_map_root = deps.get("map_root") as MapLoader
	_map_dir = str(deps.get("map_dir", ""))
	_game_hud = deps.get("game_hud") as Node
	_rts_camera = deps.get("rts_camera") as Node
	_rng = deps.get("rng") as RandomNumberGenerator
	_apply_cursor_race = deps.get("apply_cursor_race", Callable()) as Callable
	_refresh_pathing = deps.get("refresh_pathing", Callable()) as Callable
	_map_display_name = deps.get("map_display_name", Callable()) as Callable
	_on_pathing_map = deps.get("on_pathing_map", Callable()) as Callable


func shutdown() -> void:
	_map_root = null
	_map_dir = ""
	_game_hud = null
	_rts_camera = null
	_rng = null
	_apply_cursor_race = Callable()
	_refresh_pathing = Callable()
	_map_display_name = Callable()
	_on_pathing_map = Callable()


func _exit_tree() -> void:
	shutdown()


## 开局入口。options: preview_race / local_player / random_start_location /
## spawn_melee_base / spawn_opponent_base。
## 返回 { session, hall_world, local_sloc, ok }。
func bootstrap_melee(options: Dictionary) -> Dictionary:
	var preview_race: String = str(options.get("preview_race", "human"))
	var local_player: int = int(options.get("local_player", 0))
	var random_start: bool = bool(options.get("random_start_location", true))
	var spawn_base: bool = bool(options.get("spawn_melee_base", true))
	var spawn_opponent: bool = bool(options.get("spawn_opponent_base", false))

	var echo_map: EchoIslesMapRoot = _map_root as EchoIslesMapRoot
	if echo_map != null and echo_map.opening != null:
		return _bootstrap_echo_isles(echo_map.opening, local_player)

	var race: int = MeleeRacePreview.race_from_string(preview_race)
	var preview: Dictionary = MeleeRacePreview.preview_dict(race)
	var worker_n: int = int(preview.get("worker_count", 5))
	var session: GameSession = GameSession.from_melee_bootstrap(
		_map_dir,
		local_player,
		str(preview.get("race", "human")),
		worker_n,
		PlayerStock.MELEE_TOWN_HALL_FOOD
	)
	TechPresence.bind_session(session)
	if _apply_cursor_race.is_valid():
		_apply_cursor_race.call(str(preview.get("race", "human")))
	if _game_hud != null and _game_hud.has_method("bind_stock"):
		_game_hud.call("bind_stock", session.local_stock())

	var out: Dictionary = {
		"session": session,
		"hall_world": Vector3.ZERO,
		"local_sloc": {},
		"ok": true,
	}

	var slocs: Array[Dictionary] = MeleeBootstrap.collect_slocs(_map_dir)
	if slocs.is_empty():
		_set_status("%s · 无 sloc，跳过开局刷兵" % str(preview.get("display_name", "")))
		_finish_pathing()
		return out

	var sloc: Dictionary
	if random_start:
		sloc = MeleeBootstrap.pick_random_sloc(slocs, _rng)
	else:
		sloc = _find_sloc_for_owner(slocs, local_player)
		if sloc.is_empty():
			sloc = MeleeBootstrap.pick_random_sloc(slocs, _rng)
	out["local_sloc"] = sloc

	var hall_world: Vector3 = Vector3.ZERO
	if spawn_base:
		if _map_root == null:
			out["ok"] = false
			_set_status("%s · 开局刷兵失败" % str(preview.get("display_name", "")))
			_finish_pathing()
			return out
		var hf: Dictionary = _map_root.get_heightfield_dict()
		var result: Dictionary = MeleeBootstrap.spawn_at_sloc(_map_root, sloc, race, local_player, hf)
		if result.get("ok", false):
			hall_world = result.get("hall_world", Vector3.ZERO) as Vector3
			_set_status(
				"%s · %s @ sloc owner=%s · 刷 %d · 金%d 木%d"
				% [
					_display_name(),
					str(preview.get("display_name", "")),
					str(sloc.get("owner", "?")),
					int(result.get("spawned", 0)),
					session.local_stock().gold,
					session.local_stock().lumber,
				]
			)
		else:
			out["ok"] = false
			_set_status("%s · 开局刷兵失败" % str(preview.get("display_name", "")))
	else:
		var pos: Dictionary = sloc.get("position", {})
		hall_world = Wc3Coords.wc3_xy_to_godot(
			float(pos.get("x", 0.0)),
			float(pos.get("y", 0.0)),
			float(pos.get("z", 0.0))
		)

	out["hall_world"] = hall_world
	_focus_hall(hall_world)

	if spawn_base and spawn_opponent:
		spawn_opponent_base(session, slocs, sloc, local_player)

	if spawn_base and OS.get_cmdline_user_args().has("--asset-review"):
		_spawn_review_units(sloc, local_player)
	_finish_pathing()
	return out


func spawn_opponent_base(
	session: GameSession, slocs: Array[Dictionary], local_sloc: Dictionary, local_player: int
) -> bool:
	if session == null or _map_root == null:
		return false
	var available: Array[Dictionary] = MeleeBootstrap.available_slocs(slocs, [local_sloc])
	if available.is_empty():
		push_warning("双玩家开局：没有独立的对手出生点")
		return false
	var owner_id: int = 1 if local_player == 0 else 0
	if session.stocks.has(owner_id):
		return false
	var sloc: Dictionary = MeleeBootstrap.pick_random_sloc(available, _rng)
	var race: int = MeleeRacePreview.race_from_string("human")
	var result: Dictionary = MeleeBootstrap.spawn_at_sloc(
		_map_root, sloc, race, owner_id, _map_root.get_heightfield_dict()
	)
	if not bool(result.get("ok", false)):
		return false
	var workers: int = maxi(int(result.get("spawned", 1)) - 1, 0)
	var cap: int = BuildingCatalog.get_food_made(str(result.get("town_hall", "htow")))
	var mode: GameMode = session.ensure_game_mode()
	session.set_stock(owner_id, mode.create_starting_stock(workers, cap))
	return true


func _find_sloc_for_owner(slocs: Array[Dictionary], owner_id: int) -> Dictionary:
	for s: Dictionary in slocs:
		if int(s.get("owner", -1)) == owner_id:
			return s
	return {}


func _bootstrap_echo_isles(opening: EchoIslesOpening, local_player: int) -> Dictionary:
	var session: GameSession = GameSession.new()
	session.map_dir = _map_dir
	session.local_player = local_player
	# The Echo Isles MVP uses catalog prices, including the first hero.
	session.game_mode = GameMode.new()
	TechPresence.bind_session(session)
	var starts: Array[Dictionary] = opening.resolve_starts(MeleeBootstrap.collect_slocs(_map_dir))
	var result: Dictionary = {"session": session, "hall_world": Vector3.ZERO, "local_sloc": {}, "ok": false}
	if starts.size() != 2 or opening.start_owner_for(local_player) < 0:
		push_error("Echo Isles opening requires two distinct start markers and a valid local slot")
		return result

	var race: int = MeleeRacePreview.race_from_string("human")
	var worker_count: int = MeleeRacePreview.default_worker_count(race)
	var heightfield: Dictionary = _map_root.get_heightfield_dict()
	var spawned: Array[Dictionary] = []
	for slot: int in range(starts.size()):
		var base: Dictionary = MeleeBootstrap.spawn_at_sloc(_map_root, starts[slot], race, slot, heightfield)
		if not bool(base.get("ok", false)) or int(base.get("spawned", 0)) != worker_count + 1:
			push_error("Echo Isles opening could not place the complete base for slot %d" % slot)
			return result
		spawned.append(base)

	var mode: GameMode = session.ensure_game_mode()
	for slot: int in range(spawned.size()):
		var hall_id: String = str(spawned[slot]["town_hall"])
		session.set_stock(slot, mode.create_starting_stock(worker_count, BuildingCatalog.get_food_made(hall_id)))
	session.start_marker_owners = Vector2i(opening.start_owner_for(0), opening.start_owner_for(1))
	var viewport: Viewport = _map_root.get_viewport()
	var vision: MatchVision = MatchVision.new(_map_root.get_unit_layer(), Wc3Heightfield.from_dict(heightfield), local_player)
	viewport.set_meta(MatchVision.KEY, vision)
	_map_root.tree_exiting.connect(func() -> void:
		if is_instance_valid(viewport) and viewport.has_meta(MatchVision.KEY) and viewport.get_meta(MatchVision.KEY) == vision:
			viewport.remove_meta(MatchVision.KEY), CONNECT_ONE_SHOT)
	var scout_marker: Dictionary = starts[local_player].get("position", {})
	session.scout_position = Vector2(float(scout_marker.get("x", 0.0)), float(scout_marker.get("y", 0.0)))


	if _apply_cursor_race.is_valid():
		_apply_cursor_race.call(session.local_race)
	if _game_hud != null and _game_hud.has_method("bind_stock"):
		_game_hud.call("bind_stock", session.local_stock())
	var hall_world: Vector3 = spawned[local_player]["hall_world"]
	_focus_hall(hall_world)
	_set_status("%s · 人族镜像" % _display_name())
	if OS.get_cmdline_user_args().has("--asset-review"):
		_spawn_review_units(starts[local_player], local_player)
	_finish_pathing()
	print("EI opening: local_slot=%d slot_0_start=%d slot_1_start=%d" % [
		local_player, session.start_marker_owners.x, session.start_marker_owners.y])
	return {"session": session, "hall_world": hall_world, "local_sloc": starts[local_player], "ok": true}


func _focus_hall(hall_world: Vector3) -> void:
	if _rts_camera == null or hall_world == Vector3.ZERO:
		return
	if _rts_camera.has_method("snap_to"):
		_rts_camera.call("snap_to", hall_world)
	if _rts_camera.has_method("focus_on_position"):
		_rts_camera.call("focus_on_position", hall_world, 0.35)


func _finish_pathing() -> void:
	# 开局刷兵后立刻同步动态 pathing（与叠层一致），避免瞄准时漏检脚印
	if _on_pathing_map.is_valid() and _map_root != null:
		_on_pathing_map.call(_map_root.get_pathing_map())
	if _refresh_pathing.is_valid():
		_refresh_pathing.call()


func _display_name() -> String:
	if _map_display_name.is_valid():
		return str(_map_display_name.call())
	return _map_dir.get_file()


func _set_status(text: String) -> void:
	if _game_hud != null and _game_hud.has_method("set_status"):
		_game_hud.call("set_status", text)

## Only the explicit acceptance launch adds combat samples to the local base.
func _spawn_review_units(sloc: Dictionary, owner_id: int) -> void:
	var config: Resource = load("res://config/asset_review_start.tres")
	var ids: PackedStringArray = config.unit_ids
	var offsets: PackedVector2Array = config.offsets_wc3
	var position: Dictionary = sloc.get("position", {})
	if ids.size() != offsets.size():
		push_error("Invalid asset review starting configuration")
		return
	for index: int in range(ids.size()):
		var offset: Vector2 = offsets[index]
		var entry: Dictionary = {"typeId": ids[index], "owner": owner_id, "variation": 0,
			"position": {"x": float(position.get("x", 0.0)) + offset.x,
				"y": float(position.get("y", 0.0)) + offset.y, "z": float(position.get("z", 0.0))},
			"angle": MeleeBootstrap.UNIT_FACING_RAD, "scale": {"x": 1.0, "y": 1.0, "z": 1.0},
			"flags": 2, "creationNumber": 95000 + owner_id * 100 + index}
		if not _map_root.add_unit_instance(entry, _map_root.get_heightfield_dict()):
			push_error("Asset review unit spawn failed: " + ids[index])
