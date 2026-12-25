class_name JacPersonality
extends RefCounted
## Personalities and difficulty (format jac-game-profile/1), the same as python/jac_game_brain/personality.py.
##
## A personality changes how a brain uses the model, never the model's estimates:
##     raw(o)      the model's chance of winning with option o (unchanged, always in the receipt)
##     adjust(o)   the personality's lean towards o, from the developer's option tags (aggression, risk)
##     utility(o)  raw(o) + adjust(o): what the brain ranks and samples
##
## Difficulty is separate and combines in a fixed order of precedence:
##     1. the difficulty preset (easy, normal, hard), its timings scaled by the model's pace
##     2. the personality's multipliers (patience, adaptability, switching, variety)
##     3. explicit timing overrides in seconds (profile.timing), never pace-scaled, and memory_mode
##     4. bounds (no negative timing, sampling settings kept in range)
##
##     var profile := JacPersonality.preset("survivor")
##     profile["prefer"] = {"cruise": 0.5}
##     var brain := JacBrain.new(model, "normal", seed, null, null, profile)

const PROFILE_FORMAT := "jac-game-profile/1"
const TRAITS := ["aggression", "risk", "patience", "adaptability", "switching", "variety", "memory", "counter_strength"]
const NEUTRAL := {"aggression": 0.5, "risk": 0.5, "patience": 0.5, "adaptability": 0.5, "switching": 0.5,
	"variety": 0.5, "memory": 0.0, "counter_strength": 0.5}
## How far a trait at its extreme can move a fully tagged option, in chance-of-winning units.
const LEAN := {"aggression": 0.2, "risk": 0.15}
const PREFER_MAX := 0.15
const PRESET_IDS := ["aggressor", "strategist", "survivor", "gambler", "rival", "general"]

const PRESETS := {
	"aggressor": {"name": "Aggressor", "summary": "Commits early to attacking plans and presses its advantage.",
		"traits": {"aggression": 0.9, "risk": 0.65, "patience": 0.3, "adaptability": 0.5,
			"switching": 0.6, "variety": 0.4, "memory": 0.0, "counter_strength": 0.5}},
	"strategist": {"name": "Strategist", "summary": "Weighs the long game, holds a plan and changes only for a clear gain.",
		"traits": {"aggression": 0.5, "risk": 0.35, "patience": 0.8, "adaptability": 0.7,
			"switching": 0.3, "variety": 0.3, "memory": 0.3, "counter_strength": 0.5}},
	"survivor": {"name": "Survivor", "summary": "Plays safe, protects what it has and avoids risky plans.",
		"traits": {"aggression": 0.15, "risk": 0.1, "patience": 0.65, "adaptability": 0.55,
			"switching": 0.5, "variety": 0.3, "memory": 0.0, "counter_strength": 0.5}},
	"gambler": {"name": "Gambler", "summary": "Takes long shots, varies its openings and switches on a hunch.",
		"traits": {"aggression": 0.6, "risk": 0.95, "patience": 0.25, "adaptability": 0.4,
			"switching": 0.75, "variety": 0.95, "memory": 0.0, "counter_strength": 0.5}},
	"rival": {"name": "Rival", "summary": "Learns the player's habits (memory the game keeps) and opens with counters.",
		"traits": {"aggression": 0.55, "risk": 0.5, "patience": 0.5, "adaptability": 0.85,
			"switching": 0.6, "variety": 0.5, "memory": 1.0, "counter_strength": 0.85}},
	"general": {"name": "General", "summary": "Balanced commander that sets directives for specialist roles.",
		"traits": {"aggression": 0.5, "risk": 0.45, "patience": 0.6, "adaptability": 0.6,
			"switching": 0.45, "variety": 0.35, "memory": 0.2, "counter_strength": 0.5},
		"coordinates": true},
}

static func _num(v) -> bool:
	return (v is float or v is int) and is_finite(float(v))

## A fresh, editable profile from a named preset; {} (with an error) for an unknown name.
static func preset(pid: String) -> Dictionary:
	if not PRESETS.has(pid):
		push_error("JacPersonality: unknown personality %s: use %s" % [pid, ", ".join(PRESET_IDS)])
		return {}
	var p: Dictionary = PRESETS[pid]
	var out := {"format": PROFILE_FORMAT, "id": pid, "name": p["name"], "base": pid,
		"traits": Dictionary(p["traits"]).duplicate(), "prefer": {}, "avoid": {}, "timing": {}}
	if p.get("coordinates", false):
		out["coordinates"] = true
	return out

## Problems that make a profile unusable, as plain sentences; an empty Array means it is fine. option_ids (an Array
## or Dictionary of the model's options) also checks that prefer and avoid name real options.
static func check_profile(profile, option_ids = null) -> Array:
	var out := []
	if not (profile is Dictionary):
		return ["the profile is not an object"]
	if str(profile.get("format", "")) != PROFILE_FORMAT or not (profile.get("format") is String):
		out.append("format is not " + PROFILE_FORMAT)
	var traits = profile.get("traits", {})
	if not (traits is Dictionary):
		out.append("traits must be an object")
		return out
	for k in traits:
		var v = traits[k]
		if not (str(k) in TRAITS):
			out.append("unknown trait %s" % str(k))
		elif not _num(v) or float(v) < 0.0 or float(v) > 1.0:
			out.append("trait %s must be a number from 0 to 1" % str(k))
	for key in ["prefer", "avoid"]:
		var d = profile.get(key, {})
		if not (d is Dictionary):
			out.append("%s must map options to strengths from 0 to 1" % key)
			continue
		for oid in d:
			var v = d[oid]
			if not _num(v) or float(v) < 0.0 or float(v) > 1.0:
				out.append("%s strength for %s must be a number from 0 to 1" % [key, str(oid)])
			elif option_ids != null and not (oid in option_ids):
				out.append("%s names %s, which the model does not have" % [key, str(oid)])
	var pre = profile.get("prefer", {})
	var avo = profile.get("avoid", {})
	if pre is Dictionary and avo is Dictionary:
		var both := []
		for oid in pre:
			if avo.has(oid):
				both.append(str(oid))
		both.sort()
		for oid in both:
			out.append("%s is both preferred and avoided: keep it in one list" % oid)
	var mode = profile.get("memory_mode", "auto")
	if not (mode is String) or not (mode in ["auto", "on", "off"]):
		out.append("memory_mode must be auto, on or off")
	var timing = profile.get("timing", {})
	if not (timing is Dictionary):
		out.append("timing must be an object")
	else:
		for k in timing:
			var v = timing[k]
			if not (str(k) in ["rethink_every", "commit"]):
				out.append("unknown timing %s: use rethink_every or commit" % str(k))
			elif v != null and (not _num(v) or float(v) < 0.0):
				out.append("timing %s must be a number of seconds, 0 or more" % str(k))
	return out

## Every trait, with neutral values for the ones the profile leaves out.
static func traits_of(profile: Dictionary) -> Dictionary:
	var t := NEUTRAL.duplicate()
	var given = profile.get("traits")
	if given is Dictionary:
		for k in given:
			if str(k) in TRAITS:
				t[str(k)] = float(given[k])
	return t

## Difficulty style (already pace-scaled) plus the personality, in the order of precedence above.
static func apply_profile(base_style: Dictionary, profile: Dictionary, difficulty_memory: bool) -> Dictionary:
	var t := traits_of(profile)
	var st := base_style.duplicate()
	st["rethink_every"] = float(st["rethink_every"]) * (1.5 - t["adaptability"])
	st["commit"] = float(st["commit"]) * (0.25 + 1.5 * t["patience"])
	st["margin"] = float(st["margin"]) * (0.2 + 1.6 * (1.0 - t["switching"]))
	st["wildcard"] = minf(0.9, float(st["wildcard"]) * 2.0 * t["variety"])
	st["temperature"] = float(st["temperature"]) * (0.5 + t["variety"])
	var mode = profile.get("memory_mode", "auto")
	if mode == "off":
		st["memory"] = false  # memory-off play, even on Hard
	elif mode == "on":
		st["memory"] = true
	else:
		st["memory"] = bool(difficulty_memory or t["memory"] > 0.0)
	var timing = profile.get("timing")
	if timing is Dictionary:
		for k in ["rethink_every", "commit"]:
			if timing.get(k) != null:
				st[k] = float(timing[k])
	st["rethink_every"] = maxf(0.0, float(st["rethink_every"]))
	st["commit"] = maxf(0.0, float(st["commit"]))
	st["margin"] = maxf(0.0, float(st["margin"]))
	st["temperature"] = maxf(1e-4, float(st["temperature"]))
	return st

## Per option, the personality's lean and where it comes from: {option: {"total": x, "parts": {...}}}.
static func adjustments(profile: Dictionary, tags, ids: Array) -> Dictionary:
	var t := traits_of(profile)
	var prefer = profile.get("prefer")
	var avoid = profile.get("avoid")
	if not (prefer is Dictionary):
		prefer = {}
	if not (avoid is Dictionary):
		avoid = {}
	var all_tags: Dictionary = tags if tags is Dictionary else {}
	var out := {}
	for oid in ids:
		var tg = all_tags.get(oid, {})
		if not (tg is Dictionary):
			tg = {}
		var parts := {}
		for tname in ["aggression", "risk"]:
			var lean := float(tg.get(tname, 0.0))
			var v: float = float(LEAN[tname]) * (float(t[tname]) - 0.5) * 2.0 * lean
			if v != 0.0:
				parts[tname] = v
		if prefer.has(oid):
			parts["prefer"] = PREFER_MAX * float(prefer[oid])
		if avoid.has(oid):
			parts["avoid"] = -PREFER_MAX * float(avoid[oid])
		var total := 0.0
		for k in parts:
			total += float(parts[k])
		out[oid] = {"total": total, "parts": parts}
	return out
