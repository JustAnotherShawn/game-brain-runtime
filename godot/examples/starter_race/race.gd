extends Control
## A playable race against bots, built only from the add-on: the Racing starter played by the JacStarter interpreter,
## car 1 driven by a brain (the sample model with a personality preset), car 2 by a rival bot or by you.
##
## Press "I drive car 2" and pick a line (Push, Cruise, Defend, Overtake, Pit stop) with the buttons or keys 1 to 5;
## the bot's receipts appear on the right as it decides. At the finish the race is saved as a replay
## (jac-game-replay/1) and a training log line (user://race_training.jsonl), the files Just Another Classifier
## reads. Two-seat starters other than racing (rpg, survival, trading, strategy) also play here, drawn as score bars.
##
## Headless check (plays one race at full speed, prints RACE DONE and quits):
##     godot --headless --path godot res://examples/starter_race/race.tscn -- --race-smoke
## Windowed check (plays fast, saves a screenshot mid-race to FILE, then finishes and quits):
##     godot --path godot res://examples/starter_race/race.tscn -- --race-shot C:/temp/race.png

@export var starter_id := "racing"
@export_enum("aggressor", "strategist", "survivor", "gambler", "rival", "general") var bot_personality := "gambler"
@export_enum("easy", "normal", "hard") var bot_difficulty := "normal"
@export_enum("aggressor", "strategist", "survivor", "gambler", "rival", "general") var rival_personality := "strategist"
@export var tick_seconds := 0.5
@export var match_seed := 0          ## 0: a new seed every race
@export var replay_dir := "user://race_replays"
@export var training_log := "user://race_training.jsonl"

var spec: Dictionary
var sample: Dictionary
var game: JacStarter
var brains: Array = []
var seed := 1
var replay: Dictionary
var log: JacMatchLog
var player_drives := false
var player_pick := ""
var clock := 0.0
var smoke := false
var story: Array = []
var turns := [0, 0]
var saved_replay := ""
var shot_path := ""
var shot_taken := false

var title: Label
var status: Label
var story_label: Label
var buttons: HBoxContainer
var drive: CheckButton

func _ready() -> void:
	var argv := OS.get_cmdline_user_args()
	smoke = "--race-smoke" in argv
	var si := argv.find("--race-shot")
	if si >= 0 and si + 1 < argv.size():
		shot_path = argv[si + 1]
		match_seed = 7
		player_drives = false
	spec = JacStarter.load_builtin(starter_id)
	sample = JacStarter.sample_model(starter_id)
	if spec.is_empty() or sample.is_empty() or int(spec.get("sides", 2)) != 2 or int(spec.get("agents_per_side", 1)) != 1:
		push_error("race: %s needs to be a two-seat starter with a sample model" % starter_id)
		if smoke:
			print("RACE FAILED: cannot load ", starter_id)
			get_tree().quit(1)
		return
	_build_ui()
	new_race()

func _build_ui() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 16
	root.offset_top = 12
	root.offset_right = -16
	root.offset_bottom = -12
	add_child(root)
	title = Label.new()
	title.add_theme_font_size_override("font_size", 22)
	root.add_child(title)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 170)   # the track is drawn here
	root.add_child(spacer)
	status = Label.new()
	root.add_child(status)
	var row := HBoxContainer.new()
	root.add_child(row)
	drive = CheckButton.new()
	drive.text = "I drive car 2"
	drive.toggled.connect(func(on): player_drives = on)
	row.add_child(drive)
	buttons = HBoxContainer.new()
	row.add_child(buttons)
	var ids: Array = spec["options"].keys()
	ids.sort()
	var n := 1
	for oid in ids:
		var b := Button.new()
		b.text = "%d %s" % [n, str(spec["options"][oid].get("label", oid))]
		b.pressed.connect(func(): player_pick = oid)
		buttons.add_child(b)
		n += 1
	var again := Button.new()
	again.text = "New race"
	again.pressed.connect(new_race)
	row.add_child(again)
	story_label = Label.new()
	story_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	story_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(story_label)

func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var k: int = event.keycode - KEY_1
		var ids: Array = spec["options"].keys()
		ids.sort()
		if k >= 0 and k < ids.size():
			player_pick = ids[k]
			player_drives = true
			drive.button_pressed = true

func _bot(personality: String, s: int) -> JacBrain:
	return JacBrain.create(sample["model"], {"difficulty": bot_difficulty, "seed": s,
		"profile": JacPersonality.preset(personality), "tags": sample["tags"], "trace": true})

func new_race() -> void:
	seed = match_seed if match_seed != 0 else (7 if smoke else int(Time.get_unix_time_from_system()) % 100000 + 1)
	game = JacStarter.new(spec, seed)
	brains = [_bot(bot_personality, seed * 2 + 1), _bot(rival_personality, seed * 2 + 2)]
	replay = JacReplay.begin(game, seed)
	log = JacMatchLog.new(JacSim.default_match_id(str(spec["id"]), seed, _seats()), ["seat0", "seat1"])
	log.set_pair("%s-s%d" % [spec["id"], seed])
	log.set_tags("seat0", {"personality": bot_personality})
	log.set_tags("seat1", {"personality": rival_personality})
	story = []
	turns = [0, 0]
	clock = 0.0
	player_pick = ""
	saved_replay = ""
	title.text = "%s: %s (car 1) against %s (car 2), %s, seed %d" % [spec.get("name", starter_id),
		JacPersonality.PRESETS[bot_personality]["name"], JacPersonality.PRESETS[rival_personality]["name"], bot_difficulty, seed]
	_refresh()

func _process(delta: float) -> void:
	if game == null or game.over:
		return
	if smoke:
		_tick()
		return
	clock += delta
	if shot_path != "" and not shot_taken and replay["ticks"].size() == 14:
		shot_taken = true
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(shot_path)
		print("RACE SHOT saved ", shot_path)
	if clock >= (0.08 if shot_path != "" else tick_seconds):
		clock -= tick_seconds
		_tick()

func _tick() -> void:
	var choices := {}
	var inputs := {}
	var pending := []
	for i in game.acting():
		var feats := game.observe(i)
		var allowed := game.allowed(i)
		var key := "%d:0" % i
		inputs[key] = {"features": feats.duplicate(), "allowed": allowed.duplicate()}
		var b: JacBrain = brains[i]
		var rec = null
		if b.current == null:
			var r0 := b.open(feats, game.t, allowed)
			rec = null if r0.is_empty() else r0
		else:
			rec = b.think(feats, game.t, allowed, true)
		if rec != null:
			JacReplay.add_decision(replay, key, b, rec, feats, allowed)
			story.push_front("%5.1f s  car %d: %s" % [game.t, i + 1, rec["text"]])
		var pick = b.current if b.current in allowed else null
		if i == 1 and player_drives and player_pick in allowed:
			pick = player_pick
		if pick != null:
			choices[key] = pick
			if turns[i] % 2 == 0:
				var x := feats.duplicate()
				x["bias"] = 1.0
				pending.append([i, key, game.t, pick, x])
		turns[i] += 1
	var t_choice := game.t
	var log_before := game.log.size()
	game.step(choices)
	JacReplay.add_tick(replay, game, t_choice, inputs, choices, log_before)
	var fizzled: Array = replay["ticks"].back()["fizzled"]
	for p in pending:
		if not (p[1] in fizzled):
			log.row("seat%d" % p[0], p[2], p[3], p[4])
	if game.over:
		_finish()
	_refresh()

func _finish() -> void:
	JacReplay.finish(replay, game)
	saved_replay = replay_dir.path_join("%s-%d.replay.json" % [spec["id"], seed])
	var err := JacReplay.save(saved_replay, replay)
	var winner = ("seat%d" % game.winner) if game.winner != null else null
	var err2 := log.append_to(training_log, winner, maxf(game.t, game.tick))
	if smoke or shot_path != "":
		print("RACE SAME AS JacSim: %s" % str(_same_as_sim()))
		print("RACE DONE winner=%s t=%.1f ticks=%d decisions=%d replay=%s (%s) log=%s (%s)" % [str(game.winner), game.t,
			replay["ticks_played"], replay["decisions"].size(), ProjectSettings.globalize_path(saved_replay), error_string(err),
			ProjectSettings.globalize_path(training_log), error_string(err2)])
		get_tree().quit(0 if err == OK and err2 == OK else 1)

## The two bots as JacSim agents (for the match id and the check below).
func _seats() -> Array:
	var seats := []
	var people := [bot_personality, rival_personality]
	for i in 2:
		seats.append([{"kind": "brain", "model": sample["model"], "tags": sample["tags"], "difficulty": bot_difficulty,
			"seed": seed * 2 + 1 + i, "profile": JacPersonality.preset(people[i])}])
	return seats

## The race the scene just played (no player input) is the match JacSim.play gives for the same seats.
func _same_as_sim() -> bool:
	var rec := JacSim.play(spec, seed, _seats(), {"record": true})
	if rec.is_empty() or rec["ticks"].size() != replay["ticks"].size():
		return false
	for n in rec["ticks"].size():
		if rec["ticks"][n]["choices"] != replay["ticks"][n]["choices"] or rec["ticks"][n]["state"] != replay["ticks"][n]["state"]:
			return false
	return rec["result"] == replay["result"] and rec["decisions"].size() == replay["decisions"].size()

func _refresh() -> void:
	var s0: Dictionary = game.side[0]
	var s1: Dictionary = game.side[1]
	var line := "t = %.0f s of %.0f" % [game.t, game.length]
	if s0.has("speed"):
		line += "   car 1: speed %.2f tyre %.2f   car 2: speed %.2f tyre %.2f   %s" % [s0["speed"], s0["tyre"], s1["speed"], s1["tyre"],
			"RAIN" if float(game.shared.get("wet", 0.0)) > 0.0 else "dry"]
	if game.over:
		line += "   FINISHED: " + ("car %d wins" % (game.winner + 1) if game.winner != null else "a draw")
		if saved_replay != "":
			line += " (replay saved to %s)" % saved_replay
	status.text = line
	story_label.text = "\n".join(story.slice(0, 12))
	queue_redraw()

func _score(i: int) -> float:
	var end = spec.get("end", {})
	if game.side[i].has("progress"):
		return float(game.side[i]["progress"])
	return game.ev(end.get("score", 0), i) if end is Dictionary else 0.0

func _draw() -> void:
	if game == null:
		return
	var top := 52.0
	var left := 24.0
	var width := size.x - 48.0
	var best := maxf(1.0, maxf(_score(0), _score(1)))
	var wet := float(game.shared.get("wet", 0.0)) > 0.0
	for i in 2:
		var y := top + i * 70.0
		draw_rect(Rect2(left, y, width, 50), Color(0.22, 0.3, 0.42) if wet else Color(0.25, 0.25, 0.28))
		draw_line(Vector2(left + width, y), Vector2(left + width, y + 50), Color.WHITE, 3.0)
		var x := left + clampf(_score(i) / best, 0.0, 1.0) * (width - 40)
		draw_rect(Rect2(x, y + 12, 40, 26), Color(0.9, 0.3, 0.2) if i == 0 else Color(0.2, 0.6, 0.95))
		var b: JacBrain = brains[i] if brains.size() > i else null
		var text := "car %d" % (i + 1)
		if b != null and b.current != null:
			text += "  %s" % str(spec["options"].get(b.current, {}).get("label", b.current))
		if b != null and b.last_check is Dictionary and b.last_check.get("kind") == "hold":
			text += "  (holds: %s)" % str(b.last_check["why"]).replace("_", " ")
		draw_string(get_theme_default_font(), Vector2(left + 6, y + 46), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
