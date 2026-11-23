extends RefCounted

## Builds the live entity table and filters each seat before network serialization.
static func collect(layer: Node) -> Dictionary:
	var units: Dictionary = {}
	for node: Node in layer.get_children():
		var unit: Node3D = node as Node3D
		if unit == null or UnitLife.get_life(unit) <= 0.0:
			continue
		var owner: int = CombatQuery.owner_of(unit)
		var group_id: String = str(unit.get_meta(TeamRegistry.META_GROUP_ID, ""))
		if owner not in [0, 1] and not group_id.begins_with(TeamRegistry.CAMP_PREFIX):
			continue
		var data: Dictionary = unit.get_meta("unit_data", {})
		var id: int = EntityId.from_creation_number(int(data.get("creationNumber", 0))).value
		if id == 0 or units.has(id):
			return {"valid": false}
		units[id] = {
			"owner": owner,
			"type": CombatQuery.type_id_of(unit),
			"in_world": CombatQuery.is_alive_in_world(unit),
			"position": Wc3Coords.godot_to_wc3_xy(unit.global_position),
			"life": UnitLife.get_life(unit),
		}
	return {"valid": true, "units": units}


static func for_seat(slot: int, units: Dictionary, vision: MatchVision) -> Dictionary:
	var result: Dictionary = {}
	for id: int in units:
		var entry: Dictionary = units[id]
		if entry.owner == slot or (entry.in_world and vision.sees_point(slot, entry.position)):
			result[id] = entry.duplicate()
	return result


static func terrain_for(slot: int, vision: MatchVision) -> Dictionary:
	return {
		"origin": vision.bounds.position,
		"size": vision.grid_size,
		"cells": vision.cells_for(slot).compress(FileAccess.COMPRESSION_DEFLATE),
		"memory": vision.memory_for(slot).values(),
	}
