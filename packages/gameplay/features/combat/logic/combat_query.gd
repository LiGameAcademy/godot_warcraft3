class_name CombatQuery
extends CombatWeaponQuery

## 敌对 / 射程 / 索敌 / 合法攻击目标（Logic · 纯查询）。

const NEUTRAL_OWNER_MIN := 12			## 中立 owner 最小 ID

## 获取单位所有者
static func owner_of(node: Node) -> int:
	if node == null or not is_instance_valid(node):
		return -1
	var d: Dictionary = node.get_meta("unit_data", {})
	return int(d.get("owner", -1))

## 是否中立所有者
static func is_neutral_owner(owner_id: int) -> bool:
	return owner_id >= NEUTRAL_OWNER_MIN or owner_id < 0


## 本地玩家是否可对该单位下达指令（点选仍可观察非己方）。
static func is_controllable(node: Node, local_player: int) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	var oid := owner_of(node)
	if is_neutral_owner(oid):
		return false
	return oid == local_player


## 仍在场且存活（非尸体）：命令 / 移动过滤用。
static func is_alive_in_world(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if not WorldMembership.is_in_world(node):
		return false
	if node is Node3D:
		var body := node as Node3D
		if _current_life(body) <= 0.0:
			return false
		var vis := Unit.of(body)
		if vis != null and vis.is_dying():
			return false
	return true


## 获取距离
static func distance_wc3(a: Node3D, b: Node3D) -> float:
	if a == null or b == null:
		return INF
	var pa := Wc3Coords.godot_to_wc3_xy(a.global_position)
	var pb := Wc3Coords.godot_to_wc3_xy(b.global_position)
	return pa.distance_to(pb)

## 建筑使用当前轴对齐寻路占地的最近边缘，避免近战必须走进阻挡区。
## 这是本项目占地几何规则；原版碰撞/射程的精确对照仍需独立验收。
static func weapon_distance_wc3(attacker: Node3D, target: Node3D) -> float:
	if attacker == null or target == null:
		return INF
	var id := type_id_of(target)
	if not BuildingCatalog.is_building(id):
		return distance_wc3(attacker, target)
	var footprint := BuildingCatalog.get_footprint(id)
	if footprint.x <= 0 or footprint.y <= 0:
		return distance_wc3(attacker, target)
	var delta := (Wc3Coords.godot_to_wc3_xy(attacker.global_position) - Wc3Coords.godot_to_wc3_xy(target.global_position)).abs()
	var outside := delta - Vector2(footprint) * Wc3Coords.PATHING_CELL * 0.5
	return Vector2(maxf(outside.x, 0), maxf(outside.y, 0)).length()

## 是否在出手射程内。
## 只用 range_n1（+ hysteresis）；RngBuff1 是追击/保持交战容差，不能整段加进出手判定
## （步兵 range=90、buff=250 → 误判成 340）。
## min_range>0 时过近不可打（竖切多数单位为 0）。
static func in_attack_range(attacker: Node3D, target: Node3D, hysteresis: float = 0.0) -> bool:
	var d := weapon_distance_wc3(attacker, target)
	var lim := attack_range_wc3(attacker) + hysteresis
	if d > lim:
		return false
	var min_r := min_attack_range_wc3(attacker)
	if min_r > 0.0 and d + hysteresis < min_r:
		return false
	return true


## 是否仍处于交战距离（出手射程 + RngBuff；用于冷却中不立刻取消、Hold 近距索敌等）。
static func in_engage_range(attacker: Node3D, target: Node3D, hysteresis: float = 0.0) -> bool:
	var lim := attack_range_wc3(attacker) + range_buff_wc3(attacker) + hysteresis
	return weapon_distance_wc3(attacker, target) <= lim


## 双方是否敌对（竖切简化）。
static func is_hostile(a: Node, b: Node) -> bool:
	if a == null or b == null or a == b:
		return false
	if not is_instance_valid(a) or not is_instance_valid(b):
		return false
	return _owners_are_hostile(owner_of(a), owner_of(b))


static func _owners_are_hostile(owner_a: int, owner_b: int) -> bool:
	return owner_a != owner_b and not (is_neutral_owner(owner_a) and is_neutral_owner(owner_b))


## 可受伤的攻击目标基础过滤（不含敌对判定）。
static func _attack_target_basics(attacker: Node, target: Node) -> bool:
	if attacker == null or target == null or attacker == target:
		return false
	if not is_instance_valid(attacker) or not is_instance_valid(target):
		return false
	if not WorldMembership.is_in_world(target):
		return false
	if target is Node3D and _current_life(target as Node3D) <= 0.0:
		return false
	var tid := type_id_of(target)
	if tid == "ngol" or tid == "sloc":
		return false
	return true


## 优先读 life meta（入场已 ensure）；避免测试期 UnitLife 类缓存未就绪时崩溃。
static func _current_life(node: Node3D) -> float:
	if node == null:
		return 0.0
	if node.has_meta("life"):
		return float(node.get_meta("life"))
	return UnitLife.get_life(node)


## 显式 Attack 合法目标（含友军强制攻击，对齐 WC3 A 点单位）。
static func is_valid_attack_target(attacker: Node, target: Node) -> bool:
	return is_valid_weapon_impact(attacker, target) and MatchVision.can_target(attacker, target)


## Impact checks remain valid after an already released projectile leaves sight.
static func is_valid_weapon_impact(attacker: Node, target: Node) -> bool:
	if not _attack_target_basics(attacker, target) or has_permanent_invulnerability(target):
		return false
	if is_hostile(attacker, target):
		return true
	# 同玩家友军（含未完工己方建筑）
	var oa := owner_of(attacker)
	return oa >= 0 and oa == owner_of(target)


## 友军技能合法目标（治疗 / buff）。不含 SLK targs；优先用 is_valid_ability_unit_target。
static func is_valid_ally_spell_target(caster: Node, target: Node) -> bool:
	if caster == null or target == null:
		return false
	if not is_instance_valid(caster) or not is_instance_valid(target):
		return false
	if not _attack_target_basics(caster, target):
		return false
	var oa := owner_of(caster)
	return oa >= 0 and oa == owner_of(target)


## 点目标技能合法目标：基础过滤 + AbilityData.targs。
static func is_valid_ability_unit_target(caster: Node, target: Node, abil_id: String) -> bool:
	if caster == null or target == null:
		return false
	if not is_instance_valid(caster) or not is_instance_valid(target):
		return false
	# 自疗/自拍：_attack_target_basics 排除 self，改由 targs 的 self 决定。
	if caster == target:
		if not WorldMembership.is_in_world(target):
			return false
		if target is Node3D and _current_life(target as Node3D) <= 0.0:
			return false
		return AbilityTargetFilter.matches(caster, target, abil_id)
	if not _attack_target_basics(caster, target):
		return false
	return AbilityTargetFilter.matches(caster, target, abil_id)


## 敌军技能合法目标（减速 / 风暴之锤等）。不含 SLK targs；优先用 is_valid_ability_unit_target。
static func is_valid_hostile_spell_target(caster: Node, target: Node) -> bool:
	return is_auto_acquire_target(caster, target)


## 自动索敌 / 智能右键：仅敌对（不强制打友军）。
static func is_auto_acquire_target(attacker: Node, target: Node) -> bool:
	return _attack_target_basics(attacker, target) and not has_permanent_invulnerability(target) and is_hostile(attacker, target) and MatchVision.can_target(attacker, target)

## 单位定义的永久无敌 Avul；临时无敌 Buff 应由状态系统另行提供。
## 不放进通用技能基础过滤，避免拒绝无敌友军的治疗/增益查询。
static func has_permanent_invulnerability(target: Node) -> bool:
	return "Avul" in AbilityCatalog.ability_ids_for_unit(type_id_of(target))


## 圆心 WC3 + 半径内、对 attacker 敌对的 Node3D 单位。
static func units_hostile_in_radius(
	unit_host: Node,
	attacker: Node3D,
	center_wc3: Vector2,
	radius_wc3: float
) -> Array:
	var out: Array = []
	if unit_host == null or attacker == null or center_wc3 == Vector2.INF:
		return out
	var r := maxf(radius_wc3, 0.0)
	for c in unit_host.get_children():
		if not (c is Node3D) or not is_instance_valid(c):
			continue
		var node := c as Node3D
		if not is_auto_acquire_target(attacker, node):
			continue
		var pos := Wc3Coords.godot_to_wc3_xy(node.global_position)
		if pos.distance_to(center_wc3) <= r:
			out.append(node)
	return out


## 单位碰撞半径（UnitBalance.collision）；建筑占地大，AOE 必须扣半径。
static func collision_radius_wc3(node: Node) -> float:
	var bal := balance_of(node)
	if bal != null and bal.collision > 0.0:
		return bal.collision
	return 16.0


## 技能 AOE 可受伤目标（不分敌我；对齐暴风雪等友伤）。
static func is_valid_spell_aoe_target(caster: Node, target: Node) -> bool:
	return _attack_target_basics(caster, target) and not has_permanent_invulnerability(target)


## 暴风雪等：半径内所有可受伤目标（不分敌我，含建筑；距离扣碰撞半径）。
static func units_blizzard_victims_in_radius(
	unit_host: Node,
	caster: Node3D,
	center_wc3: Vector2,
	radius_wc3: float
) -> Array:
	var out: Array = []
	if unit_host == null or caster == null or center_wc3 == Vector2.INF:
		return out
	var r := maxf(radius_wc3, 0.0)
	for c in unit_host.get_children():
		if not (c is Node3D) or not is_instance_valid(c):
			continue
		var node := c as Node3D
		if not is_valid_spell_aoe_target(caster, node):
			continue
		var pos := Wc3Coords.godot_to_wc3_xy(node.global_position)
		var col := collision_radius_wc3(node)
		if pos.distance_to(center_wc3) - col <= r:
			out.append(node)
	return out


## 圆心 WC3 + 半径内、与 provider 同玩家的友方 Node3D（含自身）。
static func units_friendly_in_radius(
	unit_host: Node,
	provider: Node3D,
	center_wc3: Vector2,
	radius_wc3: float
) -> Array:
	var out: Array = []
	if unit_host == null or provider == null or center_wc3 == Vector2.INF:
		return out
	var owner := owner_of(provider)
	if owner < 0:
		return out
	var r := maxf(radius_wc3, 0.0)
	for c in unit_host.get_children():
		if not (c is Node3D) or not is_instance_valid(c):
			continue
		var node := c as Node3D
		if owner_of(node) != owner:
			continue
		if not _attack_target_basics(provider, node) and node != provider:
			continue
		if node != provider and is_hostile(provider, node):
			continue
		var pos := Wc3Coords.godot_to_wc3_xy(node.global_position)
		if pos.distance_to(center_wc3) <= r:
			out.append(node)
	return out


## 是否有单位可以显式攻击该目标（含友军）。
static func any_can_attack(selected: Array, target: Node) -> bool:
	for n in selected:
		if n is Node3D and is_valid_attack_target(n, target) and has_weapon(n):
			return true
	return false


## 是否有单位会把目标当敌对索敌/智能攻击。
static func any_can_auto_attack(selected: Array, target: Node) -> bool:
	for n in selected:
		if n is Node3D and is_auto_acquire_target(n, target) and has_weapon(n):
			return true
	return false


## 在 host 子树中找 acquire 范围内最近敌对目标。
static func find_acquire_target(attacker: Node3D, host: Node, max_range: float = -1.0) -> Node3D:
	var started := MatchHotpathMetrics.begin()
	var result := _measured_find_acquire_target(attacker, host, max_range)
	MatchHotpathMetrics.finish(&"ai_acquire", started)
	return result


static func _measured_find_acquire_target(attacker: Node3D, host: Node, max_range: float = -1.0) -> Node3D:
	if attacker == null or host == null:
		return null
	var best_distance: float = max_range if max_range > 0.0 else acquire_range_wc3(attacker)
	var best: Node3D = null
	var attacker_owner: int = owner_of(attacker)
	var attacker_neutral: bool = is_neutral_owner(attacker_owner)
	var origin: Vector2 = Wc3Coords.godot_to_wc3_xy(attacker.global_position)
	# Only geometry is shared within this query. Read ownership, positions and visibility live.
	var extents: Dictionary[String, Vector2] = {}
	for child: Node in host.get_children():
		var other: Node3D = child as Node3D
		if other == null or other == attacker:
			continue
		var data: Dictionary = other.get_meta("unit_data", {})
		var owner: int = int(data.get("owner", -1))
		if owner == attacker_owner or (attacker_neutral and is_neutral_owner(owner)):
			continue
		var raw_type: String = str(data.get("typeId", ""))
		var half: Vector2 = extents.get(raw_type, Vector2.INF)
		if half == Vector2.INF:
			half = Vector2.ZERO
			var kind: String = raw_type.strip_edges()
			if BuildingCatalog.is_building(kind):
				var footprint: Vector2i = BuildingCatalog.get_footprint(kind)
				if footprint.x > 0 and footprint.y > 0:
					half = Vector2(footprint) * Wc3Coords.PATHING_CELL * 0.5
			extents[raw_type] = half
		var point: Vector2 = Wc3Coords.godot_to_wc3_xy(other.global_position)
		var distance: float = ((origin - point).abs() - half).max(Vector2.ZERO).length()
		if distance <= best_distance and is_auto_acquire_target(attacker, other):
			best_distance = distance
			best = other
	return best
