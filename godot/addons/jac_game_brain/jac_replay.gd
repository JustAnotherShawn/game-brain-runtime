class_name JacReplay
extends RefCounted
## Replays (format jac-game-replay/1): the record JacSim.play returns with {"record": true}. A replay holds the game,
## seed, seats' counts, every tick (inputs, choices, fizzles, state) and every decision with its receipt, so a match
## can be shown again, checked against another runtime, or opened in Just Another Classifier.
##
##     var rec := JacSim.play(spec, seed, seats, {"record": true, "log_every": 2})
##     JacReplay.save("user://replays/race-%d.json" % seed, rec)
##     var back := JacReplay.load_file("user://replays/race-%d.json" % seed)

const FORMAT := "jac-game-replay/1"

## Numbers are written so they parse back to the same double (17 significant digits where needed).
static func to_json(rec: Dictionary) -> String:
	return JSON.stringify(rec, "", false, true)

## Problems that make a record unusable as a replay, as sentences; empty when it is fine.
static func check(rec) -> Array:
	var out := []
	if not (rec is Dictionary):
		return ["the replay is not an object"]
	if rec.get("format") != FORMAT:
		out.append("format is not " + FORMAT)
	if not (rec.get("game") is Dictionary) or not (rec["game"].get("id") is String):
		out.append("game must name its id")
	for k in ["seed", "sides", "ticks_played"]:
		if not (rec.get(k) is int or rec.get(k) is float):
			out.append("%s must be a number" % k)
	if not (rec.get("result") is Dictionary):
		out.append("result must be an object")
	if rec.has("ticks") and not (rec["ticks"] is Array):
		out.append("ticks must be a list")
	if rec.has("decisions") and not (rec["decisions"] is Array):
		out.append("decisions must be a list")
	return out

## Writes the replay as one JSON document (directories are created). Returns OK, ERR_INVALID_DATA for a record that
## is not a replay, or the file error.
static func save(path: String, rec: Dictionary) -> Error:
	var problems := check(rec)
	if not problems.is_empty():
		push_error("JacReplay: " + "; ".join(problems))
		return ERR_INVALID_DATA
	var dir := path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(to_json(rec))
	f.close()
	return OK

## Reads a replay; {} (with an error) when the file is missing or not a replay.
static func load_file(path: String) -> Dictionary:
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (d is Dictionary) or not check(d).is_empty():
		push_error("JacReplay: %s is not a %s file" % [path, FORMAT])
		return {}
	return d

# --- recording a match played live (a scene with a player) -------------------------------------------------------

## A new replay for `game` (a JacStarter match) that a scene plays tick by tick. Add each tick with add_tick,
## each brain receipt with add_decision, then finish() it and save() it.
static func begin(game: JacStarter, seed: int) -> Dictionary:
	return {"format": FORMAT, "game": {"id": game.spec.get("id", ""), "name": game.spec.get("name", "")}, "seed": seed,
		"sides": game.n, "agents_per_side": game.agents_per_side, "ticks_played": 0, "result": {}, "agents": [],
		"log": [], "ticks": [], "decisions": []}

## Records one tick after game.step(choices): inputs {"i:k": {"features", "allowed"}}, choices {"i:k": option},
## t_choice (the match time when the choices were made) and log_before (game.log.size() before the step).
static func add_tick(rec: Dictionary, game: JacStarter, t_choice: float, inputs: Dictionary, choices: Dictionary, log_before: int) -> void:
	var fizz := []
	for e in game.log.slice(log_before):
		if e.has("fizzled"):
			fizz.append(e["fizzled"])
	var st := []
	for sd in game.side:
		st.append(sd.duplicate())
	rec["ticks"].append({"tick": rec["ticks"].size(), "t": t_choice, "inputs": inputs.duplicate(true),
		"choices": choices.duplicate(), "fizzled": fizz, "state": st, "shared": game.shared.duplicate()})

## Records a brain's receipt for seat "i:k" (call it when think() or open() returns one).
static func add_decision(rec: Dictionary, seat: String, brain: JacBrain, receipt: Dictionary, features: Dictionary, allowed: Array) -> void:
	var unscored := []
	for o in allowed:
		if not (o in brain.ids):
			unscored.append(o)
	rec["decisions"].append({"tick": rec["ticks"].size(), "t": receipt.get("t", 0.0), "seat": seat, "receipt": receipt,
		"check": brain.last_check, "features": features.duplicate(), "allowed": allowed.duplicate(), "unscored": unscored})

## Fills in the result, log and per-seat counts once the match is over.
static func finish(rec: Dictionary, game: JacStarter) -> Dictionary:
	rec["ticks_played"] = rec["ticks"].size()
	rec["result"] = game.result()
	rec["log"] = game.log.duplicate(true)
	var agents := []
	for i in game.n:
		for k in game.agents_per_side:
			var key := "%d:%d" % [i, k]
			var usage := {}
			var hist := []
			var switches := 0
			var reversals := 0
			for tk in rec["ticks"]:
				var o = tk["choices"].get(key)
				if o == null:
					continue
				usage[o] = int(usage.get(o, 0)) + 1
				if hist.is_empty() or hist.back() != o:
					if not hist.is_empty():
						switches += 1
						if hist.size() >= 2 and hist[hist.size() - 2] == o:
							reversals += 1
					hist.append(o)
			var keys := usage.keys()
			keys.sort()
			var u := {}
			var total := 0
			for o in keys:
				u[o] = usage[o]
				total += int(usage[o])
			var fz := 0
			for e in game.log:
				if e.get("fizzled") == key:
					fz += 1
			agents.append({"seat": key, "switches": switches, "reversals": reversals, "usage": u,
				"ticks_with_choice": total, "fizzled": fz})
	rec["agents"] = agents
	return rec

## One line per decision, for a log panel or a debug print: "t=12 0:0 changes to Push (...)".
static func story(rec: Dictionary) -> Array:
	var out := []
	for d in rec.get("decisions", []):
		var r: Dictionary = d.get("receipt", {})
		out.append("t=%s %s %s" % [str(d.get("t")), str(d.get("seat")), str(r.get("text", ""))])
	return out
