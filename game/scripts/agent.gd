extends CharacterBody3D
class_name TagAgent
## Capsule tag player. Movement only; decisions come from TagController
## (policy), a scripted bot, or the keyboard.
##
## Mechanics
##   jump    on floor, ~1.2 m clearance
##   climb   jump held while pushing into a wall whose top is <= MANTLE_MAX
##           above your feet: pull up and step onto the ledge
##   slide   slide held while running: burst of speed, capsule drops to half
##           height (fits under bars), then cooldown. Stays crouched while
##           there is no headroom to stand.
##   ice     low-grip floor zones: slow to accelerate / turn, slides go further

const RADIUS := 0.4
const HEIGHT := 1.8
const CROUCH_HEIGHT := 0.9
const GRAVITY := 20.0
const JUMP_VELOCITY := 7.0
const ACCEL_GROUND := 40.0
const ACCEL_AIR := 10.0
const ACCEL_ICE := 5.0
const MANTLE_MAX := 2.3
const CLIMB_SPEED := 4.5
const SLIDE_TIME := 0.7
## Slides carry momentum, they don't add it: a small kick that bleeds off to
## SLIDE_FLOOR, so over its 0.7 s a slide covers ~2.6 m vs ~3.5 m running.
## (v2 had a 1.6x boost and learned to spam slide everywhere as a sprint.)
const SLIDE_BOOST := 1.15
const SLIDE_DECAY := 1.2     # x max_speed per second (ice: SLIDE_DECAY_ICE)
const SLIDE_DECAY_ICE := 0.4
const SLIDE_FLOOR := 0.45
const SLIDE_COOLDOWN := 1.2
const SLIDE_MIN_SPEED := 3.0
const CROUCH_SPEED := 2.5
## Landing lag: touching down from a jump costs a moment of grip, so hopping
## around for free is slower than running (v4 held jump ~60x/min everywhere).
const LAND_TIME := 0.25
const LAND_SPEED := 0.6     # x max_speed while recovering

enum Role { TAGGER, RUNNER }

var arena: Node3D            # owning Arena
var opponent: TagAgent
var role: int = Role.RUNNER
var max_speed := 5.0
var frozen := false

## desired input, set by the controller each decision
var move_input := Vector2.ZERO
var jump_input := false
var slide_input := false

## state
var sliding := false
var crouched := false
var climbing := false
var on_ice := false
var slide_t := 0.0
var slide_cd := 0.0
var _slide_dir := Vector3.ZERO
var _slide_speed := 0.0
var _climb_top := 0.0
var _climb_t := 0.0
var _climb_n := Vector3.ZERO
var _jumped := false        # airborne because of a jump (not a fall or a mantle)
var _land_t := 0.0

## per-episode counters (for stats / debugging)
var jumps := 0
var climbs := 0
var slides := 0

var _shape: CollisionShape3D
var _cap: CapsuleShape3D
var _stand_query: PhysicsShapeQueryParameters3D
var _body_mat: StandardMaterial3D
var _mesh_root: Node3D
var _body_mesh: MeshInstance3D


func _init() -> void:
	collision_layer = 2
	collision_mask = 1 | 2
	floor_snap_length = 0.3
	floor_max_angle = deg_to_rad(50)
	_shape = CollisionShape3D.new()
	_cap = CapsuleShape3D.new()
	_cap.radius = RADIUS
	_cap.height = HEIGHT
	_shape.shape = _cap
	_shape.position.y = HEIGHT / 2.0
	add_child(_shape)
	var standing := CapsuleShape3D.new()
	standing.radius = RADIUS - 0.02
	standing.height = HEIGHT - 0.04
	_stand_query = PhysicsShapeQueryParameters3D.new()
	_stand_query.shape = standing
	_stand_query.collision_mask = 1


const CHARACTER := "res://art/runner.glb"
const LOOPING := ["idle", "run", "climb", "slide", "crouch", "cheer"]

var _anim: AnimationPlayer
var _model: Node3D
var _anim_name := ""
var celebrate := ""   # set by the arena at episode end ("tag" / "cheer")


func build_visuals() -> void:
	_mesh_root = Node3D.new()
	add_child(_mesh_root)
	_body_mat = StandardMaterial3D.new()
	_body_mat.roughness = 0.45
	if ResourceLoader.exists(CHARACTER):
		_model = (load(CHARACTER) as PackedScene).instantiate()
		_mesh_root.add_child(_model)
		var mi: MeshInstance3D = _model.find_child("Body", true, false)
		for i in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_material(i).resource_name == "Body":
				mi.set_surface_override_material(i, _body_mat)
		_anim = _model.find_child("AnimationPlayer", true, false)
		for a in LOOPING:
			if _anim.has_animation(a):
				_anim.get_animation(a).loop_mode = Animation.LOOP_LINEAR
		_play("idle")
	else:
		# fallback: capsule with a "nose"
		_body_mesh = MeshInstance3D.new()
		var cm := CapsuleMesh.new()
		cm.radius = RADIUS
		cm.height = HEIGHT
		_body_mesh.mesh = cm
		_body_mesh.position.y = HEIGHT / 2.0
		_body_mesh.material_override = _body_mat
		_mesh_root.add_child(_body_mesh)
		var nose := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.25, 0.18, 0.3)
		nose.mesh = bm
		var nm := StandardMaterial3D.new()
		nm.albedo_color = Color(0.95, 0.93, 0.85)
		nose.material_override = nm
		_body_mesh.add_child(nose)
		nose.position = Vector3(0, 0.55, -0.42)
	refresh_color()


func _play(a: String, speed := 1.0) -> void:
	if _anim == null:
		return
	if a != _anim_name:
		_anim_name = a
		_anim.play(a, 0.12)
	_anim.speed_scale = speed


## pick the clip from the movement state (visual only)
func _process(_delta: float) -> void:
	if _anim == null:
		return
	var hs := Vector2(velocity.x, velocity.z).length()
	if frozen and celebrate != "":
		_play(celebrate)
	elif climbing:
		_play("climb", 1.2)
	elif sliding:
		_play("slide")
	elif crouched:
		_play("crouch", clampf(hs / CROUCH_SPEED, 0.3, 1.5))
	elif not is_on_floor():
		_play("jump")
	elif hs > 0.6:
		_play("run", clampf(hs / 5.0, 0.4, 1.6))
	else:
		_play("idle")


func set_role(r: int) -> void:
	role = r
	refresh_color()


func refresh_color() -> void:
	if _body_mat == null:
		return
	if role == Role.TAGGER:
		_body_mat.albedo_color = Color(0.9, 0.18, 0.15)
		_body_mat.emission_enabled = true
		_body_mat.emission = Color(0.5, 0.05, 0.02)
	else:
		_body_mat.albedo_color = Color(0.15, 0.45, 0.95)
		_body_mat.emission_enabled = true
		_body_mat.emission = Color(0.02, 0.1, 0.4)


func reset_to(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	_jumped = false
	_land_t = 0.0
	move_input = Vector2.ZERO
	jump_input = false
	slide_input = false
	sliding = false
	climbing = false
	slide_t = 0.0
	slide_cd = 0.0
	_set_crouch(false)
	jumps = 0
	climbs = 0
	slides = 0
	celebrate = ""


func _set_crouch(c: bool) -> void:
	if c == crouched:
		return
	crouched = c
	var h := CROUCH_HEIGHT if c else HEIGHT
	_cap.height = h
	_shape.position.y = h / 2.0
	if _body_mesh:
		_body_mesh.scale.y = h / HEIGHT
		_body_mesh.position.y = h / 2.0


func can_stand() -> bool:
	_stand_query.transform = Transform3D(Basis(), global_position + Vector3(0, HEIGHT / 2.0 + 0.03, 0))
	return get_world_3d().direct_space_state.intersect_shape(_stand_query, 1).is_empty()


func slide_ready() -> bool:
	return slide_cd <= 0.0 and not sliding


## Is there a ledge we can mantle in front of us (direction -n, n = wall normal)?
## Returns ledge top height (global y) or NAN.
func _ledge_top(n: Vector3) -> float:
	var space := get_world_3d().direct_space_state
	var fwd := Vector3(-n.x, 0, -n.z).normalized()
	# probe just past the wall face and a bit further (thin walls: vault over)
	for reach in [RADIUS + 0.12, RADIUS + 0.4]:
		var from: Vector3 = global_position + fwd * reach + Vector3(0, MANTLE_MAX + 0.4, 0)
		var to := Vector3(from.x, global_position.y + 0.3, from.z)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))
		if hit.is_empty() or hit.normal.y < 0.7:
			continue
		var top: float = hit.position.y
		var rise := top - global_position.y
		if rise < 0.35 or rise > MANTLE_MAX:
			continue
		# room for the body above the ledge?
		_stand_query.transform = Transform3D(Basis(), Vector3(from.x, top + HEIGHT / 2.0 + 0.05, from.z))
		if not space.intersect_shape(_stand_query, 1).is_empty():
			continue
		return top
	return NAN


func _physics_process(delta: float) -> void:
	if frozen:
		velocity = Vector3.ZERO
		return
	slide_cd = maxf(0.0, slide_cd - delta)
	_land_t = maxf(0.0, _land_t - delta)
	if _jumped and is_on_floor() and velocity.y <= 0.0:
		_jumped = false
		_land_t = LAND_TIME
	on_ice = is_on_floor() and arena != null and arena.is_ice(position)
	var wish := Vector3(move_input.x, 0, move_input.y)
	if wish.length() > 1.0:
		wish = wish.normalized()

	if climbing:
		_climb_t += delta
		velocity = Vector3(0, CLIMB_SPEED, 0) - _climb_n * 0.8
		if global_position.y >= _climb_top + 0.05:
			climbing = false
			velocity = -_climb_n * 3.0 + Vector3(0, 1.0, 0)
		elif _climb_t > 0.9:
			climbing = false
		move_and_slide()
		_face(Vector3(-_climb_n.x, 0, -_climb_n.z), delta)
		return

	var hv := Vector3(velocity.x, 0, velocity.z)
	if sliding:
		slide_t -= delta
		var decay := SLIDE_DECAY_ICE if on_ice else SLIDE_DECAY
		_slide_speed = maxf(max_speed * SLIDE_FLOOR, _slide_speed - decay * max_speed * delta)
		if wish.length() > 0.1:
			# limited steering while sliding
			var turn := 1.5 * delta
			_slide_dir = _slide_dir.slerp(wish.normalized(), minf(1.0, turn)).normalized()
		hv = _slide_dir * _slide_speed
		if slide_t <= 0.0 or not is_on_floor():
			sliding = false
			slide_cd = SLIDE_COOLDOWN
	else:
		var speed := max_speed
		if crouched:
			speed = CROUCH_SPEED
		elif _land_t > 0.0:
			speed = max_speed * LAND_SPEED
		var accel := ACCEL_GROUND
		if not is_on_floor():
			accel = ACCEL_AIR
		elif on_ice:
			accel = ACCEL_ICE
		hv = hv.move_toward(wish * speed, accel * delta)
		# start a slide
		if slide_input and is_on_floor() and slide_ready() and hv.length() > SLIDE_MIN_SPEED:
			sliding = true
			slides += 1
			slide_t = SLIDE_TIME * (1.4 if on_ice else 1.0)
			_slide_dir = hv.normalized()
			_slide_speed = max_speed * SLIDE_BOOST
			hv = _slide_dir * _slide_speed
	velocity.x = hv.x
	velocity.z = hv.z

	# crouch whenever sliding, or when there's no headroom
	if sliding:
		_set_crouch(true)
	elif crouched and can_stand():
		_set_crouch(false)

	if is_on_floor():
		if jump_input and (not crouched or can_stand()):
			if sliding:
				sliding = false
				slide_cd = SLIDE_COOLDOWN
				_set_crouch(false)
			velocity.y = JUMP_VELOCITY
			jumps += 1
			_jumped = true
	else:
		velocity.y -= GRAVITY * delta

	# climb: jump held while standing and pushing into a wall with a reachable top
	# (from the floor only, so jump + climb can't reach the 3 m pillars)
	var grounded := is_on_floor()
	if jump_input and grounded and not crouched and is_on_wall() and wish.length() > 0.3:
		var n := get_wall_normal()
		if wish.normalized().dot(Vector3(-n.x, 0, -n.z).normalized()) > 0.5:
			var top := _ledge_top(n)
			if not is_nan(top):
				climbing = true
				_jumped = false   # a mantle isn't a hop: no landing lag
				climbs += 1
				_climb_top = top
				_climb_t = 0.0
				_climb_n = Vector3(n.x, 0, n.z).normalized()

	move_and_slide()
	_face(Vector3(velocity.x, 0, velocity.z), delta)


func _face(dir: Vector3, delta: float) -> void:
	if _mesh_root and dir.length() > 0.5:
		var yaw := atan2(-dir.x, -dir.z)
		_mesh_root.rotation.y = lerp_angle(_mesh_root.rotation.y, yaw, minf(1.0, 12.0 * delta))
