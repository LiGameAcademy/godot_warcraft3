extends SceneTree

## Keep a real Windows read handle on owner.json while the owning guard releases.
func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var index: int = args.find("--probe-cache")
	if index < 0 or index + 1 >= args.size():
		quit(2)
		return
	var path: String = args[index + 1]
	if not path.is_absolute_path() or DirAccess.dir_exists_absolute(path):
		quit(2)
		return
	var script: GDScript = load("res://app/asset_import_guard.gd")
	var first: RefCounted = script.new()
	var second: RefCounted = script.new()
	if first.call("acquire", path, false) != OK or first.call("retain_reader") != OK:
		quit(2)
		return
	var handle: FileAccess = FileAccess.open(path.path_join(".import-lock/owner.json"), FileAccess.READ)
	if handle == null:
		quit(2)
		return
	if args.has("--drop-held"):
		first = null
	else:
		first.call("release")
	var while_open: Error = second.call("acquire", path, false)
	print("CACHE_RELEASE while_open=", error_string(while_open))
	handle.close()
	if while_open != ERR_BUSY:
		quit(3)
		return
	var taken: Error = second.call("acquire", path, false)
	print("CACHE_RELEASE next_guard=", error_string(taken), " same_live_process=", OS.get_process_id())
	if taken != OK:
		quit(1)
		return
	if first != null:
		first.call("release")
	var third: RefCounted = script.new()
	var exclusive: bool = third.call("acquire", path, false) == ERR_BUSY
	second.call("release")
	var removed: bool = not DirAccess.dir_exists_absolute(path.path_join(".import-lock"))
	print("CACHE_RELEASE successor_exclusive=", exclusive, " lock_removed=", removed)
	quit(0 if exclusive and removed else 1)
