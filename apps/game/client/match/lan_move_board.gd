extends Control

## Displays the local authoritative projection and emits intents from map clicks.

signal move_requested(entity_id: int, goal: Vector2)
signal economy_requested(action: String, entity_id: int, target: int, goal: Vector2, item: String, revision: int)

const MAP_HALF: float = 2400.0
const OVERVIEW_SIZE: Vector2 = Vector2(214.0, 214.0)
const ACTIONS: Array[String] = ["move", "gold", "lumber", "build", "build", "build",
	"cancel_build", "train", "train", "train", "cancel_train", "rally", "attack", "attack_move",
	"learn", "learn", "learn", "learn", "cast", "cast", "cast", "cast",
	"use_item", "use_item", "use_item", "use_item", "use_item", "use_item", "revive", "buy", "pickup"]
const ITEMS: Array[String] = ["", "", "", "hhou", "hbar", "halt", "", "hpea", "hfoo", "Hamg", "", "", "", "",
	"0", "1", "2", "3", "0", "1", "2", "3", "0", "1", "2", "3", "4", "5", "", "", ""]
var _units: Dictionary = {}
var _resources: Array = []
var _dead_heroes: Array = []
var _slot: int = -1
var _selected: int = 0
var _action: int = 0
var _center: Vector2
var _centered: bool
var _view_half: float = MAP_HALF
var _fog: Dictionary = {}
var _fog_texture: ImageTexture


func configure_actions(menu: OptionButton) -> void:
	for label: String in ["移动", "采金", "伐木", "建农场", "建兵营", "建祭坛", "取消建造",
		"训练农民", "训练步兵", "训练大法师", "取消队首训练", "设置集结点", "攻击敌人", "攻击移动",
		"学习技能 1", "学习技能 2", "学习技能 3", "学习技能 4",
		"施放技能 1", "施放技能 2", "施放技能 3", "施放技能 4",
		"使用道具 1", "使用道具 2", "使用道具 3", "使用道具 4", "使用道具 5",
		"使用道具 6", "付费复活", "在商店购买消耗品", "拾取地面道具"]:
		menu.add_item(label)
	menu.select(0)
	menu.item_selected.connect(func(index: int) -> void: _action = index)


func show_projection(units: Dictionary, resources: Array, slot: int, fog: Dictionary = {}, dead_heroes: Array = []) -> void:
	if fog != _fog:
		_fog = fog
		_update_fog_texture()
	_units = units
	_resources = resources
	_dead_heroes = dead_heroes
	_slot = slot
	if not _centered:
		for entry: Dictionary in _units.values():
			if entry.owner == slot and entry.type == "htow":
				_center = entry.position
				_centered = true
				break
	if not _units.has(_selected):
		_selected = 0
	queue_redraw()


func reset_view() -> void:
	_units = {}
	_fog = {}
	_fog_texture = null
	_resources = []
	_dead_heroes = []
	_selected = 0
	_centered = false
	_view_half = MAP_HALF
	queue_redraw()


func selection_summary() -> String:
	if not _units.has(_selected):
		return "左键选单位，选择指令后右键确认"
	var unit: Dictionary = _units[_selected]
	var items: PackedStringArray = []
	for order: Dictionary in unit.get("queue", []):
		items.append("%s %.0f%%" % [order.unit_id, float(order.progress) * 100.0])
	if unit.has("hero_level"):
		items.append("等级 %d 魔法 %d 技能点 %d" % [unit.hero_level, unit.mana, unit.skill_points])
		var skills: PackedStringArray = unit.skills
		for index: int in range(skills.size()):
			var id: String = skills[index]
			items.append("技能%d %s (%d级)" % [index + 1, id, int(unit.learned.get(id, 0))])
		var bag: Array = unit.items
		for index: int in range(bag.size()):
			if not bag[index].is_empty():
				items.append("道具%d %s ×%d" % [index + 1, bag[index].type_id, bag[index].charges])
	if HeroDeathRegistry.can_revive_at(unit.type) and not _dead_heroes.is_empty():
		items.append("待复活 %s · %d 金" % [_dead_heroes[0].type_id, _dead_heroes[0].gold])
	return "%s #%d  %s" % [unit.type, _selected, " · ".join(items)]


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#080d11"))
	if _fog_texture != null:
		var extent: Vector2 = Vector2(_fog.size) * MatchVision.CELL
		var bottom_left: Vector2 = _fog.origin
		var top_left: Vector2 = _to_screen(bottom_left + Vector2(0.0, extent.y))
		var bottom_right: Vector2 = _to_screen(bottom_left + Vector2(extent.x, 0.0))
		draw_texture_rect(_fog_texture, Rect2(top_left, bottom_right - top_left), false)
		for memory: Dictionary in _fog.memory:
			var point: Vector2 = _to_screen(memory.position)
			draw_rect(Rect2(point - Vector2.ONE * 6.0, Vector2.ONE * 12.0), Color("#72808d"), false, 2.0)
			draw_string(ThemeDB.fallback_font, point + Vector2(10, 4), memory.type, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color("#72808d"))
	for resource: Dictionary in _resources:
		if resource.kind == "ground_item":
			var item_point: Vector2 = _to_screen(resource.position)
			draw_rect(Rect2(item_point - Vector2(5, 5), Vector2(10, 10)), Color.AQUAMARINE)
			draw_string(ThemeDB.fallback_font, item_point + Vector2(12, -7), resource.title)
			continue
		if resource.kind == "shop":
			var point: Vector2 = _to_screen(resource.position)
			draw_circle(point, 7.0, Color.VIOLET)
			draw_string(ThemeDB.fallback_font, point + Vector2(10, 4), "商店")
			continue
		var tint: Color = Color.GOLD if resource.kind == "gold" else Color.SEA_GREEN
		draw_circle(_to_screen(resource.position), 8.0 if resource.kind == "gold" else 4.0, tint)
	for id: int in _units:
		var unit: Dictionary = _units[id]
		if not unit.in_world:
			continue
		var point: Vector2 = _to_screen(unit.position)
		var tint: Color = _unit_tint(unit.owner)
		draw_circle(point, 6.0 if unit.type == "hpea" else 10.0, tint)
		if unit.type != "hpea":
			draw_string(ThemeDB.fallback_font, point + Vector2(12, 4),
				unit.type + ("…" if unit.get("building", false) else ""))
		if unit.has("rally"):
			draw_line(point, _to_screen(unit.rally), tint, 1.0)
		if id == _selected:
			draw_arc(point, 10.0, 0.0, TAU, 24, Color.WHITE, 2.0)

	if _fog_texture != null:
		_draw_overview()


func _draw_overview() -> void:
	var rect: Rect2 = _overview_rect()
	draw_rect(rect.grow(3.0), Color("#667584"))
	draw_texture_rect(_fog_texture, rect, false)
	for resource: Dictionary in _resources:
		if resource.kind == "gold":
			draw_circle(rect.position + _overview_uv(resource.position) * rect.size, 2.0, Color.GOLD)
	for memory: Dictionary in _fog.memory:
		var point: Vector2 = rect.position + _overview_uv(memory.position) * rect.size
		draw_rect(Rect2(point - Vector2.ONE * 2.0, Vector2.ONE * 4.0), Color("#72808d"), false)
	for unit: Dictionary in _units.values():
		if unit.in_world:
			var point: Vector2 = rect.position + _overview_uv(unit.position) * rect.size
			draw_circle(point, 2.0, _unit_tint(unit.owner))
	var corners: Vector2 = Vector2.ONE * _view_half
	var first: Vector2 = _overview_uv(_center + Vector2(-corners.x, corners.y)).clamp(Vector2.ZERO, Vector2.ONE)
	var last: Vector2 = _overview_uv(_center + Vector2(corners.x, -corners.y)).clamp(Vector2.ZERO, Vector2.ONE)
	draw_rect(Rect2(rect.position + first * rect.size, (last - first) * rect.size), Color.WHITE, false)


func _overview_rect() -> Rect2:
	return Rect2(Vector2(size.x - OVERVIEW_SIZE.x - 12.0, 12.0), OVERVIEW_SIZE)


func _overview_uv(point: Vector2) -> Vector2:
	var uv: Vector2 = (point - Vector2(_fog.origin)) / (Vector2(_fog.size) * MatchVision.CELL)
	return Vector2(uv.x, 1.0 - uv.y)


func _update_fog_texture() -> void:
	if _fog.is_empty():
		_fog_texture = null
		return
	var grid: Vector2i = _fog.size
	var compressed: PackedByteArray = _fog.cells
	var count: int = grid.x * grid.y
	var cells: PackedByteArray = compressed.decompress(count, FileAccess.COMPRESSION_DEFLATE)
	if cells.size() != count:
		_fog_texture = null
		return
	var pixels: PackedByteArray = PackedByteArray()
	pixels.resize(count * 3)
	var colors: Array[Color] = [Color("#080d11"), Color("#101c25"), Color("#273b45")]
	for i: int in range(count):
		var tint: Color = colors[cells[i]]
		pixels[i * 3] = tint.r8
		pixels[i * 3 + 1] = tint.g8
		pixels[i * 3 + 2] = tint.b8
	var image: Image = Image.create_from_data(grid.x, grid.y, false, Image.FORMAT_RGB8, pixels)
	image.flip_y()
	_fog_texture = ImageTexture.create_from_image(image)


func _gui_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	var overview: Rect2 = _overview_rect()
	if _fog_texture != null and overview.has_point(event.position):
		if event.button_index == MOUSE_BUTTON_LEFT:
			var uv: Vector2 = (event.position - overview.position) / overview.size
			_center = Vector2(_fog.origin) + Vector2(uv.x, 1.0 - uv.y) * Vector2(_fog.size) * MatchVision.CELL
			queue_redraw()
		return
	if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_view_half = clampf(_view_half * (0.8 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.25),
			800.0, 16000.0)
		queue_redraw()
		return
	if event.button_index == MOUSE_BUTTON_LEFT:
		_selected = 0
		var distance: float = 14.0
		for id: int in _units:
			var unit: Dictionary = _units[id]
			var candidate: float = _to_screen(unit.position).distance_to(event.position)
			if unit.owner == _slot and unit.in_world and candidate < distance:
				_selected = id
				distance = candidate
		queue_redraw()
	elif event.button_index == MOUSE_BUTTON_RIGHT and _selected != 0:
		var offset: Vector2 = (event.position / size * 2.0 - Vector2.ONE) * _view_half
		var goal: Vector2 = _center + Vector2(offset.x, -offset.y)
		var action: String = ACTIONS[_action]
		if action == "move":
			move_requested.emit(_selected, goal)
			return
		var target: int = 0
		var item: String = ITEMS[_action]
		if action in ["learn", "cast"]:
			var skills: PackedStringArray = _units[_selected].get("skills", PackedStringArray())
			var index: int = item.to_int()
			if index >= skills.size():
				return
			item = skills[index]
		elif action == "revive":
			if _dead_heroes.is_empty():
				return
			item = str(_dead_heroes[0].type_id)
		if action == "attack":
			var nearest_enemy: float = 22.0
			for id: int in _units:
				var unit: Dictionary = _units[id]
				var distance: float = _to_screen(unit.position).distance_to(event.position)
				if unit.owner != _slot and distance < nearest_enemy:
					target = id
					nearest_enemy = distance
			if target == 0:
				return
		elif action in ["gold", "lumber", "buy", "pickup"]:
			var nearest: float = 22.0
			var resource_kind: String = action
			if action == "buy":
				resource_kind = "shop"
			elif action == "pickup":
				resource_kind = "ground_item"
			for resource: Dictionary in _resources:
				var distance: float = _to_screen(resource.position).distance_to(event.position)
				if resource.kind == resource_kind and distance < nearest:
					target = resource.id
					nearest = distance
					if action == "buy":
						item = _first_consumable(resource.offers)
			if nearest == 22.0 or (action == "buy" and item.is_empty()):
				return
		var revision: int = int(_units[_selected].get("queue_revision", -1))
		economy_requested.emit(action, _selected, target, goal, item, revision)


func _unit_tint(owner: int) -> Color:
	match owner:
		0:
			return Color.SALMON
		1:
			return Color.CORNFLOWER_BLUE
		_:
			return Color.ORANGE


func _first_consumable(offers: Variant) -> String:
	if not offers is Array and not offers is PackedStringArray:
		return ""
	for id: String in offers:
		var definition: ItemDef = ItemCatalog.data(id)
		if definition != null and definition.usable and ItemCatalog.effect(id) != null:
			return id
	return ""


func _to_screen(point: Vector2) -> Vector2:
	var offset: Vector2 = point - _center
	return (Vector2(offset.x, -offset.y) / _view_half + Vector2.ONE) * 0.5 * size
