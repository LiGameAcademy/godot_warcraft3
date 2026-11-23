extends Control

## Owns the main menu and draft match settings. Boot starts the requested match.

## Requests the existing PvE match with the selected starting side.
signal pve_requested(swap_starts: bool)
## Requests a LAN room or a connection to the specified host.
signal lan_requested(host: bool, address: String, port: int, swap_starts: bool)

enum Mode { SINGLE_PLAYER, LAN }

const MAP_INFO: String = "res://assets/map-parsed/echoisles/info.json"

var _seat_ids: Array[int] = []
var _seat_roles: Array[OptionButton] = []
var _seat_colors: Array[OptionButton] = []
var _seat_difficulties: Array[OptionButton] = []
var _opponent_open: bool = true

@onready var _home: VBoxContainer = %Home
@onready var _setup: VBoxContainer = %Setup
@onready var _new_game: Button = %NewGame
@onready var _mode: OptionButton = %Mode
@onready var _side: OptionButton = %Side
@onready var _play: Button = %Play
@onready var _lan: VBoxContainer = %Lan
@onready var _address: LineEdit = %Address
@onready var _port: LineEdit = %Port
@onready var _status: Label = %Status
@onready var _map: Label = %Map
@onready var _seats: GridContainer = %Seats
@onready var _host_button: Button = %Host
@onready var _join_button: Button = %Join


func _ready() -> void:
	_load_seats()
	_new_game.grab_focus()


func show_opening_error() -> void:
	_on_new_game_pressed()
	_status.text = "无法准备双人开局。请检查 Echo Isles 地图与资产缓存后重试。"


func _load_seats() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ContentPaths.resolve(MAP_INFO)))
	if not parsed is Dictionary or not parsed.get("players") is Array:
		return
	_map.text = "地图    " + str(parsed.get("name", "Echo Isles"))
	for player: Variant in parsed.players:
		if not player is Dictionary or str(player.get("typeName", "")) not in ["human", "computer"]:
			continue
		var id: int = int(player.get("playerNum", -1))
		if id < 0 or _seat_ids.has(id):
			continue
		_seat_ids.append(id)
	_seat_ids.sort()
	for id: int in _seat_ids:
		var label: Label = Label.new()
		label.text = "席位 %d" % (id + 1)
		_seats.add_child(label)
		var role: OptionButton = _add_seat_option("")
		role.item_selected.connect(_on_role_selected)
		_seat_roles.append(role)
		_add_seat_option("人族（固定）")
		_seat_colors.append(_add_seat_option(""))
		_seat_difficulties.append(_add_seat_option(""))


func _add_seat_option(value: String) -> OptionButton:
	var option: OptionButton = OptionButton.new()
	option.add_item(value)
	option.disabled = true
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seats.add_child(option)
	return option


func _supported_map() -> bool:
	return _seat_ids == [0, 1]


func _refresh_room() -> void:
	var is_lan: bool = _mode.selected == Mode.LAN
	var supported: bool = _supported_map()
	for index: int in range(_seat_roles.size()):
		var local: bool = supported and index == _side.selected
		var role: OptionButton = _seat_roles[index]
		role.clear()
		role.add_item(("房主" if is_lan else "本地玩家") if local else ("开放" if is_lan else "电脑"))
		if supported and not local:
			role.add_item("关闭")
		role.disabled = not supported or local
		role.select(1 if not role.disabled and not _opponent_open else 0)
		var color: OptionButton = _seat_colors[index]
		color.set_item_text(0, "红色（固定）" if local else "蓝色（固定）")
		var difficulty: OptionButton = _seat_difficulties[index]
		difficulty.set_item_text(0, "默认（固定）" if supported and not is_lan and not local and _opponent_open else "—")
	_play.disabled = not supported or not _opponent_open
	_host_button.disabled = _play.disabled
	_join_button.disabled = not supported
	_side.disabled = not supported
	if not supported:
		_status.text = "地图席位数据不可用。当前玩法需要 Echo Isles 的两个席位。"
	elif not _opponent_open:
		_status.text = "1v1 需要一名对手。加入其他房间时，以房主配置为准。" if is_lan else "1v1 需要一名电脑对手。"
	else:
		_status.text = "客机加入后由房主开始对局。" if is_lan else ""


func _on_new_game_pressed() -> void:
	_home.hide()
	_setup.show()
	_on_mode_selected(_mode.selected)
	_mode.grab_focus()


func _on_back_pressed() -> void:
	_setup.hide()
	_home.show()
	_status.text = ""
	_new_game.grab_focus()


func _on_mode_selected(index: int) -> void:
	var is_lan: bool = index == Mode.LAN
	_play.visible = not is_lan
	_lan.visible = is_lan
	_refresh_room()


func _on_side_selected(_index: int) -> void:
	_refresh_room()


func _on_role_selected(index: int) -> void:
	_opponent_open = index == 0
	_refresh_room()


func _on_play_pressed() -> void:
	if _mode.selected == Mode.SINGLE_PLAYER and not _play.disabled:
		pve_requested.emit(_side.selected == 1)


func _on_lan_pressed(host: bool) -> void:
	if _mode.selected != Mode.LAN or not _supported_map() or (host and not _opponent_open):
		return
	var port_text: String = _port.text.strip_edges()
	var address: String = _address.text.strip_edges()
	if not port_text.is_valid_int() or int(port_text) < 1024 or int(port_text) > 65535:
		_status.text = "请输入 1024–65535 的 UDP 端口。"
		return
	if not host and not address.is_valid_ip_address():
		_status.text = "请输入有效的房主局域网 IP 地址。"
		_address.grab_focus()
		return
	lan_requested.emit(host, address, int(port_text), _side.selected == 1)
