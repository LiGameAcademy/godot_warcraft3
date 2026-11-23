extends Node

## Verifies the surviving host can return to the menu and create a new room.

## Includes peer startup and resource validation before the first join.
const PEER_STARTUP_MS: int = 500000
const MENU = preload("res://client/match/match_mode_menu.gd")
const ROOM = preload("res://app/match/lan_move_lab.gd")

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var host: bool = "--closeout-reconnect-host" in args
	var first_guest: bool = "--closeout-first-guest" in args
	var room: ROOM = await _open_room(host)
	if room == null or not await _wait_live(room, host):
		_fail("first room never became active")
		return
	if not host:
		print("EI_RECONNECT GUEST ACTIVE match=", room._match_id)
		if not first_guest:
			get_tree().quit(0)
		return

	var old_id: int = room._match_id
	print("EI_RECONNECT HOST ACTIVE match=", old_id)
	if not await _wait(func() -> bool: return room._status.text.ends_with("guest_disconnected"), 70000):
		_fail("guest disconnect not observed")
		return
	if room._round.is_settled():
		_fail("disconnect produced settlement")
		return
	(room.get_node("Layout/Return") as Button).pressed.emit()
	var replacement: ROOM = await _open_room(true)
	if replacement == null or replacement._match_id == old_id:
		_fail("second room did not replace the first")
		return
	print("EI_RECONNECT HOST RETURNED_AND_LISTENING old=", old_id, " new=", replacement._match_id)
	if not await _wait_live(replacement, true):
		_fail("second room never became active")
		return
	print("EI_RECONNECT HOST PASS old=", old_id, " new=", replacement._match_id)
	get_tree().quit(0)

func _open_room(host: bool) -> ROOM:
	if not await _wait(func() -> bool: return get_tree().current_scene is MENU, 120000):
		return null
	var menu: Control = get_tree().current_scene as Control
	(menu.get_node("%NewGame") as Button).pressed.emit()
	var mode: OptionButton = menu.get_node("%Mode") as OptionButton
	mode.select(1)
	mode.item_selected.emit(1)
	(menu.get_node("%Address") as LineEdit).text = "127.0.0.1"
	(menu.get_node("%Port") as LineEdit).text = "34692"
	var action: Button = menu.get_node("%Host" if host else "%Join") as Button
	if action.disabled:
		return null
	action.pressed.emit()
	if not await _wait(func() -> bool: return get_tree().current_scene is ROOM, 15000):
		return null
	return get_tree().current_scene as ROOM

func _wait_live(room: ROOM, host: bool) -> bool:
	if host:
		print("EI_RECONNECT HOST waiting for peer ms=", Time.get_ticks_msec())
		if not await _wait(func() -> bool: return room._guest > 0, PEER_STARTUP_MS):
			push_error("EI_RECONNECT peer did not join before startup deadline")
			return false
		print("EI_RECONNECT HOST peer ready ms=", Time.get_ticks_msec())
		var start: Button = room.get_node("Layout/Start") as Button
		if start.disabled:
			return false
		start.pressed.emit()
	return await _wait(func() -> bool: return room._active, 70000)

func _wait(condition: Callable, timeout_ms: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await get_tree().process_frame
	return false

func _fail(reason: String) -> void:
	push_error("EI_RECONNECT FAIL " + reason)
	get_tree().quit(1)
