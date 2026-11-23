extends "res://packages/gameplay/features/ai/logic/player_economy_ai.gd"
## Builds a tier-one escort while budgeting for the expedition's potion and revival.
var reserve_gold: int = 350

func _develop_army(workers: Array[Node3D]) -> void:
	var barracks: Node3D
	var altar: Node3D
	var footmen: int
	var hero: bool
	for unit: Node3D in router.filter_controllable(unit_host.get_children()):
		match CombatQuery.type_id_of(unit):
			"hbar":
				barracks = unit
			"halt":
				altar = unit
			"hfoo":
				footmen += 1
			"Hamg":
				hero = true
		var queue: TrainQueue = unit.get_node_or_null("TrainQueue") as TrainQueue
		if queue != null:
			for entry: Dictionary in queue.snapshot():
				if entry.get("unit_id", "") == "hfoo":
					footmen += 1
				elif entry.get("unit_id", "") == "Hamg":
					hero = true
	if altar == null:
		_build_one(workers, "halt")
		# Keep an existing barracks producing during altar reconstruction.
		if barracks == null:
			return
	if barracks == null:
		_build_one(workers, "hbar")
		return
	if altar != null and not hero and HeroDeathRegistry.dead_count(player_owner_id) == 0 and not UnitLife.is_under_construction(altar):
		router.issue_train(altar, "Hamg")
	if not UnitLife.is_under_construction(barracks) and footmen < desired_footmen and (footmen < 3 or stock.gold >= reserve_gold + BuildingCatalog.get_gold_cost("hfoo")):
		if router.issue_train(barracks, "hfoo") and altar == null:
			print("EI_P0 trained footman without altar previous_roster_and_queue=", footmen)
