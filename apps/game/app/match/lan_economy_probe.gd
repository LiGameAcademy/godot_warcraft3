extends RefCounted

## Drives ordinary remote economy requests and checks the subsequent authoritative projection.

signal order(action: String, actor: int, target: int, point: Vector2, item: String, revision: int)
signal finished(error: String)

const OFFSETS: Array[Vector2] = [
	Vector2(-640, 0), Vector2(640, 0), Vector2(0, 640), Vector2(0, -640),
	Vector2(-640, 640), Vector2(640, 640), Vector2(-640, -640), Vector2(640, -640),
	Vector2(-1024, 0), Vector2(1024, 0), Vector2(0, 1024), Vector2(0, -1024),
	Vector2(-1024, 768), Vector2(1024, 768), Vector2(-1024, -768), Vector2(1024, -768),
]

var _step: int
var _waiting: bool
var _minimum_version: int
var _expected: String
var _repeat_step: bool
var _site_attempt: int
var _hall: int
var _workers: Array[int] = []
var _mine: int
var _tree: int
var _center: Vector2
var _base: Dictionary
var _farm_debit: Dictionary
var _after_cancel: Dictionary
var _farm_id: int
var _barracks: int
var _altar: int
var _rally: Vector2
var _done: bool


func receive(result: String, version: int) -> void:
	_waiting = false
	_minimum_version = version + 1
	if result == "invalid_site" and _expected == "build_search":
		_site_attempt += 1
		if _site_attempt >= OFFSETS.size():
			_fail("no_buildable_site_at_step_%d" % _step)
		return
	var expected: String = "accepted" if _expected == "build_search" else _expected
	if result != expected:
		_fail("step_%d_expected_%s_got_%s" % [_step, expected, result])
		return
	_site_attempt = 0
	if not _repeat_step:
		_step += 1


func observe(version: int, units: Dictionary, stock: Dictionary, enemy: int, walkable_point: Vector2) -> void:
	if _waiting or _done or version < _minimum_version:
		return
	match _step:
		0:
			_hall = _find(units, "htow")
			for id: int in units:
				if units[id].type == "hpea":
					_workers.append(id)
			if _hall == 0 or _workers.size() != 5:
				_fail("opening_entities")
				return
			if stock.gold != PlayerStock.MELEE_GOLD or stock.lumber != PlayerStock.MELEE_LUMBER \
					or stock.food_used != 5 or stock.food_cap != PlayerStock.MELEE_TOWN_HALL_FOOD:
				_fail("opening_ledger")
				return
			_center = units[_hall].position
			_base = stock
			for resource: Dictionary in stock.resources:
				if resource.kind == "gold" and _mine == 0:
					_mine = resource.id
				elif resource.kind == "lumber" and _tree == 0:
					_tree = resource.id
			if _mine == 0 or _tree == 0:
				_fail("opening_resources")
				return
			_send("forbidden_entity", "train", enemy, 0, Vector2.ZERO, "hpea")
		1:
			_send("invalid_site", "build", _workers[0], 0, _center, "hhou")
		2:
			if not _same_stock(stock, _base):
				_fail("rejected_order_changed_stock")
				return
			_step = 3
		3:
			if stock.food_used >= stock.food_cap:
				_send("insufficient_food", "train", _hall, 0, Vector2.ZERO, "hpea")
			elif not _affords(stock, "hpea"):
				_send("insufficient_resources", "train", _hall, 0, Vector2.ZERO, "hpea")
			else:
				_send("accepted", "train", _hall, 0, Vector2.ZERO, "hpea", 0, true)
		4:
			var hall: Dictionary = units[_hall]
			var count: int = hall.get("queue", []).size()
			if count <= 0 or stock.food_used != int(_base.food_used) + count * BuildingCatalog.get_food_used("hpea") \
					or stock.gold != int(_base.gold) - count * BuildingCatalog.get_gold_cost("hpea"):
				_fail("queue_and_population_mismatch")
				return
			_send("stale_queue", "cancel_train", _hall, 0, Vector2.ZERO, "", int(hall.queue_revision) - 1)
		5:
			var hall: Dictionary = units[_hall]
			var queue: Array = hall.get("queue", [])
			if not queue.is_empty():
				_send("accepted", "cancel_train", _hall, queue.size() - 1, Vector2.ZERO, "", int(hall.queue_revision), true)
			elif _same_stock(stock, _base):
				_step = 6
			else:
				_fail("training_refund")
		6:
			_search_build(_workers[0], "hhou")
		7:
			_farm_debit = stock
			if stock.gold != int(_base.gold) - BuildingCatalog.get_gold_cost("hhou"):
				_fail("build_debit")
				return
			_send("accepted", "cancel_build", _workers[0])
		8:
			if stock.gold <= _farm_debit.gold or stock.lumber < _farm_debit.lumber or _find(units, "hhou", false) != 0:
				_fail("build_refund")
				return
			_after_cancel = stock
			_search_build(_workers[0], "hhou")
		9, 10, 11:
			_send("accepted", "gold", _workers[_step - 8], _mine)
		12:
			_send("accepted", "lumber", _workers[4], _tree)
		13:
			_farm_id = _find(units, "hhou")
			if _farm_id != 0 and stock.gold > int(_after_cancel.gold) - BuildingCatalog.get_gold_cost("hhou") \
					and stock.lumber > int(_after_cancel.lumber) - BuildingCatalog.get_lumber_cost("hhou"):
				if stock.food_cap != int(_base.food_cap) + BuildingCatalog.get_food_made("hhou"):
					_fail("farm_food_cap")
					return
				_search_build(_workers[0], "hbar")
		14:
			_barracks = _find(units, "hbar")
			if _barracks != 0:
				_rally = walkable_point
				_send("accepted", "rally", _barracks, 0, _rally)
		15:
			if units[_barracks].get("rally", Vector2.INF) == _rally:
				_send("accepted", "train", _barracks, 0, Vector2.ZERO, "hfoo")
		16:
			if _find(units, "hfoo") != 0 and _affords(stock, "halt"):
				_search_build(_workers[0], "halt")
		17:
			_altar = _find(units, "halt")
			if _altar != 0 and _affords(stock, "Hamg"):
				_send("accepted", "train", _altar, 0, Vector2.ZERO, "Hamg")
		18:
			var queue: Array = units[_altar].get("queue", [])
			if queue.is_empty() or queue[0].gold != BuildingCatalog.get_gold_cost("Hamg") \
					or queue[0].lumber != BuildingCatalog.get_lumber_cost("Hamg"):
				_fail("archmage_price")
				return
			_step = 19
		19:
			if _find(units, "Hamg") != 0:
				_done = true
				print("EI_LAN_ECONOMY PASS version=%d gold=%d lumber=%d food=%d/%d" %
					[version, stock.gold, stock.lumber, stock.food_used, stock.food_cap])
				finished.emit("")


func _search_build(worker: int, item: String) -> void:
	_send("build_search", "build", worker, 0, _center + OFFSETS[_site_attempt], item)


func _send(expected: String, action: String, actor: int, target: int = 0,
		point: Vector2 = Vector2.ZERO, item: String = "", revision: int = 0, repeat_step: bool = false) -> void:
	_waiting = true
	_expected = expected
	_repeat_step = repeat_step
	order.emit(action, actor, target, point, item, revision)


func _find(units: Dictionary, type: String, complete: bool = true) -> int:
	for id: int in units:
		if units[id].type == type and (not complete or not units[id].building):
			return id
	return 0


func _same_stock(first: Dictionary, second: Dictionary) -> bool:
	return first.gold == second.gold and first.lumber == second.lumber \
		and first.food_used == second.food_used and first.food_cap == second.food_cap


func _affords(stock: Dictionary, item: String) -> bool:
	return stock.gold >= BuildingCatalog.get_gold_cost(item) and stock.lumber >= BuildingCatalog.get_lumber_cost(item)


func _fail(reason: String) -> void:
	_done = true
	finished.emit(reason)
