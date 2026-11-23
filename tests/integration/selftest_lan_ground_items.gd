extends Node

## Runs both ends of the ground-item contract through the normal ENet room.
const LAN = preload("res://app/match/lan_move_lab.gd")
const CREEP_ID: int = 40
const GUEST_HALL: int = 90100
const HOST_HALL: int = 90000

var _phase: int
var _guest_ack: int
var _fixture: Dictionary = {}

func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var boot: Node = (load("res://boot.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(boot)
	get_tree().current_scene = boot
	if not await _wait(func() -> bool: return get_tree().current_scene is LAN, 300000):
		_fail("boot")
		return
	var room: LAN = get_tree().current_scene as LAN
	if not await _wait(func() -> bool: return room._active, 180000):
		_fail("room activation")
		return
	if room._host:
		await _host(room)
	else:
		await _guest(room)


func _host(room: LAN) -> void:
	var game: GameMain = room._game
	var director: GameDirector = game.game_director
	var creep: Node3D = game.map_root.find_unit_node(CREEP_ID)
	if not _assert(creep != null, "loaded Echo Isles creep"):
		return
	var camp: Vector2 = _point(creep)
	var guest_home: Vector2 = _point(game.map_root.find_unit_node(GUEST_HALL))
	var host_home: Vector2 = _point(game.map_root.find_unit_node(HOST_HALL))
	var guest_hero: Node3D = director._spawn_trained_unit("Hamg", guest_home + Vector2(240, 0), 1)
	var host_hero: Node3D = director._spawn_trained_unit("Hamg", host_home + Vector2(240, 0), 0)
	var killer: Node3D = director._spawn_trained_unit("hfoo", camp + Vector2(60, 0), 0)
	if not _assert(guest_hero != null and host_hero != null and killer != null, "spawn two heroes and one attacker"):
		return
	creep.process_mode = Node.PROCESS_MODE_DISABLED
	UnitLife.set_life(creep, 1.0)
	guest_hero.process_mode = Node.PROCESS_MODE_DISABLED
	host_hero.process_mode = Node.PROCESS_MODE_DISABLED
	if not await _wait(func() -> bool: return room._board._units.has(CREEP_ID)):
		_fail("host did not see attackable creep")
		return
	room._request_economy("attack", _id(killer), CREEP_ID, Vector2.ZERO, "", 0)
	if not _assert(room._status.text.ends_with("accepted"), "host attacks projected creep"):
		return
	var ground: Node3D = game.lan_ground_item_host()
	if not await _wait(func() -> bool: return ground.get_child_count() >= 2, 22000):
		_fail("map creep did not generate its configured drops")
		return
	var first: GroundItem = ground.get_child(0) as GroundItem
	var second: GroundItem = ground.get_child(1) as GroundItem
	var item_id: int = first.item.instance_id
	var leftover_id: int = second.item.instance_id
	var item_type: String = first.item.type_id
	var point: Vector2 = _point(first)
	var claimed_node: WeakRef = weakref(first)
	var original_game: WeakRef = weakref(game)
	var original_ground: WeakRef = weakref(ground)
	var old_match: int = room._match_id
	if not await _wait(func() -> bool: return _visible(room, item_id) and _visible(room, leftover_id)):
		_fail("host did not see both actual creep drops")
		return
	print("EI_GROUND HOST real creep=", CREEP_ID, " drops=", item_id, ",", leftover_id, " type=", item_type)
	var data: Dictionary = {"actor": _id(guest_hero), "item": item_id,
		"leftover": leftover_id, "point": point, "type": item_type}
	if not await _host_phase(room, 1, data):
		return
	director._teleport_unit_wc3(guest_hero, point + Vector2(80, 0))
	if not await _host_phase(room, 2):
		return
	director._teleport_unit_wc3(guest_hero, guest_home + Vector2(240, 0))
	if not await _host_phase(room, 3):
		return
	director._teleport_unit_wc3(host_hero, point + Vector2(-80, 0))
	director._teleport_unit_wc3(guest_hero, point + Vector2(80, 0))
	if not await _host_phase(room, 4):
		return
	if not _assert(_pickup_queued(guest_hero) and not first.claimed, "guest queued claim while both heroes are paused"):
		return
	room._request_economy("pickup", _id(host_hero), item_id, point, "", 0)
	if not _assert(_pickup_queued(host_hero) and not first.claimed and room._status.text.ends_with("accepted"), "host queued second claim before either resolves"):
		return
	guest_hero.process_mode = Node.PROCESS_MODE_INHERIT
	host_hero.process_mode = Node.PROCESS_MODE_INHERIT
	if not await _wait(func() -> bool: return claimed_node.get_ref() == null and not _visible(room, item_id)):
		_fail("first drop survived competing pickups")
		return
	var host_count: int = _count_item(host_hero, item_id)
	var guest_count: int = _count_item(guest_hero, item_id)
	if not _assert(host_count + guest_count == 1 and is_instance_valid(second), "one exact item instance in the two inventories, other drop untouched"):
		return
	print("EI_GROUND HOST race first=", item_id, " host_package=", host_count, " guest_package=", guest_count)
	if not await _host_phase(room, 5, {"guest_count": guest_count}):
		return
	var hall: Node3D = game.map_root.find_unit_node(HOST_HALL)
	director._damage_pipeline.apply({"attacker": guest_hero, "target": hall, "dmgplus": 100000, "dice": 0, "sides": 1})
	if not await _wait(func() -> bool: return room._round.is_settled()):
		_fail("host settlement")
		return
	room._round.offer_restart()
	if not await _wait(func() -> bool: return room._match_id > old_match and room._active, 90000):
		_fail("host rematch did not become active")
		return
	if not _assert(original_game.get_ref() == null and original_ground.get_ref() == null and room._game.lan_ground_item_host().get_child_count() == 0, "old world and unclaimed drop removed"):
		return
	if not await _host_phase(room, 6):
		return
	print("EI_GROUND HOST PASS")
	get_tree().quit(0)


func _guest(room: LAN) -> void:
	if not await _wait(func() -> bool: return _phase >= 1, 45000):
		_fail("host did not kill creep")
		return
	var data: Dictionary = _fixture.duplicate()
	var id: int = data.item
	var actor: int = data.actor
	var old_match: int = room._match_id
	if not await _wait(func() -> bool: return room._board._units.has(actor)):
		_fail("guest does not see its own hero")
		return
	if not _assert(not _visible(room, id) and not _visible(room, data.leftover), "guest receives no hidden drops"):
		return
	if not await _guest_pickup(room, old_match, actor, id, "invalid_ground_item"):
		return
	if not await _guest_pickup(room, old_match, actor, id + 100000, "invalid_ground_item"):
		return
	_ack.rpc_id(1, 1)
	if not await _wait(func() -> bool: return _phase >= 2 and _visible(room, id) and _visible(room, data.leftover)):
		_fail("approach did not reveal both drops")
		return
	print("EI_GROUND GUEST revealed same drop IDs")
	_ack.rpc_id(1, 2)
	if not await _wait(func() -> bool: return _phase >= 3 and not _visible(room, id) and not _visible(room, data.leftover)):
		_fail("leaving sight did not remove previously displayed drops")
		return
	if not await _guest_pickup(room, old_match, actor, id, "invalid_ground_item"):
		return
	print("EI_GROUND GUEST explored fog hides prior drop")
	_ack.rpc_id(1, 3)
	if not await _wait(func() -> bool: return _phase >= 4 and _visible(room, id)):
		_fail("re-entering sight did not reveal same drop ID")
		return
	if not await _click_pickup(room, actor, data.point):
		return
	_ack.rpc_id(1, 4)
	if not await _wait(func() -> bool: return _phase >= 5 and not _visible(room, id)):
		_fail("claimed drop remained visible")
		return
	var expected: int = _fixture.guest_count
	if not await _wait(func() -> bool: return _bag_count(room, actor, data.type) == expected and _visible(room, data.leftover)):
		_fail("guest bag and remaining drop disagree with host")
		return
	if not await _guest_pickup(room, old_match, actor, id, "invalid_ground_item"):
		return
	print("EI_GROUND GUEST race bag=", expected)
	_ack.rpc_id(1, 5)
	if not await _wait(func() -> bool: return room._round._next > old_match):
		_fail("guest did not receive rematch offer")
		return
	room._round.confirm_ready()
	if not await _wait(func() -> bool: return _phase >= 6 and room._match_id > old_match and room._active, 95000):
		_fail("guest rematch did not become active")
		return
	if not _assert(not room._board._resources.any(func(entry: Dictionary) -> bool: return entry.kind == "ground_item"), "guest map has no old drops after rematch"):
		return
	if not await _guest_pickup(room, old_match, 90101, data.leftover, "wrong_match"):
		return
	if not await _guest_pickup(room, room._match_id, 90101, data.leftover, "invalid_ground_item"):
		return
	_ack.rpc_id(1, 6)
	print("EI_GROUND GUEST PASS")
	await get_tree().create_timer(0.5).timeout
	get_tree().quit(0)


func _host_phase(room: LAN, phase: int, data: Dictionary = {}) -> bool:
	_set_phase.rpc_id(room._guest, phase, data)
	return _assert(await _wait(func() -> bool: return _guest_ack >= phase), "guest confirmed phase %d" % phase)


@rpc("authority", "call_remote", "reliable")
func _set_phase(phase: int, data: Dictionary) -> void:
	_phase = phase
	_fixture = data


@rpc("any_peer", "call_remote", "reliable")
func _ack(phase: int) -> void:
	_guest_ack = phase


func _click_pickup(room: LAN, actor: int, point: Vector2) -> bool:
	var board: Control = room._board
	var menu: OptionButton = room.get_node("Layout/Action") as OptionButton
	for index: int in range(menu.item_count):
		if menu.get_item_text(index) == "拾取地面道具":
			menu.select(index)
			menu.item_selected.emit(index)
			break
	board._selected = actor
	board._center = point
	var click: InputEventMouseButton = InputEventMouseButton.new()
	click.position = board._to_screen(point)
	click.button_index = MOUSE_BUTTON_RIGHT
	click.pressed = true
	board._gui_input(click)
	return await _reply(room, "accepted")


func _guest_pickup(room: LAN, match_id: int, actor: int, item: int, expected: String) -> bool:
	room._send_combat_probe(match_id, "pickup", actor, item, Vector2.ZERO)
	return await _reply(room, expected)


func _reply(room: LAN, expected: String) -> bool:
	var received: bool = await _wait(func() -> bool: return not room._awaiting_result)
	return _assert(received and room._status.text == "pickup · " + expected, "pickup " + expected + " (" + room._status.text + ")")


func _visible(room: LAN, id: int) -> bool:
	return room._board._resources.any(func(entry: Dictionary) -> bool: return entry.kind == "ground_item" and entry.id == id)


func _pickup_queued(hero: Node3D) -> bool:
	var queue: OrderQueue = hero.get_meta("order_queue", null) as OrderQueue
	return queue != null and queue.current != null and queue.current.kind == UnitOrder.Kind.PICKUP_ITEM


func _count_item(hero: Node3D, id: int) -> int:
	var inventory: Inventory = Inventory.of(hero)
	var count: int
	for item: ItemInstance in inventory.slots:
		if item != null and item.instance_id == id:
			count += 1
	return count


func _bag_count(room: LAN, actor: int, item_type: String) -> int:
	var count: int
	for item: Dictionary in room._board._units.get(actor, {}).get("items", []):
		if item.get("type_id", "") == item_type:
			count += 1
	return count


func _point(unit: Node3D) -> Vector2:
	return Wc3Coords.godot_to_wc3_xy(unit.global_position)


func _id(unit: Node3D) -> int:
	return int(unit.get_meta("unit_data", {}).get("creationNumber", 0))


func _wait(predicate: Callable, timeout: int = 15000) -> bool:
	var end: int = Time.get_ticks_msec() + timeout
	while Time.get_ticks_msec() < end:
		if predicate.call():
			return true
		await get_tree().process_frame
	return false


func _assert(ok: bool, message: String) -> bool:
	if ok:
		print("EI_GROUND OK ", message)
	else:
		_fail(message)
	return ok


func _fail(message: String) -> void:
	push_error("EI_GROUND FAIL " + message)
	get_tree().quit(1)
