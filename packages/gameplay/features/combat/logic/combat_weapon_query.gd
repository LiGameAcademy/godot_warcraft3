class_name CombatWeaponQuery
extends RefCounted

## Unit data, weapon statistics and projectile profiles.

## 获取单位类型 ID
static func type_id_of(node: Node) -> String:
	if node == null or not is_instance_valid(node):
		return ""
	var d: Dictionary = node.get_meta("unit_data", {})
	return str(d.get("typeId", "")).strip_edges()

## 获取单位平衡定义
static func balance_of(node: Node) -> UnitBalanceDef:
	var tid := type_id_of(node)
	if tid.is_empty():
		return null
	var store := _def_store()
	if store == null:
		return null
	store.ensure_table(UnitBalanceDef.TABLE_NAME)
	return store.get_row(UnitBalanceDef.TABLE_NAME, tid) as UnitBalanceDef

## 获取单位 UnitData 定义。
static func unit_data_of(node: Node) -> UnitDataDef:
	var tid := type_id_of(node)
	if tid.is_empty():
		return null
	var store := _def_store()
	if store == null:
		return null
	store.ensure_table(UnitDataDef.TABLE_NAME)
	return store.get_row(UnitDataDef.TABLE_NAME, tid) as UnitDataDef


## 获取单位武器定义
static func weapons_of(node: Node) -> UnitWeaponsDef:
	var tid := type_id_of(node)
	if tid.is_empty():
		return null
	var store := _def_store()
	if store == null:
		return null
	store.ensure_table(UnitWeaponsDef.TABLE_NAME)
	return store.get_row(UnitWeaponsDef.TABLE_NAME, tid) as UnitWeaponsDef

## 获取定义存储
static func _def_store() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null("Wc3DefStore")

## 是否有武器
static func has_weapon(node: Node) -> bool:
	var w := weapons_of(node)
	if w == null:
		return false
	if w.weaps_on != 0:
		return true
	return w.dice1 > 0 or w.dmgplus1 > 0.0 or w.avgdmg1 > 0.0

## 获取攻击范围
static func attack_range_wc3(node: Node) -> float:
	var w := weapons_of(node)
	if w == null:
		return 100.0
	return maxf(w.range_n1, 16.0)

## 获取范围缓冲
static func range_buff_wc3(node: Node) -> float:
	var w := weapons_of(node)
	if w == null:
		return 0.0
	return maxf(w.rng_buff1, 0.0)

## 获取获取范围
static func acquire_range_wc3(node: Node) -> float:
	var w := weapons_of(node)
	if w == null:
		return 500.0
	return maxf(w.acquire, attack_range_wc3(node))

## 英雄等级基础属性；装备和临时加成仍待接入统一属性来源。
static func hero_attribute_value(node: Node, attribute: String) -> float:
	var bal := balance_of(node)
	if bal == null or not TechPresence.is_hero_id(type_id_of(node)):
		return 0.0
	var level := AbilityCatalog.hero_level_of(node as Node3D) if node is Node3D else 1
	var base := 0.0
	var growth := 0.0
	match attribute.to_upper():
		"STR":
			base = bal.str_base
			growth = bal.st_rplus
		"AGI":
			base = bal.agi_base
			growth = bal.ag_iplus
		"INT":
			base = bal.int_base
			growth = bal.in_tplus
	return maxf(floorf(base + float(level - 1) * growth + 0.00001), 0.0)

static func hero_primary_damage(node: Node) -> float:
	var bal := balance_of(node)
	return hero_attribute_value(node, bal.primary_attr) if bal != null else 0.0

static func hero_attack_speed_multiplier(node: Node) -> float:
	return 1.0 + hero_attribute_value(node, "AGI") * 0.02

static func armor_wc3(node: Node) -> float:
	var bal := balance_of(node)
	if bal == null:
		return 0.0
	var armor := bal.realdef if bal.realdef != 0.0 else bal.def
	if TechPresence.is_hero_id(type_id_of(node)):
		# realdef 是一级派生护甲，不能再次叠加全部基础敏捷。
		armor += (hero_attribute_value(node, "AGI") - float(bal.agi_base)) * 0.3
	else:
		armor += TechPresence.unit_armor_bonus(node)
	return armor


## 武器固定伤加成（科技 ratd + 英雄主属性由 DamagePipeline 另加）。
static func weapon_dmgplus_bonus(node: Node) -> float:
	if TechPresence.is_hero_id(type_id_of(node)):
		return 0.0
	return TechPresence.unit_attack_bonus(node)

## 基础武器间隔除以英雄敏捷攻速；临时效果仍由控制器处理。
static func cooldown_sec(node: Node) -> float:
	var w := weapons_of(node)
	if w == null:
		return 1.5
	return maxf(w.cool1 / hero_attack_speed_multiplier(node), 0.1)

## 伤害点（攻击开始后多久结算伤害，秒）。
static func damage_point_sec(node: Node) -> float:
	var w := weapons_of(node)
	if w == null:
		return 0.0
	return clampf(w.dmgpt1 / hero_attack_speed_multiplier(node), 0.0, cooldown_sec(node))


## 武器弹道类型字符串（weapTp1）。
static func weapon_tp(node: Node) -> String:
	var w := weapons_of(node)
	if w == null:
		return ""
	return w.weap_tp1.strip_edges().to_lower()


## 投送分类：instant（含 normal）/ missile（含 bounce·splash·line）/ artillery。
enum Delivery {
	INSTANT = 0,
	MISSILE = 1,
	ARTILLERY = 2,
}


## 由 weapTp 字符串分类（无 DefStore 也可测）。
static func classify_weap_tp(tp: String) -> int:
	var t := tp.strip_edges().to_lower()
	if t.is_empty() or t == "_" or t == "-" or t == "instant" or t == "normal":
		return Delivery.INSTANT
	if t == "artillery" or t == "aline":
		return Delivery.ARTILLERY
	# missile / mbounce / msplash / mline / …
	if t.begins_with("m") or t == "missile":
		return Delivery.MISSILE
	return Delivery.INSTANT


static func delivery_kind(node: Node) -> int:
	return classify_weap_tp(weapon_tp(node))


## Logic 是否等弹道飞行后再 DamagePipeline（真 missile；instant 火枪仍 dmgpt 瞬时伤）。
static func uses_projectile_travel(node: Node) -> bool:
	return delivery_kind(node) == Delivery.MISSILE


## Present 是否需要弹道壳（远程手感；含 hrif 的 instant）。
static func wants_projectile_visual(node: Node) -> bool:
	if uses_projectile_travel(node):
		return true
	return attack_range_wc3(node) >= 200.0


## UnitFunc 行（CommandButtonCatalog；键已小写）。
static func unit_func_row(type_id: String) -> Dictionary:
	var tid := type_id.strip_edges()
	if tid.is_empty():
		return {}
	return CommandButtonCatalog.get_shared().get_unit_ui(tid)


## WC3 Missileart/模型路径 → asset-converted 相对逻辑路径（.gltf）。
static func normalize_model_art(raw: String) -> String:
	var p := raw.strip_edges().replace("\\", "/")
	if p.is_empty():
		return ""
	while p.begins_with("/"):
		p = p.substr(1)
	var lower := p.to_lower()
	if lower.ends_with(".mdl") or lower.ends_with(".mdx"):
		p = p.substr(0, p.length() - 4) + ".gltf"
	elif lower.ends_with(".blp"):
		p = p.substr(0, p.length() - 4) + ".png"
	return p


static func _unit_func_missile_art_raw(type_id: String) -> String:
	var row := unit_func_row(type_id)
	return str(row.get("missileart", "")).strip_edges()


## 真 missile 飞行模型（Hamg→FireBall）。instant 远程为空（飞的是空，命中用 impact）。
## 真 missile 飞行模型（Hamg→FireBall）。instant 远程也可能带 Missileart 作飞弹壳。
static func weapon_missile_art(node: Node) -> String:
	return missile_art_for_type(type_id_of(node))


static func missile_art_for_type(type_id: String) -> String:
	var art := normalize_model_art(_unit_func_missile_art_raw(type_id))
	if not art.is_empty():
		return art
	# 兜底：经典大法师火球
	if type_id.strip_edges() == "Hamg":
		return "Abilities/Weapons/FireBallMissile/FireBallMissile.gltf"
	return ""


## 命中特效：instant 远程用 Missileart 作 Impact；真 missile 到点也播同款 Birth/命中。
static func weapon_impact_art(node: Node) -> String:
	var tid := type_id_of(node)
	if uses_projectile_travel(node):
		return missile_art_for_type(tid)
	return impact_art_for_type(tid)


static func impact_art_for_type(type_id: String) -> String:
	var art := normalize_model_art(_unit_func_missile_art_raw(type_id))
	if not art.is_empty():
		return art
	if _IMPACT_ART_BY_TYPE.has(type_id):
		return str(_IMPACT_ART_BY_TYPE[type_id])
	return ""


## 是否用可见曳光/飞弹体（真 missile 或带 Missileart 的 instant 远程）。
static func wants_tracer_visual(node: Node) -> bool:
	if uses_projectile_travel(node):
		return true
	if not weapon_missile_art(node).is_empty():
		return true
	return wants_projectile_visual(node)


## 弹道速度（WC3 单位/秒）：UnitFunc.Missilespeed → 兜底表 → 默认。
const DEFAULT_MISSILE_SPEED_WC3 := 900.0
const _MISSILE_SPEED_BY_TYPE := {
	"hrif": 1900.0,
	"Hamg": 900.0,
	"earc": 900.0,
	"esen": 900.0,
}


static func missile_speed_wc3(node: Node) -> float:
	return missile_speed_for_type(type_id_of(node))


static func missile_speed_for_type(type_id: String) -> float:
	var tid := type_id.strip_edges()
	var row := unit_func_row(tid)
	var raw := str(row.get("missilespeed", "")).strip_edges()
	if not raw.is_empty() and raw.is_valid_float():
		var s := float(raw)
		if s > 1.0:
			return s
	if _MISSILE_SPEED_BY_TYPE.has(tid):
		return float(_MISSILE_SPEED_BY_TYPE[tid])
	return DEFAULT_MISSILE_SPEED_WC3


## 弹道弧度（UnitFunc.Missilearc；0=平直）。Present 可用，Logic 飞时仍按直线时长。
static func missile_arc(node: Node) -> float:
	return missile_arc_for_type(type_id_of(node))


static func missile_arc_for_type(type_id: String) -> float:
	var row := unit_func_row(type_id)
	var raw := str(row.get("missilearc", "")).strip_edges()
	if raw.is_empty() or not raw.is_valid_float():
		return 0.0
	return clampf(float(raw), 0.0, 1.0)


## 兼容旧硬编码命中表（UnitFunc 缺失时）。
const _IMPACT_ART_BY_TYPE := {
	"hrif": "Abilities/Weapons/Rifle/RifleImpact.gltf",
}


static func travel_time_sec(dist_wc3: float, speed_wc3: float) -> float:
	return maxf(dist_wc3, 0.0) / maxf(speed_wc3, 1.0)


## 发射点（相对单位原点的 WC3 偏移；高度用 launch_z）。
static func launch_offset_wc3(node: Node) -> Vector3:
	var w := weapons_of(node)
	if w == null:
		return Vector3(0.0, 0.0, 60.0)
	return Vector3(w.launch_x, w.launch_y, maxf(w.launch_z, 40.0))


static func impact_z_wc3(node: Node) -> float:
	var w := weapons_of(node)
	if w == null:
		return 60.0
	return maxf(w.impact_z, 40.0)


static func min_attack_range_wc3(node: Node) -> float:
	var w := weapons_of(node)
	if w == null:
		return 0.0
	return maxf(w.min_range, 0.0)
