extends Node

## 游戏启动编排（v1.4：Loading 纯 View + GameMain Facade）。
##
## 职责：
## [br]1. 先实例化 Loading View，立刻显示。
## [br]2. 异步加载 [code]game_main.tscn[/code]，资源进度推给 Loading。
## [br]3. instantiate 后只通过 [GameMain] Facade 接线（不 [code]get_node[/code] 子节点）。
## [br]4. [signal GameMain.session_ready] → [method GameLoadingScreen.finish]，淡出后退出。
##
## 设计文档：docs/design/game/SCENE_BOOTSTRAP.md §10。

const SourceImport: GDScript = preload("res://app/game_source_import.gd")
const Preferences: GDScript = preload("res://app/asset_import_preferences.gd")
const AssetImport: GDScript = preload("res://app/game_asset_import.gd")
const EchoIslesOpening = preload("res://app/match/echo_isles_opening.gd")
const MatchModeMenu = preload("res://client/match/match_mode_menu.gd")

const GAME_MAIN_PATH: String = "res://scenes/game_main.tscn"
const LOADING_SCREEN_PATH: String = "res://scenes/game_loading_screen.tscn"
const MODE_MENU: PackedScene = preload("res://client/match/match_mode_menu.tscn")

## Async loading 超时（msec）。
const ASYNC_LOAD_TIMEOUT_MSEC: int = 180000


func _ready() -> void:
	call_deferred("_start")


func _start() -> void:
	if _run_import_worker():
		return
	if not _prepare_asset_import():
		return
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if Preferences.needs_wizard(args):
		var wizard: Control = (load("res://client/asset_import/asset_import_wizard.tscn") as PackedScene).instantiate() as Control
		wizard.auto_resume = not "--asset-import-wizard" in args
		var request_index: int = args.find("--asset-import-request")
		if request_index >= 0 and request_index + 1 < args.size():
			wizard.request_resource = args[request_index + 1]
		wizard.cache_root = Preferences.cache_path(args)
		wizard.ready_to_play.connect(func() -> void:
			wizard.queue_free()
			_after_assets.call_deferred(), CONNECT_ONE_SHOT)
		get_tree().root.add_child(wizard)
		get_tree().current_scene = wizard
		return
	_after_assets()


func _after_assets() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if OS.is_debug_build() and ("--lan-dev-host" in args or "--lan-dev-join" in args):
		var lan: Node = load("res://app/match/lan_move_lab.tscn").instantiate()
		get_tree().root.add_child(lan)
		get_tree().current_scene = lan
		queue_free()
	elif "--smoke-test" in args:
		_smoke_start()
	elif "--asset-review" in args or "--capture-game" in args:
		_async_start(false)
	else:
		_show_mode_menu()


func _show_mode_menu(opening_failed: bool = false) -> void:
	var menu: MatchModeMenu = MODE_MENU.instantiate() as MatchModeMenu
	menu.pve_requested.connect(func(swap_starts: bool) -> void:
		menu.queue_free()
		_async_start.call_deferred(swap_starts), CONNECT_ONE_SHOT)
	menu.lan_requested.connect(func(host: bool, address: String, port: int, swap_starts: bool) -> void:
		if menu.visible:
			menu.hide()
			_start_lan.call_deferred(menu, host, address, port, swap_starts))
	get_tree().root.add_child(menu)
	get_tree().current_scene = menu
	if opening_failed:
		menu.show_opening_error()


func _start_lan(menu: MatchModeMenu, host: bool, address: String, port: int, swap_starts: bool) -> void:
	const LanSession = preload("res://app/match/lan_move_lab.gd")
	var packed: PackedScene = load("res://app/match/lan_move_lab.tscn") as PackedScene
	var lan: LanSession = packed.instantiate() as LanSession
	lan.configure_menu(host, address, port, swap_starts)
	lan.return_requested.connect(func() -> void:
		# The next room needs this same root path for its multiplayer RPCs.
		get_tree().root.remove_child(lan)
		lan.queue_free()
		menu.show()
		get_tree().current_scene = menu, CONNECT_ONE_SHOT)
	get_tree().root.add_child(lan)
	get_tree().current_scene = lan


## --smoke-test：跳过 loading，经 Facade 配置并等待 session。
func _smoke_start() -> void:
	var packed: PackedScene = ResourceLoader.load(GAME_MAIN_PATH) as PackedScene
	if not is_instance_valid(packed):
		push_error("boot: 同步加载 game_main 失败")
		get_tree().quit(1)
		return
	var scene: GameMain = packed.instantiate() as GameMain
	scene.configure_echo_isles(EchoIslesOpening.new(), 0, true)
	get_tree().root.add_child(scene)
	get_tree().current_scene = scene

	var deadline: int = Time.get_ticks_msec() + ASYNC_LOAD_TIMEOUT_MSEC
	while is_instance_valid(scene) and not scene.is_session_ready() \
			and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if not is_instance_valid(scene) or not scene.is_session_ready():
		push_error("Game startup timed out")
		get_tree().quit(1)
		return
	if not scene.has_playable_match():
		push_error("Game startup did not create a playable match")
		get_tree().quit(1)
		return

	print("APP startup PASS: game")
	get_tree().quit(0)


## 正常启动：Loading View + GameMain Facade。
func _async_start(swap_starts: bool) -> void:
	var loading_packed: PackedScene = ResourceLoader.load(LOADING_SCREEN_PATH) as PackedScene
	if not is_instance_valid(loading_packed):
		push_error("boot: 加载 game_loading_screen.tscn 失败")
		get_tree().quit(1)
		return
	var loading: GameLoadingScreen = loading_packed.instantiate()
	get_tree().root.add_child(loading)
	get_tree().current_scene = loading
	loading.begin(_initial_map_title())

	var err: Error = ResourceLoader.load_threaded_request(GAME_MAIN_PATH)
	if err != OK:
		push_error("boot: load_threaded_request 失败 err=%d" % err)
		get_tree().quit(1)
		return

	# 资源阶段：boot 映射到 0 .. GameMain.RESOURCE_END（GameMain 尚未存在）。
	var progress: Array = [0.0]
	var deadline: int = Time.get_ticks_msec() + ASYNC_LOAD_TIMEOUT_MSEC
	var timed_out: bool = true
	while Time.get_ticks_msec() < deadline:
		var status: ResourceLoader.ThreadLoadStatus = ResourceLoader.load_threaded_get_status(GAME_MAIN_PATH, progress)
		match status:
			ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				loading.set_progress(
					"正在加载资源…",
					clampf(float(progress[0]), 0.0, 1.0) * GameMain.RESOURCE_END,
				)
				await get_tree().process_frame
			ResourceLoader.THREAD_LOAD_LOADED:
				timed_out = false
				break
			ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				push_error("boot: game_main.tscn 异步加载失败 status=%d" % status)
				get_tree().quit(1)
				return
			_:
				await get_tree().process_frame
	if timed_out:
		push_error("boot: game_main.tscn 异步加载超时")
		get_tree().quit(1)
		return

	loading.set_progress("正在加载资源…", GameMain.RESOURCE_END)

	var main_packed: PackedScene = ResourceLoader.load_threaded_get(GAME_MAIN_PATH) as PackedScene
	if not is_instance_valid(main_packed):
		push_error("boot: load_threaded_get 拿到非 PackedScene")
		get_tree().quit(1)
		return
	var scene: GameMain = main_packed.instantiate() as GameMain
	scene.configure_echo_isles(EchoIslesOpening.new(swap_starts), 0, true)
	# 先订 Facade 信号，再 wire（wire 末尾可能立刻 emit 初始进度 / 已就绪）。
	scene.preparation_progress.connect(
		func(stage: String, p: float) -> void:
			if is_instance_valid(loading):
				loading.set_progress(stage, p)
	)
	scene.session_ready.connect(
		func() -> void:
			if is_instance_valid(loading):
				loading.finish()
	)
	scene.wire_external_hooks()
	get_tree().root.add_child(scene)
	get_tree().current_scene = scene

	var ready_deadline: int = Time.get_ticks_msec() + ASYNC_LOAD_TIMEOUT_MSEC
	while is_instance_valid(scene) and not scene.is_session_ready() \
			and Time.get_ticks_msec() < ready_deadline:
		await get_tree().process_frame
	if not is_instance_valid(scene) or not scene.is_session_ready():
		push_error("boot: GameDirector session_ready 超时")
		get_tree().quit(1)
		return
	if not scene.has_playable_match():
		scene.queue_free()
		loading.queue_free()
		_show_mode_menu(true)
		return

	while is_instance_valid(loading):
		await get_tree().process_frame

	queue_free()


func _initial_map_title() -> String:
	return "Echo Isles"

## 启动参数仅编排导入，不承载解析/编译实现。
func _prepare_asset_import() -> bool:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var manifest_path: String = ""
	var result_path: String = ""
	var game_dir: String = ""
	var request_path: String = ""
	var cache_root: String = Preferences.cache_path(args)
	var index: int = 0
	while index < args.size():
		if args[index] in ["--asset-root", "--asset-import-manifest", "--asset-import-result", "--warcraft-dir", "--asset-import-request", "--asset-import-cache"]:
			if index + 1 >= args.size():
				get_tree().quit(2)
				return false
			var flag: String = args[index]
			index += 1
			match flag:
				"--asset-root": ProjectSettings.set_setting("warcraft3/asset_root", args[index])
				"--asset-import-manifest": manifest_path = args[index]
				"--asset-import-result": result_path = args[index]
				"--warcraft-dir": game_dir = args[index]
				"--asset-import-request": request_path = args[index]
				"--asset-import-cache": cache_root = args[index]
		index += 1
	if manifest_path.is_empty() and game_dir.is_empty():
		if "--asset-import-only" in args:
			get_tree().quit(2)
			return false
		return true
	var importer: RefCounted = AssetImport.new()
	var result: Dictionary
	if not game_dir.is_empty():
		if not manifest_path.is_empty():
			get_tree().quit(2)
			return false
		var source_importer: RefCounted = SourceImport.new()
		result = source_importer.run_source(game_dir, request_path, cache_root, AssetProvider.runtime_content_sealed)
	else:
		result = importer.run_manifest(manifest_path, AssetProvider.runtime_content_sealed)
	if not result_path.is_empty():
		var file: FileAccess = FileAccess.open(result_path, FileAccess.WRITE)
		if file == null:
			get_tree().quit(2)
			return false
		file.store_string(JSON.stringify(result, "  ") + "\n")
		file.close()
	print("GAME asset import %s" % ["PASS" if result.ok else "FAIL"])
	if not result.ok or "--asset-import-only" in args:
		get_tree().quit(0 if result.ok else 1)
		return false
	return true

## 子进程编译有限批次，缓存发布仍使用同一原子提交契约。

func _run_import_worker() -> bool:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var batch_index: int = args.find("--asset-worker-batch")
	var task_index: int = batch_index if batch_index >= 0 else args.find("--asset-worker-task")
	if task_index < 0:
		return false
	var result_index: int = args.find("--asset-worker-result")
	if task_index + 1 >= args.size() or result_index < 0 or result_index + 1 >= args.size():
		get_tree().quit(2)
		return true
	var result: Dictionary
	var exit_code: int
	if batch_index >= 0:
		result = preload("res://app/asset_import_worker.gd").compile_batch(args[task_index + 1])
		exit_code = 0 if result.get("ok", false) else 1
	else:
		var compiler: RefCounted = load("res://tools/godot/import_cached_compiler.gd").new()
		var response: Dictionary = compiler.compile_task(args[task_index + 1])
		result = response.result
		exit_code = int(response.exit_code)
	var file: FileAccess = FileAccess.open(args[result_index + 1], FileAccess.WRITE)
	if file == null:
		get_tree().quit(2)
		return true
	file.store_string(JSON.stringify(result))
	file.close()
	get_tree().quit(exit_code)
	return true
