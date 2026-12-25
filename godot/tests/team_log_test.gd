extends SceneTree
## Team records: JacSim training records (actor per row, unique match id, pair tag) and JacMatchLog team rows, written
## to a JSONL file the reference trainer reads.
##     Godot_console --headless --path godot -s res://tests/team_log_test.gd -- <out.jsonl>

var fails := 0

func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		print("FAIL ", what)

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "user://team_log_test.jsonl"
	if FileAccess.file_exists(out):
		DirAccess.remove_absolute(out)
	var spec := JacStarter.load_builtin("sports")
	var sm := JacStarter.sample_model("sports")
	check(not spec.is_empty() and not sm.is_empty(), "sports starter and sample model ship with the add-on")
	var ids := {}
	var written := 0
	for seed in [1, 2, 3]:
		var bot := {"kind": "brain", "model": sm["model"], "tags": sm["tags"], "difficulty": "normal", "seed": 10 + seed,
			"profile": JacPersonality.preset("strategist")}
		var mate := bot.duplicate()
		mate["seed"] = 110 + seed
		var seats := [[bot, mate], [{"kind": "explorer", "seed": seed, "switch": 0.25, "every": 3},
			{"kind": "explorer", "seed": seed + 100, "switch": 0.25, "every": 3}]]
		var rec := JacSim.play(spec, seed, seats, {"log_every": 2, "pair": "sports-pair-%d" % seed})
		var tr: Dictionary = rec["training"]
		check(not ids.has(tr["match"]), "match id %s is unique" % tr["match"])
		ids[tr["match"]] = true
		check(tr["match"] == JacSim.default_match_id("sports", seed, seats), "default match id")
		check(tr["tags"]["pair"] == "sports-pair-%d" % seed, "pair tag")
		var actors := {}
		for s in tr["sides"]:
			for r in s["rows"]:
				check(r.has("actor"), "team rows carry their actor")
				actors[int(r.get("actor", -1))] = true
		check(actors.has(0) and actors.has(1), "both teammates logged rows")
		check(JacMatchLog.append_training(out, tr) == OK, "append training %d" % seed)
		written += 1
	# a one-agent game drops the actor; the same seats in swapped order make another id with the same pair
	var race := JacStarter.load_builtin("racing")
	var rm := JacStarter.sample_model("racing")
	var a := {"kind": "brain", "model": rm["model"], "tags": rm["tags"], "difficulty": "hard", "seed": 4, "profile": JacPersonality.preset("aggressor")}
	var b := {"kind": "random", "seed": 9}
	var r1 := JacSim.play(race, 5, [[a], [b]], {"log_every": 2})
	var r2 := JacSim.play(race, 5, [[b], [a]], {"log_every": 2})
	check(r1["training"]["match"] != r2["training"]["match"], "swapped seats get another match id")
	check(r1["training"]["tags"]["pair"] == r2["training"]["tags"]["pair"], "swapped seats share the pair tag")
	for s in r1["training"]["sides"]:
		for r in s["rows"]:
			check(not r.has("actor"), "one-agent rows have no actor")
	check(JacMatchLog.append_training(out, r1["training"]) == OK and JacMatchLog.append_training(out, r2["training"]) == OK, "append racing")
	written += 2
	# a side of fixed agents with different options: learn false and fixed_team, and the richer labels (fallback,
	# prefer, timing, memory_mode, explorer settings) give the Python reference's match id (computed with sim.py)
	var p := JacPersonality.preset("strategist")
	p["prefer"] = {"shoot": 0.3}
	p["timing"] = {"commit": 4.5}
	p["memory_mode"] = "off"
	var mixed := [[{"kind": "fixed", "option": "pass"}, {"kind": "fixed", "option": "shoot"}],
		[{"kind": "brain", "model": sm["model"], "tags": sm["tags"], "difficulty": "normal", "seed": 3, "profile": p, "fallback": "pass"},
		{"kind": "explorer", "seed": 4, "switch": 0.3, "every": 2}]]
	var rm2 := JacSim.play(spec, 9, mixed, {"log_every": 2})
	var s0: Dictionary = rm2["training"]["sides"][0]
	check(rm2["training"]["match"] == "sports-s9-1756617890", "match id %s matches the reference" % rm2["training"]["match"])
	check(s0.get("learn") == false and s0.get("fixed_team") == ["pass", "shoot"] and not s0.has("fixed"), "fixed_team side: %s" % str(s0))
	check(rm2["training"]["sides"][1]["rows"].size() == 90 and rm2["result"]["winner"] == 1, "mixed match plays as the reference")
	# a hand-written team record with JacMatchLog
	var log := JacMatchLog.new(JacMatchLog.unique_id("mygame", 77, ["b:normal:1:general", "r:2"]), ["red", "blue"])
	log.set_pair("mygame-s77")
	check(log.row("red", 0.0, "rush", {"army_share": 0.5}, 0) and log.row("red", 0.0, "turtle", {"army_share": 0.5}, 1), "team rows")
	check(log.row("blue", 0.0, "air", {"army_share": 0.5}), "plain row")
	check(log.rows["red"][1]["actor"] == 1 and not log.rows["blue"][0].has("actor"), "actor only when given")
	check(log.append_to(out, "red", 10.0) == OK, "append team log")
	written += 1
	check(JacMatchLog.append_training(out, {"sides": []}) == ERR_INVALID_PARAMETER, "a record without match id is refused")
	var lines := FileAccess.get_file_as_string(out).strip_edges().split("\n")
	check(lines.size() == written, "%d lines, want %d" % [lines.size(), written])
	for line in lines:
		check(JSON.parse_string(line) is Dictionary, "line parses")
	print("TEAMLOG godot: %d lines, %d failed" % [lines.size(), fails])
	quit(1 if fails > 0 else 0)
