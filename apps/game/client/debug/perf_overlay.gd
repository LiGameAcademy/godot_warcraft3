extends CanvasLayer
class_name PerfOverlay
## Shows live FPS in the match and expands to detailed performance counters with F3.

const NODE_NAME: String = "PerfOverlay"
const LAYER: int = 128
const NORMAL_COLOR: Color = Color(0.85, 0.95, 0.75, 1.0)
## 尖峰窗口（秒）：每隔一段时间把 peak 重置为当前值，方便记「这一段」的毛刺。
const PEAK_WINDOW_SEC: float = 3.0

var _root: MarginContainer = null
var _label: Label = null
var _enabled: bool = false
var _last_fps: int = -1
var _peak_process_ms: float = 0.0
var _peak_window_left: float = 0.0


static func ensure_on(parent: Node) -> PerfOverlay:
	if parent == null:
		return null
	var existing := parent.get_node_or_null(NODE_NAME) as PerfOverlay
	if existing != null:
		return existing
	var overlay := PerfOverlay.new()
	overlay.name = NODE_NAME
	parent.add_child.call_deferred(overlay)
	return overlay


func is_overlay_enabled() -> bool:
	return _enabled


func toggle() -> void:
	set_overlay_enabled(not _enabled)


func set_overlay_enabled(on: bool) -> void:
	_enabled = on
	_last_fps = -1
	if on:
		_peak_process_ms = 0.0
		_peak_window_left = PEAK_WINDOW_SEC
	elif _label != null:
		_label.add_theme_color_override("font_color", NORMAL_COLOR)
	_refresh(0.0)
	if _root != null:
		_root.reset_size.call_deferred()


func _ready() -> void:
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	_refresh(0.0)


func _build_ui() -> void:
	_root = MarginContainer.new()
	_root.name = "Root"
	_root.position = Vector2(10.0, 10.0)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.07, 0.1, 0.72)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 8.0
	panel.add_theme_stylebox_override("panel", sb)
	_root.add_child(panel)

	_label = Label.new()
	_label.name = "Stats"
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_color_override("font_color", NORMAL_COLOR)
	_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	_label.add_theme_constant_override("shadow_offset_x", 1)
	_label.add_theme_constant_override("shadow_offset_y", 1)
	panel.add_child(_label)


func _process(delta: float) -> void:
	_refresh(delta)


func _refresh(delta: float) -> void:
	if _label == null:
		return
	var fps: int = Engine.get_frames_per_second()
	if not _enabled:
		if fps != _last_fps:
			_last_fps = fps
			_label.text = "FPS %d" % fps
		return
	var process_ms := float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0
	var physics_ms := float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
	var draws := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))

	if process_ms > _peak_process_ms:
		_peak_process_ms = process_ms
	_peak_window_left -= delta
	if _peak_window_left <= 0.0:
		_peak_window_left = PEAK_WINDOW_SEC
		_peak_process_ms = process_ms

	var warn := process_ms >= 16.0 or _peak_process_ms >= 16.0
	_label.add_theme_color_override(
		"font_color",
		Color(1.0, 0.55, 0.4, 1.0) if warn else NORMAL_COLOR
	)
	_label.text = (
		"FPS %d\nProcess %.1f ms  peak %.1f\nPhysics %.1f ms\nDrawCalls %d\nNodes %d\n[F3] peak/%.0fs"
		% [fps, process_ms, _peak_process_ms, physics_ms, draws, nodes, PEAK_WINDOW_SEC]
	)
