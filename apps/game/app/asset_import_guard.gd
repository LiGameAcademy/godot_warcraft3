extends RefCounted

var _root: String = ""
var _token: String = ""

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not _token.is_empty():
		_release_owned(_root, _token)

func acquire(cache_root: String, check_readers: bool = true) -> Error:
	_root = ProjectSettings.globalize_path(cache_root).simplify_path()
	if FileAccess.file_exists(_root.path_join("War3.mpq")):
		return ERR_INVALID_PARAMETER
	var error: Error = DirAccess.make_dir_recursive_absolute(_root)
	if error != OK:
		return error
	var directory: String = _root.path_join(".import-lock")
	error = DirAccess.make_dir_absolute(directory)
	if error != OK:
		var owner: Dictionary = _read(directory.path_join("owner.json"))
		var pid: int = int(owner.get("pid", 0))
		var previous_token: String = str(owner.get("token", ""))
		if previous_token.is_empty():
			return ERR_BUSY
		# A completed owner may still be alive if Windows held its metadata open.
		var released: bool = _read(directory.path_join("released.json")).get("token", "") == previous_token
		if not released:
			if pid <= 0 or _is_running(pid, str(owner.get("birth", ""))):
				return ERR_BUSY
			for child: Variant in owner.get("children", []):
				if child is Dictionary:
					if _is_running(int(child.get("pid", 0)), str(child.get("birth", ""))):
						return ERR_BUSY
				elif _is_running(int(child)):
					return ERR_BUSY
		# Only the claimant for this exact token can retire the old generation.
		var takeover: String = _root.path_join(".takeover-" + previous_token.sha256_text())
		if DirAccess.make_dir_absolute(takeover) != OK:
			return ERR_BUSY
		var stale: String = _root.path_join(".stale-lock-%s-%s" % [OS.get_process_id(), Time.get_ticks_usec()])
		var recovered: Error = ERR_BUSY
		if _read(directory.path_join("owner.json")).get("token") == previous_token:
			recovered = DirAccess.rename_absolute(directory, stale)
			if recovered == OK:
				if released:
					_clean_retired(stale)
				recovered = DirAccess.make_dir_absolute(directory)
			elif released:
				recovered = ERR_BUSY
		DirAccess.remove_absolute(takeover)
		if recovered != OK:
			return ERR_BUSY
	_token = "%s-%s" % [OS.get_process_id(), Time.get_ticks_usec()]
	if not _write(directory.path_join("owner.json"), {"pid": OS.get_process_id(), "birth": _birth(OS.get_process_id()), "token": _token}):
		DirAccess.remove_absolute(directory.path_join("owner.json"))
		DirAccess.remove_absolute(directory)
		_token = ""
		return ERR_CANT_CREATE
	if not _write(_root.path_join(".asset-cache-v1"), {"version": 1, "kind": "warcraft-derived-content"}):
		release()
		return ERR_CANT_CREATE
	if check_readers and DirAccess.dir_exists_absolute(_root.path_join(".readers")):
		for filename: String in DirAccess.get_files_at(_root.path_join(".readers")):
			var reader: Dictionary = _read(_root.path_join(".readers").path_join(filename))
			var pid: int = int(reader.get("pid", 0))
			if pid != OS.get_process_id() and (pid <= 0 or _is_running(pid, str(reader.get("birth", "")))):
				release()
				return ERR_BUSY
	return OK

func track_child(pid: int) -> void:
	if _token.is_empty():
		return
	var filename: String = _root.path_join(".import-lock/owner.json")
	var owner: Dictionary = _read(filename)
	if owner.get("token") != _token:
		return
	var birth: String = _birth(pid) if pid > 0 else ""
	owner["children"] = [{"pid": pid, "birth": birth}] if not birth.is_empty() else []
	if not _write(filename, owner):
		push_error("Cannot persist cache child-process ownership: " + filename)

func release() -> void:
	if _token.is_empty():
		return
	_release_owned(_root, _token)
	_token = ""

## Retire the whole generation before cleaning its metadata so a successor owns its own directory.
static func _release_owned(root: String, token: String) -> void:
	var directory: String = root.path_join(".import-lock")
	if _read(directory.path_join("owner.json")).get("token", "") != token:
		return
	var retired: String = root.path_join(".retired-lock-" + token.sha256_text())
	if DirAccess.rename_absolute(directory, retired) == OK:
		_clean_retired(retired)
		return
	# A held Windows read handle can prevent both rename and delete. Publish
	# completion last and never touch this generation again after publishing.
	if not _write(directory.path_join("released.json"), {"token": token}):
		push_error("Cannot record release of cache lock: " + directory)

static func _clean_retired(directory: String) -> void:
	for filename: String in ["owner.json", "released.json"]:
		var path: String = directory.path_join(filename)
		if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK:
			push_warning("Cannot clean retired cache lock metadata: " + path)
			return
	if DirAccess.remove_absolute(directory) != OK:
		push_warning("Cannot clean retired cache lock directory: " + directory)

static func register_reader(cache_root: String) -> Error:
	var guard: RefCounted = load("res://app/asset_import_guard.gd").new()
	var error: Error = guard.acquire(cache_root, false)
	if error != OK:
		return error
	error = guard.retain_reader()
	guard.release()
	return error

## Publish the reader while still holding the writer lock: no cleanup race.
func retain_reader() -> Error:
	if _token.is_empty():
		return ERR_UNAUTHORIZED
	var directory: String = _root.path_join(".readers")
	var error: Error = DirAccess.make_dir_recursive_absolute(directory)
	if error == OK and not _write(directory.path_join("%s.json" % OS.get_process_id()), {"pid": OS.get_process_id(), "birth": _birth(OS.get_process_id())}):
		return ERR_CANT_CREATE
	return error

static func _birth(pid: int) -> String:
	var probe: RefCounted = load("res://adapters/godot/AssetProcessProbe.cs").new()
	return str(probe.Identity(pid))

static func _is_running(pid: int, birth: String = "") -> bool:
	var probe: RefCounted = load("res://adapters/godot/AssetProcessProbe.cs").new()
	return bool(probe.IsRunning(pid, birth))

static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parser: JSON = JSON.new()
	if parser.parse(FileAccess.get_file_as_string(path)) != OK or not parser.data is Dictionary:
		return {}
	return parser.data

static func _write(path: String, value: Dictionary) -> bool:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(value))
	file.flush()
	var error: Error = file.get_error()
	file.close()
	return error == OK
