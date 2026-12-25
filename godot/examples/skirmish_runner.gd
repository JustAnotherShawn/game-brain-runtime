extends RefCounted
## Example runner for jac_autoplay.gd: the Skirmish strategy game (the same rules as examples/skirmish/skirmish.py),
## played headless by two explorers. Sides are tagged with their start ("north", "south"), which swaps every match.
##
##     godot --headless --path godot -s res://addons/jac_game_brain/jac_autoplay.gd -- \
##         --runner res://examples/skirmish_runner.gd --matches 400 --out user://skirmish.jsonl [--south-bonus 0.15]
##
## --south-bonus gives the south start extra income on purpose, so the balance summary (and the Games screen's
## Balance report) can be seen to catch an unfair start.

const TICK := 10.0
const LENGTH := 1200.0
const TYPES := ["inf", "veh", "air"]
const EFFECT := {
	"inf": {"inf": 1.0, "veh": 0.4, "air": 2.0, "tow": 0.6},
	"veh": {"inf": 2.0, "veh": 1.0, "air": 0.3, "tow": 1.2},
	"air": {"inf": 0.4, "veh": 2.0, "air": 1.0, "tow": 1.0},
	"tow": {"inf": 1.5, "veh": 1.0, "air": 0.5},
}
const PLANS := {
	"boom": {"mix": [0.6, 0.15, 0.15, 0.1, 0.0], "late": [0.15, 0.3, 0.35, 0.2, 0.0], "attack": 140.0},
	"rush": {"mix": [0.0, 0.8, 0.2, 0.0, 0.0], "attack": 25.0},
	"armor": {"mix": [0.15, 0.1, 0.75, 0.0, 0.0], "attack": 60.0},
	"air": {"mix": [0.15, 0.05, 0.05, 0.75, 0.0], "attack": 60.0},
	"turtle": {"mix": [0.25, 0.2, 0.1, 0.05, 0.4], "attack": 160.0},
	"balanced": {"mix": [0.2, 0.3, 0.3, 0.2, 0.0], "attack": 70.0},
}

var south_bonus := 0.0
var rng := RandomNumberGenerator.new()

func _init() -> void:
	var argv := OS.get_cmdline_user_args()
	var i := argv.find("--south-bonus")
	if i >= 0 and i + 1 < argv.size():
		south_bonus = float(argv[i + 1])

func teams(_index: int) -> Array:
	return ["red", "blue"]

func _side(team: String, start: String) -> Dictionary:
	return {"team": team, "start": start, "credits": 0.0, "eco": 0, "army": {"inf": 0.0, "veh": 0.0, "air": 0.0},
		"tow": 0.0, "hp": 100.0, "plan": "balanced", "last": 0.5}

static func _army(s: Dictionary) -> float:
	return s.army.inf + s.army.veh + s.army.air

func _features(me: Dictionary, en: Dictionary, t: float) -> Dictionary:
	var my := _army(me)
	var ea := _army(en)
	var et := maxf(ea, 1.0)
	var mt := maxf(my, 1.0)
	return {"time": t / LENGTH, "army_share": my / maxf(my + ea, 1.0),
		"eco_share": float(me.eco + 1) / float(me.eco + en.eco + 2), "base_share": me.hp / maxf(me.hp + en.hp, 1.0),
		"en_inf": en.army.inf / et, "en_veh": en.army.veh / et, "en_air": en.army.air / et,
		"en_tow": en.tow / maxf(en.tow + ea, 1.0), "my_inf": me.army.inf / mt, "my_veh": me.army.veh / mt,
		"my_air": me.army.air / mt, "last_attack": me.last}

func _spend(s: Dictionary, t: float) -> void:
	var p: Dictionary = PLANS[s.plan]
	var mix: Array = p["late"] if p.has("late") and t >= 360.0 else p["mix"]
	var budget: float = s.credits
	var eco: float = budget * mix[0]
	while eco >= 30.0 and s.eco < 10:
		s.eco += 1
		eco -= 30.0
		s.credits -= 30.0
	for i in 3:
		var amt: float = budget * mix[i + 1]
		s.army[TYPES[i]] += amt * (1.0 + 0.6 * maxf(0.0, mix[i + 1] - 0.4))
		s.credits -= amt
	s.tow += budget * mix[4]
	s.credits = maxf(s.credits - budget * mix[4], 0.0)

func _battle(att: Dictionary, dfn: Dictionary) -> float:
	var a: Dictionary = att.army.duplicate()
	var d: Dictionary = dfn.army.duplicate()
	d["tow"] = dfn.tow
	var start := _sum(a)
	for _r in 3:
		var na := _sum(a)
		var nd := _sum(d)
		if na <= 0.0 or nd <= 0.0:
			break
		var dd := {}
		var da := {}
		for kd in d: dd[kd] = 0.0
		for ka in a: da[ka] = 0.0
		for ka in a:
			for kd in d:
				dd[kd] += a[ka] * (d[kd] / nd) * EFFECT[ka][kd] * 0.35
		for kd in d:
			for ka in a:
				da[ka] += d[kd] * (a[ka] / na) * EFFECT[kd][ka] * 0.35
		var fa := rng.randf_range(0.85, 1.15)
		var fd := rng.randf_range(0.85, 1.15)
		for k in d: d[k] = maxf(d[k] - dd[k] * fa, 0.0)
		for k in a: a[k] = maxf(a[k] - da[k] * fd, 0.0)
	var left := _sum(a)
	if left > _sum(d) and left > 0.0:
		dfn.hp -= left * 0.5
	att.army = a
	dfn.tow = d["tow"]
	d.erase("tow")
	dfn.army = d
	return left / maxf(start, 1.0)

static func _sum(d: Dictionary) -> float:
	var s := 0.0
	for k in d:
		s += d[k]
	return s

func play_match(log: JacMatchLog, index: int, seed: int, _tree: SceneTree) -> Dictionary:
	rng.seed = seed
	# the starts swap every match, so each team plays both
	var red_start := "north" if index % 2 == 0 else "south"
	var sides := [_side("red", red_start), _side("blue", "south" if red_start == "north" else "north")]
	var pols := [JacExplorer.new(PLANS.keys(), seed + 1), JacExplorer.new(PLANS.keys(), seed + 2)]
	for i in 2:
		log.set_tags(sides[i].team, {"start": sides[i].start})
		sides[i].plan = pols[i].open(0.0)
	var t := 0.0
	var winner = null
	while t < LENGTH:
		for i in 2:
			var me: Dictionary = sides[i]
			me.plan = pols[i].think(t, me.plan)
			if fmod(t, 30.0) == 0.0:
				log.row(me.team, t, me.plan, _features(me, sides[1 - i], t))
		for s in sides:
			s.credits += 10.0 + 3.0 * s.eco + (10.0 * south_bonus if s.start == "south" else 0.0)
			_spend(s, t)
		var order := [0, 1] if rng.randf() < 0.5 else [1, 0]
		for i in order:
			var me: Dictionary = sides[i]
			var en: Dictionary = sides[1 - i]
			if _army(me) >= PLANS[me.plan]["attack"] and t >= 60.0:
				me.last = _battle(me, en)
				if en.hp <= 0.0:
					winner = me.team
					break
		if winner != null:
			break
		t += TICK
	if winner == null:
		var score := []
		for s in sides:
			score.append(s.hp + _army(s) * 0.3 + s.tow * 0.2 + s.eco * 8.0)
		winner = sides[0].team if score[0] > score[1] else (sides[1].team if score[1] > score[0] else null)
	return {"winner": winner, "length": maxf(t, 1.0)}
