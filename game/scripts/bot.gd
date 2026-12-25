extends RefCounted
class_name TagBot
## Scripted opponents. Used as evaluation baselines and in sanity tests.
## Both steer by scoring the same ray directions the policy sees, and use the
## three ray rings to pick a move for what's ahead:
##   knee hit, chest clear          -> crate: jump
##   knee+chest hit, head clear     -> climbable wall: jump into it (climb)
##   knee clear, chest hit          -> bar: slide under
##   all three hit                  -> solid: steer around


static func act(ctrl: TagController) -> void:
	var agent := ctrl.agent
	var rays := ctrl.sense_rays()
	var dirs := TagController.ray_dirs()
	var n := dirs.size()
	var p := agent.global_position
	var o := agent.opponent.global_position
	var to_op := Vector3(o.x - p.x, 0, o.z - p.z)
	var dist := to_op.length()
	var best := Vector3.ZERO
	var best_score := -INF
	var desired: Vector3
	var open_w := 0.0
	if agent.role == TagAgent.Role.TAGGER:
		var lead := minf(dist / agent.max_speed, 0.8)
		var target := o + agent.opponent.velocity * lead
		desired = Vector3(target.x - p.x, 0, target.z - p.z).normalized()
	else:
		desired = -to_op.normalized()
		open_w = 1.2
	if agent.role == TagAgent.Role.TAGGER and dist < 2.5 and ctrl.line_of_sight():
		best = to_op.normalized()
	else:
		for i in n:
			var blocked := minf(rays[i], minf(rays[n + i], rays[2 * n + i]))
			var near := maxf(rays[i], rays[n + i])
			var s := dirs[i].dot(desired) + (1.0 - near) * open_w - 8.0 * maxf(0.0, blocked - 0.8)
			if s > best_score:
				best_score = s
				best = dirs[i]
	var want := Vector2(best.x, best.z)
	agent.move_input = agent.move_input.lerp(want, 0.6)
	var ahead := 0
	var best_dot := -INF
	for i in n:
		var dd := dirs[i].dot(best)
		if dd > best_dot:
			best_dot = dd
			ahead = i
	var k := rays[ahead]
	var c := rays[n + ahead]
	var h := rays[2 * n + ahead]
	agent.jump_input = (k > 0.85 and c < 0.5) or (k > 0.85 and c > 0.85 and h < 0.4)
	agent.slide_input = k < 0.4 and c > 0.75


static func keyboard(ctrl: TagController) -> void:
	var v := Input.get_vector("tag_left", "tag_right", "tag_up", "tag_down")
	ctrl.agent.move_input = v
	ctrl.agent.jump_input = Input.is_action_pressed("tag_jump")
	ctrl.agent.slide_input = Input.is_action_pressed("tag_slide")
