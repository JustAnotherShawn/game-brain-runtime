class_name JacMatchLog
extends RefCounted
## Writes match logs in the format the Games screen of Just Another Classifier reads: one JSON line per match.
##
##     var log := JacMatchLog.new("match-%d" % match_id, ["red", "blue"])
##     log.set_tags("red", {"start": "north"})                # optional: groups for the balance report
##     log.row("red", match_time, brain.current, features)   # whenever a side decides, and every 30 s or so
##     ...
##     log.append_to("user://matches.jsonl", winner_team, match_length)   # winner "" or null for a draw
##
## Every team is listed even if it records no rows, so the winner is always one of them.
##
## Team records (2.0): a side played by several agents gives each row its actor (log.row(team, t, option, x, k)),
## a match id unique per game, seed and seats (JacMatchLog.unique_id), and a pair tag that groups paired or
## seat-swapped matches (log.set_pair). JacSim's training records are written with append_training.

var match_id: String
var teams: Array = []
var rows: Dictionary = {}       # team -> Array of rows
var fixed: Dictionary = {}      # team -> option played all match long (ladder matches)
var labels: Dictionary = {}
var match_tags: Dictionary = {}  # the match as a whole, e.g. {"map": "islands"}; the balance report filters by these
var side_tags: Dictionary = {}   # team -> {"start": "north", "faction": "DIR"}; the balance report groups by these

func _init(id: String, p_teams: Array) -> void:
	match_id = id
	for t in p_teams:
		teams.append(str(t))
		rows[str(t)] = []

## One decision: the option this side plays from now on and the features it could see. actor (0, 1, ...) names the
## agent of a team side that decided (leave it out for a side with one agent). Returns false (and logs nothing) when
## a value is not a finite number or the option id has other characters than letters, digits and _.
func row(team: String, t: float, option: String, features: Dictionary, actor: int = -1) -> bool:
	if not rows.has(team):
		push_error("JacMatchLog: unknown team %s" % team)
		return false
	var re := RegEx.create_from_string("^[A-Za-z0-9_]+$")
	if re.search(option) == null:
		push_error("JacMatchLog: option %s: use letters, digits and _" % option)
		return false
	var list: Array = rows[team]
	if not is_finite(t) or t < 0.0 or (not list.is_empty() and t < float(list.back()["t"])):
		push_error("JacMatchLog: row time must be a number of seconds, not before the side's last row")
		return false
	var x := {}
	for k in features:
		var v = features[k]
		if not ((v is float or v is int) and is_finite(float(v))):
			push_error("JacMatchLog: feature %s is not a finite number" % k)
			return false
		x[str(k)] = float(v)
	var r := {"t": t, "option": option, "x": x}
	if actor >= 0:
		r["actor"] = actor
	rows[team].append(r)
	return true

## Groups paired or seat-swapped matches for the balance report (the "pair" match tag).
func set_pair(pair: String) -> void:
	match_tags["pair"] = pair

## A match id unique per game, seed and seats: <game>-s<seed>-<hash of the labels joined by "|">, the same id every
## runtime gives the same match (see JacSim.label for the labels of starter agents).
static func unique_id(game_id: String, seed: int, labels: Array) -> String:
	var parts := []
	for l in labels:
		parts.append(str(l))
	return "%s-s%d-%d" % [game_id, seed, JacRoster.slot_seed(seed, "|".join(parts))]

## A JacSim training record (rec["training"]) as one JSON line, numbers written to parse back exactly.
static func training_line(training: Dictionary) -> String:
	return JSON.stringify(training, "", false, true)

## Appends a JacSim training record to a JSONL file (created if missing). Returns OK, ERR_INVALID_PARAMETER for a
## record without match, sides and length, or the file error.
static func append_training(path: String, training: Dictionary) -> Error:
	if not (training.get("match") is String) or not (training.get("sides") is Array) or not (training.get("length") is float or training.get("length") is int):
		push_error("JacMatchLog: not a training record (match, sides and length are needed)")
		return ERR_INVALID_PARAMETER
	return _append_line(path, training_line(training))

## Labels a side for the balance report, e.g. set_tags("red", {"start": "north", "faction": "DIR"}). It replaces that
## team's tags. Values are non-empty text or whole numbers below 1e15 (written without a decimal point, as the Luau
## writer does); write any other number as text in a fixed form, such as "0.33". Returns false (and sets nothing)
## for an unknown team or an empty or unsupported value.
func set_tags(team: String, tags: Dictionary) -> bool:
	if not rows.has(team):
		push_error("JacMatchLog: unknown team %s" % team)
		return false
	var clean := {}
	for k in tags:
		var v := tag_text(tags[k])
		if v == "":
			push_error("JacMatchLog: tag %s needs a non-empty text or number value" % str(k))
			return false
		clean[str(k)] = v
	side_tags[team] = clean
	return true

## A tag value as text: non-empty strings as they are, whole numbers below 1e15 without a decimal point; "" for
## anything else.
static func tag_text(v) -> String:
	if v is String or v is StringName:
		return "" if String(v).strip_edges() == "" else String(v)
	if v is int:
		# both bounds directly: absi() of the lowest 64-bit integer overflows to itself
		return str(v) if v > -1000000000000000 and v < 1000000000000000 else ""
	if v is float and is_finite(v) and v == floorf(v) and absf(v) < 1e15:
		return str(int(v))
	return ""

## Marks a side that played one option all match long (a ladder match). Its rows are not learned from.
func set_fixed(team: String, option: String) -> void:
	fixed[team] = option

## Why finish() would refuse this winner and length, or "" when they are fine.
func problem(winner, length: float) -> String:
	if winner != null and str(winner) != "" and not (str(winner) in teams):
		return "winner %s is not one of the teams" % str(winner)
	var last := 0.0
	for t in teams:
		if not rows[t].is_empty():
			last = maxf(last, float(rows[t].back()["t"]))
	if not is_finite(length) or length <= 0.0 or length < last:
		return "length must be a positive number of seconds, at least the last row's time"
	return ""

## The match as one JSON line, or "" (with an error) when the winner or length is refused. winner: one of the
## teams, or null or "" for a draw.
func finish(winner, length: float) -> String:
	var why := problem(winner, length)
	if why != "":
		push_error("JacMatchLog: " + why)
		return ""
	var sides := []
	for t in teams:
		var side := {"team": t, "rows": rows[t]}
		if fixed.has(t):
			side["fixed"] = fixed[t]
			side["learn"] = false
		if side_tags.has(t):
			side["tags"] = side_tags[t]
		sides.append(side)
	var w = null if winner == null or str(winner) == "" else str(winner)
	var rec := {"match": match_id, "winner": w, "length": length, "sides": sides}
	if not labels.is_empty():
		rec["labels"] = labels
	if not match_tags.is_empty():
		var mt := {}
		for k in match_tags:
			var v := tag_text(match_tags[k])
			if v != "":
				mt[str(k)] = v
		rec["tags"] = mt
	return JSON.stringify(rec, "", true, true)

## Appends the finished match to a JSONL file (created if missing). Returns OK, ERR_INVALID_PARAMETER (nothing
## written) for a refused winner or length, or the file error.
func append_to(path: String, winner, length: float) -> Error:
	var line := finish(winner, length)
	if line == "":
		return ERR_INVALID_PARAMETER
	return _append_line(path, line)

static func _append_line(path: String, line: String) -> Error:
	var dir := path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(path, FileAccess.READ_WRITE) if FileAccess.file_exists(path) else FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.seek_end()
	f.store_line(line)
	f.close()
	return OK
