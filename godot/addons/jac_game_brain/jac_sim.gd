class_name JacSim
extends RefCounted
## Playing starter games with brains (the match runner), the same as python/jac_game_brain/sim.py: one match, its
## replay (jac-game-replay/1) and its training log record.
##
## Every seat's agent is a Dictionary:
##     {"kind": "brain", "model": {...}, "difficulty": "normal", "seed": 7, "profile": {...} or null, "tags": {...},
##      "fallback": "cruise"}
##     {"kind": "fixed", "option": "cruise"}
##     {"kind": "random", "seed": 3}
##     {"kind": "explorer", "seed": 5, "switch": 0.25, "every": 3}      (training data)
## seats[i][k] is agent k of side i. Each brain decides every tick from the starter's observations, and only options
## the game allows are sent. A match is reproducible from its seed and seats.
##
##     var rec := JacSim.play(spec, 3, [[bot], [{"kind": "random", "seed": 1}]], {"record": true, "log_every": 2})
##     JacReplay.save("user://race.replay.json", rec)
##     JacMatchLog.append_training("user://race.jsonl", rec["training"])

const REPLAY_FORMAT := "jac-game-replay/1"

## A portable label of everything that shapes this agent's play, used for default match ids: every runtime builds
## the same text (numbers as %.6f), so a revised personality, model or setting gets a different id.
static func label(a: Dictionary) -> String:
	match str(a.get("kind", "")):
		"brain":
			var fb = a.get("fallback")
			return "b:%s:%d:%s:%s:%s" % [str(a.get("difficulty", "normal")), int(a.get("seed", 1)),
				str(fb) if fb != null and str(fb) != "" else "-", profile_sig(a.get("profile")), model_sig(a["model"])]
		"fixed":
			return "f:" + str(a["option"])
		"random":
			return "r:%d" % int(a["seed"])
	return "e:%d:%.6f:%d" % [int(a["seed"]), float(a.get("switch", 0.25)), int(a.get("every", 1))]

static func _pairs(d) -> String:
	if not (d is Dictionary):
		return ""
	var keys: Array = d.keys()
	keys.sort()
	var parts := []
	for k in keys:
		parts.append("%s=%.6f" % [str(k), float(d[k])])
	return ",".join(parts)

## A personality's part of an agent label: id, traits, prefer, avoid, timing (keys sorted) and memory_mode.
static func profile_sig(p) -> String:
	if not (p is Dictionary) or p.is_empty():
		return "none"
	return "%s/%s/%s/%s/%s/%s" % [str(p.get("id", "")), _pairs(p.get("traits")), _pairs(p.get("prefer")),
		_pairs(p.get("avoid")), _pairs(p.get("timing")), str(p.get("memory_mode", "auto"))]

## A model's part of an agent label: options x features and the sum of every weight (option ids sorted).
static func model_sig(m: Dictionary) -> String:
	var total := 0.0
	var opts: Dictionary = m.get("options", {})
	var keys := opts.keys()
	keys.sort()
	for o in keys:
		for w in opts[o]:
			total += float(w)
	return "%dx%d:%.6f" % [opts.size(), Array(m.get("features", [])).size(), total]

static func team(i: int) -> String:
	return "seat%d" % i

## <game>-s<seed>-<slot_seed(seed, labels joined by "|")>: unique per game, seed and seats.
static func default_match_id(game_id: String, seed: int, seats: Array) -> String:
	var labels := []
	for s in seats:
		for a in s:
			labels.append(label(a))
	return "%s-s%d-%d" % [game_id, seed, JacRoster.slot_seed(seed, "|".join(labels))]

## Why these seats cannot play this specification, or "".
static func seats_problem(spec: Dictionary, seats: Array) -> String:
	var n_sides := int(spec.get("sides", 2))
	var aps := int(spec.get("agents_per_side", 1))
	if seats.size() != n_sides:
		return "the game has %d sides, but %d were given" % [n_sides, seats.size()]
	var opts: Dictionary = spec.get("options", {})
	for i in seats.size():
		if not (seats[i] is Array) or seats[i].size() != aps:
			return "side %d needs %d agents" % [i, aps]
		for k in aps:
			var a = seats[i][k]
			if not (a is Dictionary):
				return "seat %d:%d is not an agent" % [i, k]
			match str(a.get("kind", "")):
				"brain":
					if not (a.get("model") is Dictionary):
						return "seat %d:%d needs a model" % [i, k]
					for o in a["model"].get("options", {}):
						if not opts.has(o):
							return "seat %d:%d: the model's option %s is not an option of %s" % [i, k, o, spec.get("id", "")]
				"fixed":
					if not opts.has(a.get("option")):
						return "seat %d:%d: %s is not an option of %s" % [i, k, str(a.get("option")), spec.get("id", "")]
				"random", "explorer":
					if not (a.get("seed") is float or a.get("seed") is int):
						return "seat %d:%d needs a seed" % [i, k]
				_:
					return "seat %d:%d: kind must be brain, fixed, random or explorer" % [i, k]
	return ""

## Plays one match. opts: record (bool: ticks and decisions, the replay), log_every (int: a training row every n
## turns per seat, 0 for none), max_ticks, match_id, pair. Returns the record ({} with an error if it cannot play).
static func play(spec: Dictionary, seed: int, seats: Array, opts: Dictionary = {}) -> Dictionary:
	var record: bool = bool(opts.get("record", false))
	var log_every: int = int(opts.get("log_every", 0))
	var max_ticks: int = int(opts.get("max_ticks", 100000))
	var problems := JacStarter.check_starter(spec)
	var sp := seats_problem(spec, seats) if problems.is_empty() else "; ".join(problems)
	if sp != "":
		push_error("JacSim: " + sp)
		return {}
	var n_sides := int(spec.get("sides", 2))
	var aps := int(spec.get("agents_per_side", 1))
	var ids: Array = spec["options"].keys()
	ids.sort()
	var exclusive := []
	for o in ids:
		if spec["options"][o].get("exclusive", false):
			exclusive.append(o)
	var runners := []
	for i in seats.size():
		var row := []
		for k in seats[i].size():
			var a: Dictionary = seats[i][k]
			match str(a["kind"]):
				"brain":
					var b := JacBrain.new(a["model"], a.get("difficulty", "normal"), int(a.get("seed", 1)), null, null,
						a.get("profile"), a.get("tags"), a.get("fallback"), record)
					if not b.problems.is_empty():
						push_error("JacSim: seat %d:%d brain is unusable" % [i, k])
						return {}
					row.append(["brain", b])
				"fixed":
					row.append(["fixed", a["option"]])
				"random":
					row.append(["random", JacRng.new(int(a["seed"]))])
				_:
					row.append(["explorer", JacRng.new(int(a["seed"])), float(a.get("switch", 0.25)), maxi(1, int(a.get("every", 1))), null])
		runners.append(row)
	var m := JacStarter.new(spec, seed)
	var n_slots := n_sides * aps
	var ticks := []
	var decisions := []
	var rows := []
	var switches := []
	var reversals := []
	var usage := []
	var history := []
	var last := []
	var turns := []
	var fizzled := []
	for s in n_slots:
		rows.append([])
		switches.append(0)
		reversals.append(0)
		usage.append({})
		history.append([])
		last.append(null)
		turns.append(0)
		fizzled.append(0)
	var team_features: bool = bool(spec.get("team_features", false)) and aps > 1
	var n := 0
	while true:
		if n >= max_ticks:
			push_error("JacSim: the match passed %d ticks" % max_ticks)
			return {}
		var pending := []
		var acting := m.acting()
		var choices := {}
		var inputs := {}
		for i in acting:
			var side_feats := m.observe(i)
			var taken := []
			var now_roles := []
			for k in aps:
				now_roles.append(null)
			for k in aps:
				var allowed := m.allowed(i, k, taken)
				var slot: int = i * aps + k
				var feats := side_feats.duplicate()
				if team_features:
					for o in ids:
						var c := 0
						for j in aps:
							if j == k:
								continue
							var role = now_roles[j] if j < k else last[i * aps + j]
							if role == o:
								c += 1
						feats["mate_" + o] = float(c)
				var key := "%d:%d" % [i, k]
				if record:
					inputs[key] = {"features": feats.duplicate(), "allowed": allowed.duplicate()}
				var r: Array = runners[i][k]
				var pick = null
				match str(r[0]):
					"brain":
						var b: JacBrain = r[1]
						var now := m.t
						var rec = null
						if b.current == null:
							var o_rec := b.open(feats, now, allowed)
							rec = null if o_rec.is_empty() else o_rec
						else:
							rec = b.think(feats, now, allowed, true)
						if record and rec != null:
							var unscored := []
							for o in allowed:
								if not (o in b.ids):
									unscored.append(o)
							decisions.append({"tick": n, "t": now, "seat": key, "receipt": rec, "check": b.last_check,
								"features": feats.duplicate(), "allowed": allowed.duplicate(), "unscored": unscored})
						pick = b.current if b.current in allowed else null
					"fixed":
						pick = r[1] if r[1] in allowed else null
					"random":
						pick = allowed[r[1].randi(allowed.size())] if not allowed.is_empty() else null
					_:
						var rng: JacRng = r[1]
						if not allowed.is_empty():
							var keep: bool = r[4] != null and r[4] in allowed
							if not keep or (n % int(r[3]) == 0 and rng.randf() < float(r[2])):
								r[4] = allowed[rng.randi(allowed.size())]
							pick = r[4]
				if pick != null:
					var h: Array = history[slot]
					if h.is_empty() or h.back() != pick:
						if not h.is_empty():
							switches[slot] += 1
							if h.size() >= 2 and h[h.size() - 2] == pick:
								reversals[slot] += 1
						h.append(pick)
					usage[slot][pick] = int(usage[slot].get(pick, 0)) + 1
					now_roles[k] = pick
					if pick in exclusive:
						taken.append(pick)
					choices[key] = pick
				if log_every > 0 and turns[slot] % log_every == 0 and pick != null:
					var x := feats.duplicate()
					x["bias"] = 1.0
					pending.append([slot, key, {"t": m.t, "option": pick, "x": x, "actor": k}])
				turns[slot] += 1
			for k in aps:
				last[i * aps + k] = choices.get("%d:%d" % [i, k])
		var t_choice := m.t
		var log_before := m.log.size()
		var done := m.step(choices)
		var fizz := []
		for e in m.log.slice(log_before):
			if e.has("fizzled"):
				fizz.append(e["fizzled"])
		for p in pending:
			if not (p[1] in fizz):
				rows[p[0]].append(p[2])
		for f in fizz:
			var parts: PackedStringArray = str(f).split(":")
			fizzled[int(parts[0]) * aps + int(parts[1])] += 1
		if record:
			var ch := {}
			for i in n_sides:
				for k in aps:
					var key := "%d:%d" % [i, k]
					if choices.has(key):
						ch[key] = choices[key]
			var st := []
			for s in m.side:
				st.append(s.duplicate())
			ticks.append({"tick": n, "t": t_choice, "inputs": inputs, "choices": ch, "fizzled": fizz, "state": st,
				"shared": m.shared.duplicate()})
		n += 1
		if done:
			break
	var result := m.result()
	var agents := []
	for i in n_sides:
		for k in aps:
			var slot := i * aps + k
			var keys: Array = usage[slot].keys()
			keys.sort()
			var u := {}
			var total := 0
			for o in keys:
				u[o] = usage[slot][o]
				total += int(usage[slot][o])
			agents.append({"seat": "%d:%d" % [i, k], "switches": switches[slot], "reversals": reversals[slot],
				"usage": u, "ticks_with_choice": total, "fizzled": fizzled[slot]})
	var out := {"format": REPLAY_FORMAT, "game": {"id": spec["id"], "name": spec.get("name", "")}, "seed": seed,
		"sides": n_sides, "agents_per_side": aps, "ticks_played": n, "result": result, "agents": agents, "log": m.log}
	if record:
		out["ticks"] = ticks
		out["decisions"] = decisions
	if log_every > 0:
		var sides := []
		for i in n_sides:
			var team_rows := []
			var fixed := []
			for k in aps:
				if runners[i][k][0] == "fixed":
					fixed.append(runners[i][k][1])
				else:
					team_rows.append_array(rows[i * aps + k])
			team_rows.sort_custom(func(a, b): return a["t"] < b["t"] or (a["t"] == b["t"] and a["actor"] < b["actor"]))
			if aps == 1:
				var stripped := []
				for r in team_rows:
					var c: Dictionary = r.duplicate()
					c.erase("actor")
					stripped.append(c)
				team_rows = stripped
			var s := {"team": team(i), "rows": team_rows}
			if fixed.size() == aps:
				s["learn"] = false
				var distinct := {}
				for o in fixed:
					distinct[o] = true
				if distinct.size() == 1:
					s["fixed"] = fixed[0]
				else:
					var ft := fixed.duplicate()
					ft.sort()
					s["fixed_team"] = ft  # different fixed options: no single fixed plan to report
			sides.append(s)
		var mid = opts.get("match_id")
		var pair = opts.get("pair")
		out["training"] = {"match": mid if mid != null and str(mid) != "" else default_match_id(spec["id"], seed, seats),
			"winner": team(m.winner) if m.winner != null else null,
			"length": maxf(m.t, float(spec.get("tick", 1.0))), "sides": sides,
			"tags": {"pair": pair if pair != null and str(pair) != "" else "%s-s%d" % [spec["id"], seed]}}
	return out
