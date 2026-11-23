class_name BuildModule
extends "res://app/build/build_client_interaction.gd"

## Owns the construction sites and their start, completion and cancellation.
## 总管只保留窄入口（begin/cancel/commit/issue_build 等），背后状态在本模块内。
## 召唤 / 建造完工入图 / 复活继续走总管入口，模块内只认 BuildOrder 与半成品。

signal construction_started(order: BuildOrder)
signal construction_progress(key: String, ratio: float, elapsed: float, total: float)
signal construction_completed(order: BuildOrder, site_wc3: Vector2, player_owner: int)
signal construction_cancelled(order: BuildOrder)


var _session: GameSession
var _health_bar_manager: HealthBarManager
var _refresh_pathing: Callable
var _alloc_creation_number: Callable
var _build_entry_for: Callable
var _find_anim_player: Callable
var _issue_move: Callable
var _ensure_navigator: Callable
var _ensure_unit_visual: Callable
var _resync_health_bars: Callable
## 工地宿主（工人离开后 BuildSite 挂于此）。
var _sites_host: Node = null
## "%s_x_y" → BuildSite
var _sites_by_key: Dictionary = {}
## building instance_id → BuildSite
var _sites_by_building: Dictionary = {}
## construction_key → { cn, node, building_id, site }
var _active_construction: Dictionary = {}

func configure(deps: Dictionary) -> void:
	_refresh_pathing = deps.get("refresh_pathing", Callable()) as Callable
	_map_root = deps.get("map_root") as MapLoader
	_heightfield = deps.get("heightfield") as Wc3Heightfield
	_pathing = deps.get("pathing") as Wc3PathingMap
	_path_query = deps.get("path_query") as PathQuery
	_crowd_query = deps.get("crowd_query") as UnitCrowdQuery
	_command_router = deps.get("command_router") as CommandRouter
	_session = deps.get("session") as GameSession
	_health_bar_manager = deps.get("health_bar_manager") as HealthBarManager
	_game_hud = deps.get("game_hud") as GameHud
	_alloc_creation_number = deps.get("alloc_creation_number", Callable()) as Callable
	_build_entry_for = deps.get("build_entry_for", Callable()) as Callable
	_find_anim_player = deps.get("find_anim_player", Callable()) as Callable
	_issue_move = deps.get("issue_move", Callable()) as Callable
	_ensure_navigator = deps.get("ensure_navigator", Callable()) as Callable
	_ensure_unit_visual = deps.get("ensure_unit_visual", Callable()) as Callable
	_resync_health_bars = deps.get("resync_health_bars", Callable()) as Callable
	_ground_at_screen = deps.get("ground_at_screen", Callable()) as Callable
	_ensure_sites_host()


func shutdown() -> void:
	cancel_placement()
	unbind_hud_site()
	_refresh_pathing = Callable()
	_map_root = null
	_heightfield = null
	_pathing = null
	_path_query = null
	_crowd_query = null
	_command_router = null
	_session = null
	_health_bar_manager = null
	_game_hud = null
	_alloc_creation_number = Callable()
	_build_entry_for = Callable()
	_find_anim_player = Callable()
	_issue_move = Callable()
	_ensure_navigator = Callable()
	_ensure_unit_visual = Callable()
	_resync_health_bars = Callable()
	_ground_at_screen = Callable()


func _exit_tree() -> void:
	shutdown()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		shutdown()


func find_site(site_wc3: Vector2, building_id: String) -> BuildSite:
	var key := site_lookup_key(building_id, site_wc3)
	var site: Variant = _sites_by_key.get(key)
	return site if is_instance_valid(site) and site.is_active() else null


func find_site_by_key(site_wc3: Vector2, building_id: String) -> BuildSite:
	return find_site(site_wc3, building_id)


func find_site_for_node(building_node: Node3D) -> BuildSite:
	if building_node == null or not is_instance_valid(building_node):
		return null
	var site: Variant = _sites_by_building.get(building_node.get_instance_id())
	if is_instance_valid(site) and site.is_active():
		return site
	var d: Dictionary = building_node.get_meta("unit_data", {})
	var bid := str(d.get("typeId", ""))
	var pos: Dictionary = d.get("position", {})
	return find_site(Vector2(float(pos.get("x", 0.0)), float(pos.get("y", 0.0))), bid)


func build_entry_for(building_id: String, site_wc3: Vector2, player_owner: int, creation_number: int = -1) -> Dictionary:
	if _build_entry_for.is_valid():
		return _build_entry_for.call(building_id, site_wc3, player_owner, creation_number) as Dictionary
	return {
		"typeId": building_id,
		"position": {"x": site_wc3.x, "y": site_wc3.y},
		"angle": MeleeBootstrap.UNIT_FACING_RAD,
		"owner": player_owner,
		"creationNumber": creation_number,
		"variation": 0,
		"isBuilding": true,
	}


func _alloc_cn() -> int:
	if _alloc_creation_number.is_valid():
		return int(_alloc_creation_number.call())
	return -1


## 工地宿主：BuildController 离开后 BuildSite 挂这里。
func _ensure_sites_host() -> void:
	if _sites_host != null and is_instance_valid(_sites_host):
		return
	var host := Node.new()
	host.name = "BuildSitesHost"
	host.add_to_group("build_sites_host")
	add_child(host)
	_sites_host = host


func register_site(site: BuildSite, building_node: Node3D, order: BuildOrder) -> void:
	if site == null or order == null:
		return
	var key := site_lookup_key(order.building_id, order.site_wc3)
	_sites_by_key[key] = site
	if building_node != null and is_instance_valid(building_node):
		_sites_by_building[building_node.get_instance_id()] = site
	if not site.build_completed.is_connected(_on_site_completed):
		site.build_completed.connect(_on_site_completed)


func unregister_site(order: BuildOrder, building_node: Node3D = null) -> void:
	if order == null:
		return
	var key := site_lookup_key(order.building_id, order.site_wc3)
	var site: Variant = _sites_by_key.get(key)
	_sites_by_key.erase(key)
	if is_instance_valid(site):
		if site.build_completed.is_connected(_on_site_completed):
			site.build_completed.disconnect(_on_site_completed)
	if building_node != null and is_instance_valid(building_node):
		_sites_by_building.erase(building_node.get_instance_id())
	if is_instance_valid(site) and site.is_active() == false:
		if site.get_parent() == _sites_host:
			site.queue_free()


func _on_site_completed(order: BuildOrder, site_wc3: Vector2, player_owner: int) -> void:
	# 与 BuildController 信号同名触发；BuildController 也会再发 build_completed，
	# _on_build_completed 用 _active_construction 状态机去重。
	on_construction_completed(order, site_wc3, player_owner)


## 半成品入图 → 注册工地 → 调进度 / 暂停表现 → 让位其它单位。
func on_construction_started(order: BuildOrder) -> void:
	var started: int = MatchHotpathMetrics.begin()
	_measured_on_construction_started(order)
	MatchHotpathMetrics.finish(&"construction_start", started)


func _measured_on_construction_started(order: BuildOrder) -> void:
	if order == null or _map_root == null or _heightfield == null:
		return
	var key := construction_key(order)
	if _active_construction.has(key):
		return
	var player_owner := order.owner
	if _has_local_feedback(player_owner):
		clear_pinned_ghost()
	if order.builder != null:
		var bc0 := order.builder.get_node_or_null("BuildController") as BuildController
		if bc0 != null and bc0.is_building() and _ensure_unit_visual.is_valid():
			var vis: Variant = _ensure_unit_visual.call(order.builder)
			if vis != null and vis.has_method("set_building_work"):
				vis.call("set_building_work", true)
	var cn := _alloc_cn()
	var entry := build_entry_for(order.building_id, order.site_wc3, player_owner, cn)
	entry["hitPoints"] = 5.0
	entry["under_construction"] = true
	var node := _map_root.add_unit_instance(entry, _heightfield.as_dict_view(), false) as Node3D
	if node == null:
		push_warning("BuildModule: 半成品建筑刷出失败 %s" % order.building_id)
		return
	UnitLife.ensure(node)
	UnitLife.set_under_construction(node, true)
	UnitLife.set_ratio(node, 0.05)
	## Birth 已由 MapUnitLayer 对 under_construction 播放，此处不再重复 apply_phase。
	var bc: BuildController = null
	if order.builder != null:
		bc = order.builder.get_node_or_null("BuildController") as BuildController
	var site: BuildSite = bc.current_site() if bc != null else null
	if site == null:
		site = find_site(order.site_wc3, order.building_id)
	_active_construction[key] = {
		"cn": cn,
		"node": node,
		"building_id": order.building_id,
		"site": site,
	}
	register_site(site, node, order)
	if site != null and not bool(site.get_meta("pause_wired", false)):
		site.set_meta("pause_wired", true)
		site.paused_changed.connect(_on_construction_paused.bind(key))
	if site != null:
		_apply_construction_paused(node, order.building_id, site.is_paused())
		var cb := _on_construction_progress.bind(key)
		if not site.progress_changed.is_connected(cb):
			site.progress_changed.connect(cb)
	_refresh_dynamic_pathing()
	_make_way_for_construction(order, node, site)
	if _health_bar_manager != null:
		if _health_bar_manager.has_method("ensure_for"):
			_health_bar_manager.ensure_for(node)
		elif _resync_health_bars.is_valid():
			_resync_health_bars.call()
	elif _resync_health_bars.is_valid():
		_resync_health_bars.call()
	construction_started.emit(order)
	if _game_hud != null and _has_local_feedback(player_owner):
		_game_hud.set_status("开工：%s" % order.building_id)


func on_construction_completed(order: BuildOrder, site_wc3: Vector2, player_owner: int) -> Node3D:
	if order == null:
		return null
	var key := construction_key(order)
	if not _active_construction.has(key):
		return null
	var rec: Dictionary = _active_construction[key]
	var building_node: Node3D = rec.get("node") as Node3D
	_active_construction.erase(key)
	if building_node != null and is_instance_valid(building_node):
		UnitLife.set_under_construction(building_node, false)
		UnitLife.set_ratio(building_node, 1.0)
		var cache = map_root_get_model_cache()
		if cache != null:
			BuildingVisual.apply_phase(cache, building_node, order.building_id, BuildingVisual.Phase.IDLE)
	elif _map_root != null and _heightfield != null:
		var entry := build_entry_for(order.building_id, site_wc3, player_owner, _alloc_cn())
		building_node = _map_root.add_unit_instance(entry, _heightfield.as_dict_view()) as Node3D
		_refresh_dynamic_pathing()
	if _session != null:
		var stock := _session.stocks.get(player_owner) as PlayerStock
		if stock != null:
			var fmade: int = BuildingCatalog.get_food_made(order.building_id)
			if fmade > 0:
				stock.add_food_cap(fmade)
	unregister_site(order, building_node)
	if _has_local_feedback(player_owner):
		unbind_hud_site()
	if _game_hud != null and _has_local_feedback(player_owner):
		_game_hud.clear_build_progress()
		_game_hud.set_status("完工：%s @ (%.0f, %.0f)" % [order.building_id, site_wc3.x, site_wc3.y])
	if _resync_health_bars.is_valid():
		_resync_health_bars.call()
	construction_completed.emit(order, site_wc3, player_owner)
	return building_node if is_instance_valid(building_node) else null


func on_construction_cancelled(order: BuildOrder) -> void:
	var local_feedback: bool = order == null or _has_local_feedback(order.owner)
	if local_feedback:
		clear_pinned_ghost()
	if order != null:
		var key := construction_key(order)
		if _active_construction.has(key):
			var rec: Dictionary = _active_construction[key]
			var cn := int(rec.get("cn", -1))
			var building_node: Node3D = rec.get("node") as Node3D
			if cn >= 0 and _map_root != null:
				_map_root.remove_unit_instance(cn)
				_refresh_dynamic_pathing()
			_active_construction.erase(key)
			unregister_site(order, building_node)
	if local_feedback:
		unbind_hud_site()
	if _game_hud != null and local_feedback:
		_game_hud.clear_build_progress()
		if order != null and not order.cancel_reason.is_empty():
			_game_hud.set_status(order.cancel_reason)
	if _resync_health_bars.is_valid():
		_resync_health_bars.call()
	construction_cancelled.emit(order)


func _on_construction_paused(paused: bool, key: String) -> void:
	if not _active_construction.has(key):
		return
	var rec: Dictionary = _active_construction[key]
	var node: Node3D = rec.get("node") as Node3D
	if node == null or not is_instance_valid(node):
		return
	_apply_construction_paused(node, str(rec.get("building_id", "")), paused)


func _on_construction_progress(elapsed: float, total: float, ratio: float, key: String) -> void:
	if not _active_construction.has(key):
		return
	var rec: Dictionary = _active_construction[key]
	var node: Node3D = rec.get("node") as Node3D
	if node == null or not is_instance_valid(node):
		return
	UnitLife.set_ratio(node, maxf(ratio, 0.05))
	construction_progress.emit(key, ratio, elapsed, total)
	_update_hud_if_relevant(key, ratio, elapsed, total)


func _apply_construction_paused(building: Node3D, building_id: String, paused: bool) -> void:
	if building == null:
		return
	if _find_anim_player.is_valid():
		var ap := _find_anim_player.call(building) as AnimationPlayer
		if ap != null:
			ap.speed_scale = 0.0 if paused else 1.0
	for n in building.find_children("*", "GPUParticles3D", true, false):
		(n as GPUParticles3D).emitting = not paused
	for n2 in building.find_children("*", "CPUParticles3D", true, false):
		(n2 as CPUParticles3D).emitting = not paused
	if not paused and not building_id.is_empty():
		var cache = map_root_get_model_cache()
		if cache != null:
			BuildingVisual.apply_phase(cache, building, building_id, BuildingVisual.Phase.BIRTH)


func _make_way_for_construction(order: BuildOrder, building_node: Node3D, site: BuildSite) -> void:
	if order == null or _map_root == null or _pathing == null:
		return
	var layer := _map_root.get_unit_layer()
	if layer == null:
		return
	var exclude: Array = []
	if building_node != null:
		exclude.append(building_node)
	if order.builder != null:
		exclude.append(order.builder)
	if site != null:
		for b in site.active_builders():
			exclude.append(b)
	var blockers: Array[Node3D] = BuildFootprintClearance.collect_blockers(
		layer, order.building_id, order.site_wc3, _pathing, _crowd_query, exclude
	)
	if blockers.is_empty():
		return
	var aabb: Rect2 = BuildFootprintClearance.footprint_aabb_wc3(
		order.building_id, order.site_wc3, _pathing
	)
	for unit in blockers:
		if unit == null or not is_instance_valid(unit):
			continue
		var tid := str(unit.get_meta("unit_data", {}).get("typeId", ""))
		var pos := Wc3Coords.godot_to_wc3_xy(unit.global_position)
		var goal: Vector2 = BuildFootprintClearance.resolve_outside(
			unit, tid, pos, order.site_wc3, aabb, _path_query, _crowd_query
		)
		if goal == Vector2.INF:
			continue
		if _command_router != null:
			_command_router.issue_move_to_wc3([unit], goal, UnitOrder.Source.UNKNOWN)
		elif _ensure_navigator.is_valid():
			var nav := _ensure_navigator.call(unit) as UnitNavigator
			if nav != null:
				nav.go_to_wc3(goal)


func map_root_get_model_cache() -> MapModelCache:
	if _map_root == null:
		return null
	if _map_root.has_method("get_model_cache"):
		return _map_root.call("get_model_cache") as MapModelCache
	return null


func _refresh_dynamic_pathing() -> void:
	if _refresh_pathing.is_valid():
		_refresh_pathing.call()


## HUD 工地：刷新选中或主动取消时调用。

func _has_local_feedback(owner: int) -> bool:
	var vision: MatchVision = MatchVision.of(self)
	return vision == null or owner == vision.local_slot
