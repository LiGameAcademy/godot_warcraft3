extends RefCounted

## Maps the two player slots to Echo Isles start markers independently of local view.

var _swapped: bool


func _init(swap_starts: bool = false) -> void:
	_swapped = swap_starts


func start_owner_for(slot: int) -> int:
	if slot < 0 or slot > 1:
		return -1
	return 1 - slot if _swapped else slot


## Returns two distinct physical start markers in player-slot order, or an empty list.
func resolve_starts(markers: Array[Dictionary]) -> Array[Dictionary]:
	var starts: Array[Dictionary] = [{}, {}]
	for marker: Dictionary in markers:
		var slot: int = start_owner_for(int(marker.get("owner", -1)))
		if slot < 0:
			continue
		if not starts[slot].is_empty():
			return []
		starts[slot] = marker
	if MeleeBootstrap.available_slocs(starts, []).size() != starts.size():
		return []
	return starts
