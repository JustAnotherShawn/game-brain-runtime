extends RefCounted
## The fixture replays behind tests/parity_all.gd (and the exported build's --parity mode): parity.json (brain v1),
## profiles.json (personality, brain v2), rosters.json (the General and a team), starters.json (the starter
## interpreter) and sims.json (the match runner, replays and training logs), checked against the Python reference.
## Numbers compare with an absolute and relative tolerance of 1e-9, objects by key set and values, strings, option
## ids, booleans and nulls exactly.

const TOL := 1e-9
const FIXTURES := ["parity", "profiles", "rosters", "starters", "sims"]

var checks := 0
var fails := 0
var shown := 0

## Replays every fixture in `dir` (or only one) and returns {"lines": [PARITY lines], "failed": total failures}.
func run_all(dir: String, only: String = "") -> Dictionary:
	var lines := []
	var total_failed := 0
	for name in FIXTURES:
		if only != "" and name != only:
			continue
		checks = 0
		fails = 0
		shown = 0
		var path: String = dir.path_join(name + ".json")
		var d = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
		if not (d is Dictionary):
			check(false, "could not read " + path)
		else:
			call("run_" + name, d)
		var line := "PARITY %s: %d checked, %d failed" % [name, checks, fails]
		print(line)
		lines.append(line)
		total_failed += fails
	lines.append("PARITY ENGINE: Godot %s, runtime %s, %s" % [Engine.get_version_info()["string"], JacBrain.VERSION,
		"exported" if OS.has_feature("template") else "editor"])
	return {"lines": lines, "failed": total_failed}

## {"dir", "out", "only"} from command-line arguments: [FIXTURES_DIR] [--out FILE] [--only NAME] [--parity]. The
## folder defaults to tests/fixtures beside the project.
static func parse_args(args: PackedStringArray) -> Dictionary:
	var out := {"dir": "", "out": "", "only": ""}
	var i := 0
	while i < args.size():
		if args[i] in ["--out", "--only"] and i + 1 < args.size():
			out[args[i].substr(2)] = args[i + 1]
			i += 2
			continue
		if not args[i].begins_with("--"):
			out["dir"] = args[i]
		i += 1
	if out["dir"] == "":
		out["dir"] = ProjectSettings.globalize_path("res://").path_join("../tests/fixtures").simplify_path()
	return out

## Writes the PARITY lines to a file (for builds whose console output is not captured).
static func write_lines(path: String, lines: Array) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(lines) + "\n")
		f.close()

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		shown += 1
		if shown <= 25:
			print("FAIL ", what)

static func _num(v) -> bool:
	return v is float or v is int

## Deep comparison: numbers within TOL (absolute and relative), objects by key set, lists by length, the rest exact.
func close(a, b, path: String) -> void:
	if _num(a) and _num(b):
		var x := float(a)
		var y := float(b)
		check(absf(x - y) <= TOL * maxf(1.0, absf(y)), "%s: %s vs %s" % [path, String.num(x, 17), String.num(y, 17)])
		return
	if a is Dictionary and b is Dictionary:
		var ka: Array = a.keys().map(func(k): return str(k))
		var kb: Array = b.keys().map(func(k): return str(k))
		ka.sort()
		kb.sort()
		if ka != kb:
			check(false, "%s keys %s vs %s" % [path, str(ka), str(kb)])
			return
		for k in a:
			close(a[k], b[str(k)] if b.has(str(k)) else b[k], "%s.%s" % [path, str(k)])
		return
	if a is Array and b is Array:
		if a.size() != b.size():
			check(false, "%s length %d vs %d" % [path, a.size(), b.size()])
			return
		for i in a.size():
			close(a[i], b[i], "%s[%d]" % [path, i])
		return
	var same: bool = (a is String or a is StringName) and (b is String or b is StringName) and String(a) == String(b)
	if not same:
		same = typeof(a) == typeof(b) and a == b
	check(same, "%s: %s vs %s" % [path, str(a), str(b)])

# --- parity.json (brain v1) -----------------------------------------------------------------------------------

func _v1_case(model: Dictionary, c: Dictionary, name: String) -> void:
	var mem: JacMemory = null
	if c.get("memory") != null:
		mem = JacMemory.new(c["memory"])
	var b := JacBrain.new(model, c["style"], int(c["seed"]), mem)
	var steps: Array = c["steps"]
	var expect: Array = c["expect"]
	for i in steps.size():
		var st: Dictionary = steps[i]
		var allowed = st.get("allowed", null)
		close(b.score(st["x"], allowed), expect[i]["scores"], "%s step %d scores" % [name, i])
		var r = b.think(st["x"], float(st["t"]), allowed, bool(st.get("can_switch", true)))
		close(r, expect[i]["receipt"], "%s step %d receipt" % [name, i])
	var fs: Dictionary = c["final_state"]
	close(b.current, fs["current"], name + " final current")
	close(b._rng_s, fs["rng"], name + " final rng")
	if fs.has("story_len"):
		close(b.story.size(), fs["story_len"], name + " story length")
		if fs.get("last_text") != null:
			close(b.story.back()["text"], fs["last_text"], name + " last receipt")

func run_parity(d: Dictionary) -> void:
	var rb := JacRng.new(int(d["rng"]["seed"]))
	for v in d["rng"]["first"]:
		close(rb.next(), v, "rng sequence")
	var k := 0
	for c in d["cases"]:
		_v1_case(c.get("model", d["model"]), c, "case %d" % k)
		k += 1
	_v1_case(d["advantage_case"]["model"], d["advantage_case"], "advantage")
	# save and restore mid-match
	var c0: Dictionary = d["cases"][2]
	var b1 := JacBrain.new(d["model"], c0["style"], int(c0["seed"]))
	var b2: JacBrain = null
	var steps: Array = c0["steps"]
	for i in steps.size():
		if i == steps.size() / 2:
			b2 = JacBrain.new(d["model"], c0["style"], 1)
			b2.restore(JSON.parse_string(JSON.stringify(b1.state(), "", false, true)))
		var r1 = b1.think(steps[i]["x"], float(steps[i]["t"]))
		if b2 != null:
			var r2 = b2.think(steps[i]["x"], float(steps[i]["t"]))
			close(r2, r1, "restore step %d" % i)

# --- profiles.json (personality and brain v2) ------------------------------------------------------------------

const KEEP := ["t", "kind", "option", "from", "fallback", "retained", "why", "best_raw", "profile", "difficulty", "text"]

static func _slim_receipt(r):
	if r == null:
		return null
	var out := {}
	for k in KEEP:
		if r.has(k):
			out[k] = r[k]
	out["raw"] = r.get("raw", {})
	out["utility"] = r.get("utility", {})
	var alts := []
	for a in r.get("alternatives", []):
		alts.append(a["option"])
	out["alternatives"] = alts
	return out

func run_profiles(d: Dictionary) -> void:
	var decisions := 0
	var k := 0
	for c in d["cases"]:
		var name := "case %d %s %s" % [k, c["preset"], c["difficulty"]]
		var mem: JacMemory = JacMemory.new(c["memory"]) if c.get("memory") != null else null
		var b := JacBrain.new(d["model"], c["difficulty"], int(c["seed"]), mem, d["counters"], c["profile"], d["tags"],
			c.get("fallback"), true)
		close(b.style, c["style"], name + " style")
		var steps: Array = c["steps"]
		for i in steps.size():
			var st: Dictionary = steps[i]
			var r = b.think(st["x"], float(st["t"]), st.get("allowed"), bool(st.get("can_switch", true)))
			if r != null:
				decisions += 1
			close(_slim_receipt(r), c["expect"][i]["receipt"], "%s step %d receipt" % [name, i])
			close(b.last_check, c["expect"][i]["check"], "%s step %d check" % [name, i])
		close(b.current, c["final"]["current"], name + " final current")
		close(b._rng_s, c["final"]["rng"], name + " final rng")
		close(b.trace.size(), c["final"]["trace_len"], name + " trace length")
		k += 1
	check(decisions >= 60, "only %d decisions compared" % decisions)
	# personality checks reject bad profiles with the reference's sentences
	var bad := JacPersonality.preset("survivor")
	bad["traits"]["risk"] = 2
	bad["prefer"] = {"rush": 0.5, "nope": 0.2}
	bad["avoid"] = {"rush": 1.0}
	bad["memory_mode"] = "sometimes"
	bad["timing"] = {"commit": -1, "speed": 3}
	var probs := JacPersonality.check_profile(bad, d["model"]["options"])
	close(probs, ["trait risk must be a number from 0 to 1", "prefer names nope, which the model does not have",
		"rush is both preferred and avoided: keep it in one list", "memory_mode must be auto, on or off",
		"timing commit must be a number of seconds, 0 or more", "unknown timing speed: use rethink_every or commit"], "check_profile wording")

# --- rosters.json (the General over specialists) ---------------------------------------------------------------

static func _slim_step(out: Dictionary) -> Dictionary:
	var overdue := []
	for o in out["overdue"]:
		overdue.append(o["slot"])
	var grants := []
	for g in out["grants"]:
		grants.append([g["slot"], g["resource"], g["amount"]])
	var refused := []
	for r in out["refused"]:
		refused.append([r.get("slot"), r.get("resource"), r["reason"]])
	var decisions := []
	for dd in out["decisions"]:
		var r = dd["receipt"]
		var why = r.get("why") if r != null else null
		if why == null or why == "":
			why = dd["check"].get("why") if dd["check"] != null else null
		var dir = null
		var di = dd["directive"]
		if di is Dictionary and not di.is_empty():
			var dv = di.get("directive")
			dir = dv if dv != null and dv != "" else "expired:" + str(di["expired"])
		decisions.append({"slot": dd["slot"], "current": dd["current"], "forced": dd["forced"],
			"kind": r["kind"] if r != null else null, "why": why, "directive": dir,
			"adjust": r.get("adjust") if r != null else null, "utility": r.get("utility") if r != null else null})
	return {"t": out["t"], "skipped": out["skipped"], "overdue": overdue, "grants": grants, "refused": refused,
		"decisions": decisions}

func _team(d: Dictionary, roster: Dictionary) -> JacRoster:
	return JacRoster.new(roster, d["models"], d["profiles"])

func _run_team(d: Dictionary, team: JacRoster, from: int, label: String, save_at: int = -1) -> void:
	var steps: Array = d["steps"]
	for k in range(from, steps.size()):
		var st: Dictionary = steps[k]
		var out := team.step(float(st["t"]), st["obs"], st["requests"])
		close(_slim_step(out), d["expect"][k], "%s step %d" % [label, k])
		if k == save_at:
			close(team.state(), d["save"], "save")
			# a save survives JSON exactly
			close(JSON.parse_string(JSON.stringify(team.state(), "", false, true)), d["save"], "save through JSON")

func run_rosters(d: Dictionary) -> void:
	var team := _team(d, d["roster"])
	check(team.problems.is_empty(), "team problems: %s" % str(team.problems))
	_run_team(d, team, 0, "team", int(d["save_at"]))
	# resume from the reference's save in a fresh team
	var fresh := _team(d, d["roster"])
	close(fresh.restore(d["save"]), "", "restore")
	_run_team(d, fresh, 100, "resumed")
	# a save never enters a team with other slots, or one bound to other versions
	var other := _team(d, d["restore_refused"]["roster"])
	close(other.restore(d["save"]), d["restore_refused"]["problem"], "restore refused (other slots)")
	var bound := _team(d, d["roster"])
	bound.binding = {"slots": {"red-general": {"model": "v2"}}}
	check(bound.restore(d["save"]).contains("other versions"), "restore refused (other binding)")
	# reversed group order and reversed registration decide identically
	var grev: Dictionary = d["roster"].duplicate(true)
	var groups: Array = grev["groups"].duplicate()
	groups.reverse()
	grev["groups"] = groups
	_run_team(d, _team(d, grev), 0, "groups reversed")
	var rev: Dictionary = d["roster"].duplicate(true)
	var sl: Array = rev["slots"].duplicate()
	sl.reverse()
	rev["slots"] = sl
	_run_team(d, _team(d, rev), 0, "slots reversed")
	var n := 0
	for c in d["invalid"]:
		close(JacRoster.check_roster(c["roster"]), c["problems"], "invalid roster %d" % n)
		n += 1

# --- starters.json (the starter interpreter) -------------------------------------------------------------------

func run_starters(d: Dictionary) -> void:
	for g in d["games"]:
		var spec: Dictionary = g["spec"]
		close(JacStarter.check_starter(spec), [], "%s check" % spec["id"])
		for mt in g["matches"]:
			var m := JacStarter.new(spec, int(mt["seed"]))
			var at0 := "%s seed %d" % [spec["id"], int(mt["seed"])]
			var n := 0
			for tk in mt["ticks"]:
				var at := "%s tick %d" % [at0, n]
				var choices: Dictionary = tk["choices"]
				for key in tk["allowed"]:
					var parts: PackedStringArray = str(key).split(":")
					var i := int(parts[0])
					var a := int(parts[1])
					var taken := []
					for b in a:
						var bk := "%d:%d" % [i, b]
						if choices.has(bk):
							var o = choices[bk]
							var legal: bool = tk["allowed"].has(bk) and o in tk["allowed"][bk]
							if legal and spec["options"][o].get("exclusive", false):
								taken.append(o)
					close(m.allowed(i, a, taken), tk["allowed"][key], "%s allowed %s" % [at, key])
				for i in m.n:
					close(m.observe(i), tk["obs"][str(i)], "%s observe %d" % [at, i])
				m.step(choices)
				close(m.t, tk["t"], at + " time")
				close(m.side, tk["state"], at + " state")
				close(m.shared, tk["shared"], at + " shared")
				n += 1
			check(m.over, at0 + " is over")
			close(m.result(), mt["result"], at0 + " result")
			close(m.log, mt["log"], at0 + " log")
	# checks use the reference's wording
	var bad := {"format": "jac-game-starter/1", "sides": 3, "options": {"Go": {"effects": [{"var": "nope", "add": 1}]}},
		"observations": [{"feature": "x", "expr": {"rand": [0, 1]}}], "state": {"hp": {"init": 1}}}
	var probs := JacStarter.check_starter(bad)
	for want in ["option id \"Go\" must be", "observations must not draw random numbers", "var \"nope\" is not in state",
			"leader_var is required with more than two sides"]:
		var found := false
		for p in probs:
			if str(p).contains(want):
				found = true
		check(found, "starter check missing %s: %s" % [want, str(probs)])

# --- sims.json (the match runner) -------------------------------------------------------------------------------

func run_sims(d: Dictionary) -> void:
	var played := 0
	for g in d["games"]:
		for mt in g["matches"]:
			var seats := []
			for side in mt["seats"]:
				var row := []
				for a in side:
					var agent: Dictionary = a.duplicate()
					if agent["kind"] == "brain":
						agent["model"] = g["model"]
						agent["tags"] = g["tags"]
					row.append(agent)
				seats.append(row)
			var seed := int(mt["seed"])
			var rec := JacSim.play(g["spec"], seed, seats, {"record": true, "log_every": 2})
			close(rec, mt["record"], "%s seed %d" % [g["id"], seed])
			# the replay and the training record survive JSON exactly
			close(JSON.parse_string(JacReplay.to_json(rec)), mt["record"], "%s seed %d through JSON" % [g["id"], seed])
			close(JacMatchLog.unique_id(g["id"], seed, seats.reduce(func(acc, s): return acc + s.map(func(a): return JacSim.label(a)), [])),
				mt["record"]["training"]["match"], "%s seed %d match id" % [g["id"], seed])
			played += 1
	close(played, 28, "matches played")
