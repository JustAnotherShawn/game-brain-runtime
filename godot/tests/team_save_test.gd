extends SceneTree
## Team saves: a binding with whole-number versions survives a JSON round trip, and a save with a
## damaged slot record is refused before anything changes.
##     Godot_console --headless --path godot -s res://tests/team_save_test.gd -- <full path to tests/fixtures>

var fails := 0

func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL " + what)

func _init() -> void:
	var dir: String = OS.get_cmdline_user_args()[0]
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("rosters.json")))
	var team := JacRoster.new(d["roster"], d["models"], d["profiles"])
	team.binding = {"slots": {"a": {"model": "m", "version": 1}}}
	var save: Dictionary = team.state()
	var back = JSON.parse_string(JSON.stringify(save))
	var team2 := JacRoster.new(d["roster"], d["models"], d["profiles"])
	team2.binding = {"slots": {"a": {"model": "m", "version": 1}}}
	check(team2.restore_problem(back) == "", "a JSON round trip of an integer version is accepted: " + team2.restore_problem(back))
	# a different version is still refused
	team2.binding = {"slots": {"a": {"model": "m", "version": 2}}}
	check(team2.restore_problem(back) != "", "another version is refused")
	# a save missing one slot's brain is refused and changes nothing
	var team3 := JacRoster.new(d["roster"], d["models"], d["profiles"])
	team3.binding = {"slots": {"a": {"model": "m", "version": 1}}}
	var before := JSON.stringify(team3.state())
	var broken: Dictionary = back.duplicate(true)
	var sid: String = broken["slots"].keys()[broken["slots"].size() - 1]
	broken["slots"][sid].erase("brain")
	broken["t"] = 1.5
	var why := team3.restore(broken)
	check(why != "", "a save without a slot's brain is refused")
	check(JSON.stringify(team3.state()) == before, "the refused save changed nothing")
	# every malformed field is refused before anything changes
	var bads := {
		"null next": func(x): x["slots"][sid]["next"] = null,
		"text due_since": func(x): x["slots"][sid]["due_since"] = "now",
		"text rng": func(x): x["slots"][sid]["brain"]["rng"] = "x",
		"fractional rng": func(x): x["slots"][sid]["brain"]["rng"] = 0.5,
		"text next_think": func(x): x["slots"][sid]["brain"]["next_think"] = "soon",
		"story not a list": func(x): x["slots"][sid]["brain"]["story"] = 3,
		"story entry": func(x): x["slots"][sid]["brain"]["story"] = [1],
		"number current": func(x): x["slots"][sid]["brain"]["current"] = 4,
		"memory list": func(x): x["slots"][sid]["memory"] = [],
		"memory trait": func(x): x["slots"][sid]["memory"] = {"matches": 1, "traits": {"rush": "a lot"}},
		"text budget": func(x): x["budget"] = "4",
		"zero budget": func(x): x["budget"] = 0,
		"half budget": func(x): x["budget"] = 0.5,
		"text t": func(x): x["t"] = "late",
		"negative rng": func(x): x["slots"][sid]["brain"]["rng"] = -5,
		"current not in model": func(x): x["slots"][sid]["brain"]["current"] = "teleport",
	}
	for name in bads:
		var team4 := JacRoster.new(d["roster"], d["models"], d["profiles"])
		var was := JSON.stringify(team4.state())
		var bad: Dictionary = back.duplicate(true)
		bad["t"] = 2.5
		bads[name].call(bad)
		check(team4.restore_problem(bad) != "", name + " is refused")
		team4.restore(bad)
		check(JSON.stringify(team4.state()) == was, name + " changed nothing")
	# a good save with a memory and a due slot still restores
	var good: Dictionary = back.duplicate(true)
	good["slots"][sid]["memory"] = {"matches": 2, "traits": {"rush": 0.5}}
	good["slots"][sid]["due_since"] = 1.0
	var team5 := JacRoster.new(d["roster"], d["models"], d["profiles"])
	check(team5.restore(good) == "", "a good save with memory restores: " + team5.restore_problem(good))
	print("TEAM_SAVE %s" % ("0 failed" if fails == 0 else "%d failed" % fails))
	quit(0 if fails == 0 else 1)
