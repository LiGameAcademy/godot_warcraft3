extends Node

const LAN = preload("res://app/match/lan_move_lab.gd")
const HERO: String = "Hamg"
const SKILL: String = "AHwe"
const POTION: String = "phea"

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var boot: Node = (load("res://boot.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(boot)
	get_tree().current_scene = boot
	if not await _until(func() -> bool: return get_tree().current_scene is LAN, 300000):
		_fail("boot")
		return
	var room: LAN = get_tree().current_scene as LAN
	if not await _until(func() -> bool: return room._active, 160000):
		_fail("room activation")
		return
	if "--lan-dev-host" in OS.get_cmdline_user_args():
		await _host(room)
	else:
		await _guest(room)

func _host(room: LAN) -> void:
	var game: GameMain = room._game
	var director: GameDirector = game.game_director
	var shop: Node3D
	for node: Node in game.map_root.get_unit_layer().get_children():
		if node is Node3D and POTION in ShopCatalog.stock_ids(CombatQuery.type_id_of(node)):
			shop = node
			break
	if shop == null:
		_fail("no map shop sells potion")
		return
	var point: Vector2 = Wc3Coords.godot_to_wc3_xy(shop.global_position)
	var hero: Node3D = director._spawn_trained_unit(HERO, point + Vector2(150, 0), 1)
	var hall: Node3D = game.map_root.find_unit_node(90100)
	var altar: Node3D = director._spawn_trained_unit("halt", Wc3Coords.godot_to_wc3_xy(hall.global_position) + Vector2(256, 0), 1)
	if hero == null or altar == null:
		_fail("spawn fixture")
		return
	UnitLife.set_ratio(hero, 0.45)
	var start: float = UnitLife.ratio(hero)
	print("EI_HERO HOST prepared hero=", _id(hero), " altar=", _id(altar), " shop=", _id(shop), " life=", start)
	if not await _until(func() -> bool: return is_instance_valid(hero) and UnitLife.ratio(hero) > 0.65 and HeroSkill.learned_level(hero, SKILL) == 1, 45000):
		_fail("host did not see learned skill and potion heal")
		return
	print("EI_HERO HOST learned and healed life=", UnitLife.ratio(hero))
	await get_tree().create_timer(2.0).timeout
	var attacker: Node3D = game.map_root.find_unit_node(90001)
	director._damage_pipeline.apply({"attacker": attacker, "target": hero, "dmgplus": 100000, "dice": 0, "sides": 1})
	if not await _until(func() -> bool: return HeroDeathRegistry.dead_count(1) == 1):
		_fail("combat did not record death")
		return
	print("EI_HERO HOST death recorded")
	if not await _until(func() -> bool: return _has_restored_hero(game), 150000):
		_fail("host did not restore hero")
		return
	if not _check(director.get_session().stocks[1].gold == 180, "authoritative ledger after one purchase and one revival"):
		return
	print("EI_HERO HOST restored hero")
	if not await _until(func() -> bool: return room._finished, 15000):
		_fail("guest did not leave after verification")
		return
	print("EI_HERO HOST PASS")
	get_tree().quit(0)

func _guest(room: LAN) -> void:
	if not await _until(func() -> bool: return not _owned_hero(room._board._units, 1).is_empty(), 30000):
		_fail("missing owned hero projection")
		return
	var hero: Dictionary = _owned_hero(room._board._units, 1)
	var id: int = hero.id
	var gold: int = _gold(room)
	if not await _order(room, "learn", 90001, SKILL, "forbidden_entity"):
		return
	if not await _order(room, "cast", id, SKILL, "invalid_skill"):
		return
	if not await _order(room, "learn", id, SKILL, "accepted"):
		return
	if not await _until(func() -> bool: return int(room._board._units.get(id, {}).get("learned", {}).get(SKILL, 0)) == 1):
		_fail("learn projection")
		return
	if not await _order(room, "learn", id, SKILL, "rule_rejected"):
		return
	if not await _order(room, "cast", id, SKILL, "accepted", 0, hero.position + Vector2(60, 0)):
		return
	if not await _until(func() -> bool: return float(room._board._units.get(id, {}).get("skill_cooldowns", {}).get(SKILL, 0.0)) > 0):
		_fail("cast cooldown projection")
		return
	var cast_hero: Dictionary = room._board._units[id]
	if not _check(cast_hero.mana < hero.mana and cast_hero.skill_points == 0, "mana spent and skill point consumed"):
		return
	var shop_id: int
	for resource: Dictionary in room._board._resources:
		if resource.kind == "shop" and POTION in resource.offers:
			shop_id = resource.id
			break
	if not _check(shop_id > 0, "visible shop offer"):
		return
	if not await _order(room, "buy", id, POTION, "accepted", shop_id):
		return
	if not await _until(func() -> bool: return _item_type(room, id) == POTION):
		_fail("purchased potion missing")
		return
	var expected_gold: int = gold - ShopCatalog.price_gold(POTION)
	if not _check(_gold(room) == expected_gold and _gold(room) < gold, "gold debited on purchase"):
		return
	if not await _order(room, "use_item", id, "8", "invalid_item_slot"):
		return
	if not await _order(room, "use_item", id, "0", "accepted"):
		return
	if not await _until(func() -> bool: return _item_type(room, id).is_empty()):
		_fail("potion was not consumed")
		return
	if not await _until(func() -> bool: return not room._board._dead_heroes.is_empty(), 20000):
		_fail("dead hero missing")
		return
	var dead: Dictionary = room._board._dead_heroes[0]
	var altar_id: int
	for unit_id: int in room._board._units:
		var unit: Dictionary = room._board._units[unit_id]
		if unit.type == "halt" and unit.owner == 1:
			altar_id = unit_id
	var fee: int = dead.gold
	if not _check(dead.type_id == HERO and fee > 0 and altar_id > 0, "projected revival quote"):
		return
	if not await _order(room, "revive", altar_id, HERO, "accepted"):
		return
	if not await _until(func() -> bool: return _gold(room) == expected_gold - fee and not room._board._units.get(altar_id, {}).get("queue", []).is_empty()):
		_fail("revival payment or queue missing")
		return
	if not await _order(room, "revive", altar_id, HERO, "rule_rejected"):
		return
	if not await _until(func() -> bool:
		var restored: Dictionary = _owned_hero(room._board._units, 1)
		return not restored.is_empty() and int(restored.id) != id and int(restored.learned.get(SKILL, 0)) == 1, 150000):
		_fail("revival did not restore learned skill with new identity")
		return
	if not _check(_gold(room) == expected_gold - fee and room._board._dead_heroes.is_empty(), "single revive debit and cleared death record"):
		return
	print("EI_HERO GUEST PASS purchase=", gold - expected_gold, " revive=", fee, " gold=", _gold(room))
	get_tree().quit(0)

func _has_restored_hero(game: GameMain) -> bool:
	for node: Node in game.map_root.get_unit_layer().get_children():
		if node is Node3D and CombatQuery.is_alive_in_world(node) and CombatQuery.owner_of(node) == 1 and CombatQuery.type_id_of(node) == HERO:
			return HeroSkill.learned_level(node, SKILL) == 1 and HeroDeathRegistry.dead_count(1) == 0
	return false

func _owned_hero(units: Dictionary, slot: int) -> Dictionary:
	for id: int in units:
		var entry: Dictionary = units[id]
		if entry.owner == slot and entry.type == HERO and entry.in_world:
			var found: Dictionary = entry.duplicate()
			found.id = id
			return found
	return {}

func _item_type(room: LAN, id: int) -> String:
	var items: Array = room._board._units.get(id, {}).get("items", [])
	return "" if items.is_empty() else str(items[0].get("type_id", ""))

func _gold(room: LAN) -> int:
	return room._ledger.text.get_slice(" ", 1).to_int()

func _id(unit: Node3D) -> int:
	return int(unit.get_meta("unit_data", {}).get("creationNumber", 0))

func _order(room: LAN, action: String, id: int, item: String, reply: String,
		target: int = 0, point: Vector2 = Vector2.ZERO) -> bool:
	room._request_economy(action, id, target, point, item, 0)
	var done: bool = await _until(func() -> bool: return not room._awaiting_result)
	return _check(done and room._status.text.ends_with(reply), "%s %s (%s)" % [action, reply, room._status.text])

func _until(predicate: Callable, timeout: int = 8000) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		await get_tree().process_frame
	return false

func _check(ok: bool, label: String) -> bool:
	if ok:
		print("EI_HERO OK ", label)
	else:
		_fail(label)
	return ok

func _fail(label: String) -> void:
	push_error("EI_HERO FAIL " + label)
	get_tree().quit(1)
