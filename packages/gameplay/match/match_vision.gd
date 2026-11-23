class_name MatchVision
extends RefCounted

## Match-scoped sight, exploration and last-seen building records.
const KEY: StringName = &"echo_isles_vision"
const RADIUS: float = 1200.0
const CELL: float = 64.0

var local_slot: int
var bounds: Rect2
var grid_size: Vector2i
var _host: Node
var _frame: int = -1
var _sources: Array[PackedVector2Array] = [PackedVector2Array(), PackedVector2Array()]
var _states: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
var _memory: Array[Dictionary] = [{}, {}]


func _init(host: Node, hf: Wc3Heightfield, slot: int) -> void:
	_host = host
	local_slot = slot
	bounds = Rect2(hf.center_offset, Vector2(hf.width - 1, hf.height - 1) * hf.tile_size)
	grid_size = Vector2i((bounds.size / CELL).ceil())
	for seat: int in range(2):
		var cells: PackedByteArray = PackedByteArray()
		cells.resize(grid_size.x * grid_size.y)
		_states[seat] = cells


static func of(context: Node) -> MatchVision:
	if not is_instance_valid(context) or not context.is_inside_tree():
		return null
	var viewport: Viewport = context.get_viewport()
	return viewport.get_meta(KEY) as MatchVision if viewport.has_meta(KEY) else null


static func can_target(actor: Node, target: Node) -> bool:
	var vision: MatchVision = of(actor)
	if vision == null or not actor is Node3D or not target is Node3D:
		return true
	var slot: int = CombatQuery.owner_of(actor)
	if slot not in [0, 1]:
		return Wc3Coords.godot_to_wc3_xy(actor.global_position).distance_squared_to(
			Wc3Coords.godot_to_wc3_xy(target.global_position)) <= RADIUS * RADIUS
	return vision.sees_entity(slot, target)


func sees_point(slot: int, point: Vector2) -> bool:
	refresh()
	return _sees_point(slot, point)


func sees_entity(slot: int, entity: Node3D) -> bool:
	return CombatQuery.owner_of(entity) == slot or sees_point(slot, Wc3Coords.godot_to_wc3_xy(entity.global_position))


func memory_for(slot: int) -> Dictionary:
	refresh()
	var hidden: Dictionary = {}
	for id: int in _memory[slot]:
		var record: Dictionary = _memory[slot][id]
		if not _sees_point(slot, record.position):
			hidden[id] = record
	return hidden


func cells_for(slot: int) -> PackedByteArray:
	refresh()
	return _states[slot]


func refresh() -> void:
	var frame: int = Engine.get_process_frames()
	if _frame == frame or not is_instance_valid(_host):
		return
	_frame = frame
	var sources: Array[PackedVector2Array] = [PackedVector2Array(), PackedVector2Array()]
	var buildings: Dictionary = {}
	for child: Node in _host.get_children():
		var unit: Node3D = child as Node3D
		if not CombatQuery.is_alive_in_world(unit):
			continue
		var owner: int = CombatQuery.owner_of(unit)
		if owner not in [0, 1]:
			continue
		var point: Vector2 = Wc3Coords.godot_to_wc3_xy(unit.global_position)
		sources[owner].append(point)
		var type: String = CombatQuery.type_id_of(unit)
		if BuildingCatalog.is_building(type):
			var data: Dictionary = unit.get_meta("unit_data", {})
			var id: int = int(data.get("creationNumber", 0))
			buildings[id] = {"type": type, "owner": owner, "position": point}
	for seat: int in range(2):
		if sources[seat] != _sources[seat]:
			_sources[seat] = sources[seat]
			_rebuild_cells(seat)
		for id: int in _memory[seat].keys():
			if _sees_point(seat, _memory[seat][id].position):
				_memory[seat].erase(id)
		for id: int in buildings:
			var building: Dictionary = buildings[id]
			if building.owner != seat and _sees_point(seat, building.position):
				_memory[seat][id] = building


func _sees_point(slot: int, point: Vector2) -> bool:
	if slot not in [0, 1] or not point.is_finite():
		return false
	for source: Vector2 in _sources[slot]:
		if source.distance_squared_to(point) <= RADIUS * RADIUS:
			return true
	return false


func _rebuild_cells(slot: int) -> void:
	var cells: PackedByteArray = _states[slot]
	for i: int in range(cells.size()):
		if cells[i] == 2:
			cells[i] = 1
	for point: Vector2 in _sources[slot]:
		var grid: Vector2 = (point - bounds.position) / CELL
		var extent: Vector2 = Vector2.ONE * (RADIUS / CELL)
		var first: Vector2i = Vector2i((grid - extent).floor()).max(Vector2i.ZERO)
		var last: Vector2i = Vector2i((grid + extent).floor()).min(grid_size - Vector2i.ONE)
		for y: int in range(first.y, last.y + 1):
			for x: int in range(first.x, last.x + 1):
				if grid.distance_squared_to(Vector2(x + 0.5, y + 0.5)) <= (RADIUS / CELL) ** 2:
					cells[y * grid_size.x + x] = 2
	_states[slot] = cells
