extends RefCounted

## Drives the host seat in development smoke runs.

var economy_passed: bool
var _hall: int
var _battle_damage: Array[bool] = [false, false]


func train(game: GameMain, order: Callable) -> bool:
	var hall: Node3D = _find(game, 0, "htow")
	if hall == null:
		return false
	_hall = _id(hall)
	return order.call("train", _hall, 0, Vector2.ZERO, "hpea", 0) == "accepted"


func check_ledger(units: Dictionary, stock: Dictionary, bot_enabled: bool, match_id: int, version: int) -> bool:
	var gold: int = PlayerStock.MELEE_GOLD
	var lumber: int = PlayerStock.MELEE_LUMBER
	var food: int = 5
	if bot_enabled:
		gold -= BuildingCatalog.get_gold_cost("hpea")
		lumber -= BuildingCatalog.get_lumber_cost("hpea")
		food += BuildingCatalog.get_food_used("hpea")
	if stock.gold != gold or stock.lumber != lumber or stock.food_used != food \
			or stock.food_cap != PlayerStock.MELEE_TOWN_HALL_FOOD:
		return false
	if bot_enabled and not economy_passed:
		var count: int = 0
		for entry: Dictionary in units.values():
			if entry.owner == 0 and entry.type == "hpea":
				count += 1
		var hall: Dictionary = units.get(_hall, {})
		if count == 6 and hall.get("queue", []).is_empty():
			economy_passed = true
			print("EI_LAN_HOST_BOT PASS match=%d version=%d workers=%d gold=%d lumber=%d food=%d/%d" %
				[match_id, version, count, gold, lumber, food, stock.food_cap])
	return true


func seed_battle(game: GameMain, order: Callable) -> bool:
	var hall: Node3D = _find(game, 0, "htow")
	var worker: Node3D = _find(game, 0, "hpea")
	if hall == null or worker == null:
		return false
	var position: Vector2 = Wc3Coords.godot_to_wc3_xy(worker.global_position)
	var guest: Node3D = game.game_director._spawn_trained_unit("hfoo", position, 1)
	var host: Node3D = game.game_director._spawn_trained_unit("hfoo", position + Vector2(80, 0), 0)
	if guest == null or host == null:
		return false
	# Short fixture: retain enough hall life for several ordinary attacks.
	UnitLife.set_ratio(hall, 0.045)
	game.game_director._damage_pipeline.damage_applied.connect(_on_damage)
	return order.call("attack", _id(host), _id(guest), Vector2.ZERO, "", 0) == "accepted"


func battle_passed() -> bool:
	return _battle_damage[0] and _battle_damage[1]


func _on_damage(result: Dictionary) -> void:
	var attacker: Node = result.get("attacker") as Node
	var target: Node = result.get("target") as Node
	if attacker == null or target == null or CombatQuery.type_id_of(attacker) != "hfoo":
		return
	var owner: int = CombatQuery.owner_of(attacker)
	if owner == 0 and CombatQuery.type_id_of(target) == "hfoo":
		_battle_damage[0] = true
	elif owner == 1 and CombatQuery.type_id_of(target) == "htow" and bool(result.get("killed", false)):
		_battle_damage[1] = true
	print("EI_LAN battle damage owner=%d target=%s killed=%s" %
		[owner, CombatQuery.type_id_of(target), result.get("killed", false)])


func _find(game: GameMain, slot: int, type: String) -> Node3D:
	for node: Node in game.map_root.get_unit_layer().get_children():
		if CombatQuery.owner_of(node) == slot and CombatQuery.type_id_of(node) == type:
			return node as Node3D
	return null


func _id(node: Node3D) -> int:
	var data: Dictionary = node.get_meta("unit_data", {})
	return int(data.get("creationNumber", 0))
