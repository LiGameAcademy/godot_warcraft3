extends SceneTree

## Exercises the packaged wizard against a deliberately held cache lock.
func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var index: int = args.find("--probe-cache")
	if index < 0 or index + 1 >= args.size():
		push_error("Pass --probe-cache followed by a new temporary directory.")
		quit(2)
		return
	var cache: String = args[index + 1]
	if not cache.is_absolute_path() or DirAccess.dir_exists_absolute(cache):
		push_error("Use a new absolute directory for the cache registration probe.")
		quit(2)
		return
	var transient: bool = args.has("--transient")
	var guard: RefCounted = load("res://app/asset_import_guard.gd").new()
	var wizard: Control = load("res://client/asset_import/asset_import_wizard.tscn").instantiate()
	wizard.set("auto_resume", false)
	wizard.set("cache_root", cache)
	root.add_child(wizard)
	# Use the normal guard, with the same exclusive lock as import and reader registration.
	if guard.call("acquire", cache) != OK:
		quit(2)
		return
	var reader: String = cache.path_join(".readers/%s.json" % OS.get_process_id())
	var status: Label = wizard.get("status") as Label
	var check: Button = wizard.get("check_button") as Button
	wizard.call("_check_cache")
	await create_timer(0.4).timeout
	print("CACHE_PROBE held status=", status.text, " reader=", FileAccess.file_exists(reader))
	if FileAccess.file_exists(reader):
		quit(3)
		return
	if not transient:
		await create_timer(3.4).timeout
		print("CACHE_PROBE persistent status=", status.text, " check_enabled=", not check.disabled)
		if FileAccess.file_exists(reader) or check.disabled:
			quit(4)
			return
	guard.call("release")
	if not transient:
		check.pressed.emit()
	await create_timer(1.0).timeout
	var registered: bool = FileAccess.file_exists(reader)
	print("CACHE_PROBE released registered=", registered, " status=", status.text)
	wizard.queue_free()
	await process_frame
	quit(0 if registered else 1)
