extends Node

## Owns reliable settlement and the two-seat restart handshake on the current connection.

signal settled(result: Dictionary)
signal advance_match(match_id: int, swap_starts: bool)
signal restart_offered

var _host: bool
var _peer: int
var _live: int
var _next: int
var _swap: bool
var _settled: bool
var _restart_button: Button
var _ready_button: Button
var _first_button: Button
var _first_start: Callable


func configure(host: bool, restart_button: Button, ready_button: Button, initial_swap: bool) -> void:
	_host = host
	_swap = initial_swap
	_restart_button = restart_button
	_ready_button = ready_button
	_restart_button.pressed.connect(offer_restart)
	_ready_button.pressed.connect(confirm_ready)


func track(match_id: int, peer: int) -> void:
	_live = match_id
	_peer = peer
	if is_instance_valid(_first_button) and _first_button.visible:
		_first_button.disabled = false
		_first_button.text = "客机已加入 · 开始对局"


## Menu rooms wait for a compatible peer and a local host click. CLI probes retain auto-start.
func prepare_first_start(button: Button, start: Callable, auto_start: bool) -> void:
	if auto_start:
		start.call(_swap)
		return
	_first_button = button
	_first_start = start
	_first_button.pressed.connect(_on_first_start)
	_first_button.show()


func is_settled() -> bool:
	return _settled


func finish_round(result: Dictionary) -> void:
	if not _host or _settled:
		return
	_receive_result.rpc_id(_peer, _live, result)
	_receive_result(_live, result)


func offer_restart() -> void:
	if not _host or not _settled or _next != 0:
		return
	_next = _live + 1
	_swap = not _swap
	_restart_button.hide()
	_offer.rpc_id(_peer, _live, _next, _swap)


func confirm_ready() -> void:
	if _host or not _settled or _next == 0:
		return
	_accept.rpc_id(1, _live, _next)
	_advance()


func close() -> void:
	if is_instance_valid(_first_button):
		_first_button.hide()
	_restart_button.hide()
	_ready_button.hide()


@rpc("authority", "call_remote", "reliable", 1)
func _receive_result(match_id: int, result: Dictionary) -> void:
	if _live != match_id or _settled:
		return
	_settled = true
	_restart_button.visible = _host
	settled.emit(result)


@rpc("authority", "call_remote", "reliable", 1)
func _offer(old_id: int, next_id: int, swap_starts: bool) -> void:
	if _host or not _settled or _live != old_id or next_id <= old_id:
		return
	_next = next_id
	_swap = swap_starts
	_ready_button.show()
	restart_offered.emit()


@rpc("any_peer", "call_remote", "reliable", 1)
func _accept(old_id: int, next_id: int) -> void:
	if not _host or multiplayer.get_remote_sender_id() != _peer:
		return
	if _settled and _live == old_id and _next == next_id and _next != 0:
		_advance()


func _advance() -> void:
	_live = _next
	_next = 0
	_settled = false
	close()
	advance_match.emit(_live, _swap)


func _on_first_start() -> void:
	if not _host or _peer == 0 or not _first_button.visible:
		return
	_first_button.hide()
	_first_start.call(_swap)
