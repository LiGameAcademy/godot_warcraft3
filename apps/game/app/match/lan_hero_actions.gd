extends RefCounted

## Applies hero intents and exposes private hero state to its own seat.

static func apply(game: GameMain, slot: int, unit: Node3D, action: String, target: int,
		goal: Vector2, item: String) -> String:
	if action == "revive":
		return _result(game.revive_lan_hero(unit, item, slot))
	if not TechPresence.is_hero_id(CombatQuery.type_id_of(unit)):
		return "not_hero"
	match action:
		"learn":
			var learned: bool = bool(HeroSkill.learn(unit, item).get("ok", false))
			if learned:
				game.ensure_lan_hero_passives(unit)
			return _result(learned)
		"cast":
			return _cast(game, unit, goal, item)
		"use_item":
			var inventory: Inventory = Inventory.of(unit)
			if inventory == null or not item.is_valid_int():
				return "invalid_item_slot"
			var index: int = item.to_int()
			if index < 0 or index >= inventory.slots.size():
				return "invalid_item_slot"
			return _result(bool(inventory.try_use(index).get("ok", false)))
		"buy":
			var shop: Node3D = game.map_root.find_unit_node(target)
			if not CombatQuery.is_alive_in_world(shop) or not ShopCatalog.is_shop(CombatQuery.type_id_of(shop)) or not MatchVision.can_target(unit, shop):
				return "invalid_shop"
			return _result(game.buy_lan_item(unit, shop, item, slot))
	return "unsupported_action"


static func project(unit: Node3D, entry: Dictionary) -> void:
	if not TechPresence.is_hero_id(CombatQuery.type_id_of(unit)):
		return
	entry["hero_level"] = AbilityCatalog.hero_level_of(unit)
	entry["hero_xp"] = HeroProgression.xp_of(unit)
	entry["mana"] = UnitMana.get_mana(unit)
	entry["skill_points"] = HeroSkill.points_available(unit)
	entry["skills"] = AbilityCatalog.hero_ability_ids_for_unit(CombatQuery.type_id_of(unit))
	entry["learned"] = HeroSkill.ability_levels(unit).duplicate()
	var cooldowns: Dictionary = {}
	for skill: String in entry["skills"]:
		cooldowns[skill] = AbilityCooldowns.remaining(unit, skill)
	entry["skill_cooldowns"] = cooldowns
	var items: Array[Dictionary] = []
	var inventory: Inventory = Inventory.of(unit)
	if inventory != null:
		for index: int in range(inventory.slots.size()):
			var item: ItemInstance = inventory.item_at(index)
			items.append({} if item == null else {"type_id": item.type_id,
				"charges": item.charges, "cooldown": inventory.cooldown_remaining(index)})
	entry["items"] = items


static func dead_heroes(slot: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for hero: Dictionary in HeroDeathRegistry.dead_heroes(slot):
		var level: int = int(hero.level)
		var type_id: String = str(hero.type_id)
		result.append({"type_id": type_id, "level": level,
			"gold": HeroDeathRegistry.revive_cost(level, type_id)})
	return result


static func _cast(game: GameMain, unit: Node3D, goal: Vector2, item: String) -> String:
	if (not AbilityCatalog.hero_ability_ids_for_unit(CombatQuery.type_id_of(unit)).has(item)
			or HeroSkill.learned_level(unit, item) <= 0 or not AbilityCatalog.is_supported(item)
			or AbilityCatalog.is_passive_ability(item) or UnitStatusEffects.is_stunned(unit)):
		return "invalid_skill"
	var kind: int = AbilityCatalog.target_kind(item)
	if kind == AbilityCatalog.TARGET_POINT:
		var vision: MatchVision = MatchVision.of(game)
		if not goal.is_finite() or vision == null or not vision.sees_point(CombatQuery.owner_of(unit), goal):
			return "invalid_target"
	elif kind != AbilityCatalog.TARGET_SELF:
		return "unsupported_target_kind"
	else:
		goal = Wc3Coords.godot_to_wc3_xy(unit.global_position)
	return _result(game.cast_lan_hero_skill(unit, item, goal))


static func _result(ok: bool) -> String:
	return "accepted" if ok else "rule_rejected"
