extends Node
## Replays a recorded roster against the actual victory rule using the installed definitions.

func _ready() -> void:
	_replay.call_deferred()

func _replay() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var cache_index: int = args.find("--cache")
	var snapshot_index: int = args.find("--snapshot")
	if cache_index < 0 or cache_index + 1 >= args.size() or snapshot_index < 0 or snapshot_index + 1 >= args.size():
		get_tree().quit(2)
		return
	var cache: String = args[cache_index + 1]
	var loader: RefCounted = load("res://app/game_asset_import.gd").new()
	if not loader.validate_cache(cache, "res://config/development_asset_request.source"):
		push_error("Archived roster probe: invalid cache/build key at " + cache)
		get_tree().quit(2)
		return
	var installed: Dictionary = loader.restore_validated_cache()
	if not installed.get("ok", false):
		push_error("Archived roster probe: cache installation failed: " + str(installed))
		get_tree().quit(2)
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[snapshot_index + 1]))
	if not raw is Dictionary:
		get_tree().quit(2)
		return
	var recorded: Dictionary = raw
	var roster: Node = Node.new()
	var teams: Dictionary = {0: 0, 1: 1}
	var buildings: Array[Node3D] = []
	for key: String in recorded:
		var ids: PackedStringArray = key.split("/")
		var owner: int = int(ids[0])
		for index: int in range(int(recorded[key])):
			var unit: Node3D = Node3D.new()
			unit.set_meta("unit_data", {"typeId": ids[1], "owner": owner})
			unit.set_meta(UnitLife.META_LIFE, 100.0)
			unit.set_meta(UnitLife.META_MAX_LIFE, 100.0)
			roster.add_child(unit)
			if owner == 1 and BuildingCatalog.is_building(ids[1]):
				buildings.append(unit)
	var initial: Dictionary = MeleeVictoryRules.evaluate(roster, teams, true)
	print("EI_RESULT_PROBE enemy_buildings=", buildings.size())
	if buildings.size() != 6:
		roster.free()
		get_tree().quit(2)
		return
	for index: int in range(buildings.size() - 1):
		buildings[index].set_meta(UnitLife.META_LIFE, 0.0)
	var one_left: Dictionary = MeleeVictoryRules.evaluate(roster, teams, true)
	buildings.back().set_meta(UnitLife.META_LIFE, 0.0)
	var cleared: Dictionary = MeleeVictoryRules.evaluate(roster, teams, true)
	print("EI_RESULT_PROBE archived_roster=", initial, " last_building_alive=", one_left, " last_building_dead=", cleared)
	var passed: bool = not initial.finished and not one_left.finished and cleared.finished and cleared.winner_team == 0
	roster.free()
	get_tree().quit(0 if passed else 1)
