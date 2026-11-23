extends RefCounted

## Validates economy intents against the authoritative map and delegates writes to domain rules.

const BUILD_TYPES: Array[String] = ["hhou", "hbar", "halt"]
const TRAIN_TYPES: Array[String] = ["hpea", "hfoo", "Hamg"]
const QUEUE_REVISION: StringName = &"lan_queue_revision"
const MAX_TREES: int = 24
const Battle = preload("res://app/match/lan_battle.gd")
const HeroActions = preload("res://app/match/lan_hero_actions.gd")
const GroundItems = preload("res://app/match/lan_ground_items.gd")

var _game: GameMain


func _init(game: GameMain) -> void:
	_game = game


func bind_router(router: CommandRouter) -> void:
	router.production_queue_ready.connect(_watch_queue)


func apply(slot: int, router: CommandRouter, action: String, id: int, target: int,
		goal: Vector2, item: String, revision: int) -> String:
	var unit: Node3D = _game.map_root.find_unit_node(id)
	if not CombatQuery.is_alive_in_world(unit) or not CombatQuery.is_controllable(unit, slot):
		return "forbidden_entity"
	if UnitLife.is_under_construction(unit):
		return "construction_pending"
	var is_worker: bool = CombatQuery.type_id_of(unit) == "hpea"
	var builder: BuildController = unit.get_node_or_null("BuildController") as BuildController
	var building_active: bool = builder != null and builder.is_active()
	match action:
		"pickup":
			return GroundItems.order(_game.lan_ground_item_host(), router, unit, target)
		"learn", "cast", "use_item", "revive", "buy":
			var result: String = HeroActions.apply(_game, slot, unit, action, target, goal, item)
			if result == "accepted" and action == "revive":
				_watch_queue(unit.get_node("TrainQueue") as TrainQueue)
			return result
		"attack", "attack_move":
			return Battle.attack(_game, router, slot, unit, action, target, goal)
		"gold", "lumber", "build":
			if not is_worker or building_active:
				return "worker_unavailable"
			match action:
				"gold":
					var mine: Node3D = _game.map_root.find_unit_node(target)
					if not CombatQuery.is_alive_in_world(mine) or CombatQuery.type_id_of(mine) != "ngol" or not MatchVision.can_target(unit, mine):
						return "invalid_resource"
					return _accepted(router.issue_harvest_gold([unit], mine) == 1)
				"lumber":
					var trees: TreeRegistry = _game.lan_tree_registry()
					var vision: MatchVision = MatchVision.of(_game)
					if not trees.is_alive(target) or not vision.sees_point(slot, trees.get_pos_wc3(target)):
						return "invalid_resource"
					return _accepted(router.issue_harvest_lumber([unit], target) == 1)
				"build":
					return _build(slot, router, unit, item, goal)
		"cancel_build":
			return _accepted(is_worker and building_active and builder.cancel())
		"train":
			if item not in TRAIN_TYPES:
				return "unsupported_type"
			var stock: PlayerStock = _game.game_director.get_session().stocks[slot]
			if not stock.can_afford_food(BuildingCatalog.get_food_used(item)):
				return "insufficient_food"
			if stock.gold < BuildingCatalog.get_gold_cost(item) or stock.lumber < BuildingCatalog.get_lumber_cost(item):
				return "insufficient_resources"
			return _accepted(router.issue_train(unit, item))
		"cancel_train":
			var queue: TrainQueue = unit.get_node_or_null("TrainQueue") as TrainQueue
			if queue == null or int(queue.get_meta(QUEUE_REVISION, 0)) != revision:
				return "stale_queue"
			return _accepted(_game.cancel_lan_training(unit, target, slot))
		"rally":
			if not BuildingRally.can_set_rally(unit) or not _game.is_lan_move_target_walkable(goal):
				return "invalid_rally"
			BuildingRally.set_ground(unit, goal)
			return "accepted"
	return "unsupported_action"


func snapshot(slot: int, units: Dictionary) -> Dictionary:
	var stock: PlayerStock = _game.game_director.get_session().stocks[slot]
	var centers: Array[Vector2] = []
	for id: int in units:
		var entry: Dictionary = units[id]
		if entry.owner != slot:
			continue
		var unit: Node3D = _game.map_root.find_unit_node(id)
		if unit == null:
			continue
		if entry.in_world:
			centers.append(entry.position)
		entry["building"] = UnitLife.is_under_construction(unit)
		var queue: TrainQueue = unit.get_node_or_null("TrainQueue") as TrainQueue
		if queue != null:
			entry["queue"] = queue.snapshot()
			entry["queue_revision"] = int(queue.get_meta(QUEUE_REVISION, 0))
		if BuildingRally.has_rally(unit):
			entry["rally"] = BuildingRally.goal_wc3(unit)
		HeroActions.project(unit, entry)
	return {"gold": stock.gold, "lumber": stock.lumber, "food_used": stock.food_used,
		"food_cap": stock.food_cap, "resources": _resources(slot, centers),
		"dead_heroes": HeroActions.dead_heroes(slot)}


func _resources(slot: int, centers: Array[Vector2]) -> Array[Dictionary]:
	var vision: MatchVision = MatchVision.of(_game)
	var out: Array[Dictionary] = []
	var trees: TreeRegistry = _game.lan_tree_registry()
	var seen: Dictionary = {}
	for center: Vector2 in centers:
		for id: int in trees.list_near_cn(center, MatchVision.RADIUS):
			if seen.has(id) or seen.size() >= MAX_TREES:
				continue
			seen[id] = true
			out.append({"id": id, "kind": "lumber", "position": trees.get_pos_wc3(id)})
	for node: Node in _game.map_root.get_unit_layer().get_children():
		if not node is Node3D or not CombatQuery.is_alive_in_world(node):
			continue
		var type_id: String = CombatQuery.type_id_of(node)
		if type_id != "ngol" and not ShopCatalog.is_shop(type_id):
			continue
		var mine: Node3D = node as Node3D
		var position: Vector2 = Wc3Coords.godot_to_wc3_xy(mine.global_position)
		if vision.sees_point(slot, position):
			var data: Dictionary = mine.get_meta("unit_data", {})
			out.append({"id": int(data.get("creationNumber", 0)),
				"kind": "gold" if type_id == "ngol" else "shop", "position": position,
				"offers": ShopCatalog.stock_ids(type_id) if type_id != "ngol" else []})
	GroundItems.append_visible(out, _game.lan_ground_item_host(), vision, slot)
	return out


func _build(slot: int, router: CommandRouter, unit: Node3D, item: String, goal: Vector2) -> String:
	if item not in BUILD_TYPES:
		return "unsupported_type"
	if not goal.is_finite() or absf(goal.x) > 100000.0 or absf(goal.y) > 100000.0:
		return "invalid_site"
	var pathing: Wc3PathingMap = _game.map_root.get_pathing_map()
	var site: Vector2 = PlacementRules.snap_site_wc3(item, goal, pathing)
	if not PlacementRules.can_build_at(item, site, pathing) or _pending_site_overlaps(item, site):
		return "invalid_site"
	var stock: PlayerStock = _game.game_director.get_session().stocks[slot]
	if stock.gold < BuildingCatalog.get_gold_cost(item) or stock.lumber < BuildingCatalog.get_lumber_cost(item):
		return "insufficient_resources"
	return _accepted(router.issue_build([unit], item, site) == 1)


func _pending_site_overlaps(item: String, site: Vector2) -> bool:
	var footprint: Vector2 = Vector2(PlacementRules.get_footprint(item)) * Wc3Coords.PATHING_CELL
	var area: Rect2 = Rect2(site - footprint / 2.0, footprint)
	for node: Node in _game.map_root.get_unit_layer().get_children():
		var builder: BuildController = node.get_node_or_null("BuildController") as BuildController
		if builder == null or not builder.is_active():
			continue
		var order: BuildOrder = builder.current_order()
		if order != null:
			var other: Vector2 = Vector2(PlacementRules.get_footprint(order.building_id)) * Wc3Coords.PATHING_CELL
			if area.intersects(Rect2(order.site_wc3 - other / 2.0, other)):
				return true
	return false


func _watch_queue(queue: TrainQueue) -> void:
	if queue.has_meta(QUEUE_REVISION):
		return
	queue.set_meta(QUEUE_REVISION, 0)
	queue.queue_changed.connect(func() -> void:
		queue.set_meta(QUEUE_REVISION, int(queue.get_meta(QUEUE_REVISION)) + 1))


func _accepted(ok: bool) -> String:
	return "accepted" if ok else "rule_rejected"
