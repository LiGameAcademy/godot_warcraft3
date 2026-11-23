extends RefCounted

## Guest bot exercises real attack, result delivery and isolation across a rematch.

signal order(match_id: int, action: String, actor: int, target: int, goal: Vector2)
signal finished(reason: String)

const OFFSETS: Array[Vector2] = [Vector2(-512, 0), Vector2(512, 0), Vector2(0, 512), Vector2(0, -512)]

const MAX_OPENING_PROJECTIONS: int = 10

var _opening_projections: int
var _stage: int
var _old_match: int
var _new_match: int
var _hall: int
var _first_home: Vector2
var _worker: int
var _origin: Vector2
var _offset: int
var _gone: bool


func observe(match_id: int, units: Dictionary, stock: Dictionary) -> void:
	if _stage == 0:
		var soldier: int = _find(units, 1, "hfoo")
		var home: int = _find(units, 1, "htow")
		_hall = _find(units, 0, "htow")
		_opening_projections += 1
		# Guest-owned entities bypass fog. The enemy hall may enter sight on the next refresh.
		if soldier != 0 and home != 0 and _hall == 0 and _opening_projections < MAX_OPENING_PROJECTIONS:
			return
		if soldier == 0 or home == 0 or _hall == 0:
			print("EI_LAN combat opening incomplete projections=", _opening_projections,
				" soldier=", soldier, " home=", home, " enemy_hall=", _hall)
			finished.emit("battle_fixture_not_visible")
			return
		_first_home = units[home].position
		_old_match = match_id
		_stage = 1
		order.emit(match_id, "attack", soldier, _hall, Vector2.ZERO)
	elif _stage in [1, 2]:
		if not units.has(_hall):
			_gone = true
	elif _stage == 3 and match_id == _new_match:
		var home: int = _find(units, 1, "htow")
		_worker = _find(units, 1, "hpea")
		var players: Array = units.values().filter(func(unit: Dictionary) -> bool: return unit.owner in [0, 1])
		if home == 0 or _worker == 0 or players.size() != 6 or units.has(_hall) or stock.food_used != 5 \
				or stock.gold != PlayerStock.MELEE_GOLD or stock.lumber != PlayerStock.MELEE_LUMBER \
				or stock.food_cap != PlayerStock.MELEE_TOWN_HALL_FOOD \
				or _first_home.distance_to(units[home].position) < 3000.0:
			finished.emit("rematch_initial_state")
			return
		_origin = units[_worker].position
		_stage = 4
		order.emit(_old_match, "attack_move", _worker, 0, _origin + OFFSETS[0])
	elif _stage == 7 and units.has(_worker) and _origin.distance_to(units[_worker].position) > 64.0:
		_stage = 8
		print("EI_LAN_COMBAT PASS old_match=%d new_match=%d actor=%d" % [_old_match, _new_match, _worker])
		finished.emit("")


func receive(result: String) -> void:
	match _stage:
		1:
			if result == "accepted":
				_stage = 2
				return
		4:
			if result == "wrong_match":
				_stage = 5
				order.emit(_new_match, "attack", _worker, _hall, Vector2.ZERO)
				return
		5:
			# The host uses one response for hidden, missing and non-hostile targets.
			if result == "invalid_target":
				_stage = 6
				order.emit(_new_match, "attack_move", _worker, 0, _origin + OFFSETS[0])
				return
		6:
			if result == "accepted":
				_stage = 7
				return
			if result in ["invalid_goal", "rule_rejected"] and _offset + 1 < OFFSETS.size():
				_offset += 1
				order.emit(_new_match, "attack_move", _worker, 0, _origin + OFFSETS[_offset])
				return
	finished.emit("battle_step_%d_%s" % [_stage, result])


func settle(result: Dictionary) -> void:
	if _stage != 2 or not _gone or result.get("winner_team", -1) != 1 or result.get("draw", true):
		finished.emit("unexpected_battle_result")
		return
	_stage = 3


func restart(match_id: int) -> void:
	_new_match = match_id


func _find(units: Dictionary, owner: int, type: String) -> int:
	for id: int in units:
		if units[id].owner == owner and units[id].type == type:
			return id
	return 0
