extends RefCounted
## Verifies that every selectable Echo Isles drop can instantiate its ground model.

const KNOWN_EMPTY_POOL: String = "YjI1"


static func verify(game: GameMain, check: Callable) -> void:
	var service: ItemService = game.game_director._item_service
	if not check.call(service != null, "match supplies the ground item service"):
		return
	var placements: Array = RuntimeAssets.read_json_dict(game.map_root.map_dir.path_join("units.json")).get("units", [])
	var tables: Dictionary = {}
	for table: Dictionary in service.drops.tables:
		tables[int(table.get("tableNumber", -1))] = table.get("sets", [])
	var entries: Dictionary[String, bool] = {}
	for placement: Dictionary in placements:
		var pointer: int = int(placement.get("itemTablePtr", -1))
		if pointer >= 0 and not check.call(tables.has(pointer), "unit drop table %d exists" % pointer):
			continue
		var sets: Array = tables[pointer] if pointer >= 0 else placement.get("droppedItemSets", [])
		_collect_entries(sets, entries)
	if not check.call(not entries.is_empty(), "Echo Isles has map-defined drops to verify"):
		return
	var items: Dictionary[String, bool] = {}
	for entry: String in entries:
		var candidates: Array[String] = service.drops.candidate_ids(entry)
		if candidates.is_empty() and entry == KNOWN_EMPTY_POOL:
			print("EI drop models: YjI1 has no level-1 charged items in the installed data")
			continue
		check.call(not candidates.is_empty(), "drop entry %s resolves to at least one item" % entry)
		for id: String in candidates:
			items[id] = true
	check.call(not items.is_empty(), "Echo Isles has selectable drop items")
	for id: String in items:
		var drop: GroundItem = service.spawn(ItemInstance.create(id), Vector2.ZERO)
		check.call(_has_ground_model(drop), "ground item %s instantiates its model" % id)
		if drop != null:
			drop.queue_free()
	print("EI drop models: checked %d selectable items from %d entries" % [items.size(), entries.size()])


static func _collect_entries(sets: Array, entries: Dictionary[String, bool]) -> void:
	for group: Array in sets:
		var cumulative: int = 0
		for row: Dictionary in group:
			var weight: int = clampi(int(row.get("chance", 0)), 0, 100)
			var id: String = str(row.get("id", ""))
			if weight > 0 and not id.is_empty() and id != "-1":
				entries[id] = true
			cumulative += weight
			if cumulative >= 100:
				break


static func _has_ground_model(drop: GroundItem) -> bool:
	if drop == null:
		return false
	for node: Node in drop.find_children("*", "MeshInstance3D", true, false):
		var visual: MeshInstance3D = node as MeshInstance3D
		if visual.mesh != null and not visual.mesh is BoxMesh and visual.mesh.get_surface_count() > 0:
			return true
	return false
