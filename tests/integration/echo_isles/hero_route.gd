extends Node
## Commands a living archmage through a map camp, merchant, death and paid revival.

const CAMP := Vector2(-3307, 4359)
const MARKET := Vector2(-256, 2944)
const SKILL := "AHwe"
var complete: bool
var _game: GameMain
var _router: CommandRouter
var _enemy_start: Vector2
var _stage: String = "camp"
var _kills: int
var _hero_id: int
var _move_from: Vector2
var _last_goal: Dictionary = {}
var _steps: int

func configure(game: GameMain, router: CommandRouter, enemy_hall: Node3D) -> void:
	_game = game
	_router = router
	_enemy_start = _xy(enemy_hall)
	game.game_director._damage_pipeline.damage_applied.connect(_on_damage)

func advance() -> void:
	var units: Array[Node] = _game.map_root.get_unit_layer().get_children()
	var hero: Node3D
	var party: Array[Node3D] = []
	var shop: Node3D
	var altar: Node3D
	for unit: Node3D in _router.filter_controllable(units):
		if not CombatQuery.is_alive_in_world(unit):
			continue
		match CombatQuery.type_id_of(unit):
			"Hamg":
				hero = unit
			"hfoo":
				party.append(unit)
			"halt":
				altar = unit
	for unit: Node in units:
		if unit is Node3D and CombatQuery.type_id_of(unit) == "nmrk":
			shop = unit as Node3D
			break
	_steps += 1
	if _steps % 15 == 0:
		print("EI_P0 route=", _stage, " footmen=", party.size(), " hero=", _xy(hero) if hero != null else Vector2.INF, " creeps=", _kills)
	if hero == null:
		if HeroDeathRegistry.dead_count(0) > 0 and altar != null:
			var stock: PlayerStock = _game.game_director.get_session().stocks[0]
			var before: int = stock.gold
			var dead: Dictionary = HeroDeathRegistry.dead_heroes(0)[0]
			var fee: int = HeroDeathRegistry.revive_cost(int(dead.level), "Hamg")
			if _game.revive_lan_hero(altar, "Hamg", 0):
				if fee <= 0 or before - stock.gold != fee:
					push_error("EI_P0 invalid revival debit")
					get_tree().quit(1)
					return
				print("EI_P0 paid revival gold=", before, " -> ", stock.gold, " level=", dead.level)
				if _stage == "casualty":
					_stage = "restored"
		return
	var level: int = AbilityCatalog.hero_level_of(hero)
	match _stage:
		"camp":
			if party.size() < 3:
				return
			party.append(hero)
			var goal: Vector2 = CAMP
			if _kills > 0 and level < 2:
				goal = Vector2(-512, 2811)
			var nearest: Node3D
			for unit: Node in units:
				if unit is Node3D and CombatQuery.owner_of(unit) == 12 and CombatQuery.is_alive_in_world(unit) and MatchVision.can_target(hero, unit):
					if nearest == null or CombatQuery.distance_wc3(hero, unit) < CombatQuery.distance_wc3(hero, nearest):
						nearest = unit
			if nearest != null:
				goal = _xy(nearest)
			_travel(party, goal, true)
			if _kills > 0 and level > 1 and HeroSkill.learn(hero, SKILL).get("ok", false):
				print("EI_P0 learned ", SKILL, " level=", level, " xp=", HeroProgression.xp_of(hero), " kills=", _kills)
				_stage = "merchant"
		"merchant":
			party.append(hero)
			_travel(party, MARKET + Vector2(-150, 0), false)
			if shop != null and _game.buy_lan_item(hero, shop, "phea", 0):
				_stage = "use"
				print("EI_P0 purchased phea")
		"use", "casualty":
			_travel([hero], _enemy_start, true)
			if _stage == "use":
				var inv: Inventory = Inventory.of(hero)
				if inv == null:
					return
				for slot: int in range(Inventory.CAPACITY):
					if inv.item_at(slot) != null and inv.item_at(slot).type_id == "phea":
						var hp: float = UnitLife.get_life(hero)
						if inv.try_use(slot).get("ok", false) and UnitLife.get_life(hero) > hp:
							_stage = "casualty"
							_hero_id = hero.get_instance_id()
							print("EI_P0 potion hp=", hp, " -> ", UnitLife.get_life(hero))
						break
		"restored":
			if hero.get_instance_id() == _hero_id or HeroSkill.learned_level(hero, SKILL) != 1:
				return
			_move_from = _xy(hero)
			var response: Dictionary = _router.issue_move_to_wc3([hero], _move_from + Vector2(220, 0), UnitOrder.Source.PLAYER_AI)
			if int(response.get("moved", 0)) == 1:
				_stage = "control"
		"control":
			if _move_from.distance_to(_xy(hero)) >= 32:
				print("EI_P0 revived control ", _move_from, " -> ", _xy(hero))
				complete = true

func _travel(party: Array[Node3D], point: Vector2, attack: bool) -> void:
	var pending: Array[Node3D] = []
	for member: Node3D in party:
		if _last_goal.get(member.get_instance_id()) != point or _steps % 10 == 0:
			pending.append(member)
	if pending.is_empty():
		return
	var response: Dictionary
	if attack:
		response = _router.issue_attack_move(pending, point, UnitOrder.Source.PLAYER_AI)
	else:
		response = _router.issue_move_to_wc3(pending, point, UnitOrder.Source.PLAYER_AI)
	if int(response.get("moved", 0)) == pending.size():
		for member: Node3D in pending:
			_last_goal[member.get_instance_id()] = point

func _on_damage(hit: Dictionary) -> void:
	if not hit.get("killed", false):
		return
	var target: Node3D = hit.get("target") as Node3D
	var actor: Node3D = hit.get("attacker") as Node3D
	if is_instance_valid(target) and is_instance_valid(actor) and CombatQuery.owner_of(target) == 12 and CombatQuery.owner_of(actor) == 0:
		_kills += 1
		print("EI_P0 creep kill ", CombatQuery.type_id_of(target), " by ", CombatQuery.type_id_of(actor))

func _xy(unit: Node3D) -> Vector2:
	return Wc3Coords.godot_to_wc3_xy(unit.global_position)
