extends SceneTree
## Overnight self-play for balance testing and training logs, run from the command line:
##
##     godot --headless --path C:\MyGame -s res://addons/jac_game_brain/jac_autoplay.gd -- \
##         --runner res://ai/my_runner.gd --matches 2000 --out user://autoplay.jsonl --seed 1 --shard 0/4
##
## Your runner script (extends RefCounted) plays one match of your game without a screen:
##
##     func play_match(log: JacMatchLog, index: int, seed: int, tree: SceneTree) -> Dictionary:
##         # set up sides, tag them (log.set_tags), play, call log.row(...) as sides decide
##         return {"winner": "red", "length": 412.0}     # "winner": null for a draw
##
## and may declare its teams up front (default ["red", "blue"]; names must be unique and non-empty):
##
##     func teams(index: int) -> Array: return ["red", "blue"]
##
## play_match may await (to step scenes or physics). Each finished match is appended to the output as one JSON line,
## which the Games screen in Just Another Classifier reads for training and its Balance report. A summary of wins,
## draws and score by team and by side tag is printed at the end; a draw shares one point among the match's teams,
## as in the Balance report. --shard i/n plays every n-th match from i (0 <= i < n), so several processes can share
## one night; give each its own --out.
##
## Anything wrong (a missing or repeated --runner/--matches/--seed/--out/--shard value, a runner whose _init needs
## arguments or whose play_match(log, index, seed, tree) or teams(index) has the wrong arguments, a result without a
## winner or a positive numeric length, a repeated team) stops the run at once with an AUTOPLAY FAILED line and exit 1.

var _args := {}

func _initialize() -> void:
	_args = _parse(OS.get_cmdline_user_args())
	_run.call_deferred()

const STANDARD_FLAGS := ["runner", "matches", "seed", "out", "shard"]

## The standard flags each need one value and may be given once; anything else is left for the runner to read.
## A problem is returned under "_error".
static func _parse(argv: PackedStringArray) -> Dictionary:
	var out := {"matches": "100", "seed": "1", "out": "user://autoplay.jsonl", "shard": "0/1"}
	var given := {}
	var i := 0
	while i < argv.size():
		var a := argv[i]
		if not a.begins_with("--"):
			i += 1
			continue
		var key := a.substr(2)
		var has_value := i + 1 < argv.size() and not argv[i + 1].begins_with("--")
		if key in STANDARD_FLAGS:
			if not has_value:
				return {"_error": "%s needs a value" % a}
			if given.has(key):
				return {"_error": "%s is given more than once" % a}
			given[key] = true
		if has_value:
			out[key] = argv[i + 1]
			i += 2
		else:
			i += 1
	return out

## Why the runner script cannot be used, checked before anything is created or called, or "" when it is fine.
static func _runner_problem(script: Script) -> String:
	var methods := {}
	var level: Script = script
	while level != null:   # the runner's own methods first, then any script it extends
		for m in level.get_script_method_list():
			if not methods.has(m["name"]):
				methods[m["name"]] = m
		level = level.get_base_script()
	if methods.has("_init"):
		var init: Dictionary = methods["_init"]
		if init["args"].size() > init["default_args"].size():
			return "the runner's _init must take no arguments"
	if not methods.has("play_match") or methods["play_match"]["args"].size() != 4:
		return "the runner needs play_match(log, index, seed, tree), with four arguments"
	var args: Array = methods["play_match"]["args"]
	if not _arg_ok(args[0], [TYPE_OBJECT], ["", "JacMatchLog", "RefCounted", "Object"]) or not _arg_ok(args[1], [TYPE_INT], []) \
			or not _arg_ok(args[2], [TYPE_INT], []) or not _arg_ok(args[3], [TYPE_OBJECT], ["", "SceneTree", "MainLoop", "Object"]):
		return "play_match(log, index, seed, tree) takes a JacMatchLog, two whole numbers and the SceneTree; check its argument types"
	if methods.has("teams"):
		var teams_args: Array = methods["teams"]["args"]
		if teams_args.size() != 1 or not _arg_ok(teams_args[0], [TYPE_INT], []):
			return "the runner's teams(index) must take one whole-number argument"
	return ""

## An argument that is untyped, or typed as one of the allowed types (and, for objects, classes).
static func _arg_ok(arg: Dictionary, types: Array, classes: Array) -> bool:
	var t: int = arg["type"]
	if t == TYPE_NIL:
		return true
	if not (t in types):
		return false
	return t != TYPE_OBJECT or str(arg.get("class_name", "")) in classes

func _fail(message: String) -> void:
	printerr("AUTOPLAY FAILED: " + message)
	print("AUTOPLAY FAILED: " + message)
	quit(1)

static func _whole(text: String, allow_negative: bool) -> bool:
	var re := RegEx.create_from_string("^-?[0-9]+$" if allow_negative else "^[0-9]+$")
	return re.search(text) != null and text.length() <= 15

func _run() -> void:
	# arguments
	if _args.has("_error"):
		_fail(str(_args["_error"]))
		return
	var runner_path := str(_args.get("runner", ""))
	if runner_path == "" or not ResourceLoader.exists(runner_path):
		_fail("give --runner res://path/to/runner.gd")
		return
	var matches_text := str(_args["matches"])
	if not _whole(matches_text, false) or int(matches_text) <= 0:
		_fail("--matches must be a whole number above 0, not %s" % matches_text)
		return
	var seed_text := str(_args["seed"])
	if not _whole(seed_text, true):
		_fail("--seed must be a whole number, not %s" % seed_text)
		return
	var shard_re := RegEx.create_from_string("^([0-9]{1,6})/([0-9]{1,6})$")
	var shard_m := shard_re.search(str(_args["shard"]))
	if shard_m == null or int(shard_m.get_string(2)) <= 0 or int(shard_m.get_string(1)) >= int(shard_m.get_string(2)):
		_fail("--shard must be i/n with 0 <= i < n, not %s" % str(_args["shard"]))
		return
	var out_path := str(_args["out"])
	if out_path.strip_edges() == "":
		_fail("--out must name a file")
		return
	var total := int(matches_text)
	var base_seed := int(seed_text)
	var shard_i := int(shard_m.get_string(1))
	var shard_n := int(shard_m.get_string(2))
	# the runner
	var script = load(runner_path)
	if not (script is Script) or not script.can_instantiate():
		_fail("%s is not a script that can be created" % runner_path)
		return
	var runner_problem := _runner_problem(script)
	if runner_problem != "":
		_fail(runner_problem)
		return
	var runner = script.new()
	if runner == null:
		_fail("%s could not be created" % runner_path)
		return
	print("AUTOPLAY shard %d/%d of %d matches, seed %d -> %s" % [shard_i, shard_n, total, base_seed, ProjectSettings.globalize_path(out_path)])
	var played := 0
	var draws := 0
	var tallies := {}   # kind -> key -> value -> [wins, draws, score, sides]
	var started := Time.get_ticks_msec()
	for index in range(shard_i, total, shard_n):
		# spread seeds so neighbouring matches do not start alike
		var seed := base_seed * 1000003 + index * 7919
		var teams = runner.teams(index) if runner.has_method("teams") else ["red", "blue"]
		var problem := _teams_problem(teams)
		if problem != "":
			_fail("match %d: %s" % [index, problem])
			return
		var log := JacMatchLog.new("autoplay-%d-%d" % [base_seed, index], teams)
		log.match_tags["autoplay_seed"] = str(base_seed)
		var result = await runner.play_match(log, index, seed, self)
		problem = _result_problem(result, teams)
		if problem != "":
			_fail("match %d: %s" % [index, problem])
			return
		var winner = result["winner"]
		var length := float(result["length"])
		var err := log.append_to(out_path, winner, length)
		if err != OK:
			_fail("match %d could not be written (%s): %s" % [index, error_string(err), log.problem(winner, length)])
			return
		played += 1
		var draw: bool = winner == null
		if draw:
			draws += 1
		var n: int = teams.size()
		for t in teams:
			var won: bool = (not draw) and str(winner) == t
			var points: float = (1.0 / n) if draw else (1.0 if won else 0.0)
			_tally(tallies, "team", "team", t, won, draw, points)
			var tags: Dictionary = log.side_tags.get(t, {})
			for k in tags:
				_tally(tallies, "tag", str(k), str(tags[k]), won, draw, points)
		if played % 100 == 0:
			print("AUTOPLAY %d played (%.1f s)" % [played, (Time.get_ticks_msec() - started) / 1000.0])
	print("AUTOPLAY DONE %d matches, %d draws -> %s (%.1f s)" % [played, draws, ProjectSettings.globalize_path(out_path), (Time.get_ticks_msec() - started) / 1000.0])
	print("  score: a win is 1, a draw shares 1 point among the match's teams; even is 1 / teams")
	for kind in ["team", "tag"]:
		if not tallies.has(kind):
			continue
		var keys: Array = tallies[kind].keys()
		keys.sort()
		for key in keys:
			var values: Array = tallies[kind][key].keys()
			values.sort()
			for value in values:
				var w: Array = tallies[kind][key][value]
				var label: String = ("team " + str(value)) if kind == "team" else ("%s = %s" % [key, value])
				print("  %-28s won %5.1f%%, drew %5.1f%%, score %5.1f%% of %d sides" % [label, 100.0 * w[0] / w[3], 100.0 * w[1] / w[3], 100.0 * w[2] / w[3], int(w[3])])
	quit(0)

static func _teams_problem(teams) -> String:
	if not (teams is Array) or teams.size() < 2:
		return "teams() must return a list of at least two team names"
	var seen := {}
	for t in teams:
		if not (t is String) or str(t).strip_edges() == "":
			return "team names must be non-empty text"
		if seen.has(t):
			return "team %s is listed twice" % t
		seen[t] = true
	return ""

static func _result_problem(result, teams: Array) -> String:
	if not (result is Dictionary):
		return "play_match must return a Dictionary with winner and length"
	if not result.has("winner"):
		return "the result has no winner (use null for a draw)"
	var winner = result["winner"]
	if winner != null and not (winner is String and winner in teams):
		return "the winner %s is not one of the teams" % str(winner)
	var length = result.get("length")
	if not ((length is float or length is int) and is_finite(float(length)) and float(length) > 0.0):
		return "the length must be a positive number of seconds, not %s" % str(length)
	return ""

static func _tally(d: Dictionary, kind: String, key: String, value: String, won: bool, draw: bool, points: float) -> void:
	if not d.has(kind):
		d[kind] = {}
	if not d[kind].has(key):
		d[kind][key] = {}
	var w: Array = d[kind][key].get(value, [0.0, 0.0, 0.0, 0.0])
	if won:
		w[0] += 1.0
	if draw:
		w[1] += 1.0
	w[2] += points
	w[3] += 1.0
	d[kind][key][value] = w
