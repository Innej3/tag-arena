extends SceneTree
## Scripted mechanic checks on parkour_v1: climb, deck mantle, ramp, slide
## under a bar (and blocked without sliding), ice grip.

var arena: Arena
var _layout: Dictionary
var results: Array[String] = []
var failures := 0

# name, start (local), move dir (x,z), jump, slide_after_s (or -1), seconds, check
var scenarios := [
	["climb_wall", Vector3(-3.5, 0.05, -6.8), Vector2(0, -1), true, -1.0, 2.0, "max_y>1.9"],
	["climb_deck", Vector3(0, 0.05, -4.5), Vector2(0, 1), true, -1.0, 2.0, "end_y>1.9"],
	["ramp_up", Vector3(0, 0.05, 9.5), Vector2(0, -1), false, -1.0, 2.2, "end_y>1.9"],
	["slide_bar", Vector3(-8.75, 0.05, -0.5), Vector2(0, -1), false, 0.45, 1.6, "end_z<-5.2"],
	["bar_blocks", Vector3(-8.75, 0.05, -0.5), Vector2(0, -1), false, -1.0, 1.6, "end_z>-4.4"],
	["pillar_noclimb", Vector3(-8.5, 0.05, -6.0), Vector2(0, -1), true, -1.0, 2.0, "max_y<1.6"],
	["ice_grip", Vector3(-3.0, 0.05, -11.0), Vector2(1, 0), false, -1.0, 0.25, "speed<2.0"],
	["run_open", Vector3(-3.0, 0.05, -6.2), Vector2(1, 0), false, -1.0, 1.6, "end_x>4.6"],
	["slide_open_slower", Vector3(-3.0, 0.05, -6.2), Vector2(1, 0), false, 0.4, 1.6, "end_x<4.3"],
	["hop_open_slower", Vector3(-3.0, 0.05, -6.2), Vector2(1, 0), true, -1.0, 1.6, "end_x<3.9"],
	["floor_grip", Vector3(-3.0, 0.05, -6.0), Vector2(1, 0), false, -1.0, 0.25, "speed>4.5"],
]
var idx := -1
var t := 0.0
var max_y := 0.0
var slid := false


func _initialize() -> void:
	var main_script = load("res://scripts/main.gd")
	_layout = main_script.load_layout("parkour_v1")
	arena = Arena.new()
	arena.drivers = ["test", "test"]
	arena.episode_seconds = 1e9
	root.add_child.call_deferred(arena)


func _start(i: int) -> void:
	idx = i
	t = 0.0
	max_y = 0.0
	slid = false
	var sc: Array = scenarios[i]
	arena.agents[0].reset_to(arena.to_global(sc[1]))
	arena.agents[1].reset_to(arena.to_global(Vector3(12, 0.05, 12)))


func _physics_process(delta: float) -> bool:
	if not arena.is_inside_tree():
		return false
	if arena.agents.is_empty():
		arena.setup(_layout, false)
		_start(0)
		return false
	var sc: Array = scenarios[idx]
	var a := arena.agents[0]
	t += delta
	a.move_input = sc[2]
	a.jump_input = sc[3]
	a.slide_input = sc[4] >= 0.0 and t >= sc[4]
	max_y = maxf(max_y, a.position.y)
	if t >= sc[5]:
		var hv := Vector2(a.velocity.x, a.velocity.z).length()
		var vals := {"max_y": max_y, "end_y": a.position.y, "end_z": a.position.z, "end_x": a.position.x, "speed": hv}
		var cond: String = sc[6]
		var key := cond.split("<")[0].split(">")[0]
		var thr := float(cond.substr(key.length() + 1))
		var v: float = vals[key]
		var ok := v < thr if cond.find("<") > 0 else v > thr
		if not ok:
			failures += 1
		print("%s %-15s %s  (%s=%.2f, pos=%s, climbs=%d slides=%d)" % [
			"PASS" if ok else "FAIL", sc[0], cond, key, v, a.position, a.climbs, a.slides])
		if idx + 1 < scenarios.size():
			_start(idx + 1)
		else:
			print("MECHANICS %s" % ("OK" if failures == 0 else "FAILED %d" % failures))
			quit(0 if failures == 0 else 1)
	return false
