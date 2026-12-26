extends SceneTree
## A team starter (sports: two agents a side) played by your own tick-by-tick loop: each agent sees its own
## features from observe_agent (the side's features plus mate_<option>, how many teammates hold each option), is
## offered allowed(i, k, taken) and its brain picks. The loop then checks it played exactly the match JacSim.play
## (the app's match runner) gives for the same seats and seed.
##
##     godot --headless --path godot -s res://examples/starter_team_loop.gd -- --seed 4
##
## The mate_<option> rule: a teammate that acts earlier in the tick (lower agent index) counts with the choice it
## made this tick; one that acts later counts with the option the game accepted at its last turn (before any fizzle).

func _initialize() -> void:
	var argv := OS.get_cmdline_user_args()
	var si := argv.find("--seed")
	var seed := int(argv[si + 1]) if si >= 0 and si + 1 < argv.size() else 4
	var spec := JacStarter.load_builtin("sports")
	var sample := JacStarter.sample_model("sports")
	var people := [["aggressor", "aggressor"], ["survivor", "strategist"]]
	var game := JacStarter.new(spec, seed)
	var brains := []
	var seats := []
	for i in 2:
		var row := []
		var srow := []
		for k in game.agents_per_side:
			var opts := {"difficulty": "hard", "seed": seed * 10 + i * 2 + k, "tags": sample["tags"],
				"profile": JacPersonality.preset(people[i][k])}
			row.append(JacBrain.create(sample["model"], opts))
			srow.append({"kind": "brain", "model": sample["model"], "tags": sample["tags"], "difficulty": "hard",
				"seed": opts["seed"], "profile": opts["profile"]})
		brains.append(row)
		seats.append(srow)
	var played := []
	while not game.over:
		var choices := {}
		for i in game.acting():
			var taken := []
			for k in game.agents_per_side:
				var feats := game.observe_agent(i, k, choices)   # side features + mate_<option>
				var allowed := game.allowed(i, k, taken)
				var b: JacBrain = brains[i][k]
				if b.current == null:
					b.open(feats, game.t, allowed)
				else:
					b.think(feats, game.t, allowed)
				if b.current in allowed:
					choices["%d:%d" % [i, k]] = b.current
					if spec["options"][b.current].get("exclusive", false):
						taken.append(b.current)
		played.append(choices)
		game.step(choices)
	var ref := JacSim.play(spec, seed, seats, {"record": true})
	var same: bool = ref["ticks"].size() == played.size() and ref["result"] == game.result()
	if same:
		for n in played.size():
			if ref["ticks"][n]["choices"] != played[n]:
				same = false
				break
	print("TEAM LOOP SAME AS JacSim: %s" % str(same))
	print("TEAM LOOP DONE seed=%d ticks=%d winner=%s scores=%s" % [seed, played.size(), str(game.winner), str(game.result()["scores"])])
	quit(0 if same else 1)
