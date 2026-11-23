extends Node
## Replays the no-altar decision with an available barracks and no available builder.
## The command recorder observes intent; the natural match validates actual production.

class Orders extends CommandRouter:
	var training: Array[String] = []

	func filter_controllable(selected: Array) -> Array[Node3D]:
		var result: Array[Node3D] = []
		for unit: Node3D in selected:
			result.append(unit)
		return result

	func issue_train(_building: Node3D, unit_id: String) -> bool:
		training.append(unit_id)
		return true

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var economy: Node = load("res://candidate_diagnostics/expedition_economy.gd").new()
	var roster: Node = Node.new()
	var router: Orders = Orders.new()
	var workers: Array[Node3D] = []
	for id: String in ["htow", "Hamg", "hbar"]:
		var unit: Node3D = Node3D.new()
		unit.set_meta("unit_data", {"typeId": id, "owner": 0})
		roster.add_child(unit)
	var stock: PlayerStock = PlayerStock.new()
	stock.gold = 5653
	stock.lumber = 2660
	stock.food_used = 10
	stock.food_cap = 36
	economy.configure(router, roster, null, 0)
	economy.stock = stock
	for decision: int in range(3):
		economy._develop_army(workers)
	print("EI_ALTAR_PROBE three_decisions=", router.training)
	var passed: bool = router.training == ["hfoo", "hfoo", "hfoo"]
	router.training.clear()
	var barracks: Node3D = roster.get_child(2) as Node3D
	barracks.set_meta(UnitLife.META_UNDER_CONSTRUCTION, true)
	economy._develop_army(workers)
	passed = passed and router.training.is_empty()
	print("EI_ALTAR_PROBE unfinished_barracks_orders=", router.training)
	economy.free()
	roster.free()
	get_tree().quit(0 if passed else 1)
