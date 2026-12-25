extends RefCounted
## The tutorial race (docs/tutorials/godot.md): your own game, in plain GDScript. Two cars race to a progress of
## 1.0 in one-second ticks; it rains from tick 12 to tick 19. The brain never touches this code: it only receives
## the features and the allowed options, and the game carries out the option it picks.

const LENGTH := 36  # ticks (one second each)
const LABELS := {"push": "Push", "cruise": "Cruise", "defend": "Defend", "overtake": "Overtake", "pit": "Pit stop"}
## Your own reading of each option, for personalities: aggression and risk from -1 to 1.
const TAGS := {
	"push": {"aggression": 0.8, "risk": 0.9},
	"cruise": {"aggression": -0.3, "risk": -0.7},
	"defend": {"aggression": -0.4, "risk": -0.3},
	"overtake": {"aggression": 1.0, "risk": 0.6},
	"pit": {"aggression": -0.8, "risk": -0.5},
}

var seed := 1
var t := 0
var over := false
var bot := {"progress": 0.0, "speed": 0.5, "tyre": 1.0, "option": "cruise"}
var rival := {"progress": 0.02, "speed": 0.5, "tyre": 1.0, "option": "cruise"}  # starts a little ahead

func _init(p_seed: int = 1) -> void:
	seed = p_seed

func wet() -> float:
	return 1.0 if t >= 12 and t < 20 else 0.0

## What one car can see, as numbers by name (the model's feature names).
func features(me: Dictionary, other: Dictionary) -> Dictionary:
	return {
		"gap": me["progress"] - other["progress"],
		"speed": me["speed"],
		"tyre": me["tyre"],
		"wet": wet(),
		"time": float(t) / LENGTH,
		"leading": 1.0 if me["progress"] >= other["progress"] else 0.0,
	}

## The options that are possible for this car right now.
func allowed(me: Dictionary, other: Dictionary) -> Array:
	var out := ["cruise", "push"]
	out.append("defend" if me["progress"] >= other["progress"] else "overtake")
	if me["tyre"] < 0.6:
		out.append("pit")
	return out

## The rival's simple rules: pit on worn tires, cruise in the rain, push when behind.
func rival_choice() -> String:
	if rival["tyre"] < 0.3 + 0.05 * (seed % 4):
		return "pit"
	if wet() > 0.0:
		return "cruise"
	if rival["progress"] < bot["progress"]:
		return "push"
	return "cruise"

## Plays one tick: both cars carry out their options, then move.
func step(bot_option: String, rival_option: String) -> void:
	bot["option"] = bot_option
	rival["option"] = rival_option
	_drive(bot, bot_option)
	_drive(rival, rival_option)
	t += 1
	over = bot["progress"] >= 1.0 or rival["progress"] >= 1.0 or t >= LENGTH

## "bot", "rival" or "" for a draw.
func winner() -> String:
	if bot["progress"] == rival["progress"]:
		return ""
	return "bot" if bot["progress"] > rival["progress"] else "rival"

func _drive(car: Dictionary, option: String) -> void:
	var w := wet()
	match option:
		"push":
			car["speed"] += 0.12
			car["tyre"] -= 0.05
			if w > 0.0:
				car["speed"] -= 0.2  # slides in the rain
		"cruise":
			car["speed"] += (0.6 - car["speed"]) * 0.5
			car["tyre"] -= 0.01
		"defend":
			car["speed"] -= 0.03
			car["tyre"] -= 0.02
		"overtake":
			car["speed"] += 0.08
			car["tyre"] -= 0.04
		"pit":
			car["tyre"] = 1.0
			car["speed"] = 0.3
			car["progress"] -= 0.06
	car["speed"] = clampf(car["speed"], 0.0, 1.0)
	car["tyre"] = clampf(car["tyre"], 0.0, 1.0)
	car["progress"] += car["speed"] * 0.068 * (0.55 + 0.45 * car["tyre"]) * (1.0 - 0.25 * w)
	car["speed"] = clampf(car["speed"] - 0.02, 0.0, 1.0)
