class_name JacRoster
extends RefCounted
## Rosters and coordinated groups (format jac-game-roster/1): many brains in one game, and the General. One
## JacRoster is one running team, the same as python/jac_game_brain/roster.py Team.
##
## A roster lists slots. Each slot is one bot: its own model, personality, difficulty, seed, decision interval and
## memory. A group puts a commander slot over member slots; the commander's current option is a directive that
## gives members bounded leans (at most DIRECTIVE_MAX of chance). The game still executes everything.
##
## Each step the team decides in a fixed order that never depends on registration order:
##     1. forced work (a slot whose current option is no longer allowed), always done
##     2. due work, oldest first, then commanders before members, then priority (high first), then slot id
##     3. at most `budget` optional decisions per step; the rest wait and go first next step (overdue)
## Resource requests are granted by priority, slot, resource, then smaller amount, counted in millionths, until a
## resource's budget for the step runs out. A directive holds only while its commander is observed this step and
## its current option is still allowed; otherwise members get no lean and their receipts say why it expired.
## A save (jac-game-team-state/1) is bound to its roster's slots and, when the host sets one, its binding.
##
##     var team := JacRoster.new(roster, {"red-general": general_model, ...}, {"red-general": JacPersonality.preset("general")})
##     var out := team.step(match_time, {"red-general": {"features": {...}, "allowed": [...]}, ...}, requests)
##     for d in out.decisions: if d.receipt: apply(d.slot, d.current)
##     save_game["team"] = team.state()      # later: team.restore(save_game["team"])

const ROSTER_FORMAT := "jac-game-roster/1"
const STATE_FORMAT := "jac-game-team-state/1"
const UNITS := 1000000  # resource amounts are counted in millionths
const LIMIT := 1000000000  # the largest amount, per-step limit and budget: every runtime counts it exactly
const DIRECTIVE_MAX := 0.25

var roster: Dictionary
var budget = null
var budget_given := false
var slots: Dictionary = {}      # slot id -> {"spec", "brain", "next", "due_since"}
var parent: Dictionary = {}     # member -> commander
var group_of: Dictionary = {}   # member -> its group
var directive: Dictionary = {}  # member -> {"from", "directive"} or {"from", "expired"} or null
var binding = null              # set by the host: resolved versions this team was built from
var t := 0.0
var obs: Dictionary = {}
var problems: Array = []        # why the roster or a slot's brain is unusable; empty when ready

## A slot's own seed from the roster seed and its id (never from its position in the list): a polynomial hash over
## the UTF-8 bytes of "<seed>:<slot>", modulo 2^31 - 1. Every product stays below 2^38, so all runtimes agree.
static func slot_seed(roster_seed, slot: String) -> int:
	var h := 7
	for b in ("%d:%s" % [int(roster_seed), slot]).to_utf8_buffer():
		h = (h * 131 + b) % 2147483647
	return h % 2000000000 + 1

## A resource amount in millionths (half rounds up), so sums are exact in every runtime.
static func units(v) -> int:
	return int(floor(float(v) * UNITS + 0.5))

## An amount as it is counted: the nearest whole number of millionths. A grant reports this value, so what is granted
## and what is taken from the budget are the same number.
static func counted(v) -> float:
	return floor(float(v) * UNITS + 0.5) / 1000000.0

## Whether an amount is a whole number of millionths, give or take one step of floating-point noise (0.1 + 0.2
## counts as 0.3; a value three steps away, such as 999999999.9999996, does not). Anything finer is refused: it could
## not be granted as asked.
static func whole_units(v) -> bool:
	return absf(float(v) - counted(v)) <= absf(float(v)) * 2.5e-16

static func _number(v) -> bool:
	return (v is float or v is int) and is_finite(float(v))

static func _whole(v) -> bool:
	return v is int or (v is float and is_finite(v) and v == floor(v))

static func _s(v) -> String:
	return "None" if v == null else str(v)

## Why a resource request is refused before ordering, or "".
static func request_problem(rq) -> String:
	if not (rq is Dictionary) or not (rq.get("slot") is String) or not (rq.get("resource") is String):
		return "invalid_request"
	var a = rq.get("amount")
	if not _number(a) or float(a) < 0.0 or float(a) > 1e9:
		return "invalid_amount"
	if not whole_units(a):
		return "invalid_amount"
	var p = rq.get("priority", 0)
	if not _number(p) or float(p) < 0.0:
		return "invalid_priority"
	return ""

## Problems as sentences: unknown fields, duplicate slots, groups naming missing slots, cycles. Empty when fine.
static func check_roster(r) -> Array:
	var out := []
	if not (r is Dictionary):
		return ["the roster is not an object"]
	if r.get("format") != ROSTER_FORMAT:
		out.append("format is not " + ROSTER_FORMAT)
	var sl = r.get("slots", [])
	if not (sl is Array) or sl.is_empty():
		out.append("slots must list at least one slot")
		return out
	var ids := []
	for s in sl:
		if not (s is Dictionary) or not (s.get("slot") is String) or s["slot"] == "":
			out.append("every slot needs a slot id")
			continue
		if s["slot"] in ids:
			out.append("slot %s appears twice" % s["slot"])
		ids.append(s["slot"])
		var d = s.get("difficulty", "normal")
		if not (d is String) or not (d in ["easy", "normal", "hard"]):
			out.append("slot %s: difficulty must be easy, normal or hard" % s["slot"])
		for k in ["every", "priority"]:
			if s.has(k) and (not (s[k] is float or s[k] is int) or float(s[k]) < 0.0):
				out.append("slot %s: %s must be a number, 0 or more" % [s["slot"], k])
		if s.has("seed") and not _whole(s["seed"]):
			out.append("slot %s: seed must be a whole number" % s["slot"])
	if r.has("budget") and r["budget"] != null and (not _whole(r["budget"]) or float(r["budget"]) < 1.0
			or float(r["budget"]) > LIMIT):
		out.append("budget must be a whole number from 1 to 1000000000")
	var res = r.get("resources", {})
	if res != null and not (res is Dictionary):
		out.append("resources must map names to {per_step}")
	else:
		var rd: Dictionary = res if res is Dictionary else {}
		var names_sorted := rd.keys()
		names_sorted.sort()
		for k in names_sorted:
			var v = rd[k]
			var ps = v.get("per_step") if v is Dictionary else null
			if not _number(ps) or float(ps) < 0.0 or float(ps) > LIMIT:
				out.append("resource %s: per_step must be a number from 0 to 1000000000" % str(k))
			elif not whole_units(ps):
				out.append("resource %s: per_step must be a whole number of millionths" % str(k))
	var par := {}
	var in_group := {}
	var names := []
	var groups = r.get("groups", [])
	if not (groups is Array):
		groups = []
	for g in groups:
		if not (g is Dictionary):
			out.append("every group needs a name")
			continue
		var gname = g.get("group")
		if not (gname is String) or gname == "":
			out.append("every group needs a name")
		elif gname in names:
			out.append("group %s appears twice" % gname)
		names.append(gname)
		var c = g.get("commander")
		if not (c in ids):
			out.append("group %s: commander %s is not a slot" % [_s(g.get("group")), _s(c)])
			continue
		var members = g.get("members", [])
		if not (members is Array):
			members = []
		for m in members:
			if not (m in ids):
				out.append("group %s: member %s is not a slot" % [_s(g.get("group")), _s(m)])
			elif m == c:
				out.append("group %s: %s cannot command itself" % [_s(g.get("group")), _s(m)])
			elif par.has(m) and par[m] != c:
				out.append("%s has two commanders (%s and %s)" % [_s(m), _s(par[m]), _s(c)])
			elif in_group.has(m):
				out.append("%s is in two groups (%s and %s)" % [_s(m), _s(in_group[m]), _s(gname)])
			else:
				par[m] = c
				in_group[m] = gname
		var dirs = g.get("directives")
		if dirs is Dictionary:
			for dname in dirs:
				var per = dirs[dname]
				if not (per is Dictionary):
					continue
				for m in per:
					var d = per[m]
					if not (m in members):
						out.append("group %s: directive %s names %s, who is not a member" % [_s(g.get("group")), str(dname), str(m)])
					if not (d is Dictionary):
						continue
					for k in ["prefer", "avoid"]:
						var leans = d.get(k)
						if not (leans is Dictionary):
							continue
						for o in leans:
							var v = leans[o]
							if not (v is float or v is int) or float(v) < 0.0 or float(v) > 1.0:
								out.append("group %s: %s %s for %s must be 0 to 1" % [_s(g.get("group")), k, str(o), str(m)])
	var starts := par.keys()
	starts.sort()
	for start in starts:
		var seen := [start]
		var cur = start
		while par.has(cur):
			cur = par[cur]
			if cur in seen:
				var chain := []
				for x in seen:
					chain.append(str(x))
				chain.append(str(cur))
				out.append("command cycle: " + " -> ".join(chain))
				break
			seen.append(cur)
	return out

## models, profiles, tags, memories and counters map slot id to that slot's inputs. A slot without a personality
## gets a neutral one (so it still takes directives). p_budget overrides the roster's budget: a whole number from 0 to
## 1000000000 (0: no limit); any other value leaves the team unusable, with the reason in problems.
func _init(p_roster: Dictionary, models: Dictionary, profiles: Dictionary = {}, p_tags: Dictionary = {},
		memories: Dictionary = {}, p_counters: Dictionary = {}, p_budget = null) -> void:
	problems = check_roster(p_roster)
	roster = p_roster
	if not problems.is_empty():
		for p in problems:
			push_error("JacRoster: unusable roster: " + str(p))
		return
	if p_budget != null and not (_num(p_budget) and _whole(p_budget) and float(p_budget) >= 0.0 and float(p_budget) <= LIMIT):
		problems = ["budget must be a whole number from 0 to 1000000000 (0 means no limit)"]
		push_error("JacRoster: " + problems[0])
		return
	budget = p_budget if p_budget != null else p_roster.get("budget")
	if budget != null:
		budget = int(budget)
		if budget == 0:
			budget = null  # an explicit 0 means no limit, here as in a save
	var seed = p_roster.get("seed", 1)
	for s in p_roster["slots"]:
		var sid: String = s["slot"]
		if not (models.get(sid) is Dictionary):
			problems.append("slot %s has no model" % sid)
			continue
		var prof = profiles.get(sid)
		if prof == null:
			prof = {"format": JacPersonality.PROFILE_FORMAT, "id": "neutral", "traits": {}}
		var mem = memories.get(sid)
		var slot_seed_v: int = int(s["seed"]) if s.has("seed") else slot_seed(seed, sid)
		var b := JacBrain.new(models[sid], s.get("difficulty", "normal"), slot_seed_v,
			JacMemory.new(mem) if mem is Dictionary and not mem.is_empty() else null, p_counters.get(sid),
			prof, p_tags.get(sid), s.get("fallback"), true)
		for p in b.problems:
			problems.append("slot %s: %s" % [sid, p])
		slots[sid] = {"spec": s, "brain": b, "next": 0.0, "due_since": null}
	budget_given = p_budget != null
	var groups = p_roster.get("groups", [])
	if groups is Array:
		for g in groups:
			for m in g.get("members", []):
				parent[m] = g["commander"]
				group_of[m] = g
	for p in problems:
		push_error("JacRoster: " + str(p))

## The brain of one slot (to read its story, trace or last_check), or null.
func brain(sid: String) -> JacBrain:
	return slots[sid]["brain"] if slots.has(sid) else null

func depth(sid) -> int:
	var d := 0
	while parent.has(sid):
		sid = parent[sid]
		d += 1
	return d

static func _less(a: Array, b: Array) -> bool:
	for i in mini(a.size(), b.size()):
		if a[i] < b[i]:
			return true
		if b[i] < a[i]:
			return false
	return a.size() < b.size()

func _order_key(sid: String) -> Array:
	var st: Dictionary = slots[sid]
	return [float(st["due_since"]), depth(sid), -float(st["spec"].get("priority", 0)), sid]

func _forced_key(sid: String) -> Array:
	return [depth(sid), -float(slots[sid]["spec"].get("priority", 0)), sid]

## Recomputes the member's directive lean from its commander's current option.
func _apply_directive(member: String) -> void:
	var b: JacBrain = slots[member]["brain"]
	var ex := {}
	var parts := {}
	for o in b.ids:
		ex[o] = 0.0
		parts[o] = {}
	var c = parent.get(member)
	var info = null
	if c != null:
		var cur = slots[c]["brain"].current
		var g: Dictionary = group_of[member]
		var co = obs.get(c)
		var expired = null
		if co == null:
			expired = "commander_not_observed"
		elif cur == null:
			expired = "commander_has_no_plan"
		elif co.get("allowed") != null and not (cur in co["allowed"]):
			expired = "commander_option_not_allowed"
		var d = null
		if expired == null:
			var dirs = g.get("directives")
			if dirs is Dictionary and dirs.get(cur) is Dictionary:
				d = dirs[cur].get(member)
		if expired != null:
			info = {"from": c, "expired": expired}
		if d is Dictionary and not d.is_empty():
			var pre = d.get("prefer")
			if pre is Dictionary:
				for o in pre:
					if ex.has(o):
						ex[o] += DIRECTIVE_MAX * float(pre[o])
						parts[o]["directive"] = float(parts[o].get("directive", 0.0)) + DIRECTIVE_MAX * float(pre[o])
			var avo = d.get("avoid")
			if avo is Dictionary:
				for o in avo:
					if ex.has(o):
						ex[o] -= DIRECTIVE_MAX * float(avo[o])
						parts[o]["directive"] = float(parts[o].get("directive", 0.0)) - DIRECTIVE_MAX * float(avo[o])
			info = {"from": c, "directive": cur}
	b.set_extra(ex, parts)
	directive[member] = info

## obs: {slot: {"features": ..., "allowed": [...], "can_switch": bool}}. Slots missing from obs are skipped this
## step (reported). Returns {"t", "decisions", "overdue", "skipped", "grants", "refused"}; each decision is
## {"slot", "receipt" (or null), "check", "current", "forced", "directive"}.
func step(now: float, p_obs: Dictionary, requests: Array = []) -> Dictionary:
	t = now
	obs = p_obs
	var out := {"t": now, "decisions": [], "overdue": [], "skipped": [], "grants": [], "refused": []}
	if not problems.is_empty():
		push_error("JacRoster: the team is unusable; see problems")
		return out
	var forced := []
	var due := []
	var sids := slots.keys()
	sids.sort()
	for sid in sids:
		var st: Dictionary = slots[sid]
		var o = p_obs.get(sid)
		if o == null:
			out["skipped"].append(sid)
			continue
		var b: JacBrain = st["brain"]
		var allowed = o.get("allowed")
		if b.current != null and allowed != null and not (b.current in allowed):
			forced.append(sid)
		elif now + JacBrain.TIME_EPS >= float(st["next"]):
			if st["due_since"] == null:
				st["due_since"] = now
			due.append(sid)
	forced.sort_custom(func(a, b): return _less(_forced_key(a), _forced_key(b)))
	due.sort_custom(func(a, b): return _less(_order_key(a), _order_key(b)))
	var limit: int = budget if budget != null else due.size()
	var run := forced + due.slice(0, limit)
	for sid in due.slice(limit):
		out["overdue"].append({"slot": sid, "due_since": slots[sid]["due_since"]})
	for sid in run:
		var st: Dictionary = slots[sid]
		var o: Dictionary = p_obs[sid]
		if parent.has(sid):
			_apply_directive(sid)
		var b: JacBrain = st["brain"]
		var r = b.think(o.get("features", {}), now, o.get("allowed"), bool(o.get("can_switch", true)))
		st["next"] = now + float(st["spec"].get("every", 0.0))
		st["due_since"] = null
		out["decisions"].append({"slot": sid, "receipt": r, "check": b.last_check, "current": b.current,
			"forced": sid in forced, "directive": directive.get(sid)})
	var gr := _grant(requests)
	out["grants"] = gr[0]
	out["refused"] = gr[1]
	return out

func _grant(requests: Array) -> Array:
	var left := {}
	var res = roster.get("resources")
	if res is Dictionary:
		for k in res:
			left[k] = units(res[k].get("per_step", 0.0))
	var grants := []
	var refused := []
	var valid := []
	for i in requests.size():
		var rq = requests[i]
		var bad := request_problem(rq)
		if bad != "":
			if rq is Dictionary:
				var copy: Dictionary = rq.duplicate()
				copy["reason"] = bad
				refused.append(copy)
			else:
				refused.append({"request": rq, "reason": bad})
		else:
			valid.append([-float(rq.get("priority", 0)), rq["slot"], rq["resource"], units(rq["amount"]), i, rq])
	valid.sort_custom(func(a, b): return _less(a.slice(0, 5), b.slice(0, 5)))
	for v in valid:
		var amt: int = v[3]
		var rq: Dictionary = v[5]
		var r: String = rq["resource"]
		if not left.has(r):
			var c1 := rq.duplicate()
			c1["reason"] = "unknown_resource"
			refused.append(c1)
		elif not slots.has(rq["slot"]):
			var c2 := rq.duplicate()
			c2["reason"] = "unknown_slot"
			refused.append(c2)
		elif amt <= int(left[r]):
			left[r] = int(left[r]) - amt
			var gr := rq.duplicate()
			gr["amount"] = float(amt) / 1000000.0  # the counted amount: what was taken from the budget
			grants.append(gr)
		else:
			var c3 := rq.duplicate()
			c3["reason"] = "budget_spent"
			c3["left"] = float(left[r]) / UNITS
			refused.append(c3)
	return [grants, refused]

## The whole team as a jac-game-team-state/1 Dictionary (save it with JSON; restore() reads it back).
func state() -> Dictionary:
	var sl := {}
	var sids := slots.keys()
	sids.sort()
	for sid in sids:
		var st: Dictionary = slots[sid]
		var b: JacBrain = st["brain"]
		sl[sid] = {"brain": b.state(), "next": st["next"], "due_since": st["due_since"],
			"memory": b.memory.to_dict() if b.memory != null else null}
	# budget is always written: 0 means no limit, so a save that lost the field is refused, never uncapped
	return {"format": STATE_FORMAT, "t": t, "budget": budget if budget != null else 0, "binding": binding, "slots": sl}

## Restores a save from state(). Refuses (returns the reason, changes nothing) a save from a different team: other
## slots, or another binding. Returns "" when restored.
func restore(d) -> String:
	var problem := restore_problem(d)
	if problem != "":
		var why := "incompatible save: " + problem
		push_warning("JacRoster: " + why)
		return why
	t = float(d.get("t", 0.0))
	if not budget_given:
		budget = int(d["budget"]) if int(d["budget"]) != 0 else null
	for sid in d["slots"]:
		var s: Dictionary = d["slots"][sid]
		var st: Dictionary = slots[sid]
		var b: JacBrain = st["brain"]
		b.restore(s["brain"])
		st["next"] = float(s.get("next", 0.0))
		st["due_since"] = s.get("due_since")
		b.memory = JacMemory.new(s["memory"]) if s.get("memory") != null else null
	return ""

func restore_problem(d) -> String:
	if not (d is Dictionary) or d.get("format") != STATE_FORMAT:
		return "not a %s save" % STATE_FORMAT
	var saved := []
	if d.get("slots") is Dictionary:
		saved = d["slots"].keys()
	saved.sort()
	var mine := slots.keys()
	mine.sort()
	if saved != mine:
		var missing := []
		var extra := []
		for s in mine:
			if not (s in saved):
				missing.append(s)
		for s in saved:
			if not (s in mine):
				extra.append(s)
		return "the save has different slots (missing: %s; not in this roster: %s)" % [
			", ".join(missing) if not missing.is_empty() else "none", ", ".join(extra) if not extra.is_empty() else "none"]
	if binding != null and not _same(d.get("binding"), binding):
		return "the save was made with other versions of this team's models, personalities or memories"
	# every field a restore reads is checked first, so a bad save is refused whole and changes nothing
	if not _num(d.get("t")):
		return "the save's time is not a number"
	if not (_num(d.get("budget")) and _whole(d["budget"]) and float(d["budget"]) >= 0.0 and float(d["budget"]) <= LIMIT):
		return "the save's budget is not a whole number from 0 to 1000000000 (0 means no limit)"
	for sid in saved:
		var why := _slot_problem(d["slots"][sid])
		if why != "":
			return "slot %s: %s" % [sid, why]
		var cur = d["slots"][sid]["brain"].get("current")
		if cur != null and not (cur in (slots[sid]["brain"] as JacBrain).ids):
			return "slot %s: the saved current option %s is not an option of this slot's model" % [sid, cur]
	return ""

static func _num(v) -> bool:
	return (v is int or v is float) and is_finite(float(v))

## What is wrong with one slot's saved record, or "".
static func _slot_problem(s) -> String:
	# The same checks, in the same order, in every runtime. A save always has next and the brain's last_switch,
	# next_think, rng and story; current, due_since and memory may be absent or null.
	if not (s is Dictionary):
		return "the record is not an object"
	if not _num(s.get("next")):
		return "next is not a number"
	if s.get("due_since") != null and not _num(s["due_since"]):
		return "due_since is not a number"
	var b = s.get("brain")
	if not (b is Dictionary):
		return "there is no brain state"
	if b.get("current") != null and not (b["current"] is String):
		return "the brain's current option is not text"
	if not _num(b.get("last_switch")):
		return "the brain's last_switch is not a number"
	if not _num(b.get("next_think")):
		return "the brain's next_think is not a number"
	var rng = b.get("rng")
	if not (_num(rng) and _whole(rng) and float(rng) >= 1.0 and float(rng) < float(JacBrain.RNG_M)):
		return "the brain's rng is not a whole number from 1 to 2147483646"
	if not (b.get("story") is Array):
		return "the brain's story is not a list"
	for e in b["story"]:
		if not (e is Dictionary):
			return "the brain's story has an entry that is not an object"
	var m = s.get("memory")
	if m != null:
		if not (m is Dictionary):
			return "memory is not an object"
		if m.get("matches") != null and not (_num(m["matches"]) and _whole(m["matches"]) and float(m["matches"]) >= 0.0):
			return "memory matches is not a whole number"
		var tr = m.get("traits")
		if tr != null:
			if not (tr is Dictionary):
				return "memory traits is not an object"
			for k in tr:
				if not (_num(tr[k]) and float(tr[k]) >= 0.0 and float(tr[k]) <= 1.0):
					return "a memory trait is not a number from 0 to 1"
	return ""

## Equal as JSON values: whole numbers and decimals with the same value match (a save read back from JSON turns 1
## into 1.0), objects by key and arrays by position.
static func _same(a, b) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b)
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size():
			return false
		for k in a:
			if not b.has(k) or not _same(a[k], b[k]):
				return false
		return true
	if a is Array and b is Array:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not _same(a[i], b[i]):
				return false
		return true
	return typeof(a) == typeof(b) and a == b
