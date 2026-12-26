extends SceneTree
## A team starter played by the developer's own tick-by-tick loop, written only against the public match API
## (acting, observe_agent, allowed, step) and the brains, must reproduce the reference match runner exactly: every
## agent's features (including mate_<option>), every choice, every receipt and the result of each sports match in
## tests/fixtures/sims.json, then 200 more seeds against JacSim.play.
##     Godot_console --headless --path godot -s res://tests/team_loop_test.gd -- <full path to tests/fixtures>
## Add --side-only to play the same loop with the side features alone (observe), which shows what the
## mate_<option> features change.

var side_only := false

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	side_only = "--side-only" in args
	var dir: String = args[0]
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("sims.json")))
	var total := {"matches": 0, "ticks": 0, "feature_mismatches": 0, "choice_mismatches": 0, "receipt_mismatches": 0,
		"result_mismatches": 0}
	for g in d["games"]:
		if int(g["spec"].get("agents_per_side", 1)) < 2:
			continue
		for mt in g["matches"]:
			var r := _play(g, mt)
			total["matches"] += 1
			for k in r:
				if total.has(k):
					total[k] += r[k]
			print("TEAMLOOP %s seed %d: %d ticks, first different choice at tick %s, features %d, choices %d, receipts %d, result %d" % [
				g["id"], int(mt["seed"]), r["ticks"], str(r["first_choice_tick"]), r["feature_mismatches"],
				r["choice_mismatches"], r["receipt_mismatches"], r["result_mismatches"]])
	# 200 more seeds with a random teammate beside each brain, against JacSim.play on the same seats (the count of
	# fizzled choices is printed: a fizzle would test the "accepted at its last turn, before any fizzle" clause)
	if not side_only:
		var spec := JacStarter.load_builtin("sports")
		var sample := JacStarter.sample_model("sports")
		var g2 := {"id": "sports", "spec": spec, "model": sample["model"], "tags": sample["tags"]}
		var fizz := 0
		var extra := {"feature_mismatches": 0, "choice_mismatches": 0, "receipt_mismatches": 0, "result_mismatches": 0}
		for sd in range(1, 201):
			var seats := [[{"kind": "brain", "difficulty": "hard", "seed": sd, "profile": JacPersonality.preset("aggressor")},
				{"kind": "random", "seed": sd + 1000}],
				[{"kind": "random", "seed": sd + 2000},
				{"kind": "brain", "difficulty": "normal", "seed": sd + 3000, "profile": JacPersonality.preset("survivor")}]]
			var sim_seats := []
			for side in seats:
				var row := []
				for a in side:
					var ag: Dictionary = a.duplicate()
					if ag["kind"] == "brain":
						ag["model"] = sample["model"]
						ag["tags"] = sample["tags"]
					row.append(ag)
				sim_seats.append(row)
			var ref := JacSim.play(spec, sd, sim_seats, {"record": true})
			for tk in ref["ticks"]:
				fizz += tk["fizzled"].size()
			var r := _play(g2, {"seed": sd, "seats": seats, "record": ref})
			for k in extra:
				extra[k] += r[k]
			total["ticks"] += r["ticks"]
		for k in extra:
			total[k] += extra[k]
		print("TEAMLOOP 200 seeds against JacSim.play: %d fizzled choices seen, mismatches %s" % [fizz, str(extra)])
	var bad: int = total["feature_mismatches"] + total["choice_mismatches"] + total["receipt_mismatches"] + total["result_mismatches"]
	print("TEAMLOOP %s: %d matches, %d ticks, %d mismatches" % ["side features only" if side_only else "observe_agent",
		total["matches"], total["ticks"], bad])
	quit(0 if bad == 0 else 1)

func _agent(g: Dictionary, a: Dictionary) -> Dictionary:
	match str(a["kind"]):
		"brain":
			return {"kind": "brain", "brain": JacBrain.create(g["model"], {"difficulty": a.get("difficulty", "normal"),
				"seed": int(a.get("seed", 1)), "profile": a.get("profile"), "tags": g["tags"], "fallback": a.get("fallback"),
				"trace": true})}
		"fixed":
			return {"kind": "fixed", "option": a["option"]}
		"random":
			return {"kind": "random", "rng": JacRng.new(int(a["seed"]))}
	return {"kind": "explorer", "rng": JacRng.new(int(a["seed"])), "switch": float(a.get("switch", 0.25)),
		"every": maxi(1, int(a.get("every", 1))), "held": null}

func _play(g: Dictionary, mt: Dictionary) -> Dictionary:
	var spec: Dictionary = g["spec"]
	var rec: Dictionary = mt["record"]
	var agents := []
	for side in mt["seats"]:
		var row := []
		for a in side:
			row.append(_agent(g, a))
		agents.append(row)
	var m := JacStarter.new(spec, int(mt["seed"]))
	var aps := m.agents_per_side
	var out := {"ticks": 0, "feature_mismatches": 0, "choice_mismatches": 0, "receipt_mismatches": 0,
		"result_mismatches": 0, "first_choice_tick": null}
	var receipts := []
	var n := 0
	while not m.over:
		var choices := {}
		for i in m.acting():
			var taken := []
			for k in aps:
				var key := "%d:%d" % [i, k]
				# the public API: this agent's features (mate_<option> from this tick's choices so far), its options
				var feats := m.observe(i, k) if side_only else m.observe_agent(i, k, choices)
				var allowed := m.allowed(i, k, taken)
				var exp_in: Dictionary = rec["ticks"][n]["inputs"].get(key, {}) if n < rec["ticks"].size() else {}
				if not _same(feats, exp_in.get("features")):
					out["feature_mismatches"] += 1
				var a: Dictionary = agents[i][k]
				var pick = null
				match str(a["kind"]):
					"brain":
						var b: JacBrain = a["brain"]
						var r = null
						if b.current == null:
							var o_rec := b.open(feats, m.t, allowed)
							r = null if o_rec.is_empty() else o_rec
						else:
							r = b.think(feats, m.t, allowed, true)
						if r != null:
							receipts.append({"tick": n, "seat": key, "receipt": r})
						pick = b.current if b.current in allowed else null
					"fixed":
						pick = a["option"] if a["option"] in allowed else null
					"random":
						pick = allowed[a["rng"].randi(allowed.size())] if not allowed.is_empty() else null
					_:
						if not allowed.is_empty():
							var keep: bool = a["held"] != null and a["held"] in allowed
							if not keep or (n % int(a["every"]) == 0 and a["rng"].randf() < float(a["switch"])):
								a["held"] = allowed[a["rng"].randi(allowed.size())]
							pick = a["held"]
				if pick != null:
					choices[key] = pick
					if spec["options"][pick].get("exclusive", false):
						taken.append(pick)
		var exp_ch: Dictionary = rec["ticks"][n]["choices"] if n < rec["ticks"].size() else {}
		if not _same(choices, exp_ch):
			out["choice_mismatches"] += 1
			if out["first_choice_tick"] == null:
				out["first_choice_tick"] = n
		m.step(choices)
		n += 1
	out["ticks"] = n
	if n != int(rec["ticks_played"]) or not _same(m.result(), rec["result"]):
		out["result_mismatches"] += 1
	var exp_rc: Array = rec["decisions"]
	for x in maxi(receipts.size(), exp_rc.size()):
		if x >= receipts.size() or x >= exp_rc.size() or receipts[x]["tick"] != int(exp_rc[x]["tick"]) \
				or receipts[x]["seat"] != exp_rc[x]["seat"] or not _same(receipts[x]["receipt"], exp_rc[x]["receipt"]):
			out["receipt_mismatches"] += 1
	return out

## Equal as JSON values (numbers within 1e-9, as the fixture replays compare).
func _same(a, b) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return absf(float(a) - float(b)) <= 1e-9 * maxf(1.0, absf(float(b)))
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size():
			return false
		for k in a:
			if not b.has(k) or not _same(a[k], b[k]):
				return false
		return true
	if a is Array and b is Array:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not _same(a[i], b[i]):
				return false
		return true
	return a == b
