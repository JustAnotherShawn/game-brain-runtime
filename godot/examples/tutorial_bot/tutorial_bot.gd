extends Node2D
## The tutorial bot (docs/tutorials/godot.md): a bot races the tutorial race with a Game Brain and shows every
## receipt on screen. Each finished race is added to a match log for training in Just Another Classifier.
##
## Without a window (user arguments after --):
##     godot --headless --no-header --path C:\MyGame res://tutorial_bot.tscn -- --races 300 --vary --log user://practice.jsonl
## --races N plays N races at once (seeds seed, seed+1, ...), prints RECEIPT and RESULT lines and quits.
## --personality, --difficulty, --seed and --model replace the settings below; --vary uses a different personality
## each race; --log names the match log (default user://tutorial_races.jsonl); --tick sets the seconds per tick of
## the race on screen.

const TwoCarRace := preload("two_car_race.gd")
const PRESETS := ["aggressor", "strategist", "survivor", "gambler", "rival", "general"]

@export_file("*.json", "*.gd") var model_path := "res://addons/jac_game_brain/starters/models/racing.json"
@export_enum("aggressor", "strategist", "survivor", "gambler", "rival", "general") var personality := "aggressor"
@export_enum("easy", "normal", "hard") var difficulty := "normal"
@export var race_seed := 1
@export var tick_seconds := 1.0
@export var log_path := "user://tutorial_races.jsonl"

var model := {}
var race: RefCounted
var brain: JacBrain
var log: JacMatchLog
var lines: Array = []   # the receipts shown on screen
var result := ""
var clock := 0.0
var label: Label

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	model_path = _arg(args, "--model", model_path)
	personality = _arg(args, "--personality", personality)
	difficulty = _arg(args, "--difficulty", difficulty)
	race_seed = int(_arg(args, "--seed", str(race_seed)))
	log_path = _arg(args, "--log", log_path)
	tick_seconds = float(_arg(args, "--tick", str(tick_seconds)))
	model = load_model(model_path)
	if "--races" in args:
		var ok := true
		for i in int(_arg(args, "--races", "1")):
			var s := race_seed + i
			ok = play_whole_race(s, PRESETS[(s - 1) % 6] if "--vary" in args else personality) and ok
		get_tree().quit(0 if ok else 1)
		return
	label = Label.new()
	label.position = Vector2(20, 150)
	add_child(label)
	start_race(race_seed, personality)

## A model file from the Games screen: a .json model (or a sample model), or a "Model for Godot" .gd file.
static func load_model(path: String) -> Dictionary:
	if path.ends_with(".gd"):
		return load(path).MODEL
	return JacBrain.load_model(path)

func start_race(seed: int, profile: String) -> bool:
	race = TwoCarRace.new(seed)
	brain = JacBrain.create(model, {"difficulty": difficulty, "seed": seed,
		"profile": JacPersonality.preset(profile), "tags": TwoCarRace.TAGS, "fallback": "cruise"})
	if not brain.problems.is_empty():
		printerr("TUTORIAL FAILED: ", "; ".join(PackedStringArray(brain.problems)))
		return false
	log = JacMatchLog.new("tutorial-race-s%d" % seed, ["bot", "rival"])
	log.set_tags("bot", {"personality": profile, "difficulty": difficulty})
	log.labels = TwoCarRace.LABELS
	lines.clear()
	result = ""
	return true

## One tick of the race: the brain looks at the bot's features, the game carries out both options.
func play_tick() -> void:
	var receipt = brain.think(race.features(race.bot, race.rival), float(race.t), race.allowed(race.bot, race.rival))
	if receipt:
		var line := "RECEIPT t=%d %s" % [race.t, receipt["text"]]
		print(line)
		lines.append(line)
	var bot_option: String = brain.current
	var rival_option: String = race.rival_choice()
	if race.t % 2 == 0:
		log.row("bot", race.t, bot_option, race.features(race.bot, race.rival))
		log.row("rival", race.t, rival_option, race.features(race.rival, race.bot))
	race.step(bot_option, rival_option)
	if race.over:
		finish_race()

func finish_race() -> void:
	var w: String = race.winner()
	result = "RESULT seed=%d winner=%s length=%d bot=%.3f rival=%.3f" % [race.seed, w if w != "" else "draw", race.t,
		race.bot["progress"], race.rival["progress"]]
	print(result)
	log.append_to(log_path, w if w != "" else null, float(race.t))

func play_whole_race(seed: int, profile: String) -> bool:
	if not start_race(seed, profile):
		return false
	while not race.over:
		play_tick()
	return true

func _process(delta: float) -> void:
	if brain == null or not brain.problems.is_empty():
		return
	if race.over:
		if Input.is_action_just_pressed("ui_accept"):
			race_seed += 1
			start_race(race_seed, personality)
		return
	clock += delta
	if clock >= tick_seconds:
		clock = 0.0
		play_tick()
	var held = brain.last_check
	var text := "Tick %d%s   %s, %s, seed %d\n" % [race.t, "   RAIN" if race.wet() > 0.0 else "", personality,
		difficulty, race.seed]
	text += "Bot plays %s" % TwoCarRace.LABELS.get(brain.current, "...")
	if held is Dictionary and held.get("why", "") != "":
		text += "   (last check: %s)" % held["why"]
	text += "\n\n" + "\n".join(PackedStringArray(lines.slice(-8)))
	if result != "":
		text += "\n\n" + result + "\nPress Enter to race again."
	label.text = text
	queue_redraw()

func _draw() -> void:
	if race == null:
		return
	var track := Rect2(20, 20, 760, 100)
	draw_rect(track, Color(0.15, 0.25, 0.45) if race.wet() > 0.0 else Color(0.15, 0.15, 0.17))
	draw_line(Vector2(track.end.x, 20), Vector2(track.end.x, 120), Color.WHITE, 3.0)
	for row in [[race.bot, 40.0, Color(0.9, 0.3, 0.2)], [race.rival, 80.0, Color(0.2, 0.5, 0.9)]]:
		var x: float = track.position.x + clampf(row[0]["progress"], 0.0, 1.0) * (track.size.x - 30)
		draw_rect(Rect2(x, row[1] - 10, 30, 20), row[2])

static func _arg(args: PackedStringArray, key: String, fallback: String) -> String:
	var i := args.find(key)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback
