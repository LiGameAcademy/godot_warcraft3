extends Node3D

## Presents local visibility and retains static meshes of previously seen buildings.
const FogShader = preload("res://client/match/echo_isles_fog.gdshader")
var _vision: MatchVision
var _units: Node
var _selector: UnitSelector
var _items: Node
var _texture: ImageTexture
var _cells: PackedByteArray
var _ghosts: Dictionary = {}


func configure(vision: MatchVision, units: Node, selector: UnitSelector, items: Node) -> void:
	_vision = vision
	_units = units
	_selector = selector
	_items = items
	process_priority = 50
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = FogShader
	material.render_priority = 120
	material.set_shader_parameter("origin_wc3", vision.bounds.position)
	material.set_shader_parameter("extent_wc3", Vector2(vision.grid_size) * MatchVision.CELL)
	material.set_shader_parameter("world_scale", Wc3Coords.WORLD_SCALE)
	var overlay: MeshInstance3D = MeshInstance3D.new()
	overlay.mesh = quad
	overlay.material_override = material
	overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	overlay.extra_cull_margin = 16384.0
	add_child(overlay)
	_update_texture()
	material.set_shader_parameter("fog_cells", _texture)
	_process(0.0)


func _process(_delta: float) -> void:
	if _vision == null:
		return
	_update_texture()
	var memories: Dictionary = _vision.memory_for(_vision.local_slot)
	var keep: Dictionary = {}
	for child: Node in _units.get_children():
		var unit: Node3D = child as Node3D
		if unit == null or not unit.has_meta("unit_data"):
			continue
		var revealed: bool = _vision.sees_entity(_vision.local_slot, unit)
		_apply_visibility(unit, revealed and WorldMembership.is_in_world(unit))
		if not revealed:
			_selector.deselect_unit(unit)
		elif CombatQuery.is_alive_in_world(unit) and CombatQuery.owner_of(unit) != _vision.local_slot:
			_capture_building(unit, keep)
	if is_instance_valid(_items):
		for child: Node in _items.get_children():
			if child is GroundItem and not child.claimed:
				_apply_visibility(child, _vision.sees_point(_vision.local_slot,
					Wc3Coords.godot_to_wc3_xy(child.global_position)))
	for id: int in _ghosts.keys():
		var ghost: Node3D = _ghosts[id].node
		if memories.has(id):
			ghost.show()
		elif keep.has(id):
			ghost.hide()
		else:
			ghost.queue_free()
			_ghosts.erase(id)


func _update_texture() -> void:
	var cells: PackedByteArray = _vision.cells_for(_vision.local_slot)
	if _texture != null and cells == _cells:
		return
	_cells = cells.duplicate()
	var pixels: PackedByteArray = cells.duplicate()
	for i: int in range(pixels.size()):
		pixels[i] = mini(255, pixels[i] * 128)
	var grid: Vector2i = _vision.grid_size
	var image: Image = Image.create_from_data(grid.x, grid.y, false, Image.FORMAT_L8, pixels)
	image.flip_y()
	if _texture == null:
		_texture = ImageTexture.create_from_image(image)
	else:
		_texture.update(image)


func _capture_building(unit: Node3D, keep: Dictionary) -> void:
	var type: String = CombatQuery.type_id_of(unit)
	var owner: int = CombatQuery.owner_of(unit)
	if owner not in [0, 1] or not BuildingCatalog.is_building(type):
		return
	var data: Dictionary = unit.get_meta("unit_data", {})
	var id: int = int(data.get("creationNumber", 0))
	keep[id] = true
	if _ghosts.has(id):
		if _ghosts[id].type == type and _ghosts[id].owner == owner:
			return
		_ghosts[id].node.queue_free()
	var ghost: Node3D = Node3D.new()
	add_child(ghost)
	ghost.hide()
	_copy_meshes(unit, ghost)
	if ghost.get_child_count() == 0:
		ghost.queue_free()
		_ghosts.erase(id)
		return
	_ghosts[id] = {"node": ghost, "type": type, "owner": owner}


func _copy_meshes(source: Node, ghost: Node3D) -> void:
	var mesh: MeshInstance3D = source as MeshInstance3D
	if mesh != null and mesh.mesh != null and mesh.is_visible_in_tree():
		var copy: MeshInstance3D = MeshInstance3D.new()
		copy.mesh = mesh.mesh
		copy.material_override = mesh.material_override
		for i: int in range(mesh.mesh.get_surface_count()):
			copy.set_surface_override_material(i, mesh.get_surface_override_material(i))
		copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ghost.add_child(copy)
		copy.global_transform = mesh.global_transform
	for child: Node in source.get_children():
		_copy_meshes(child, ghost)


func _apply_visibility(node: Node3D, revealed: bool) -> void:
	if not revealed:
		if node.visible:
			node.set_meta(&"fog_hid_visual", true)
			node.hide()
	elif node.has_meta(&"fog_hid_visual"):
		node.remove_meta(&"fog_hid_visual")
		node.show()
