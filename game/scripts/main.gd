extends Node3D
## Entry point. Builds N arenas from command-line args, plus camera/HUD when
## a window is shown. Args (all --key=value, passed through by godot_rl):
##   arenas=8  layout=parkour_v1  episode=<layout default>  tagger_speed=5.0  runner_speed=5.3
##   opponent=self|bot|bots   (bot: agent 1 of every arena is scripted;
##                             bots: both scripted, no policy)
##   bot_frac=0.25            (opponent=self: every 4th arena vs a bot)
##   human=1                  (agent 1 is keyboard-driven)
##   stats_file=/abs/path_{seed}.jsonl  flush_every=200  env_seed=N  quit_after=N
##   shot=/abs/out.png shot_frame=90   (screenshot then quit)

const SPACING := 60.0

var args := {}
var arenas: Array[Arena] = []
var visuals := false
var stats := {
	"episodes": 0, "tags": 0, "tag_time_sum": 0.0,
	"p_tagger_eps": 0, "p_tagger_tags": 0, "p_runner_eps": 0, "p_runner_escapes": 0,
	"b_tagger_eps": 0, "b_tagger_tags": 0, "b_runner_eps": 0, "b_runner_escapes": 0,
	# parkour use by policy-driven agents: totals + agent-seconds, split by role
	"pk_t_secs": 0.0, "pk_t_jumps": 0, "pk_t_climbs": 0, "pk_t_slides": 0,
	"pk_r_secs": 0.0, "pk_r_jumps": 0, "pk_r_climbs": 0, "pk_r_slides": 0,
}
var _stats_path := ""
var _last_write_ms := 0
var _hud: Label
var _cam: Camera3D
var _flush_every := 200
var _shot_frames := 0
var _sim_time := 0.0
var _next_cap := 0.0
var _cap_n := 0
var _cam_follow := true
var _cam_look := Vector3.ZERO
var _cam_inited := false


func _ready() -> void:
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a.begins_with("--") and a.find("=") > 0:
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1]
	visuals = DisplayServer.get_name() != "headless"
	_stats_path = args.get("stats_file", "").replace("{seed}", args.get("env_seed", "1"))
	_flush_every = int(args.get("flush_every", "200"))
	_setup_input()
	# layout=a,b,... -> arenas cycle through the layouts (arena i uses layout i % count)
	var layouts: Array = []
	for nm in String(args.get("layout", "parkour_v1")).split(","):
		layouts.append(load_layout(nm.strip_edges()))
	var n := int(args.get("arenas", "8" if not visuals else "1"))
	var opponent: String = args.get("opponent", "self")
	var bot_frac := float(args.get("bot_frac", "0"))
	var human: bool = args.get("human", "0") == "1"
	var seed_base := int(args.get("env_seed", "1"))
	var cols := int(ceil(sqrt(n)))
	for i in n:
		var layout: Dictionary = layouts[i % layouts.size()]
		var ar := Arena.new()
		ar.name = "Arena%d" % i
		ar.position = Vector3((i % cols) * SPACING, 0, (i / cols) * SPACING)
		ar.rng.seed = seed_base * 1000 + i
		ar.episode_seconds = float(args.get("episode", str(layout.get("episode_seconds", 15.0))))
		ar.tagger_speed = float(args.get("tagger_speed", "5.0"))
		ar.runner_speed = float(args.get("runner_speed", "5.3"))
		match opponent:
			"bot": ar.drivers = ["", "bot"]
			"bots": ar.drivers = ["bot", "bot"]
			_: ar.drivers = ["", ""]
		# self-play with a share of arenas against the scripted bot (grounding +
		# a live "vs bot" metric). bot_frac=0.25 -> every 4th arena.
		if opponent == "self" and bot_frac > 0.0:
			var every := maxi(1, roundi(1.0 / bot_frac))
			if i % every == every - 1:
				ar.drivers = ["", "bot"]
		if human:
			ar.drivers[1] = "keyboard"
		add_child(ar)
		ar.setup(layout, visuals)
		ar.episode_ended.connect(_on_episode_ended)
		arenas.append(ar)
	if visuals:
		_setup_view()


static func load_layout(layout_name: String) -> Dictionary:
	var path := ProjectSettings.globalize_path("res://").path_join("../data/arenas/%s.json" % layout_name)
	var txt := FileAccess.get_file_as_string(path)
	assert(txt != "", "missing layout " + path)
	return JSON.parse_string(txt)


func _setup_input() -> void:
	var keys := {
		"tag_up": [KEY_W, KEY_UP], "tag_down": [KEY_S, KEY_DOWN],
		"tag_left": [KEY_A, KEY_LEFT], "tag_right": [KEY_D, KEY_RIGHT],
		"tag_jump": [KEY_SPACE],
		"tag_slide": [KEY_SHIFT, KEY_C],
	}
	for act in keys:
		if not InputMap.has_action(act):
			InputMap.add_action(act)
		for k in keys[act]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(act, ev)


func _setup_view() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.03, 0.03, 0.04)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.62, 0.7)
	e.ambient_light_energy = 0.6
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -35, 0)
	sun.light_energy = 1.2
	sun.shadow_enabled = true
	add_child(sun)
	_cam = Camera3D.new()
	_cam.fov = 55
	add_child(_cam)
	_cam_follow = args.get("cam", "follow") == "follow"
	_update_camera(1.0)   # place it now: Sync pauses the tree for the first second
	var cl := CanvasLayer.new()
	add_child(cl)
	_hud = Label.new()
	_hud.position = Vector2(16, 12)
	_hud.add_theme_font_size_override("font_size", 22)
	_hud.add_theme_color_override("font_color", Color(0.95, 0.93, 0.88))
	_hud.add_theme_color_override("font_outline_color", Color.BLACK)
	_hud.add_theme_constant_override("outline_size", 6)
	cl.add_child(_hud)


func _physics_process(delta: float) -> void:
	_sim_time += delta


## follow cam: frames both players, zooms out as they separate. V toggles overview.
func _update_camera(delta: float) -> void:
	if _cam == null:
		return
	var a := arenas[0]
	var target_pos: Vector3
	var look: Vector3
	if _cam_follow:
		var p0 := a.agents[0].global_position
		var p1 := a.agents[1].global_position
		var mid := (p0 + p1) * 0.5
		var sep := Vector2(p0.x - p1.x, p0.z - p1.z).length()
		var d := clampf(6.0 + sep * 0.75, 7.0, 22.0)
		target_pos = mid + Vector3(0, d * 0.95, d * 0.75)
		look = mid + Vector3(0, 0.8, 0)
	else:
		var hz := a.half_z
		target_pos = a.position + Vector3(0, 2.4 * hz, 1.05 * hz)
		look = a.position + Vector3(0, 0, 0.8)
	var k := minf(1.0, 3.0 * delta)
	_cam_look = _cam_look.lerp(look, k) if _cam_inited else look
	_cam.position = _cam.position.lerp(target_pos, k) if _cam_inited else target_pos
	_cam_inited = true
	_cam.look_at(_cam_look)


func _unhandled_input(ev: InputEvent) -> void:
	if ev is InputEventKey and ev.pressed and not ev.echo and ev.physical_keycode == KEY_V:
		_cam_follow = not _cam_follow


func _process(_delta: float) -> void:
	_update_camera(_delta)
	if args.has("record_dir") and _sim_time >= _next_cap and _sim_time <= float(args.get("record_seconds", "30")):
		# frames on a fixed sim-time grid (30 fps), independent of render speed
		_next_cap += 1.0 / 30.0
		var path: String = args["record_dir"].path_join("f_%05d.png" % _cap_n)
		get_viewport().get_texture().get_image().save_png(path)
		_cap_n += 1
	if args.has("record_quit") and _sim_time > float(args.get("record_seconds", "30")) + 0.2:
		get_tree().quit()
	if args.has("shot"):
		_shot_frames += 1
		if _shot_frames == int(args.get("shot_frame", "90")):
			get_viewport().get_texture().get_image().save_png(args["shot"])
			print("SHOT ", args["shot"])
			get_tree().quit()
	if _hud:
		var a := arenas[0]
		var who := "agent 0" if a.agents[0].role == TagAgent.Role.TAGGER else "agent 1"
		_hud.text = "TAG ARENA   red = tagger (%s)   blue = runner\ntime %.1f / %.0f s    tags %d    escapes %d" % [
			who, a.t, a.episode_seconds, a.tags, a.escapes]
		_hud.text += "\n[V] camera"
		if a.pending_reset:
			_hud.text += "\n\n" + a.last_result


func _on_episode_ended(arena: Arena, tagged: bool, seconds: float) -> void:
	stats.episodes += 1
	for i in 2:
		if arena.drivers[i] == "":
			var ag: TagAgent = arena.agents[i]
			var k := "pk_t_" if ag.role == TagAgent.Role.TAGGER else "pk_r_"
			stats[k + "secs"] += seconds
			stats[k + "jumps"] += ag.jumps
			stats[k + "climbs"] += ag.climbs
			stats[k + "slides"] += ag.slides
	if tagged:
		stats.tags += 1
		stats.tag_time_sum += seconds
	# policy vs bot arenas (agent 1 scripted): policy-perspective counters
	if arena.drivers[0] == "" and arena.drivers[1] == "bot":
		if arena.agents[0].role == TagAgent.Role.TAGGER:
			stats.b_tagger_eps += 1
			if tagged:
				stats.b_tagger_tags += 1
		else:
			stats.b_runner_eps += 1
			if not tagged:
				stats.b_runner_escapes += 1
	# from the perspective of agent 0 (the policy side in opponent=bot mode)
	if arena.agents[0].role == TagAgent.Role.TAGGER:
		stats.p_tagger_eps += 1
		if tagged:
			stats.p_tagger_tags += 1
	else:
		stats.p_runner_eps += 1
		if not tagged:
			stats.p_runner_escapes += 1
	if _stats_path != "" and stats.episodes % _flush_every == 0:
		write_stats()
	var qa := int(args.get("quit_after", "0"))
	if qa > 0 and stats.episodes >= qa:
		if _stats_path != "":
			write_stats()
		var row := stats.duplicate()
		row["tag_rate"] = float(stats.tags) / stats.episodes
		row["mean_tag_time"] = stats.tag_time_sum / maxf(1.0, stats.tags)
		print("FINAL_STATS ", JSON.stringify(row))
		get_tree().quit()


func write_stats() -> void:
	var f := FileAccess.open(_stats_path, FileAccess.READ_WRITE if FileAccess.file_exists(_stats_path) else FileAccess.WRITE)
	if f == null:
		return
	f.seek_end()
	var row := stats.duplicate()
	row["t_ms"] = Time.get_ticks_msec()
	f.store_line(JSON.stringify(row))
	f.close()
