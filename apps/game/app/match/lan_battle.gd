extends RefCounted

## Routes LAN combat intents through the same attack legality as single player.


static func attack(game: GameMain, router: CommandRouter, slot: int, unit: Node3D,
		action: String, target_id: int, goal: Vector2) -> String:
	var request: CommandRequest
	if action == "attack_move":
		if not game.is_lan_move_target_walkable(goal):
			return "invalid_goal"
		request = CommandRequest.attack_move_to([unit], goal, UnitOrder.Source.SMART_RMB, slot)
	else:
		var target: Node3D = game.map_root.find_unit_node(target_id)
		if not CombatQuery.is_alive_in_world(target) or not CombatQuery.is_hostile(unit, target) or not MatchVision.can_target(unit, target):
			return "invalid_target"
		request = CommandRequest.attack_target([unit], target, UnitOrder.Source.SMART_RMB, slot)
	var result: CommandResult = router.submit_request(request)
	return "accepted" if result.moved == 1 else "rule_rejected"
