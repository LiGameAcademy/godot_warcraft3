extends RefCounted

## Finds a walkable position outside a construction footprint.

static func snap_to_walkable(pathing: Wc3PathingMap, preferred: Vector2,
		site_wc3: Vector2, half_ext: Vector2) -> Vector2:
	if pathing == null or not pathing.is_valid():
		return preferred
	var footprint: Rect2 = Rect2(site_wc3 - half_ext, half_ext * 2.0)
	if pathing.can_walk_at(preferred.x, preferred.y) and not footprint.has_point(preferred):
		return preferred
	var origin: Vector2i = pathing.world_to_cell(preferred.x, preferred.y)
	var best: Vector2 = preferred
	var best_distance: float = INF
	for radius: int in range(20):
		for dy: int in range(-radius, radius + 1):
			for dx: int in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dy)) != radius:
					continue
				var center: Vector2 = pathing.cell_center_wc3(origin.x + dx, origin.y + dy)
				if not pathing.can_walk_at(center.x, center.y) or footprint.has_point(center):
					continue
				var distance: float = preferred.distance_squared_to(center)
				if distance < best_distance:
					best_distance = distance
					best = center
		if best_distance < INF:
			return best
	return preferred
