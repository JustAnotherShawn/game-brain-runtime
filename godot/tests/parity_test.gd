extends SceneTree
## Replays tests/fixtures/parity.json through the Godot runtime and checks every score and decision against the
## Python reference.  Godot_console --headless --path godot -s res://tests/parity_test.gd -- <path to parity.json>

const TOL := 1e-9
var fails := 0
var checks := 0

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		if fails <= 25:
			print("FAIL ", what)

func run_case(model: Dictionary, c: Dictionary, name: String) -> void:
	var mem: JacMemory = null
	if c.get("memory") != null:
		mem = JacMemory.new(c["memory"])
	var b := JacBrain.new(model, c["style"], int(c["seed"]), mem)
	var steps: Array = c["steps"]
	var expect: Array = c["expect"]
	for i in steps.size():
		var st: Dictionary = steps[i]
		var allowed = st.get("allowed", null)
		var sc := b.score(st["x"], allowed)
		var want_sc: Dictionary = expect[i]["scores"]
		check(sc.size() == want_sc.size(), "%s step %d: %d scores, want %d" % [name, i, sc.size(), want_sc.size()])
		for id in want_sc:
			check(sc.has(id) and absf(float(sc[id]) - float(want_sc[id])) <= TOL,
				"%s step %d score %s: %s want %s" % [name, i, id, sc.get(id), want_sc[id]])
		var r = b.think(st["x"], float(st["t"]), allowed, bool(st.get("can_switch", true)))
		var want = expect[i]["receipt"]
		if want == null:
			check(r == null, "%s step %d: decided %s, want nothing" % [name, i, r])
		else:
			check(r != null, "%s step %d: no decision, want %s" % [name, i, want.get("text")])
			if r != null:
				check(r["option"] == want["option"] and r["kind"] == want["kind"] and r["text"] == want["text"],
					"%s step %d: %s / want %s" % [name, i, r["text"], want["text"]])
	var fs: Dictionary = c["final_state"]
	check(b.current == fs["current"] and b._rng_s == int(fs["rng"]), "%s final state %s %d, want %s %d" % [name, b.current, b._rng_s, fs["current"], int(fs["rng"])])
	if fs.has("story_len"):
		check(b.story.size() == int(fs["story_len"]), "%s story length %d, want %d" % [name, b.story.size(), int(fs["story_len"])])
		if fs["last_text"] != null:
			check(b.story.back()["text"] == fs["last_text"], "%s last receipt %s, want %s" % [name, b.story.back()["text"], fs["last_text"]])

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var path: String = args[0] if args.size() > 0 else "res://../tests/fixtures/parity.json"
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (d is Dictionary):
		print("FAIL could not read ", path)
		quit(1)
		return
	# random numbers
	var rb := JacBrain.new(d["model"], "normal", int(d["rng"]["seed"]))
	for v in d["rng"]["first"]:
		check(rb._next() == int(v), "rng sequence")
	var k := 0
	for c in d["cases"]:
		run_case(c.get("model", d["model"]), c, "case %d" % k)
		k += 1
	var ac: Dictionary = d["advantage_case"]
	run_case(ac["model"], ac, "advantage")
	# save and restore mid-match
	var c0: Dictionary = d["cases"][2]
	var b1 := JacBrain.new(d["model"], c0["style"], int(c0["seed"]))
	var b2: JacBrain = null
	var steps: Array = c0["steps"]
	for i in steps.size():
		if i == steps.size() / 2:
			b2 = JacBrain.new(d["model"], c0["style"], 1)
			b2.restore(JSON.parse_string(JSON.stringify(b1.state())))
		var r1 = b1.think(steps[i]["x"], float(steps[i]["t"]))
		if b2 != null:
			var r2 = b2.think(steps[i]["x"], float(steps[i]["t"]))
			check((r1 == null) == (r2 == null) and (r1 == null or r1["text"] == r2["text"]), "restore step %d" % i)
	print("PARITY godot: %d checks, %d failed" % [checks, fails])
	quit(1 if fails > 0 else 0)
