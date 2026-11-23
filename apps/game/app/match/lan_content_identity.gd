extends RefCounted

## Fingerprints the Echo Isles inputs that both development peers must share.

const MAP: String = "res://assets/map-parsed/echoisles/"
const PROTOCOL: String = "ei-ground-items-5"


static func fingerprint() -> String:
	var identity: String = PROTOCOL
	for logical_path: String in [
		MAP + "info.json", MAP + "units.json", MAP + "terrain.json", MAP + "pathing.json",
		"res://assets/slk-exported/Units/UnitData.json",
		"res://assets/slk-exported/Units/UnitBalance.json",
	]:
		var digest: String = FileAccess.get_sha256(ContentPaths.resolve(logical_path))
		if digest.is_empty():
			return ""
		identity += "|" + logical_path + "=" + digest
	return identity.sha256_text()
