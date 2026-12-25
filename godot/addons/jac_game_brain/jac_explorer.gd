class_name JacExplorer
extends RefCounted
## A self-play policy for gathering training logs: a random opening, then now and then a random change. Logs from
## explorers teach the brain what each option does in many situations. Use JacBrain for real opponents.
##
##     var ex := JacExplorer.new(["boom", "rush", "air"], seed)
##     var plan := ex.open()
##     plan = ex.think(match_time, plan)   # every AI tick

var options: Array = []
var every := 60.0        # seconds between chances to change
var chance := 0.25       # chance to change at each of those moments
var _next := 0.0
var _s := 1

func _init(p_options: Array, seed: int = 1, p_every: float = 60.0, p_chance: float = 0.25) -> void:
	options = p_options.duplicate()
	options.sort()
	every = p_every
	chance = p_chance
	_s = JacBrain.seed_state(seed)

func _randf() -> float:
	_s = (_s * 48271) % JacBrain.RNG_M
	return float(_s) / float(JacBrain.RNG_M)

func open(now: float = 0.0) -> String:
	_next = now + every
	return options[int(_randf() * options.size()) % options.size()]

func think(now: float, current: String) -> String:
	if now < _next:
		return current
	_next = now + every
	if _randf() < chance:
		return options[int(_randf() * options.size()) % options.size()]
	return current
