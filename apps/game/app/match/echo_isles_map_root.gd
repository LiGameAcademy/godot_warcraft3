extends MapLoader

## Carries the opening configuration to the bootstrap that consumes this map.

const EchoIslesOpening = preload("res://app/match/echo_isles_opening.gd")

var opening: EchoIslesOpening


func _init() -> void:
	_cache = DecorationModelCache.new()


## Keeps the renderer's source material references alive with the cached MultiMesh parts.
class DecorationModelCache extends MapModelCache:
	func mesh_parts_from_glb(path: String) -> Array:
		if path.is_empty():
			return []
		if _parts_cache.has(path):
			return _parts_cache[path]
		var root: Node3D = instance_glb(path)
		if root == null:
			return []
		var parts: Array = []
		_collect_mesh_parts(root, parts)
		if not parts.is_empty():
			parts[0]["source_materials"] = _active_materials(root)
		root.free()
		_parts_cache[path] = parts
		return parts

	func _active_materials(root: Node3D) -> Array[Material]:
		var materials: Array[Material] = []
		for node: Node in root.find_children("*", "MeshInstance3D", true, false):
			var visual: MeshInstance3D = node as MeshInstance3D
			if visual.mesh == null:
				continue
			for index: int in range(visual.mesh.get_surface_count()):
				var material: Material = visual.get_active_material(index)
				if material != null and material not in materials:
					materials.append(material)
		return materials
