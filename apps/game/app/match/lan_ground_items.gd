extends RefCounted

## Projects visible, unclaimed ground items and routes pickup orders to the shared controller.

static func append_visible(out: Array[Dictionary], host: Node3D, vision: MatchVision, slot: int) -> void:
	if not is_instance_valid(host):
		return
	for child: Node in host.get_children():
		var ground: GroundItem = child as GroundItem
		if not _is_available(ground):
			continue
		var point: Vector2 = Wc3Coords.godot_to_wc3_xy(ground.global_position)
		if vision.sees_point(slot, point):
			out.append({"id": ground.item.instance_id, "kind": "ground_item",
				"position": point, "title": ItemCatalog.title(ground.item.type_id)})


static func order(host: Node3D, router: CommandRouter, unit: Node3D, id: int) -> String:
	if not is_instance_valid(host):
		return "invalid_ground_item"
	# A hidden, claimed or unknown ID receives the same reply.
	for child: Node in host.get_children():
		var ground: GroundItem = child as GroundItem
		if not _is_available(ground) or ground.item.instance_id != id:
			continue
		if not MatchVision.can_target(unit, ground):
			break
		var accepted: int = router.issue_pickup([unit], ground, UnitOrder.Source.SMART_RMB)
		return "accepted" if accepted == 1 else "rule_rejected"
	return "invalid_ground_item"


static func _is_available(ground: GroundItem) -> bool:
	return ground != null and not ground.claimed and ground.item != null
