extends Node3D
class_name Arena
## One boxed arena with a tagger and a runner. Builds its geometry from a
## layout dict (data/arenas/*.json), runs the match and hands out rewards.

const TAG_DIST := 1.0
const TAG_DY := 1.5   # jump apex is 1.225 m: with 1.2 a hop made you briefly untaggable
const MIN_SPAWN_SEP := 6.0
const HOLD_FRAMES := 50

signal episode_ended(arena: Arena, tagged: bool, seconds: float)

var layout: Dictionary
var episode_seconds := 15.0
var tagger_speed := 5.0
var runner_speed := 5.0
var visuals := false
var drivers: Array = ["", ""]   # per agent: "" policy, "bot", "keyboard"
var decision_every := 6
var rng := RandomNumberGenerator.new()

var half_x := 12.0
var half_z := 12.0
var diag := 34.0
var agents: Array[TagAgent] = []
var controllers: Array[TagController] = []
var t := 0.0
var pending_reset := false
var _pending_frames := 0
var _frame := 0
var _blocks: Array[AABB] = []
var _ice: Array[Rect2] = []

var tags := 0
var last_result := ""
var escapes := 0


func setup(p_layout: Dictionary, p_visuals: bool) -> void:
	layout = p_layout
	visuals = p_visuals
	half_x = layout.size[0] / 2.0
	half_z = layout.size[1] / 2.0
	diag = Vector2(2 * half_x, 2 * half_z).length()
	_build_geometry()
	for i in 2:
		var a := TagAgent.new()
		a.arena = self
		a.name = "Agent%d" % i
		add_child(a)
		if visuals:
			a.build_visuals()
		var c := TagController.new()
		c.agent = a
		c.driver = drivers[i]
		if c.driver != "":
			c.control_mode = AIController3D.ControlModes.HUMAN
		a.add_child(c)
		c.init(a)
		agents.append(a)
		controllers.append(c)
	agents[0].opponent = agents[1]
	agents[1].opponent = agents[0]
	reset_episode()


func _box(pos: Vector3, size: Vector3, color: Color, solid := true, rot_deg := Vector3.ZERO) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.position = pos
	body.rotation_degrees = rot_deg
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	body.add_child(cs)
	if visuals:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = size
		mi.mesh = bm
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.85
		mi.material_override = m
		body.add_child(mi)
	add_child(body)
	if solid:
		var xf := Transform3D(Basis.from_euler(rot_deg * PI / 180.0), pos)
		_blocks.append(xf * AABB(-size / 2.0, size))


func _build_geometry() -> void:
	var wh: float = layout.wall_height
	var sx := 2 * half_x
	var sz := 2 * half_z
	_box(Vector3(0, -0.1, 0), Vector3(sx + 1, 0.2, sz + 1), Color(0.16, 0.17, 0.2), false)
	var wall_col := Color(0.32, 0.34, 0.4)
	_box(Vector3(0, wh / 2, -half_z - 0.25), Vector3(sx + 1, wh, 0.5), wall_col, false)
	_box(Vector3(0, wh / 2, half_z + 0.25), Vector3(sx + 1, wh, 0.5), wall_col, false)
	_box(Vector3(-half_x - 0.25, wh / 2, 0), Vector3(0.5, wh, sz), wall_col, false)
	_box(Vector3(half_x + 0.25, wh / 2, 0), Vector3(0.5, wh, sz), wall_col, false)
	var cols := {
		"pillar": Color(0.55, 0.5, 0.42),
		"platform": Color(0.45, 0.55, 0.45),
		"crate": Color(0.7, 0.55, 0.3),
		"wall": Color(0.5, 0.5, 0.58),
		"deck": Color(0.42, 0.52, 0.44),
		"ramp": Color(0.5, 0.6, 0.5),
		"bar": Color(0.85, 0.75, 0.2),
		"tall": Color(0.36, 0.38, 0.46),
	}
	for b in layout.blocks:
		var pos := Vector3(b.pos[0], b.pos[1], b.pos[2])
		var size := Vector3(b.size[0], b.size[1], b.size[2])
		var rot := Vector3.ZERO
		if b.has("rot"):
			rot = Vector3(b.rot[0], b.rot[1], b.rot[2])
		_box(pos, size, cols.get(b.kind, Color.GRAY), true, rot)
	for z in layout.get("ice", []):
		var r := Rect2(z.pos[0] - z.size[0] / 2.0, z.pos[1] - z.size[1] / 2.0, z.size[0], z.size[1])
		_ice.append(r)
		if visuals:
			var mi := MeshInstance3D.new()
			var pm := BoxMesh.new()
			pm.size = Vector3(r.size.x, 0.02, r.size.y)
			mi.mesh = pm
			mi.position = Vector3(z.pos[0], 0.011, z.pos[1])
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.6, 0.85, 0.95)
			m.roughness = 0.05
			m.metallic = 0.3
			mi.material_override = m
			add_child(mi)


func is_ice(local_pos: Vector3) -> bool:
	if local_pos.y > 0.2:
		return false
	for r in _ice:
		if r.has_point(Vector2(local_pos.x, local_pos.z)):
			return true
	return false


func _free_spot() -> Vector3:
	for _i in 200:
		var p := Vector3(rng.randf_range(-half_x + 1, half_x - 1), 0.05,
				rng.randf_range(-half_z + 1, half_z - 1))
		var ok := true
		for bb in _blocks:
			if bb.grow(0.7).has_point(Vector3(p.x, bb.get_center().y, p.z)):
				ok = false
				break
		if ok:
			return p
	return Vector3(0, 0.05, half_z - 1.5)


func reset_episode() -> void:
	var tagger := rng.randi() % 2
	var a := _free_spot()
	var b := _free_spot()
	for _i in 50:
		if Vector2(a.x - b.x, a.z - b.z).length() >= MIN_SPAWN_SEP:
			break
		b = _free_spot()
	agents[0].reset_to(to_global(a))
	agents[1].reset_to(to_global(b))
	for i in 2:
		var ag := agents[i]
		ag.set_role(TagAgent.Role.TAGGER if i == tagger else TagAgent.Role.RUNNER)
		ag.max_speed = tagger_speed if i == tagger else runner_speed
		ag.frozen = false
	for c in controllers:
		c.on_episode_start()
	t = 0.0
	pending_reset = false
	_pending_frames = 0


func time_left_frac() -> float:
	return clampf(1.0 - t / episode_seconds, 0.0, 1.0)


func tagger() -> TagAgent:
	return agents[0] if agents[0].role == TagAgent.Role.TAGGER else agents[1]


func _physics_process(delta: float) -> void:
	_frame += 1
	if pending_reset:
		_pending_frames += 1
		# training arenas reset when the policy asks for the next obs; bot-only
		# arenas (no policy agent) reset themselves.
		# visual mode holds the end pose a moment so you can see what happened
		if _pending_frames > (HOLD_FRAMES if visuals else decision_every * 2):
			reset_episode()
		return
	for c in controllers:
		if c.driver == "keyboard":
			TagBot.keyboard(c)
		elif c.driver == "bot" and _frame % decision_every == 0:
			TagBot.act(c)
	t += delta
	var pa := agents[0].global_position
	var pb := agents[1].global_position
	var tagged := Vector2(pa.x - pb.x, pa.z - pb.z).length() < TAG_DIST and absf(pa.y - pb.y) < TAG_DY
	if tagged or t >= episode_seconds:
		_end(tagged)


func _end(tagged: bool) -> void:
	for c in controllers:
		var is_tagger := c.agent.role == TagAgent.Role.TAGGER
		var win := is_tagger == tagged
		c.add_terminal(1.0 if win else -1.0)
		c.done = true
		c.agent.frozen = true
	if tagged:
		tags += 1
	else:
		escapes += 1
	last_result = "TAGGED!" if tagged else "ESCAPED!"
	for ag in agents:
		if ag.role == TagAgent.Role.TAGGER:
			ag.celebrate = "tag" if tagged else "idle"
		else:
			ag.celebrate = "idle" if tagged else "cheer"
	pending_reset = true
	_pending_frames = 0
	episode_ended.emit(self, tagged, t)
