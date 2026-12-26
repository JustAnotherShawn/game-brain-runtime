class_name JacStarter
extends RefCounted
## Portable starter games (format jac-game-starter/1): one JSON specification runs the same game in every runtime
## of Just Another Classifier's game brain. One JacStarter is one match, the same as python/jac_game_brain/starter.py.
##
## Expressions: a number, {"var": x}, {"other": x}, {"shared": x}, {"time": true}, {"seat": true}, {"round_share":
## true}, {"round_winners": true}, {"add"|"mul"|"min"|"max": [...]}, {"sub"|"div": [a, b]} (division by 0 gives 0),
## {"clamp": [x, lo, hi]}, {"gte"|"lte"|"gt"|"lt"|"eq": [a, b]}, {"if": [cond, then, else]}, {"rand": [lo, hi]}.
## Effects: {"target": "self"|"other"|"shared"|"all_others", "var": x, "add"|"set"|"mul": expr}, applied in order.
##
## One tick: choices are checked (refused ones are logged); acting sides' options apply in initiative order (an
## option that no longer qualifies fizzles; an acting agent left without an option runs missed_turn); then
## interactions, upkeep phases (every side runs phase 1, then phase 2, ...), the round showdown, events, cooldowns
## and the end check. Dice: one stream per kind (action, world, event) per seat plus a shared stream, each seeded
## with JacRoster.slot_seed(seed, "<kind>:<seat>") or "<kind>:shared".
##
##     var m := JacStarter.new(spec, seed)
##     while not m.over:
##         var choices := {}
##         for i in m.acting():
##             var allowed := m.allowed(i)
##             choices["%d:0" % i] = my_pick(m.observe(i), allowed)
##         m.step(choices)
##     print(m.result())
##
## Team starters (agents_per_side above 1): give agents 0, 1, ... of a side their own features with
## observe_agent(i, k, choices), which adds mate_<option> (teammates holding each option) by the match runner's rule,
## and offer allowed(i, k, taken) with the exclusive options teammates took this tick:
##
##     for i in m.acting():
##         var taken := []
##         for k in m.agents_per_side:
##             var allowed := m.allowed(i, k, taken)
##             var pick = my_pick(m.observe_agent(i, k, choices), allowed)
##             choices["%d:%d" % [i, k]] = pick
##             if m.spec["options"][pick].get("exclusive", false):
##                 taken.append(pick)

const STARTER_FORMAT := "jac-game-starter/1"
const KINDS := ["action", "world", "event"]

var spec: Dictionary
var streams: Dictionary = {}    # kind -> [JacRng per seat..., shared JacRng]
var kind := "world"
var rng: JacRng
var round_share := 0.0
var round_winners := 0.0
var n := 2
var agents_per_side := 1
var tick := 1.0
var length := 60.0
var t := 0.0
var side: Array = []            # per seat: {var: value}
var shared: Dictionary = {}
var cooldown: Array = []        # [seat][agent] -> {option: ticks left}
var choice: Array = []          # [seat][agent] -> option or null (this tick's executed choices)
var submitted: Array = []       # [seat][agent] -> the option accepted at that agent's last turn, or null (before any
                                # fizzle; what teammates' mate_<option> features count, see observe_agent)
var events: Dictionary = {}     # event id -> ticks left
var over := false
var winner = null
var turn := 0
var log: Array = []
var problems: Array = []

func _init(p_spec: Dictionary, seed: int) -> void:
	problems = check_starter(p_spec)
	for p in problems:
		push_error("JacStarter: " + str(p))
	spec = p_spec
	n = int(spec.get("sides", 2))
	for k in KINDS:
		var list := []
		for i in n:
			list.append(JacRng.new(JacRoster.slot_seed(seed, "%s:%d" % [k, i])))
		list.append(JacRng.new(JacRoster.slot_seed(seed, "%s:shared" % k)))
		streams[k] = list
	kind = "world"
	rng = streams["world"][n]
	agents_per_side = int(spec.get("agents_per_side", 1))
	tick = float(spec.get("tick", 1.0))
	length = float(spec.get("length", 60.0))
	var st = spec.get("state", {})
	var sh = spec.get("shared", {})
	for i in n:
		var d := {}
		if st is Dictionary:
			for k in st:
				d[k] = float(st[k].get("init", 0.0))
		side.append(d)
	if sh is Dictionary:
		for k in sh:
			shared[k] = float(sh[k].get("init", 0.0))
	for i in n:
		var cd := []
		var ch := []
		for k in agents_per_side:
			cd.append({})
			ch.append(null)
		cooldown.append(cd)
		choice.append(ch)
		submitted.append(ch.duplicate())
	if not problems.is_empty():
		over = true
		return
	# the deal: shared setup first (a kickoff coin), then each seat's setup in order (world dice)
	_apply(spec.get("setup_shared", []), 0, true)
	for i in n:
		_apply(spec.get("setup", []), i)

## The folder of starter games that ships with the add-on (seven specifications and their sample models).
static func builtin_dir() -> String:
	return (JacStarter as GDScript).resource_path.get_base_dir().path_join("starters")

## The ids of the starter games that ship with the add-on, sorted.
static func builtin_ids() -> Array:
	var out := []
	for f in DirAccess.get_files_at(builtin_dir()):
		if f.ends_with(".json"):
			out.append(f.get_basename())
	out.sort()
	return out

## A starter that ships with the add-on by id ("racing", "strategy", ...), or a path to a specification file.
static func load_builtin(id_or_path: String) -> Dictionary:
	if id_or_path.ends_with(".json"):
		return load_spec(id_or_path)
	return load_spec(builtin_dir().path_join(id_or_path + ".json"))

## The sample model for a starter that ships with the add-on: {"model": jac-game-brain/1 model, "tags": option
## tags for personalities}, or {} when there is none.
static func sample_model(id: String) -> Dictionary:
	var path := builtin_dir().path_join("models").path_join(id + ".json")
	if not FileAccess.file_exists(path):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (d is Dictionary) or not (d.get("model") is Dictionary):
		return {}
	var prov = d.get("provenance", {})
	var tags = prov.get("tags", {}) if prov is Dictionary else {}
	return {"model": d["model"], "tags": tags if tags is Dictionary else {}}

## Reads a starter specification file (res://, user:// or an absolute path); {} with an error if unreadable.
static func load_spec(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		push_error("JacStarter: no starter file at %s" % path)
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (d is Dictionary):
		push_error("JacStarter: could not read %s" % path)
		return {}
	return d

# -- expressions ---------------------------------------------------------------------------------------------

func other_of(i: int) -> int:
	if n == 2:
		return 1 - i
	# several opponents: "other" is the leading opponent by the specification's score variable
	var key: String = spec["leader_var"]
	var best := -1
	for j in n:
		if j != i and (best < 0 or float(side[j].get(key, 0.0)) > float(side[best].get(key, 0.0))):
			best = j
	return best

func ev(e, i: int) -> float:
	if e is bool:
		return 1.0 if e else 0.0
	if e is float or e is int:
		return float(e)
	if not (e is Dictionary) or e.size() != 1:
		push_error("JacStarter: bad expression %s" % str(e))
		return 0.0
	var op: String = e.keys()[0]
	var a = e[op]
	match op:
		"var":
			return float(side[i].get(a, 0.0))
		"other":
			return float(side[other_of(i)].get(a, 0.0))
		"shared":
			return float(shared.get(a, 0.0))
		"time":
			return t
		"seat":
			return float(i)
		"round_share":
			return round_share
		"round_winners":
			return round_winners
		"add":
			var v := 0.0
			for x in a:
				v += ev(x, i)
			return v
		"mul":
			var v := 1.0
			for x in a:
				v *= ev(x, i)
			return v
		"sub":
			var x0 := ev(a[0], i)
			return x0 - ev(a[1], i)
		"div":
			var d := ev(a[1], i)
			return 0.0 if d == 0.0 else ev(a[0], i) / d
		"min":
			var vals := []
			for x in a:
				vals.append(ev(x, i))
			var m: float = vals[0]
			for v in vals:
				if v < m:
					m = v
			return m
		"max":
			var vals := []
			for x in a:
				vals.append(ev(x, i))
			var m: float = vals[0]
			for v in vals:
				if v > m:
					m = v
			return m
		"clamp":
			var x := ev(a[0], i)
			var lo := ev(a[1], i)
			var hi := ev(a[2], i)
			return lo if x < lo else (hi if x > hi else x)
		"gte", "lte", "gt", "lt", "eq":
			var x := ev(a[0], i)
			var y := ev(a[1], i)
			var r := false
			match op:
				"gte": r = x >= y
				"lte": r = x <= y
				"gt": r = x > y
				"lt": r = x < y
				"eq": r = x == y
			return 1.0 if r else 0.0
		"if":
			return ev(a[1], i) if ev(a[0], i) != 0.0 else ev(a[2], i)
		"rand":
			var lo := ev(a[0], i)
			var hi := ev(a[1], i)
			return lo + (hi - lo) * rng.randf()
	push_error("JacStarter: unknown expression %s" % op)
	return 0.0

# -- what a brain sees and may do ----------------------------------------------------------------------------

## The side's features for side i: {name: value} (every agent of a side sees these).
func observe(i: int, _k: int = 0) -> Dictionary:
	var out := {}
	for o in spec.get("observations", []):
		out[o["feature"]] = ev(o["expr"], i)
	return out

## Everything agent k of side i sees, exactly as the match runner (JacSim, the app) gives it: the side's features
## and, in a team starter with team_features (sports), mate_<option> for every option: how many teammates hold it.
## A teammate that acts earlier in this tick (lower agent index) counts with the choice it made this tick (pass the
## choices you are building for this tick, {"i:j": option}; a teammate with no choice yet counts as none); a teammate
## that acts later counts with the option the game accepted at its last turn (before any fizzle). Call it for agents
## 0, 1, ... in order, adding each agent's choice to `now` before observing the next.
func observe_agent(i: int, k: int, now: Dictionary = {}) -> Dictionary:
	var out := observe(i, k)
	if not (bool(spec.get("team_features", false)) and agents_per_side > 1):
		return out
	var ids: Array = spec["options"].keys()
	ids.sort()
	for o in ids:
		var c := 0
		for j in agents_per_side:
			if j == k:
				continue
			var role = now.get("%d:%d" % [i, j]) if j < k else submitted[i][j]
			if role == o:
				c += 1
		out["mate_" + o] = float(c)
	return out

## The options agent k of side i may choose now, sorted. taken: exclusive options teammates already took.
func allowed(i: int, k: int = 0, taken: Array = []) -> Array:
	if not (i in acting()):
		return []
	var out := []
	var opts: Dictionary = spec["options"]
	var keys := opts.keys()
	keys.sort()
	for oid in keys:
		var o: Dictionary = opts[oid]
		if int(cooldown[i][k].get(oid, 0)) > 0:
			continue
		var blocked := false
		for r in o.get("requires", []):
			if ev(r, i) == 0.0:
				blocked = true
				break
		if blocked:
			continue
		if o.get("exclusive", false) and oid in taken:
			continue
		out.append(oid)
	return out

## Which sides act this tick, in the order their choices resolve.
func acting() -> Array:
	if spec.get("turn_based", false):
		return [turn % n]
	var first: int = int(floor(t / tick + 0.5)) % n
	var out := []
	for j in n:
		out.append((first + j) % n)
	return out

# -- one tick ------------------------------------------------------------------------------------------------

func _apply(effects, i: int, is_shared: bool = false) -> void:
	rng = streams[kind][n if is_shared else i]
	if not (effects is Array):
		return
	for f in effects:
		var tgt: String = f.get("target", "self")
		var targets := []
		match tgt:
			"self":
				targets = [i]
			"other":
				targets = [other_of(i)]
			"all_others":
				for j in n:
					if j != i:
						targets.append(j)
			"shared":
				targets = [-1]
			_:
				push_error("JacStarter: bad target %s" % tgt)
				return
		for j in targets:
			var store: Dictionary = shared if j < 0 else side[j]
			var var_name: String = f["var"]
			var old := float(store.get(var_name, 0.0))
			var new_v := 0.0
			if f.has("set"):
				new_v = ev(f["set"], i)
			elif f.has("add"):
				new_v = old + ev(f["add"], i)
			elif f.has("mul"):
				new_v = old * ev(f["mul"], i)
			else:
				push_error("JacStarter: an effect needs set, add or mul")
				return
			var defs = spec.get("shared" if j < 0 else "state", {})
			var rng_def = defs.get(var_name, {}) if defs is Dictionary else {}
			if rng_def is Dictionary:
				if rng_def.has("min"):
					new_v = maxf(new_v, float(rng_def["min"]))
				if rng_def.has("max"):
					new_v = minf(new_v, float(rng_def["max"]))
			store[var_name] = new_v

## choices: {"side:agent": option} for this tick only; an agent with no choice does nothing. A choice from a side
## that is not acting, or one not allowed now, is refused (logged, does nothing). Returns true when it is over.
func step(choices: Dictionary) -> bool:
	if over:
		return true
	var act := acting()
	choice = []
	for i in n:
		var row := []
		for k in agents_per_side:
			row.append(null)
		choice.append(row)
	for i in n:
		var taken := []
		for k in agents_per_side:
			var key := "%d:%d" % [i, k]
			if not choices.has(key):
				continue
			var oid = choices[key]
			if not (i in act) or not (oid in allowed(i, k, taken)):
				log.append({"t": t, "refused": key, "option": oid})
				continue
			choice[i][k] = oid
			if spec["options"][oid].get("exclusive", false):
				taken.append(oid)
	for i in act:
		for k in agents_per_side:
			submitted[i][k] = choice[i][k]
	kind = "action"
	for i in act:
		for k in agents_per_side:
			var oid = choice[i][k]
			if oid == null:
				continue
			var o: Dictionary = spec["options"][oid]
			var fizz := false
			for r in o.get("requires", []):
				if ev(r, i) == 0.0:
					fizz = true
					break
			if fizz:
				choice[i][k] = null
				log.append({"t": t, "fizzled": "%d:%d" % [i, k], "option": oid})
				continue
			_apply(o.get("effects", []), i)
			if o.get("cooldown", 0):
				cooldown[i][k][oid] = int(o["cooldown"]) + 1
	var missed = spec.get("missed_turn", [])
	if missed is Array and not missed.is_empty():
		for i in act:
			for k in agents_per_side:
				if choice[i][k] == null:
					_apply(missed, i)
					log.append({"t": t, "missed_turn": "%d:%d" % [i, k]})
	for rule in spec.get("interactions", []):
		var a = rule["when"][0]
		var b = rule["when"][1]
		for i in act:
			for j in n:
				if i == j:
					continue
				if a in choice[i] and b in choice[j]:
					_apply(rule.get("effects", []), i)
	kind = "world"
	for phase in upkeep_phases(spec):
		for i in n:
			_apply(phase, i)
	var rnd = spec.get("round")
	if rnd is Dictionary and (int(floor(t / tick + 0.5)) + 1) % int(rnd["every"]) == 0:
		_showdown(rnd)
	kind = "event"
	var dice: JacRng = streams["event"][n]
	for e in spec.get("events", []):
		var eid: String = e["id"]
		if int(events.get(eid, 0)) > 0:
			events[eid] = int(events[eid]) - 1
			if events[eid] == 0:
				_apply(e.get("end", []), 0, true)
		elif dice.randf() < float(e["chance"]):
			events[eid] = int(e.get("duration", 1))
			_apply(e.get("start", []), 0, true)
	kind = "world"
	for i in n:
		for k in agents_per_side:
			var cd: Dictionary = cooldown[i][k]
			for oid in cd.keys():
				cd[oid] = int(cd[oid]) - 1
				if cd[oid] <= 0:
					cd.erase(oid)
	if spec.get("turn_based", false):
		turn += 1
	t += tick
	_check_end()
	return over

## End of a round: the eligible seats with the highest rank win and share the award (round_share); then every seat
## runs the reset effects, then the shared reset.
func _showdown(rnd: Dictionary) -> void:
	var ranks := []
	for i in n:
		if ev(rnd.get("eligible", 1), i) != 0.0:
			ranks.append([ev(rnd["rank"], i), i])
	var top := []
	if not ranks.is_empty():
		var best: float = ranks[0][0]
		for r in ranks:
			if r[0] > best:
				best = r[0]
		for r in ranks:
			if r[0] == best:
				top.append(r[1])
	round_winners = float(top.size())
	round_share = 1.0 / top.size() if not top.is_empty() else 0.0
	for w in top:
		_apply(rnd.get("award", []), w)
	log.append({"t": t, "round_winners": top})
	for i in n:
		_apply(rnd.get("reset", []), i)
	_apply(rnd.get("reset_shared", []), 0, true)
	round_share = 0.0
	round_winners = 0.0

func _any(conds, i: int) -> bool:
	if conds is Array:
		for c in conds:
			if ev(c, i) != 0.0:
				return true
	return false

## Every side is checked together: one winner wins; with two sides, one loser loses; several winners (unless the
## score separates them), or every side losing at once, is a draw.
func _check_end() -> void:
	var end = spec.get("end", {})
	if not (end is Dictionary):
		end = {}
	var won := []
	var lost := []
	for i in n:
		if _any(end.get("win_if", []), i):
			won.append(i)
	for i in n:
		if _any(end.get("lose_if", []), i):
			lost.append(i)
	if not won.is_empty():
		over = true
		winner = won[0] if won.size() == 1 else _best(won)
		return
	if not lost.is_empty():
		var alive := []
		for i in n:
			if not (i in lost):
				alive.append(i)
		if alive.size() <= 1:
			over = true
			winner = alive[0] if not alive.is_empty() else null
			return
	if t >= length:
		over = true
		var sc = end.get("score")
		if sc != null:
			var vals := []
			for i in n:
				vals.append(ev(sc, i))
			var best: float = vals[0]
			for v in vals:
				if v > best:
					best = v
			var leaders := []
			for i in n:
				if vals[i] == best:
					leaders.append(i)
			winner = leaders[0] if leaders.size() == 1 else null
		else:
			winner = null

func _best(seats: Array):
	var sc = spec.get("end", {}).get("score")
	if sc == null:
		return null
	var vals := []
	for i in seats:
		vals.append([ev(sc, i), i])
	var best: float = vals[0][0]
	for v in vals:
		if v[0] > best:
			best = v[0]
	var top := []
	for v in vals:
		if v[0] == best:
			top.append(v[1])
	return top[0] if top.size() == 1 else null

## {"winner": seat or null, "length", "scores", "state", "shared"}.
func result() -> Dictionary:
	var end = spec.get("end", {})
	var sc = end.get("score") if end is Dictionary else null
	var scores := []
	for i in n:
		scores.append(ev(sc, i) if sc != null else null)
	var st := []
	for s in side:
		st.append(s.duplicate())
	return {"winner": winner, "length": t, "scores": scores, "state": st, "shared": shared.duplicate()}

## Upkeep as phases: a list of effect lists, or one flat list (a single phase).
static func upkeep_phases(p_spec: Dictionary) -> Array:
	var u = p_spec.get("upkeep", [])
	if not (u is Array) or u.is_empty():
		return []
	if u[0] is Array:
		return u
	return [u]

# -- checks --------------------------------------------------------------------------------------------------

const _ARITY := {"add": [1, -1], "mul": [1, -1], "min": [1, -1], "max": [1, -1], "sub": [2, 2], "div": [2, 2],
	"gte": [2, 2], "lte": [2, 2], "gt": [2, 2], "lt": [2, 2], "eq": [2, 2], "clamp": [3, 3], "if": [3, 3],
	"rand": [2, 2]}

static func _has_rand(e) -> bool:
	if e is Dictionary:
		if e.has("rand"):
			return true
		for v in e.values():
			if _has_rand(v):
				return true
	elif e is Array:
		for v in e:
			if _has_rand(v):
				return true
	return false

static func _is_num(v) -> bool:
	return v is float or v is int

## Problems as sentences; an empty Array means the specification can be played.
static func check_starter(s) -> Array:
	var out := []
	if not (s is Dictionary):
		return ["the specification is not an object"]
	if s.get("format") != STARTER_FORMAT:
		out.append("format is not " + STARTER_FORMAT)
	var opts = s.get("options")
	if not (opts is Dictionary) or opts.is_empty():
		out.append("options must hold at least one option")
	var obs = s.get("observations")
	if not (obs is Array) or obs.is_empty():
		out.append("observations must name at least one feature")
	var sides = s.get("sides", 2)
	var sides_ok: bool = _is_num(sides) and float(sides) == floor(float(sides)) and float(sides) >= 2 and float(sides) <= 8
	if not sides_ok:
		out.append("sides must be 2 to 8")
	var idp := RegEx.create_from_string("^[a-z0-9][a-z0-9_-]{0,63}$")
	if opts is Dictionary:
		for oid in opts:
			if not (oid is String) or idp.search(oid) == null:
				out.append("option id \"%s\" must be lower-case letters, digits, - or _ (up to 64)" % str(oid))
	var fixed := []
	if opts is Dictionary:
		for oid in opts:
			if opts[oid] is Dictionary:
				fixed.append(["requires", opts[oid].get("requires", [])])
	var obs_exprs := []
	if obs is Array:
		for o in obs:
			if o is Dictionary:
				obs_exprs.append(o.get("expr"))
	fixed.append(["observations", obs_exprs])
	var end = s.get("end", {}) if s.get("end") is Dictionary else {}
	fixed.append(["end", [end.get("win_if", []), end.get("lose_if", []), end.get("score")]])
	var rnd = s.get("round") if s.get("round") is Dictionary else {}
	fixed.append(["round rank and eligible", [rnd.get("rank"), rnd.get("eligible")]])
	for f in fixed:
		if _has_rand(f[1]):
			out.append("%s must not draw random numbers (only effects, events and rounds may)" % f[0])
	out.append_array(_check_names(s))
	if sides_ok and int(sides) > 2 and not s.has("leader_var"):
		out.append("leader_var is required with more than two sides")
	for k in ["tick", "length"]:
		var v = s.get(k, 1)
		if not _is_num(v) or float(v) <= 0.0:
			out.append("%s must be a positive number" % k)
	return out

static func _check_expr(e, state: Dictionary, sh: Dictionary, where: String, out: Array) -> void:
	if e is bool or _is_num(e):
		return
	if not (e is Dictionary) or e.size() != 1:
		out.append("%s: an expression is a number or an object with one operation" % where)
		return
	var op = e.keys()[0]
	var a = e[op]
	if op == "var" or op == "other":
		if not state.has(a):
			out.append("%s: %s \"%s\" is not in state" % [where, op, str(a)])
	elif op == "shared":
		if not sh.has(a):
			out.append("%s: shared \"%s\" is not in shared" % [where, str(a)])
	elif op in ["time", "seat", "round_share", "round_winners"]:
		if not (a is bool and a == true):
			out.append("%s: %s takes true" % [where, op])
	elif _ARITY.has(op):
		var lo: int = _ARITY[op][0]
		var hi: int = _ARITY[op][1]
		if not (a is Array) or a.size() < lo or (hi >= 0 and a.size() > hi):
			out.append("%s: %s takes %s arguments" % [where, op, str(lo) if lo == hi else "%d or more" % lo])
			return
		for x in a:
			_check_expr(x, state, sh, where, out)
	else:
		out.append("%s: unknown operation \"%s\"" % [where, str(op)])

static func _check_effects(effects, state: Dictionary, sh: Dictionary, where: String, out: Array) -> void:
	if not (effects is Array):
		out.append("%s: effects must be a list" % where)
		return
	for f in effects:
		if not (f is Dictionary):
			out.append("%s: an effect must be an object" % where)
			continue
		var tgt = f.get("target", "self")
		if not (tgt in ["self", "other", "shared", "all_others"]):
			out.append("%s: target \"%s\" is not self, other, shared or all_others" % [where, str(tgt)])
			continue
		var names: Dictionary = sh if tgt == "shared" else state
		if not names.has(f.get("var")):
			out.append("%s: var \"%s\" is not in %s" % [where, str(f.get("var")), "shared" if tgt == "shared" else "state"])
		var ops := []
		for k in ["set", "add", "mul"]:
			if f.has(k):
				ops.append(k)
		if ops.size() != 1:
			out.append("%s: an effect needs exactly one of set, add or mul" % where)
			continue
		_check_expr(f[ops[0]], state, sh, where, out)

## Every expression is well formed and every name it reads or writes is declared.
static func _check_names(s: Dictionary) -> Array:
	var out := []
	var state: Dictionary = s["state"] if s.get("state") is Dictionary else {}
	var sh: Dictionary = s["shared"] if s.get("shared") is Dictionary else {}
	for d in [state, sh]:
		for name in d:
			var v = d[name]
			if not (v is Dictionary):
				out.append("state \"%s\" must be an object" % str(name))
				continue
			for k in ["init", "min", "max"]:
				if v.has(k) and (v[k] is bool or not _is_num(v[k])):
					out.append("state \"%s\": %s must be a number" % [str(name), k])
	if s.has("leader_var") and not state.has(s["leader_var"]):
		out.append("leader_var \"%s\" is not in state" % str(s["leader_var"]))
	var opts: Dictionary = s["options"] if s.get("options") is Dictionary else {}
	for oid in opts:
		var o = opts[oid]
		if not (o is Dictionary):
			out.append("option \"%s\" must be an object" % str(oid))
			continue
		for r in o.get("requires", []):
			_check_expr(r, state, sh, "option %s requires" % oid, out)
		_check_effects(o.get("effects", []), state, sh, "option %s" % oid, out)
		if o.has("cooldown"):
			var c = o["cooldown"]
			if c is bool or not _is_num(c) or float(c) != floor(float(c)) or float(c) < 0.0:
				out.append("option %s: cooldown must be a whole number of ticks" % oid)
	for r in s.get("interactions", []):
		var w = r.get("when") if r is Dictionary else null
		var good: bool = w is Array and w.size() == 2
		if good:
			for x in w:
				if not opts.has(x):
					good = false
		if not good:
			out.append("an interaction's when must name two options")
			continue
		_check_effects(r.get("effects", []), state, sh, "interaction %s/%s" % [w[0], w[1]], out)
	var u = s.get("upkeep", [])
	if u is Array and not u.is_empty() and u[0] is Array:
		for ph in u.size():
			_check_effects(u[ph], state, sh, "upkeep phase %d" % (ph + 1), out)
	else:
		_check_effects(u, state, sh, "upkeep", out)
	_check_effects(s.get("setup", []), state, sh, "setup", out)
	_check_effects(s.get("missed_turn", []), state, sh, "missed_turn", out)
	_check_effects(s.get("setup_shared", []), state, sh, "setup_shared", out)
	for e in s.get("events", []):
		if not (e is Dictionary) or not (e.get("id") is String):
			out.append("an event needs an id")
			continue
		var c = e.get("chance")
		if c is bool or not _is_num(c) or float(c) < 0.0 or float(c) > 1.0:
			out.append("event %s: chance must be 0 to 1" % e["id"])
		var d = e.get("duration", 1)
		if d is bool or not _is_num(d) or float(d) != floor(float(d)) or float(d) < 1.0:
			out.append("event %s: duration must be a whole number of ticks, at least 1" % e["id"])
		for k in ["start", "end"]:
			_check_effects(e.get(k, []), state, sh, "event %s %s" % [e["id"], k], out)
	var rnd = s.get("round")
	if rnd != null:
		var ev_ok: bool = rnd is Dictionary and _is_num(rnd.get("every")) and not (rnd.get("every") is bool) \
			and float(rnd["every"]) == floor(float(rnd["every"])) and float(rnd["every"]) >= 1.0
		if not ev_ok:
			out.append("round.every must be a whole number of ticks, at least 1")
		else:
			_check_expr(rnd.get("rank"), state, sh, "round rank", out)
			_check_expr(rnd.get("eligible", 1), state, sh, "round eligible", out)
			for k in ["award", "reset", "reset_shared"]:
				_check_effects(rnd.get(k, []), state, sh, "round %s" % k, out)
	for o in s.get("observations", []):
		if not (o is Dictionary) or not (o.get("feature") is String):
			out.append("an observation needs a feature name")
			continue
		_check_expr(o.get("expr"), state, sh, "observation %s" % o["feature"], out)
	var end = s.get("end", {}) if s.get("end") is Dictionary else {}
	for k in ["win_if", "lose_if"]:
		for c in end.get(k, []):
			_check_expr(c, state, sh, "end %s" % k, out)
	if end.get("score") != null:
		_check_expr(end["score"], state, sh, "end score", out)
	return out
