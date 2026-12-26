extends SceneTree
## The common performance protocol (perf/PROTOCOL.md) for the Godot runtime, through the add-on's public API only
## (JacBrain, JacPersonality, JacStarter, JacSim). Writes one JSON file. See README.md for how to run it.
##
##     godot --headless --path <repo>/godot -s <repo>/perf/godot/perf_godot.gd -- --out <file.json> [--load "<note>"]

const SAMPLE_PATH := "res://addons/jac_game_brain/starters/models/racing.json"
const PERSONALITY := "strategist"   # only for inference.look_personality_us
const BATCH := 10                   # calls per timed batch (Time.get_ticks_usec counts whole microseconds)

var model: Dictionary
var tags: Dictionary
var spec: Dictionary
var obs: Array = []                 # observations and allowed lists from one played Racing match, reused in order

func _initialize() -> void:
	var argv := OS.get_cmdline_user_args()
	var oi := argv.find("--out")
	var out_path: String = argv[oi + 1] if oi >= 0 and oi + 1 < argv.size() else "user://perf_godot.json"
	var li := argv.find("--load")
	var load_note: String = argv[li + 1] if li >= 0 and li + 1 < argv.size() else ""
	var r := {}
	r["engine"] = "Godot"
	r["engine_version"] = Engine.get_version_info()["string"]
	r["runtime_version"] = JacBrain.VERSION
	r["build"] = ("exported release build" if OS.has_feature("template_release") else
		("exported debug build" if OS.has_feature("template") else
		"editor binary (official Godot %s release download), run headless: no export templates are installed" % Engine.get_version_info()["string"]))
	var mem: Dictionary = OS.get_memory_info()
	r["hardware"] = {"cpu": OS.get_processor_name(), "logical_processors": OS.get_processor_count(),
		"ram_bytes": int(mem.get("physical", -1)), "os": "%s %s" % [OS.get_name(), OS.get_version()]}
	r["date"] = Time.get_datetime_string_from_system(true) + "Z"
	r["cpu_load_before_run"] = load_note
	r["clock"] = "Time.get_ticks_usec() (monotonic, whole microseconds); short calls are timed in batches of %d and each batch's mean per call is one sample" % BATCH
	r["brains"] = "plain brains (no personality), difficulty hard, on the Racing sample model; look_personality_us uses the %s preset" % PERSONALITY
	r["init"] = _init_m()
	r["model"] = {"features": Array(model["features"]).size(), "options": Dictionary(model["options"]).size(),
		"file": SAMPLE_PATH, "pace_s": float(model.get("pace", 0.0))}
	spec = JacStarter.load_builtin("racing")
	_collect_obs()
	r["preprocess"] = _preprocess()
	r["inference"] = _inference()
	r["memory"] = _memory()
	r["scheduling"] = _scheduling()
	r["full_game"] = _full_game()
	r["overload"] = _overload()
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f == null:
		print("PERF FAILED: cannot write ", out_path)
		quit(2)
		return
	f.store_string(JSON.stringify(r, "  ", false))
	f.close()
	print("PERF DONE look_us median %.3f -> %s" % [r["inference"]["look_us"]["median"], ProjectSettings.globalize_path(out_path)])
	quit(0)

# -- helpers ---------------------------------------------------------------------------------------------------

func _plain(m: Dictionary, seed: int) -> JacBrain:
	return JacBrain.create(m, {"difficulty": "hard", "seed": seed})

func _personal(m: Dictionary, seed: int) -> JacBrain:
	return JacBrain.create(m, {"difficulty": "hard", "seed": seed, "profile": JacPersonality.preset(PERSONALITY), "tags": tags})

static func _stats(xs: Array) -> Dictionary:
	var s := xs.duplicate()
	s.sort()
	var n := s.size()
	return {"median": float(s[n / 2]) if n % 2 == 1 else (float(s[n / 2 - 1]) + float(s[n / 2])) / 2.0,
		"p99": float(s[mini(n - 1, int(ceil(0.99 * n)) - 1)]), "samples": n}

## The protocol's rule: a call was a look when the brain's next look time moved or its plan changed.
static func _was_look(before_next: float, before_plan, b: JacBrain) -> bool:
	return b.next_think != before_next or b.current != before_plan

# -- 1. init ---------------------------------------------------------------------------------------------------

func _init_m() -> Dictionary:
	for w in 50:   # warm up the file and JSON paths
		JacBrain.load_model(SAMPLE_PATH)
	var loads := []
	for k in 600:
		var t0 := Time.get_ticks_usec()
		var m := JacBrain.load_model(SAMPLE_PATH)
		loads.append(Time.get_ticks_usec() - t0)
		model = m
	tags = JacStarter.sample_model("racing")["tags"]
	for w in 200:
		_plain(model, w)
	var news := []
	for k in 1000:
		var t0 := Time.get_ticks_usec()
		var b := _plain(model, k + 1)
		news.append(Time.get_ticks_usec() - t0)
	var thousand := []
	for rep in 5:
		var keep := []
		var t0 := Time.get_ticks_usec()
		for k in 1000:
			keep.append(_plain(model, k + 1))
		thousand.append((Time.get_ticks_usec() - t0) / 1000.0)
	var sl := _stats(loads)
	var sn := _stats(news)
	return {"model_load_us": sl["median"], "model_load_us_p99": sl["p99"], "model_loads": 600,
		"model_load_note": "JacBrain.load_model(file): read and parse the sample model's JSON file",
		"brain_new_us": sn["median"], "brain_new_us_p99": sn["p99"],
		"brains_1000_ms": _stats(thousand)["median"], "brains_1000_ms_runs": thousand}

# -- 2. preprocess ---------------------------------------------------------------------------------------------

func _seats() -> Array:
	var seats := []
	for s in 2:
		seats.append([{"kind": "brain", "model": model, "difficulty": "hard", "seed": 14 + s}])
	return seats

func _collect_obs() -> void:
	var rec := JacSim.play(spec, 7, _seats(), {"record": true})
	for tk in rec["ticks"]:
		for key in tk["inputs"]:
			obs.append(tk["inputs"][key])

func _preprocess() -> Dictionary:
	var m := JacStarter.new(spec, 7)
	for w in 2000:
		m.observe(0)
	var xs := []
	for k in 2000:
		var t0 := Time.get_ticks_usec()
		for j in BATCH:
			m.observe(0)
		xs.append(float(Time.get_ticks_usec() - t0) / BATCH)
	var st := _stats(xs)
	return {"observe_us": st["median"], "observe_us_p99": st["p99"], "calls": 2000 * BATCH,
		"how": "JacStarter.observe(0) on a Racing match at seed 7 (the call JacSim makes for each acting side)"}

# -- 3. inference ----------------------------------------------------------------------------------------------

func _looks(b: JacBrain) -> Dictionary:
	var now := 0.0
	b.open(obs[0]["features"], now, obs[0]["allowed"])
	var i := 0
	for w in 5000:   # warm up
		now = b.next_think
		var o: Dictionary = obs[i % obs.size()]
		b.think(o["features"], now, o["allowed"])
		i += 1
	var xs := []
	var not_looks := 0
	for k in 10000:
		var t0 := Time.get_ticks_usec()
		var before_next := 0.0
		var before_plan = null
		for j in BATCH:
			now = b.next_think   # the clock is at the brain's next look time, so every call looks
			before_next = b.next_think
			before_plan = b.current
			var o: Dictionary = obs[i % obs.size()]
			b.think(o["features"], now, o["allowed"])
			i += 1
		xs.append(float(Time.get_ticks_usec() - t0) / BATCH)
		if not _was_look(before_next, before_plan, b):   # checks the batch's last call
			not_looks += 1
	var st := _stats(xs)
	return {"median": st["median"], "p99": st["p99"], "calls": 10000 * BATCH, "batches_without_a_look": not_looks, "now": now}

func _inference() -> Dictionary:
	var b := _plain(model, 7)
	var lk := _looks(b)
	# waiting: the clock stays at the time of the last look, so every call returns at once
	var hold_now: float = lk["now"]
	for w in 5000:
		b.think(obs[0]["features"], hold_now, obs[0]["allowed"])
	var before_next := b.next_think
	var before_plan = b.current
	var waits := []
	for k in 10000:
		var t0 := Time.get_ticks_usec()
		for j in BATCH:
			b.think(obs[j]["features"], hold_now, obs[j]["allowed"])
		waits.append(float(Time.get_ticks_usec() - t0) / BATCH)
	var waited: bool = not _was_look(before_next, before_plan, b)
	var lp := _looks(_personal(model, 7))
	var sw := _stats(waits)
	return {"look_us": {"median": lk["median"], "p99": lk["p99"], "calls": lk["calls"]},
		"wait_us": {"median": sw["median"], "p99": sw["p99"], "calls": 10000 * BATCH},
		"look_personality_us": {"median": lp["median"], "p99": lp["p99"], "calls": lp["calls"], "profile": PERSONALITY},
		"how_look_forced": "before each call the clock is set to the brain's next look time (next_think); a call counts as a look when next_think moved or the plan changed (batches whose last call was not a look: plain %d, %s %d)" % [lk["batches_without_a_look"], PERSONALITY, lp["batches_without_a_look"]],
		"how_wait": "think called again at the time of the last look; next_think and the plan unchanged after 100,000 calls: %s" % str(waited),
		"features": "observations recorded from one Racing match (seed 7), used in turn"}

# -- 4. memory -------------------------------------------------------------------------------------------------

func _memory() -> Dictionary:
	var m0 := OS.get_static_memory_usage()
	var m := JacBrain.load_model(SAMPLE_PATH)
	var m1 := OS.get_static_memory_usage()
	var keep := []
	var b0 := OS.get_static_memory_usage()
	for k in 1000:
		var b := _plain(m, k + 1)
		b.open(obs[k % obs.size()]["features"], 0.0, obs[k % obs.size()]["allowed"])
		keep.append(b)
	var b1 := OS.get_static_memory_usage()
	var out := {"bytes_per_brain": float(b1 - b0) / 1000.0, "model_bytes": m1 - m0,
		"counter": "OS.get_static_memory_usage() (Godot's own allocator count; it counts only in builds with debug features, such as the editor binary); brains measured after their opening decision, all 1,000 kept alive"}
	keep.clear()
	return out

# -- 5. scheduling ---------------------------------------------------------------------------------------------

func _scaled(m: Dictionary, f: float) -> Dictionary:
	var c := m.duplicate(true)
	for o in c["options"]:
		var ws: Array = c["options"][o]
		for j in ws.size():
			ws[j] = float(ws[j]) * f
	return c

func _schedule(models: Array, counts: Array, staggered: bool) -> Dictionary:
	var brains := []
	var n := 0
	for mi in models.size():
		for k in counts[mi]:
			brains.append(_plain(models[mi], n + 1))
			n += 1
	var every := float(brains[0].style["rethink_every"])
	var start := []
	for k in n:
		start.append(every * float(k) / float(n) if staggered else 0.0)   # brain i of n: first call i/n of an interval in
	var looks := []
	looks.resize(n)
	looks.fill(0)
	var early := []   # looks moved earlier to the end of a commitment (the runtime's look-at-unlock rule)
	early.resize(n)
	early.fill(0)
	var last_look := []
	last_look.resize(n)
	last_look.fill(null)
	var dues := []
	dues.resize(n)
	var nexts := []
	nexts.resize(n)
	var plans := []
	plans.resize(n)
	var tick_ms := []
	var tick_looks := []
	var max_delay := 0.0
	for tick in 600:
		var now := float(tick) * 0.1
		# what each brain is due at is read before the timed part; the counting after it is not timed
		for k in n:
			var bk: JacBrain = brains[k]
			nexts[k] = bk.next_think
			plans[k] = bk.current
			dues[k] = bk.next_think if bk.current != null else start[k]
		var t0 := Time.get_ticks_usec()
		for k in n:
			if now + JacBrain.TIME_EPS < start[k]:
				continue   # its first call is later (staggered)
			var o: Dictionary = obs[(tick + k) % obs.size()]
			(brains[k] as JacBrain).think(o["features"], now, o["allowed"])
		tick_ms.append((Time.get_ticks_usec() - t0) / 1000.0)
		var count := 0
		for k in n:
			if now + JacBrain.TIME_EPS < start[k]:
				continue
			if _was_look(nexts[k], plans[k], brains[k]):
				count += 1
				looks[k] += 1
				max_delay = maxf(max_delay, now - float(dues[k]))
				if last_look[k] != null and float(dues[k]) < float(last_look[k]) + every - JacBrain.TIME_EPS:
					early[k] += 1
				last_look[k] = now
		tick_looks.append(count)
	var mean := 0.0
	for x in tick_ms:
		mean += x
	# a look runs in the first tick at or after it is due and the next is timed from there: the interval a 0.1 s tick
	# loop gets is the look interval rounded up to whole ticks; a staggered start costs one look
	var tick_interval := ceilf(every / 0.1 - 1e-9) * 0.1
	var floor_looks := int(floor(60.0 / tick_interval + 1e-9)) - (1 if staggered else 0)
	var lo: int = looks.min()
	var over := {}   # ticks slower than a 60 fps frame (16.7 ms), counted by how many looks they held
	for t in tick_ms.size():
		if tick_ms[t] > 16.7:
			var key := str(tick_looks[t])
			over[key] = int(over.get(key, 0)) + 1
	var fastest_busy := 1e9   # the fastest tick among the ticks with the most looks
	var busiest: int = tick_looks.max()
	for t in tick_ms.size():
		if tick_looks[t] == busiest:
			fastest_busy = minf(fastest_busy, tick_ms[t])
	return {"tick_mean_ms": mean / tick_ms.size(), "tick_max_ms": tick_ms.max(), "looks_busiest_tick": busiest,
		"max_delay_s": max_delay, "looks_min": lo, "looks_max": looks.max(), "fair": lo >= floor_looks,
		"fair_needs_at_least": floor_looks, "look_interval_in_ticks_s": tick_interval, "early_looks_per_agent_min": early.min(), "early_looks_per_agent_max": early.max(),
		"ticks_over_16_7_ms": tick_ms.filter(func(x): return x > 16.7).size(), "ticks_over_16_7_ms_by_looks_in_tick": over,
		"looks_in_slowest_tick": tick_looks[tick_ms.find(tick_ms.max())], "fastest_tick_with_busiest_looks_ms": fastest_busy,
		"agents": n, "ticks": 600, "look_interval_s": every}

func _scheduling() -> Dictionary:
	var three := [model, _scaled(model, 0.9), _scaled(model, 1.1)]
	_schedule([model], [200], false)   # warm up
	return {"one_model_synchronous": _schedule([model], [1000], false),
		"one_model_staggered": _schedule([model], [1000], true),
		"three_models_synchronous": _schedule(three, [334, 333, 333], false),
		"three_models_staggered": _schedule(three, [334, 333, 333], true),
		"how": "600 ticks of 0.1 s; every agent's think is called every tick with a recorded Racing observation (only the think calls are timed); staggered: brain i of n makes its first call i/n of one look interval after the start; a look = next_think moved or the plan changed; delay = tick time minus the time the look was due (next_think, or the first-call time); fair = no agent got fewer looks than floor(60 s / (look interval rounded up to whole 0.1 s ticks)), less one when staggered; the three models are the sample model and copies with every weight times 0.9 and 1.1"}

# -- 6. full game ----------------------------------------------------------------------------------------------

func _full_game() -> Dictionary:
	var seats := _seats()
	for w in 5:
		JacSim.play(spec, 7, seats, {})
	var ms := []
	var ticks := 0
	for k in 25:
		var t0 := Time.get_ticks_usec()
		var rec := JacSim.play(spec, 7, seats, {})
		ms.append((Time.get_ticks_usec() - t0) / 1000.0)
		ticks = int(rec["ticks_played"])
	var st := _stats(ms)
	return {"match_ms": st["median"], "match_ms_p99": st["p99"], "plays": 25, "ticks": ticks,
		"ticks_per_second": ticks / (st["median"] / 1000.0),
		"how": "JacSim.play(Racing, seed 7, both seats a plain hard brain on the sample model, seeds 14 and 15), no recording"}

# -- 7. overload -----------------------------------------------------------------------------------------------

func _overload_once() -> Dictionary:
	var brains := []
	for k in 10000:
		var b := _plain(model, k + 1)
		b.open(obs[k % obs.size()]["features"], 0.0, obs[k % obs.size()]["allowed"])
		brains.append(b)
	var now: float = brains[0].next_think   # every brain opened at 0 with the same interval: all due now
	var nexts := []
	var plans := []
	var all_due := true
	for b in brains:
		nexts.append((b as JacBrain).next_think)
		plans.append((b as JacBrain).current)
		if (b as JacBrain).next_think > now + JacBrain.TIME_EPS:
			all_due = false
	var t0 := Time.get_ticks_usec()
	for k in brains.size():
		var o: Dictionary = obs[k % obs.size()]
		(brains[k] as JacBrain).think(o["features"], now, o["allowed"])
	var tick := (Time.get_ticks_usec() - t0) / 1000.0
	var looked := 0
	for k in brains.size():
		if _was_look(nexts[k], plans[k], brains[k]):
			looked += 1
	return {"tick_ms": tick, "looked": looked, "all_due": all_due, "at_s": now}

func _overload() -> Dictionary:
	_overload_once()   # warm-up
	var ms := []
	var all_looked := true
	var all_due := true
	var at := 0.0
	for rep in 21:
		var o := _overload_once()
		ms.append(o["tick_ms"])
		all_looked = all_looked and int(o["looked"]) == 10000
		all_due = all_due and bool(o["all_due"])
		at = o["at_s"]
	var st := _stats(ms)
	return {"tick_ms": st["median"], "tick_ms_p99": st["p99"], "repetitions": 21, "tick_ms_all": ms,
		"all_looked": all_looked, "brains": 10000, "all_due_before": all_due, "at_s": at,
		"how": "each repetition builds 10,000 fresh plain brains, opens them all at 0, then times the one tick at their shared next look time"}
