extends SceneTree
## Headless checks: obs shape/range, agents stay in bounds, episodes end.
## Run: tools/test.sh

var arena: Arena
var frames := 0
var failures: Array[String] = []
var episodes := 0
var obs_checked := 0
var _layout: Dictionary
const OBS_SIZE := 19 + 8 + 48


func _initialize() -> void:
	var main_script = load("res://scripts/main.gd")
	var layout: Dictionary = main_script.load_layout("parkour_v1")
	arena = Arena.new()
	arena.drivers = ["bot", "bot"]
	arena.episode_seconds = 20.0
	arena.rng.seed = 42
	arena.position = Vector3(60, 0, 0)  # offset: obs must be arena-local
	root.add_child.call_deferred(arena)
	_layout = layout


func _physics_process(_delta: float) -> bool:
	if not arena.is_inside_tree():
		return false
	if arena.agents.is_empty():
		arena.setup(_layout, false)
		arena.episode_ended.connect(func(_a, _t, _s): episodes += 1)
		return false
	frames += 1
	if frames % 6 == 0:
		for c in arena.controllers:
			var o: Array = c.get_obs()["obs"]
			if o.size() != OBS_SIZE:
				failures.append("obs size %d" % o.size())
			for i in o.size():
				var x: float = o[i]
				if is_nan(x) or is_inf(x) or absf(x) > 1.6:
					failures.append("obs[%d]=%s" % [i, x])
			obs_checked += 1
		for a in arena.agents:
			var p := a.position
			if absf(p.x) > arena.half_x or absf(p.z) > arena.half_z or p.y < -0.5:
				failures.append("out of bounds %s" % p)
	if frames >= 6000:
		if episodes < 5 or arena.tags < 2:
			failures.append("too few episodes/tags: %d/%d" % [episodes, arena.tags])
		if obs_checked < 1900:
			failures.append("obs checked %d" % obs_checked)
		if failures.is_empty():
			print("TEST OK  episodes=%d tags=%d obs_checked=%d" % [episodes, arena.tags, obs_checked])
		else:
			print("TEST FAIL ", failures.slice(0, 10))
		quit(0 if failures.is_empty() else 1)
	return false
