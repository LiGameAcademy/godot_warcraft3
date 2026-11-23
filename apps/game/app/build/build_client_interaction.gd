extends Node

## Player placement input, preview and construction HUD bindings.

signal placement_changed(building_id: String, site_wc3: Vector2, valid: bool)
signal placement_committed(building_id: String, site_wc3: Vector2)
signal placement_cancelled_notice()
const HUD_NODE_NAME := "BuildHudSite"
var _map_root: MapLoader
var _heightfield: Wc3Heightfield
var _pathing: Wc3PathingMap
var _path_query: PathQuery
var _crowd_query: UnitCrowdQuery
var _command_router: CommandRouter
var _game_hud: GameHud

## (screen_pos: Vector2) -> Vector3；与 Director._ground_at_screen 同源（Heightfield 射线）。
var _ground_at_screen: Callable

## HUD 当前绑定的工地。
var _hud_site: BuildSite = null

## 瞄准控制器 / 幽灵。
var _placement: BuildPlacementController = null
var _ghost: BuildPlacementGhost = null
## 是否处于工地钉住状态：开工令下达但工人尚未到位的工地。
var _site_ghost_pinned: bool = false
## 进入瞄准后需要先移动鼠标才能确认；避免同帧点 HUD 误提交。
var _confirm_armed: bool = false
## 最近一次光标坐标（GUI 检测 / 提交用）。
var _last_screen_pos: Vector2 = Vector2.ZERO


## 外部喂入当前光标位置（Director 的鼠标事件转发）。
func update_last_screen_pos(p: Vector2) -> void:
	_last_screen_pos = p


func _get_ground_hit_callable() -> Callable:
	return Callable(self, "_ground_hit_at_screen")


func _ground_hit_at_screen(screen_pos: Vector2) -> Vector3:
	_last_screen_pos = screen_pos
	# MapLoader 无地面拾取；必须走 Director 注入的 Heightfield 射线。
	if _ground_at_screen.is_valid():
		var hit: Variant = _ground_at_screen.call(screen_pos)
		if hit is Vector3:
			return hit as Vector3
	return Vector3.INF


func _heightfield_ref() -> Wc3Heightfield:
	return _heightfield


func _pathing_ref() -> Wc3PathingMap:
	return _pathing


func _path_query_ref() -> PathQuery:
	return _path_query


func _crowd_query_ref() -> UnitCrowdQuery:
	return _crowd_query


func _cell_reservation_ref() -> PathCellReservation:
	# BuildPlacementController 期望 pathing/cell_reservation 都可达；cell_reservation 由
	# Director 通过 path_query.bind_reservation 注入，这里复用 path_query 的引用。
	return _path_query_ref().reservation if _path_query != null else null


## BuildController 反查工地用（兼容旧 (site_wc3, building_id) 顺序）。
func site_lookup_key(building_id: String, site_wc3: Vector2) -> String:
	if site_wc3 == Vector2.INF:
		return "%s_inf" % building_id
	return "%s_%.3f_%.3f" % [building_id, site_wc3.x, site_wc3.y]


func construction_key(order: BuildOrder) -> String:
	if order == null:
		return ""
	return site_lookup_key(order.building_id, order.site_wc3)


func sync_hud_for_selection(primary_getter: Callable) -> void:
	if _game_hud == null or not primary_getter.is_valid():
		return
	var primary: Node3D = primary_getter.call() as Node3D
	if primary == null:
		unbind_hud_site()
		if _game_hud != null:
			_game_hud.clear_build_progress()
		return
	if UnitLife.is_under_construction(primary):
		var r := UnitLife.ratio(primary)
		var d: Dictionary = primary.get_meta("unit_data", {})
		var tid := str(d.get("typeId", ""))
		if _game_hud.has_method("clear_train_queue"):
			_game_hud.clear_train_queue()
		_game_hud.set_build_progress(true, r, "建造 %s %d%%" % [tid, int(round(r * 100.0))])
		unbind_hud_site()
		return
	var bc := primary.get_node_or_null("BuildController") as BuildController
	var site: BuildSite = bc.current_site() if bc != null else null
	if is_instance_valid(site) and site.is_active():
		if _game_hud.has_method("clear_train_queue"):
			_game_hud.clear_train_queue()
		bind_hud_site(site)
		var total := site.total()
		var ratio := 0.0 if total <= 0.0 else clampf(site.elapsed() / total, 0.0, 1.0)
		var order := site.current_order()
		var bid := order.building_id if order != null else ""
		_game_hud.set_build_progress(true, ratio, "建造 %s %d%%" % [bid, int(round(ratio * 100.0))])
		return
	unbind_hud_site()
	_game_hud.clear_build_progress()
	if _game_hud.has_method("clear_train_queue"):
		_game_hud.clear_train_queue()


func bind_hud_site(site: BuildSite) -> void:
	if site == null or site == _hud_site:
		return
	unbind_hud_site()
	_hud_site = site
	if not site.progress_changed.is_connected(_on_hud_site_progress):
		site.progress_changed.connect(_on_hud_site_progress)


func unbind_hud_site() -> void:
	if _hud_site != null and is_instance_valid(_hud_site):
		if _hud_site.progress_changed.is_connected(_on_hud_site_progress):
			_hud_site.progress_changed.disconnect(_on_hud_site_progress)
	_hud_site = null


func _on_hud_site_progress(elapsed: float, total: float, ratio: float) -> void:
	if _game_hud == null:
		return
	var bid := ""
	if _hud_site != null:
		var order := _hud_site.current_order()
		if order != null:
			bid = order.building_id
	var caption := "建造 %s %d%%" % [bid, int(round(ratio * 100.0))]
	if total > 0.0:
		caption += " · %.0f/%.0fs" % [elapsed, total]
	_game_hud.set_build_progress(true, ratio, caption)


func _update_hud_if_relevant(key: String, ratio: float, elapsed: float, total: float) -> void:
	# HUD 实时刷新：仅在 _hud_site 绑定的 key 上调一次。
	if _hud_site == null or _game_hud == null:
		return
	var site_order := _hud_site.current_order()
	if site_order == null or construction_key(site_order) != key:
		return
	var bid := str(site_order.building_id)
	var caption := "建造 %s %d%%" % [bid, int(round(ratio * 100.0))]
	if total > 0.0:
		caption += " · %.0f/%.0fs" % [elapsed, total]
	_game_hud.set_build_progress(true, ratio, caption)


## ───────────────── 放置 / 瞄准 ─────────────────


func is_build_targeting() -> bool:
	return _placement != null and _placement.is_active()


func current_placement_building_id() -> String:
	if _placement == null:
		return ""
	return _placement.current_building_id()


func is_placement_valid() -> bool:
	if _placement == null:
		return false
	return _placement.is_valid()


func begin_placement(building_id: String, screen_pos: Vector2, confirm_armed: bool) -> bool:
	if not BuildingCatalog.is_building(building_id):
		if _game_hud:
			_game_hud.set_status("未知建筑 %s" % building_id)
		return false
	_ensure_placement_objects()
	_ensure_ghost_node(building_id)
	_placement.begin(building_id)
	_confirm_armed = confirm_armed
	_last_screen_pos = screen_pos
	_placement.update_screen(screen_pos)
	_apply_ghost_to_screen()
	return true


func update_placement_screen(screen_pos: Vector2) -> void:
	if _placement == null:
		return
	_last_screen_pos = screen_pos
	_placement.update_screen(screen_pos)
	_apply_ghost_to_screen()


func cancel_placement() -> void:
	if _placement == null:
		return
	_placement.cancel()
	_confirm_armed = false
	clear_pinned_ghost()
	emit_placement_cancelled()


func commit_placement(screen_pos: Vector2, selected_getter: Callable, missing_required: Array, can_afford: bool) -> int:
	if _placement == null or not _placement.is_active():
		return 0
	_last_screen_pos = screen_pos
	_placement.update_screen(screen_pos)
	if not _placement.is_valid():
		if _game_hud:
			_game_hud.set_status("无法在此处建造（合法位置？）")
		return 0
	var bid := _placement.current_building_id()
	var site := _placement.current_site_wc3()
	if not can_afford:
		cancel_placement()
		return 0
	if not missing_required.is_empty():
		cancel_placement()
		return 0
	if not _placement.commit():
		return 0
	_confirm_armed = false
	var peasants: Array = []
	if selected_getter.is_valid():
		peasants = selected_getter.call()
	if _command_router == null:
		cancel_placement()
		return 0
	var peasants2: Array = _command_router.filter_peasants(peasants)
	var n := _command_router.issue_build(peasants2, bid, site, UnitOrder.Source.TARGETING)
	emit_placement_committed(bid, site)
	if n <= 0:
		clear_pinned_ghost()
		if _game_hud:
			_game_hud.set_status("建造下令失败（需选中空闲农民）")
		return n
	pin_site_ghost(bid, site)
	if _game_hud:
		_game_hud.set_status("建造：农民前往工地")
	return n


func pin_site_ghost(building_id: String, site_wc3: Vector2) -> void:
	_ensure_ghost_node(building_id)
	if _ghost == null:
		return
	_site_ghost_pinned = true
	var sample := PlacementRules.sample_footprint(building_id, site_wc3, _pathing)
	_ghost.update_from_sample(sample, _pathing, _heightfield, site_wc3)
	_ghost.set_valid(true)
	_ghost.set_pinned_style(true)
	_ghost.set_visible_preview(true)


func clear_pinned_ghost() -> void:
	_site_ghost_pinned = false
	if _ghost != null:
		_ghost.set_pinned_style(false)
		_ghost.set_visible_preview(false)


func _apply_ghost_to_screen() -> void:
	if _placement == null or _ghost == null:
		return
	if _site_ghost_pinned and not _placement.is_active():
		return
	if not _placement.is_active():
		return
	var site := _placement.current_site_wc3()
	if site == Vector2.INF:
		_ghost.set_visible_preview(false)
		return
	_ghost.set_visible_preview(true)
	_ghost.update_from_sample(
		_placement.current_footprint_sample(),
		_pathing,
		_heightfield,
		site
	)


func _ensure_placement_objects() -> void:
	if _placement == null:
		_placement = BuildPlacementController.new()
		_placement.configure(
			_get_ground_hit_callable(),
			Callable(self, "_heightfield_ref"),
			Callable(self, "_pathing_ref"),
			Callable(self, "_cell_reservation_ref")
		)
		_placement.placement_changed.connect(_on_placement_changed)
		_placement.placement_cancelled.connect(_on_placement_cancelled)
		_placement.placement_committed.connect(_on_placement_committed)


func _ensure_ghost_node(building_id: String) -> void:
	if _ghost == null:
		_ghost = BuildPlacementGhost.new()
		_ghost.name = "BuildPlacementGhost"
		if _map_root != null:
			_map_root.add_child(_ghost)
		else:
			add_child(_ghost)
	if _map_root != null:
		_ghost.configure(_map_root.get_model_cache(), _map_root.get_id_catalog())
	_ghost.set_building(building_id)


func _on_placement_changed(bid: String, site: Vector2, valid: bool) -> void:
	if _ghost != null and _placement != null and _placement.is_active():
		_apply_ghost_to_screen()
	placement_changed.emit(bid, site, valid)


func _on_placement_cancelled() -> void:
	_confirm_armed = false
	if not _site_ghost_pinned and _ghost != null:
		_ghost.set_visible_preview(false)
	placement_cancelled_notice.emit()


func _on_placement_committed(_bid: String, _site: Vector2) -> void:
	_confirm_armed = false


func emit_placement_committed(bid: String, site: Vector2) -> void:
	placement_committed.emit(bid, site)


func emit_placement_cancelled() -> void:
	placement_cancelled_notice.emit()


## 测试 / 验收：当前是否允许提交（避免按 _confirm_armed 后立刻同帧点击）。
func is_confirm_armed() -> bool:
	return _confirm_armed


func set_confirm_armed(v: bool) -> void:
	_confirm_armed = v