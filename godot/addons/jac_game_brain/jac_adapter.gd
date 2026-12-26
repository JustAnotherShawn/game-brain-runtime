extends SceneTree
## Tournament adapter (jac-game-adapter/1): plays a starter game with this add-on's interpreter for the arena and
## match play of Just Another Classifier. One JSON object per line on stdin and stdout:
##
##     app  -> {"type":"hello","protocol":"jac-game-adapter/1"}
##     here -> {"type":"game","id":"racing","name":"Racing","sides":2,"agents_per_side":1,"options":[...],
##              "features":[...],"tick":1.0,"length":36.0,"exclusive":[...],"team_features":false}
##     app  -> {"type":"start","seed":7}
##     here -> {"type":"observe","t":0.0,"acting":[0,1],"seats":{"0:0":{"features":{...},"allowed":[...]}, ...}}
##     app  -> {"type":"act","choices":{"0:0":"push","1:0":"cruise"}}
##             ... observe and act repeat ...
##     here -> {"type":"end","t":36.0,"winner":0,"scores":[1.2,1.1],"log":[...]}
##
## Run it headless, without the engine banner on stdout:
##
##     godot --headless --no-header --path C:\MyGame -s res://addons/jac_game_brain/jac_adapter.gd -- --starter racing
##
## --starter takes the id of a starter that ships with the add-on (racing, strategy, rpg, sports, survival, trading,
## cards) or a path to a jac-game-starter/1 file. --log FILE appends every line in and out to FILE (for debugging).
## Only protocol lines go to stdout; problems go to stderr, and the process exits 2 on a protocol error, 0 at the end
## of a match or when the app closes stdin. Choices from seats that are not acting, or not allowed now, are refused
## by the interpreter and listed in the end message's log. Team games (agents_per_side above 1) offer each agent the
## options allowed before its teammates choose. The mate_<option> features agents decide on follow the match runner's
## rule (JacSim, the app, JacStarter.observe_agent): a teammate that acts earlier in the tick counts with the choice it
## made this tick, one that acts later with the option the game accepted at its last turn. This adapter can only
## send one observation per tick, before anyone chooses, so the values it sends count every teammate by the option it
## played last tick; the app, which builds the tick's choices agent by agent, gives each agent the rule's values.

const PROTOCOL := "jac-game-adapter/1"
const EMPTY_READ_WAIT_MS := 8000

var spec: Dictionary = {}
var m: JacStarter = null
var buf := ""
var log_path := ""
var feature_names: Array = []
var ids: Array = []

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var starter := ""
	var i := 0
	while i < args.size():
		if args[i] == "--starter" and i + 1 < args.size():
			starter = args[i + 1]
			i += 2
		elif args[i] == "--log" and i + 1 < args.size():
			log_path = args[i + 1]
			i += 2
		else:
			i += 1
	if starter == "":
		_fail("give --starter ID (one of %s) or --starter PATH.json" % ", ".join(JacStarter.builtin_ids()))
		return
	spec = JacStarter.load_builtin(starter)
	var problems := JacStarter.check_starter(spec)
	if spec.is_empty() or not problems.is_empty():
		_fail("the starter %s cannot be played: %s" % [starter, "; ".join(problems)])
		return
	ids = spec["options"].keys()
	ids.sort()
	for o in spec.get("observations", []):
		feature_names.append(o["feature"])
	if _team_features():
		for o in ids:
			feature_names.append("mate_" + o)
	_serve()

## Options one agent per side may hold at a time; the app applies this between teammates inside a tick.
func _exclusive_ids() -> Array:
	var out := []
	for o in ids:
		if bool(spec["options"][o].get("exclusive", false)):
			out.append(o)
	return out

func _team_features() -> bool:
	return bool(spec.get("team_features", false)) and int(spec.get("agents_per_side", 1)) > 1

func _fail(message: String) -> void:
	printerr("jac_adapter: " + message)
	_trace("ERR " + message)
	quit(2)

func _trace(line: String) -> void:
	if log_path == "":
		return
	var f := FileAccess.open(log_path, FileAccess.READ_WRITE) if FileAccess.file_exists(log_path) else FileAccess.open(log_path, FileAccess.WRITE)
	if f != null:
		f.seek_end()
		f.store_line(line)
		f.close()

func _send(v: Dictionary) -> void:
	var line := JSON.stringify(v, "", false, true)
	_trace("OUT " + line)
	print(line)

## The next message, or null at the end of input. Reads whatever stdin has and takes complete JSON lines.
func _recv():
	while true:
		var nl := buf.find("\n")
		while nl >= 0:
			var line := buf.substr(0, nl).strip_edges()
			buf = buf.substr(nl + 1)
			if line != "":
				return _parse(line)
			nl = buf.find("\n")
		# a read may hand over a whole line without its newline: take it once it parses
		if buf.strip_edges() != "":
			var j := JSON.new()
			if j.parse(buf.strip_edges()) == OK:
				buf = ""
				_trace("IN  " + JSON.stringify(j.data, "", false, true))
				return j.data
		var chunk := OS.read_string_from_stdin(1 << 20)
		if chunk == "":
			# on Windows a pipe read can come back empty while the app is still connected: wait and read again, and
			# take the input as closed only after several seconds of nothing (the app ends each match by closing it)
			var waited := 0
			while chunk == "" and waited < EMPTY_READ_WAIT_MS:
				OS.delay_msec(20)
				waited += 20
				chunk = OS.read_string_from_stdin(1 << 20)
			if chunk == "":
				if buf.strip_edges() != "":
					return _parse(buf.strip_edges())
				return null
		buf += chunk
	return null

func _parse(line: String):
	_trace("IN  " + line)
	var j := JSON.new()
	if j.parse(line) != OK:
		return {"type": "_bad", "why": "not JSON: " + j.get_error_message()}
	return j.data

func _serve() -> void:
	while true:
		var msg = _recv()
		if msg == null:
			quit(0)
			return
		if not (msg is Dictionary):
			_fail("expected a JSON object")
			return
		match str(msg.get("type", "")):
			"hello":
				if msg.get("protocol") != PROTOCOL:
					_fail("this adapter speaks %s, not %s" % [PROTOCOL, str(msg.get("protocol"))])
					return
				_send({"type": "game", "id": spec["id"], "name": spec.get("name", spec["id"]),
					"sides": int(spec.get("sides", 2)), "agents_per_side": int(spec.get("agents_per_side", 1)),
					"options": ids, "features": feature_names, "tick": float(spec.get("tick", 1.0)),
					"length": float(spec.get("length", 60.0)), "exclusive": _exclusive_ids(),
					"team_features": _team_features()})
			"start":
				var seed = msg.get("seed")
				if not (seed is float or seed is int):
					_fail("start needs a whole-number seed")
					return
				m = JacStarter.new(spec, int(seed))
				if _report():
					quit(0)
					return
			"act":
				if m == null:
					_fail("act before start")
					return
				var choices := {}
				var given = msg.get("choices", {})
				if given is Dictionary:
					for k in given:
						if given[k] is String:
							choices[str(k)] = given[k]
				m.step(choices)
				if _report():
					quit(0)
					return
			"_bad":
				_fail(str(msg.get("why")))
				return
			_:
				_fail("unexpected message type %s" % str(msg.get("type")))
				return

## Sends the next observation, or the end of the match. Returns true at the end.
func _report() -> bool:
	if m.over:
		var r := m.result()
		_send({"type": "end", "t": m.t, "winner": m.winner, "scores": r["scores"], "log": m.log})
		return true
	var aps := m.agents_per_side
	var seats := {}
	var acting := m.acting()
	for i in acting:
		var f := m.observe(i)
		for k in aps:
			var feats := f.duplicate()
			if _team_features():
				for o in ids:
					var c := 0
					for j in aps:
						if j != k and m.choice[i][j] == o:
							c += 1
					feats["mate_" + o] = float(c)
			seats["%d:%d" % [i, k]] = {"features": feats, "allowed": m.allowed(i, k, [])}
	_send({"type": "observe", "t": m.t, "acting": acting, "seats": seats})
	return false
