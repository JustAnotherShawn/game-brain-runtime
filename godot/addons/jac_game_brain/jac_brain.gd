class_name JacBrain
extends RefCounted
## JAC Game Brain for Godot 4: a small decision layer for game AI (part of Just Another Classifier).
##
## Your AI keeps doing the work (moving, building, fighting). The brain only chooses which option to play
## (a plan, a strategy, a stance) from a model trained on your own matches, and keeps a receipt for every
## choice so players (and you) can see why.
##
##     var brain := JacBrain.new(preload("res://ai/game_brain_model.gd").MODEL, "hard", match_id)
##     # features use the names in the model's "features" list; other names are ignored
##     var plan: String = brain.open({"army_share": 0.5, "en_air": 0.2}, 0.0).option
##     # then on every AI tick:
##     var change = brain.think(features, match_time)   # null, or a receipt when it changes
##     if change: plan = change.option                  # change.text says why
##
## With a personality (jac-game-profile/1, see JacPersonality) the style is the difficulty and every receipt also
## carries raw, utility, adjust, alternatives and why; last_check says why a think() made no change:
##
##     var brain := JacBrain.create(model, {"difficulty": "normal", "seed": 7,
##         "profile": JacPersonality.preset("survivor"), "fallback": "cruise"})
##
## Same math and same random numbers as the Python, Rust and Roblox runtimes: one model, the same decisions.

const VERSION := "2.0.0"
const FORMAT := "jac-game-brain/1"
const RNG_M := 2147483647
## Times are compared with this tolerance (one billionth of a second), in every runtime, so a due time that is a sum
## of fractions (0.1 + 0.2) does not slip one step past the moment it was meant for.
const TIME_EPS := 1e-9
const PACE_BASE := 1200.0   # the preset styles' timings suit matches of about this many seconds
const STORY_MAX := 64

const STYLES := {
	"easy": {"rethink_every": 0.0, "commit": 0.0, "margin": 0.05, "opening": "variety", "fair_floor": 0.3,
		"wildcard": 0.5, "reach": 0.45, "temperature": 0.10, "memory": false},
	"normal": {"rethink_every": 40.0, "commit": 150.0, "margin": 0.05, "opening": "best", "fair_floor": 0.3,
		"wildcard": 0.3, "reach": 0.3, "temperature": 0.06, "memory": false},
	"hard": {"rethink_every": 20.0, "commit": 90.0, "margin": 0.03, "opening": "best", "fair_floor": 0.3,
		"wildcard": 0.15, "reach": 0.25, "temperature": 0.04, "memory": true},
}

var model: Dictionary
var features: Array = []
var ids: Array = []
var labels: Dictionary = {}
var style: Dictionary = {}
var memory: JacMemory = null
var counters: Array = []
var current = null            # the option in play (String), null before the opening
var last_switch := -1e9
var next_think := 0.0
var story: Array = []         # the most recent receipts, oldest first (at most STORY_MAX)
var problems: Array = []      # why the model, style or profile is unusable; empty when the brain is ready
var _rng_s := 1
# 2.0: personality mode
var profile = null            # the jac-game-profile/1 Dictionary, or null (plain jac-game-brain/1 behavior)
var difficulty := "custom"    # easy, normal or hard (a style Dictionary is "custom")
var tags: Dictionary = {}     # {option: {"aggression": -1..1, "risk": -1..1}}, default model["tags"]
var adjust = null             # {option: {"total", "parts"}} with a profile, else null
var fallback = null           # the game's safe option when nothing is allowed (reported, never chosen)
var trace = null              # every receipt when created with trace on, else null
var last_check = null         # why the last think() changed nothing (personality mode), else null
var extra = null              # per-option lean from outside the personality (a commander's directive)
var extra_parts = null

## Reads a model file. A file that wraps the model with its provenance (the jac-game-brain/2 envelope Just Another
## Classifier saves, {"format": "jac-game-brain/2", "model": ..., "provenance": ...}, or a sample model file) gives
## the jac-game-brain/1 model inside.
static func load_model(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	var d = JSON.parse_string(text)
	if not (d is Dictionary):
		push_error("JacBrain: could not read model %s" % path)
		return {}
	return unwrap_model(d)

## The jac-game-brain/1 model inside an envelope ({"model": {...}} without its own features), or d itself.
static func unwrap_model(d: Dictionary) -> Dictionary:
	if d.get("model") is Dictionary and not d.has("features"):
		return d["model"]
	return d

## A brain is ready when `problems` is empty. Otherwise each problem was reported with push_error, and open() and
## think() make no decisions. p_profile (a jac-game-profile/1 Dictionary) turns on personality mode: p_style is then
## the difficulty (easy, normal or hard). p_tags: the developer's reading of each option (default model["tags"]).
## p_fallback: the game's safe option when nothing is allowed. p_trace: keep every receipt in `trace`.
func _init(p_model: Dictionary, p_style = "normal", seed: int = 1, p_memory: JacMemory = null, p_counters = null,
		p_profile = null, p_tags = null, p_fallback = null, p_trace: bool = false) -> void:
	p_model = unwrap_model(p_model)
	problems = check_model(p_model)
	model = p_model
	features = Array(model.get("features", [])) if model.get("features") is Array else []
	ids = Array(model.get("options", {}).keys()) if model.get("options") is Dictionary else []
	ids.sort()
	labels = model.get("labels", {}) if model.get("labels") is Dictionary else {}
	style = STYLES["normal"].duplicate()
	var preset_name := ""
	if p_style is String or p_style is StringName:
		var name := String(p_style)
		if STYLES.has(name):
			preset_name = name
			for k in STYLES[name]:
				style[k] = STYLES[name][k]
			# preset timings follow the game's pace: a 36-second race re-reads far sooner than a 20-minute battle
			var scale := clampf(float(model.get("pace", PACE_BASE)) / PACE_BASE, 0.02, 4.0)
			style["rethink_every"] = float(style["rethink_every"]) * scale
			style["commit"] = float(style["commit"]) * scale
		else:
			problems.append("unknown style %s: use easy, normal, hard or a style Dictionary" % name)
	elif p_style is Dictionary:
		for k in p_style:
			style[k] = p_style[k]
	else:
		problems.append("style must be a name or a Dictionary")
	difficulty = preset_name if preset_name != "" else "custom"
	var given_tags = p_tags if p_tags != null else model.get("tags", {})
	tags = given_tags if given_tags is Dictionary else {}
	if p_profile != null:
		var pp := JacPersonality.check_profile(p_profile, model.get("options") if model.get("options") is Dictionary else null)
		for p in pp:
			problems.append("profile: " + str(p))
		if not (p_style is String or p_style is StringName):
			problems.append("with a profile, style is the difficulty: easy, normal or hard")
		if pp.is_empty() and preset_name != "":
			profile = p_profile
			style = JacPersonality.apply_profile(style, profile, bool(STYLES[preset_name]["memory"]))
			adjust = JacPersonality.adjustments(profile, tags, ids)
	fallback = p_fallback
	trace = [] if p_trace else null
	for p in problems:
		push_error("JacBrain: " + str(p))
	_rng_s = seed_state(seed)
	memory = p_memory
	counters = p_counters if p_counters is Array else Array(model.get("counters", []))

## A brain from a Dictionary of options: difficulty (or style), seed, memory (a JacMemory or its Dictionary),
## counters, profile, tags, fallback, trace.
static func create(p_model: Dictionary, opts: Dictionary = {}) -> JacBrain:
	var mem = opts.get("memory")
	if mem is Dictionary:
		mem = JacMemory.new(mem)
	var st = opts.get("difficulty", opts.get("style", "normal"))
	return JacBrain.new(p_model, st, int(opts.get("seed", 1)), mem if mem is JacMemory else null, opts.get("counters"),
		opts.get("profile"), opts.get("tags"), opts.get("fallback"), bool(opts.get("trace", false)))

static func _finite(v) -> bool:
	return (v is float or v is int) and is_finite(float(v))

## Problems that make a model unusable, as plain sentences; an empty Array means it is fine.
static func check_model(m: Dictionary) -> Array:
	var out := []
	if str(m.get("format", "")) != FORMAT:
		out.append("format is not " + FORMAT)
	var kind := str(m.get("kind", "win"))
	if kind != "win" and kind != "advantage":
		out.append("kind must be win or advantage")
	var feats = m.get("features")
	if not (feats is Array) or feats.is_empty():
		out.append("features must be a list of names")
		return out
	var n: int = feats.size()
	var opts = m.get("options")
	if not (opts is Dictionary) or opts.is_empty():
		out.append("options must hold at least one option")
		return out
	for id in opts:
		var w = opts[id]
		var good: bool = w is Array and w.size() == n
		if good:
			for v in w:
				good = good and _finite(v)
		if not good:
			out.append("option %s needs %d finite weights" % [id, n])
	if kind == "advantage":
		var vw = m.get("value")
		var good2: bool = vw is Array and vw.size() == n
		if good2:
			for v in vw:
				good2 = good2 and _finite(v)
		if not good2:
			out.append("an advantage model needs %d finite value weights" % n)
	for key in ["prior", "offset"]:
		var d = m.get(key, {})
		var good3: bool = d is Dictionary
		if good3:
			for v in d.values():
				good3 = good3 and _finite(v)
		if not good3:
			out.append("%s must map options to numbers" % key)
	if m.has("pace") and not (_finite(m["pace"]) and float(m["pace"]) > 0.0):
		out.append("pace must be a positive number of seconds")
	return out

func label(id) -> String:
	return str(labels.get(id, id))

# --- random numbers (Park-Miller; every product fits exactly, so all runtimes agree) -------------------------

## Spreads a seed before the generator starts (Park-Miller's first draw from a small seed is tiny). Four
## xorshift32 rounds, the same in every runtime.
static func seed_state(seed: int) -> int:
	var x: int = absi(seed) & 0xFFFFFFFF
	if x == 0:
		x = 0x9E3779B9
	for i in 4:
		x ^= (x << 13) & 0xFFFFFFFF
		x ^= x >> 17
		x ^= (x << 5) & 0xFFFFFFFF
	return x % (RNG_M - 1) + 1

func _next() -> int:
	_rng_s = (_rng_s * 48271) % RNG_M
	return _rng_s

func randf_() -> float:
	return float(_next()) / float(RNG_M)

func randi_(n: int) -> int:
	return _next() % n

# --- scoring ------------------------------------------------------------------------------------------------

## Feature values in model order. A Dictionary is read by name (missing names count as 0, "bias" as 1); an
## Array is taken as already in model order.
## An empty result means a value was missing or not a finite number (reported with push_error).
func vector(f) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if f is Array or f is PackedFloat64Array or f is PackedFloat32Array:
		if f.size() != features.size():
			push_error("JacBrain: %d feature values for %d names" % [f.size(), features.size()])
			return PackedFloat64Array()
		for i in f.size():
			if not _finite(f[i]):
				push_error("JacBrain: feature %s is not a finite number (check for a division by zero)" % features[i])
				return PackedFloat64Array()
			out.append(float(f[i]))
		return out
	if not (f is Dictionary):
		push_error("JacBrain: features must be a Dictionary or an Array")
		return PackedFloat64Array()
	for name in features:
		var v = f.get(name, 1.0 if name == "bias" else 0.0)
		if not _finite(v):
			push_error("JacBrain: feature %s is not a finite number (check for a division by zero)" % name)
			return PackedFloat64Array()
		out.append(float(v))
	return out

## Chance of winning from here for every option: {id: 0.01..0.99}. `allowed` (an Array of ids) limits it.
func score(f, allowed = null) -> Dictionary:
	var r = _score_or_null(f, allowed)
	return r if r != null else {}

## Like score(), but null when the features are refused (so "nothing allowed" and "bad features" differ).
func _score_or_null(f, allowed):
	if not problems.is_empty():
		return null
	var x := vector(f)
	if x.size() != features.size():
		return null
	var adv: bool = str(model.get("kind", "win")) == "advantage"
	var base := _sigmoid(_dot(model.get("value", []), x)) if adv else 0.0
	var prior: Dictionary = model.get("prior", {})
	var offset: Dictionary = model.get("offset", {})
	var opts: Dictionary = model["options"]
	var out := {}
	for id in ids:
		if allowed != null and not (id in allowed):
			continue
		var z := _dot(opts[id], x)
		var sc := clampf(base + z, 0.01, 0.99) if adv else _sigmoid(z)
		if prior.has(id):
			sc = clampf(sc - float(offset.get(id, 0.0)) + float(prior[id]), 0.01, 0.99)
		out[id] = sc
	return out

static func _dot(w: Array, x: PackedFloat64Array) -> float:
	var z := 0.0
	for i in mini(w.size(), x.size()):
		z += float(w[i]) * x[i]
	return z

static func _sigmoid(z: float) -> float:
	if z >= 0.0:
		return 1.0 / (1.0 + exp(-z))
	var e := exp(z)
	return e / (1.0 + e)

static func _pct(v: float) -> int:
	return int(100.0 * v)

# --- decisions ----------------------------------------------------------------------------------------------

## The opening choice. Returns its receipt; the option is receipt.option. In personality mode with nothing allowed
## the receipt is a no_option receipt (option null). An empty Dictionary means no decision (see push_error).
func open(f, now: float = 0.0, allowed = null) -> Dictionary:
	if adjust != null:
		var r = _open_p(f, now, allowed)
		return r if r != null else {}
	last_check = null  # the plain brain keeps no check; never report an older one as current
	var scores := score(f, allowed)
	var live: Array = []
	for id in ids:
		if scores.has(id):
			live.append(id)
	if live.is_empty():
		push_error("JacBrain: no decision (no options allowed, or the model or features are unusable)")
		return {}
	var pick: String = _pick_opening(scores, live)
	var rec := {"t": now, "kind": "open", "option": pick, "score": scores[pick],
		"text": "opens with %s (rates its chances at %d%%)" % [label(pick), _pct(scores[pick])]}
	var counter := _memory_counter(live)
	if not counter.is_empty() and float(scores[counter[0]]) >= float(scores[pick]) - 0.08:
		pick = counter[0]
		rec = {"t": now, "kind": "counter", "option": pick, "score": scores[pick], "note": counter[1],
			"text": "opens with %s: you %s" % [label(pick), counter[1]]}
	current = pick
	last_switch = now
	next_think = now + float(style["rethink_every"])
	_keep(rec)
	return rec

## Call often (every frame is fine); it re-reads only every `rethink_every` seconds. Returns a receipt when it
## changes option, else null. Pass can_switch = false while a change would be wasteful (mid-attack).
func think(f, now: float, allowed = null, can_switch: bool = true):
	if adjust != null:
		return _think_p(f, now, allowed, can_switch)
	last_check = null
	if current == null:
		var opened := open(f, now, allowed)
		return null if opened.is_empty() else opened
	if allowed != null and not (current in allowed):
		return _forced(f, now, allowed)
	if float(style["rethink_every"]) <= 0.0 or now + TIME_EPS < next_think:
		return null
	var scores := score(f, allowed)
	if scores.is_empty():
		return null  # refused features leave the clock as it was
	next_think = now + float(style["rethink_every"])
	var cur: float = scores.get(current, 0.0)
	var best: String = current
	var bs := cur
	for id in ids:
		if scores.has(id) and scores[id] > bs:
			best = id
			bs = scores[id]
	if best != current and bs - cur >= float(style["margin"]) and can_switch and now - last_switch + TIME_EPS >= float(style["commit"]):
		var rec := {"t": now, "kind": "switch", "option": best, "score": bs, "from": current, "from_score": cur,
			"text": "changes to %s (rates it %d%% against %d%% for %s)" % [label(best), _pct(bs), _pct(cur), label(current)]}
		current = best
		last_switch = now
		_keep(rec)
		return rec
	if best != current and bs - cur >= float(style["margin"]) and can_switch:
		_look_at_unlock()  # only the commitment held it
	return null

## A better plan was held only by the commitment: look again when the commitment ends, if that is before the next
## scheduled look. Otherwise a bot polled more often could find the plan locked just before the unlock, schedule its
## next look a whole interval later and decide after a bot polled less often.
func _look_at_unlock() -> void:
	next_think = minf(next_think, last_switch + float(style["commit"]))

## The option in play is no longer allowed: change now, whatever the timing, margin or can_switch. With nothing
## allowed there is nothing to change to, so it returns null.
func _forced(f, now: float, allowed):
	var scores := score(f, allowed)
	var best = null
	for id in ids:
		if scores.has(id) and (best == null or scores[id] > scores[best]):
			best = id
	if best == null:
		return null
	var rec := {"t": now, "kind": "forced", "option": best, "score": scores[best], "from": current,
		"text": "changes to %s: %s is not available now (rates %s at %d%%)" % [label(best), label(current), label(best), _pct(scores[best])]}
	current = best
	last_switch = now
	next_think = now + float(style["rethink_every"])
	_keep(rec)
	return rec

func _pick_opening(scores: Dictionary, live: Array) -> String:
	var best := -1e9
	for id in live:
		best = maxf(best, scores[id])
	if style["opening"] == "variety":
		var fair := []
		for id in live:
			if scores[id] >= float(style["fair_floor"]):
				fair.append(id)
		if not fair.is_empty():
			return fair[randi_(fair.size())]
	if randf_() < float(style["wildcard"]):
		var pool := []
		for id in live:
			if scores[id] >= best - float(style["reach"]):
				pool.append(id)
		if not pool.is_empty():
			return pool[randi_(pool.size())]
	return _sample(scores, live, float(style["temperature"]))

func _sample(scores: Dictionary, live: Array, temp: float) -> String:
	var best := -1e9
	for id in live:
		best = maxf(best, scores[id])
	var ws := []
	var total := 0.0
	for id in live:
		var w := exp((float(scores[id]) - best) / maxf(temp, 1e-4))
		ws.append(w)
		total += w
	var r := randf_() * total
	for i in live.size():
		r -= ws[i]
		if r <= 0.0:
			return live[i]
	return live[live.size() - 1]

func _memory_counter(live: Array) -> Array:
	if not style["memory"] or memory == null or memory.matches < 2 or counters.is_empty():
		return []
	if randf_() < 0.35:
		return []  # not every time: it should stay unpredictable
	for rule in counters:
		if float(memory.traits.get(rule["trait"], 0.0)) > float(rule.get("above", 0.5)):
			var opts := []
			for o in rule["options"]:
				if o in live:
					opts.append(o)
			if not opts.is_empty():
				return [opts[randi_(opts.size())], str(rule.get("note", "played this way before"))]
	return []

## Keeps the most recent receipts (at most STORY_MAX); with trace on, every receipt as well.
func _keep(rec: Dictionary) -> void:
	if trace != null:
		trace.append(rec)
	story.append(rec)
	if story.size() > STORY_MAX:
		story.pop_front()

# --- personality mode (profile given) -----------------------------------------------------------------------

## The personality's ranking: raw chance plus its lean (and any directive), per option in `scores`.
func utility(scores: Dictionary) -> Dictionary:
	var out := {}
	for o in scores:
		var u: float = float(scores[o]) + float(adjust[o]["total"])
		if extra != null:
			u += float(extra.get(o, 0.0))
		out[o] = u
	return out

## A lean from outside the personality, such as a commander's directive ({option: lean}); null clears it. parts
## ({option: {"directive": lean}}) is what receipts show under adjust.
func set_extra(p_extra, p_parts = null) -> void:
	extra = p_extra
	extra_parts = p_parts

## Adds what a person needs to check a choice: raw estimates, leans, alternatives and the reason.
func _explain(rec: Dictionary, scores: Dictionary, util: Dictionary, why: String) -> Dictionary:
	rec["why"] = why
	var raw := {}
	var ut := {}
	for o in ids:
		if scores.has(o):
			raw[o] = scores[o]
	for o in ids:
		if util.has(o):
			ut[o] = util[o]
	rec["raw"] = raw
	rec["utility"] = ut
	var adj := {}
	for o in ids:
		if not scores.has(o):
			continue
		var parts: Dictionary = Dictionary(adjust[o]["parts"]).duplicate()
		if extra_parts is Dictionary and extra_parts.get(o) is Dictionary and not extra_parts[o].is_empty():
			for k in extra_parts[o]:
				parts[k] = extra_parts[o][k]
		if not parts.is_empty():
			adj[o] = parts
	rec["adjust"] = adj
	var best_raw = null
	for o in ids:
		if scores.has(o) and (best_raw == null or scores[o] > scores[best_raw]):
			best_raw = o
	rec["best_raw"] = best_raw
	var ranked := []
	for o in ids:
		if util.has(o) and o != rec.get("option"):
			ranked.append(o)
	ranked.sort_custom(func(a, b): return util[a] > util[b] or (util[a] == util[b] and a < b))
	var alts := []
	for o in ranked.slice(0, 3):
		alts.append({"option": o, "raw": scores[o], "utility": util[o]})
	rec["alternatives"] = alts
	rec["profile"] = profile.get("id")
	rec["difficulty"] = difficulty
	return rec

## Nothing is allowed. The plan in play is kept (retained) for when options return; the game's own safe action
## (fallback, or null to wait) is reported separately. No option is chosen.
func _no_option(now: float, scores: Dictionary) -> Dictionary:
	var rec := {"t": now, "kind": "no_option", "option": null, "fallback": fallback, "retained": current, "score": null}
	if fallback != null:
		rec["text"] = "nothing is allowed: the game uses its safe action %s" % label(fallback)
	else:
		rec["text"] = "nothing is allowed: waits for the game"
	if current != null:
		rec["text"] += "; keeps %s for when options return" % label(current)
	_explain(rec, scores, {}, "no_legal_option")
	last_check = {"t": now, "kind": "no_option", "why": "no_legal_option"}
	_keep(rec)
	return rec

func _open_p(f, now: float, allowed):
	var sc = _score_or_null(f, allowed)
	if sc == null:
		push_error("JacBrain: no decision (the model, profile or features are unusable)")
		return null
	var scores: Dictionary = sc
	var live: Array = []
	for i in ids:
		if scores.has(i):
			live.append(i)
	if live.is_empty():
		return _no_option(now, scores)
	var util := utility(scores)
	var st := style
	var why := "best_utility"
	var pick = null
	if st["opening"] == "variety":
		var fair := []
		for i in live:
			if scores[i] >= float(st["fair_floor"]):
				fair.append(i)
		if not fair.is_empty():
			pick = _weighted(fair, util, 0.08)
			why = "variety"
	if pick == null:
		var best := -INF
		for i in live:
			best = maxf(best, util[i])
		if randf_() < float(st["wildcard"]):
			var pool := []
			for i in live:
				if util[i] >= best - float(st["reach"]):
					pool.append(i)
			pick = pool[randi_(pool.size())]
			why = "wildcard"
		else:
			pick = _sample(util, live, float(st["temperature"]))
	var rec := {"t": now, "kind": "open", "option": pick, "score": scores[pick],
		"text": "opens with %s (rates its chances at %d%%)" % [label(pick), _pct(scores[pick])]}
	var counter := _memory_counter_p(live)
	var window := 0.08 * (0.5 + _trait("counter_strength"))
	if not counter.is_empty() and float(util[counter[0]]) >= float(util[pick]) - window:
		pick = counter[0]
		rec = {"t": now, "kind": "counter", "option": pick, "score": scores[pick], "note": counter[1],
			"text": "opens with %s: you %s" % [label(pick), counter[1]]}
		why = "counter"
	_explain(rec, scores, util, why)
	current = pick
	last_switch = now
	next_think = now + float(st["rethink_every"])
	last_check = {"t": now, "kind": rec["kind"], "why": why}
	_keep(rec)
	return rec

func _think_p(f, now: float, allowed, can_switch: bool):
	if current == null:
		return _open_p(f, now, allowed)
	if allowed != null and not (current in allowed):
		var sc = _score_or_null(f, allowed)
		if sc == null:
			return null
		var scores: Dictionary = sc
		if scores.is_empty():
			return _no_option(now, scores)
		var util := utility(scores)
		var best = null
		for oid in ids:
			if util.has(oid) and (best == null or util[oid] > util[best]):
				best = oid
		var rec := {"t": now, "kind": "forced", "option": best, "score": scores[best], "from": current,
			"text": "changes to %s: %s is not available now (rates %s at %d%%)" % [label(best), label(current), label(best), _pct(scores[best])]}
		_explain(rec, scores, util, "forced")
		current = best
		last_switch = now
		next_think = now + float(style["rethink_every"])
		last_check = {"t": now, "kind": "forced", "why": "forced"}
		_keep(rec)
		return rec
	if float(style["rethink_every"]) <= 0.0:
		last_check = {"t": now, "kind": "hold", "why": "never_rethinks"}
		return null
	if now + TIME_EPS < next_think:
		last_check = {"t": now, "kind": "hold", "why": "waiting", "next_think": next_think}
		return null
	var sc2 = _score_or_null(f, allowed)
	if sc2 == null:
		return null  # refused features leave the clock as it was
	var scores2: Dictionary = sc2
	next_think = now + float(style["rethink_every"])
	var util2 := utility(scores2)
	var cur: float = util2.get(current, 0.0)
	var best2 = current
	var bu := cur
	for oid in ids:
		if util2.has(oid) and util2[oid] > bu:
			best2 = oid
			bu = util2[oid]
	var why = null
	if best2 == current:
		why = "current_is_best"
	elif bu - cur < float(style["margin"]):
		why = "margin_not_met"
	elif not can_switch:
		why = "game_blocked_switch"
	elif now - last_switch + TIME_EPS < float(style["commit"]):
		why = "commitment_lock"
	if why == null:
		var rec2 := {"t": now, "kind": "switch", "option": best2, "score": scores2[best2], "from": current,
			"from_score": scores2[current],
			"text": "changes to %s (rates it %d%% against %d%% for %s)" % [label(best2), _pct(scores2[best2]), _pct(scores2[current]), label(current)]}
		_explain(rec2, scores2, util2, "better_utility")
		current = best2
		last_switch = now
		last_check = {"t": now, "kind": "switch", "why": "better_utility"}
		_keep(rec2)
		return rec2
	if why == "commitment_lock":
		_look_at_unlock()
	last_check = {"t": now, "kind": "hold", "why": why, "best": best2, "gap": bu - cur,
		"commit_until": last_switch + float(style["commit"])}
	return null

func _trait(name: String) -> float:
	return float(JacPersonality.traits_of(profile)[name])

func _weighted(live: Array, util: Dictionary, temp: float) -> String:
	var best := -INF
	for i in live:
		best = maxf(best, util[i])
	var ws := []
	var total := 0.0
	for i in live:
		var w := exp((float(util[i]) - best) / temp)
		ws.append(w)
		total += w
	var r := randf_() * total
	for j in live.size():
		r -= ws[j]
		if r <= 0.0:
			return live[j]
	return live[live.size() - 1]

func _memory_counter_p(live: Array) -> Array:
	if not style["memory"] or memory == null or memory.matches < 2 or counters.is_empty():
		return []
	if randf_() < 0.35 * (1.5 - _trait("counter_strength")):
		return []
	for rule in counters:
		if float(memory.traits.get(rule["trait"], 0.0)) > float(rule.get("above", 0.5)):
			var opts := []
			for o in rule["options"]:
				if o in live:
					opts.append(o)
			if not opts.is_empty():
				return [opts[randi_(opts.size())], str(rule.get("note", "played this way before"))]
	return []

# --- saving a match in progress -----------------------------------------------------------------------------

func state() -> Dictionary:
	return {"current": current, "last_switch": last_switch, "next_think": next_think, "rng": _rng_s,
		"story": story.duplicate(true)}

func restore(d: Dictionary) -> void:
	# a save from a different model may name an option this one lacks: open afresh at the next think
	current = d.get("current", null)
	if current != null and not (current in ids):
		current = null
	last_switch = float(d.get("last_switch", -1e9))
	next_think = float(d.get("next_think", 0.0))
	_rng_s = int(d.get("rng", _rng_s))
	story = Array(d.get("story", [])).duplicate(true)
	while story.size() > STORY_MAX:
		story.pop_front()
