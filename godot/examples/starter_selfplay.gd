extends SceneTree
## Self-play for a starter game: a bot (the starter's sample model with a personality preset) against an explorer,
## seats swapped every other match (both matches of a pair share a seed and a pair tag). Writes every match's
## training record to a JSONL log (the format the Games screen of Just Another Classifier trains from) and the
## first match's replay (jac-game-replay/1).
##
##     godot --headless --path godot -s res://examples/starter_selfplay.gd -- --starter racing --matches 20 \
##         --personality aggressor --difficulty hard --out user://selfplay_racing.jsonl \
##         --replay user://selfplay_racing.replay.json
##
## Team starters (sports) give each side one agent per seat; the explorer side is all explorers.

func _initialize() -> void:
	var a := _args(OS.get_cmdline_user_args())
	var starter: String = a.get("starter", "racing")
	var matches := int(a.get("matches", "20"))
	var personality: String = a.get("personality", "aggressor")
	var difficulty: String = a.get("difficulty", "hard")
	var out: String = a.get("out", "user://selfplay_%s.jsonl" % starter)
	var replay_path: String = a.get("replay", "user://selfplay_%s.replay.json" % starter)
	var spec := JacStarter.load_builtin(starter)
	var sample := JacStarter.sample_model(starter)
	if spec.is_empty() or sample.is_empty() or matches <= 0 or not (personality in JacPersonality.PRESET_IDS):
		print("SELFPLAY FAILED: check --starter, --matches and --personality")
		quit(1)
		return
	if int(spec.get("sides", 2)) != 2:
		print("SELFPLAY FAILED: this example plays two-sided starters")
		quit(1)
		return
	if FileAccess.file_exists(out):
		DirAccess.remove_absolute(out)
	var aps := int(spec.get("agents_per_side", 1))
	var bot_wins := 0
	var draws := 0
	var rows := 0
	for m in matches:
		var seed := 1000 + m / 2
		var bot_side := []
		var ex_side := []
		for k in aps:
			bot_side.append({"kind": "brain", "model": sample["model"], "tags": sample["tags"], "difficulty": difficulty,
				"seed": seed * 10 + k, "profile": JacPersonality.preset(personality)})
			ex_side.append({"kind": "explorer", "seed": seed * 10 + 5 + k, "switch": 0.25, "every": 3})
		var bot_seat := m % 2
		var seats := [bot_side, ex_side] if bot_seat == 0 else [ex_side, bot_side]
		var rec := JacSim.play(spec, seed, seats, {"record": m == 0, "log_every": 2, "pair": "%s-s%d" % [starter, seed]})
		if rec.is_empty():
			print("SELFPLAY FAILED: match %d could not be played" % m)
			quit(1)
			return
		var tr: Dictionary = rec["training"]
		# label the sides for the balance report: which one is the bot
		for s in tr["sides"]:
			s["tags"] = {"player": personality if s["team"] == "seat%d" % bot_seat else "explorer"}
			rows += s["rows"].size()
		if JacMatchLog.append_training(out, tr) != OK:
			print("SELFPLAY FAILED: could not write ", out)
			quit(1)
			return
		if m == 0 and JacReplay.save(replay_path, rec) != OK:
			print("SELFPLAY FAILED: could not write ", replay_path)
			quit(1)
			return
		var w = rec["result"]["winner"]
		if w == null:
			draws += 1
		elif int(w) == bot_seat:
			bot_wins += 1
	print("SELFPLAY DONE %d %s matches, %s (%s) won %d, drew %d; %d training rows -> %s; replay -> %s" % [matches, starter,
		personality, difficulty, bot_wins, draws, rows, ProjectSettings.globalize_path(out), ProjectSettings.globalize_path(replay_path)])
	quit(0)

static func _args(argv: PackedStringArray) -> Dictionary:
	var out := {}
	var i := 0
	while i < argv.size():
		if argv[i].begins_with("--") and i + 1 < argv.size():
			out[argv[i].substr(2)] = argv[i + 1]
			i += 2
		else:
			i += 1
	return out
