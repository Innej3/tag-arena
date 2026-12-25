extends AIController3D
class_name TagController
## Policy interface for one TagAgent: observation, action, reward.

const SHAPING := 0.05
const N_RAYS := 16
const RAY_LEN := 10.0
const RAY_HEIGHTS := [0.3, 1.3, 2.5]  # knee: jumpable, chest: slide-under bar, head: too tall to climb

var agent: TagAgent
## "" = driven by the policy (training / python inference)
## "bot" = scripted bot for its current role, "keyboard" = human
var driver := ""
var _prev_dist := 0.0


func _init() -> void:
	reset_after = 1 << 30


func on_episode_start() -> void:
	_prev_dist = agent.global_position.distance_to(agent.opponent.global_position)


func add_terminal(r: float) -> void:
	reward += r


static func ray_dirs() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for i in N_RAYS:
		var a := TAU * i / N_RAYS
		out.append(Vector3(sin(a), 0, -cos(a)))
	return out


## 1 - hit_distance / RAY_LEN per ray (0 = nothing within range), ring by ring (knee, chest, head)
func sense_rays() -> Array[float]:
	var space := agent.get_world_3d().direct_space_state
	var out: Array[float] = []
	var dirs := ray_dirs()
	for h in RAY_HEIGHTS:
		var origin := agent.global_position + Vector3(0, h, 0)
		for d in dirs:
			var q := PhysicsRayQueryParameters3D.create(origin, origin + d * RAY_LEN, 1)
			var hit := space.intersect_ray(q)
			if hit.is_empty():
				out.append(0.0)
			else:
				out.append(1.0 - origin.distance_to(hit.position) / RAY_LEN)
	return out


func line_of_sight() -> bool:
	var space := agent.get_world_3d().direct_space_state
	var a := agent.global_position + Vector3(0, 1.4, 0)
	var b := agent.opponent.global_position + Vector3(0, 1.4, 0)
	var q := PhysicsRayQueryParameters3D.create(a, b, 1)
	return space.intersect_ray(q).is_empty()


func get_obs() -> Dictionary:
	var arena = agent.arena
	if arena.pending_reset and (not arena.visuals or arena._pending_frames > Arena.HOLD_FRAMES):
		arena.reset_episode()
	var me := agent
	var op := agent.opponent
	var p := me.position  # local to the arena (arenas are offset in the world)
	var v := me.velocity
	var rel := op.position - p
	var ov := op.velocity
	var hd := Vector2(rel.x, rel.z)
	var dist := hd.length()
	var dir := hd / dist if dist > 1e-4 else Vector2.ZERO
	var obs: Array = [
		1.0 if me.role == TagAgent.Role.TAGGER else -1.0,
		p.x / arena.half_x, p.z / arena.half_z, p.y / 4.0,
		v.x / 6.0, v.z / 6.0, clampf(v.y / 8.0, -1.5, 1.5),
		1.0 if me.is_on_floor() else 0.0,
		rel.x / (2.0 * arena.half_x), rel.z / (2.0 * arena.half_z), rel.y / 4.0,
		ov.x / 6.0, ov.z / 6.0, clampf(ov.y / 8.0, -1.5, 1.5),
		dist / arena.diag,
		dir.x, dir.y,
		1.0 if line_of_sight() else 0.0,
		arena.time_left_frac(),
		1.0 if me.sliding else 0.0,
		1.0 if me.crouched else 0.0,
		1.0 if me.climbing else 0.0,
		1.0 if me.slide_ready() else 0.0,
		1.0 if me.on_ice else 0.0,
		1.0 if op.sliding else 0.0,
		1.0 if op.crouched else 0.0,
		1.0 if op.climbing else 0.0,
	]
	obs.append_array(sense_rays())
	return {"obs": obs}


func get_reward() -> float:
	var d := agent.global_position.distance_to(agent.opponent.global_position)
	var delta := _prev_dist - d
	_prev_dist = d
	var shaped := SHAPING * delta if agent.role == TagAgent.Role.TAGGER else -SHAPING * delta
	return reward + shaped


func get_action_space() -> Dictionary:
	# [move_x, move_z, jump(>0), slide(>0)]
	return {"act": {"size": 4, "action_type": "continuous"}}


func set_action(action) -> void:
	var a: Array = action["act"]
	agent.move_input = Vector2(clampf(a[0], -1, 1), clampf(a[1], -1, 1))
	agent.jump_input = a[2] > 0.0
	agent.slide_input = a[3] > 0.0
