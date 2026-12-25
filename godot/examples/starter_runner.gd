extends RefCounted
## Runner for jac_autoplay.gd that plays a starter game with JacSim: two explorers (training data), or a bot with a
## personality against an explorer (--bot PERSONALITY). Team starters log each agent's rows with its actor.
##
##     godot --headless --path godot -s res://addons/jac_game_brain/jac_autoplay.gd -- \
##         --runner res://examples/starter_runner.gd --starter racing --matches 400 --out user://racing.jsonl [--bot rival]

var spec: Dictionary
var sample: Dictionary
var bot := ""

func _init() -> void:
	var argv := OS.get_cmdline_user_args()
	var starter := "racing"
	var i := argv.find("--starter")
	if i >= 0 and i + 1 < argv.size():
		starter = argv[i + 1]
	i = argv.find("--bot")
	if i >= 0 and i + 1 < argv.size():
		bot = argv[i + 1]
	spec = JacStarter.load_builtin(starter)
	sample = JacStarter.sample_model(starter)

func teams(_index: int) -> Array:
	var out := []
	for s in int(spec.get("sides", 2)):
		out.append(JacSim.team(s))
	return out

func play_match(log: JacMatchLog, index: int, seed: int, _tree: SceneTree) -> Dictionary:
	var aps := int(spec.get("agents_per_side", 1))
	var seats := []
	for s in int(spec.get("sides", 2)):
		var side := []
		for k in aps:
			if bot != "" and s == index % int(spec.get("sides", 2)) and not sample.is_empty():
				side.append({"kind": "brain", "model": sample["model"], "tags": sample["tags"], "difficulty": "hard",
					"seed": seed + 31 * k + 7, "profile": JacPersonality.preset(bot)})
			else:
				side.append({"kind": "explorer", "seed": seed + 1000 * s + 31 * k, "switch": 0.25, "every": 3})
		seats.append(side)
	var rec := JacSim.play(spec, seed, seats, {"log_every": 2})
	if rec.is_empty():
		return {}
	for side in rec["training"]["sides"]:
		var is_bot: bool = bot != "" and side["team"] == JacSim.team(index % int(spec.get("sides", 2)))
		log.set_tags(side["team"], {"player": bot if is_bot else "explorer"})
		for r in side["rows"]:
			log.row(side["team"], float(r["t"]), r["option"], r["x"], int(r.get("actor", -1)))
	log.match_tags["pair"] = rec["training"]["tags"]["pair"]
	var w = rec["result"]["winner"]
	return {"winner": JacSim.team(int(w)) if w != null else null, "length": float(rec["training"]["length"])}
