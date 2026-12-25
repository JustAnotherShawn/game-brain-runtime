extends SceneTree
## The tutorial race as a tournament game (jac-game-adapter/1), so the arena and match play of Just Another
## Classifier can play it (docs/tutorials/your-own-game-in-tournaments.md). The game keeps its own rules; the app
## sends the choices for both cars. One JSON object per line on stdin and stdout:
##
##     app  -> {"type":"hello","protocol":"jac-game-adapter/1"}
##     here -> {"type":"game","id":"tutorial-race",...}
##     app  -> {"type":"start","seed":7}
##     here -> {"type":"observe","t":0,"acting":[0,1],"seats":{"0:0":{"features":{...},"allowed":[...]},"1:0":{...}}}
##     app  -> {"type":"act","choices":{"0:0":"push","1:0":"cruise"}}
##             ... observe and act repeat ...
##     here -> {"type":"end","t":27,"winner":1,"scores":[1.017,1.022],"log":[...]}
##
## Run it headless, without the engine banner on stdout:
##     godot --headless --no-header --path C:\MyGame -s res://tutorial_bot/race_adapter.gd
## Seat 0 drives the car that starts at 0.0, seat 1 the car that starts at 0.02. A choice that is not allowed now is
## refused (listed in the end message's log) and the car keeps its last option if it still can, otherwise cruises.

const TwoCarRace := preload("two_car_race.gd")
const PROTOCOL := "jac-game-adapter/1"
const OPTIONS := ["cruise", "defend", "overtake", "pit", "push"]
const FEATURES := ["gap", "leading", "speed", "time", "tyre", "wet"]
const EMPTY_READ_WAIT_MS := 8000

var race: RefCounted = null
var events: Array = []   # refused choices and missed turns, for the end message
var buf := ""

func _initialize() -> void:
	while true:
		var msg = _recv()
		if msg == null:
			quit(0)   # the app closed stdin
			return
		if not (msg is Dictionary):
			_fail("expected a JSON object")
			return
		match str(msg.get("type", "")):
			"hello":
				if msg.get("protocol") != PROTOCOL:
					_fail("this game speaks %s" % PROTOCOL)
					return
				_send({"type": "game", "id": "tutorial-race", "name": "Tutorial race", "sides": 2, "agents_per_side": 1,
					"options": OPTIONS, "features": FEATURES, "tick": 1, "length": TwoCarRace.LENGTH})
			"start":
				race = TwoCarRace.new(int(msg.get("seed", 1)))
				events.clear()
				_observe()
			"act":
				if race == null:
					_fail("act before start")
					return
				var given = msg.get("choices", {})
				var choices: Dictionary = given if given is Dictionary else {}
				var a := _choice(choices, "0:0", race.bot, race.rival)
				var b := _choice(choices, "1:0", race.rival, race.bot)
				race.step(a, b)
				if race.over:
					var w: String = race.winner()
					_send({"type": "end", "t": race.t, "winner": 0 if w == "bot" else (1 if w == "rival" else null),
						"scores": [race.bot["progress"], race.rival["progress"]], "log": events})
					quit(0)
					return
				_observe()
			"_bad":
				_fail(str(msg.get("why")))
				return
			_:
				_fail("unexpected message %s" % str(msg.get("type")))
				return

func _observe() -> void:
	_send({"type": "observe", "t": race.t, "acting": [0, 1], "seats": {
		"0:0": {"features": race.features(race.bot, race.rival), "allowed": _sorted(race.allowed(race.bot, race.rival))},
		"1:0": {"features": race.features(race.rival, race.bot), "allowed": _sorted(race.allowed(race.rival, race.bot))},
	}})

## The option a seat plays this tick: its choice if allowed, else its last option if allowed, else cruise.
func _choice(choices: Dictionary, seat: String, me: Dictionary, other: Dictionary) -> String:
	var ok: Array = race.allowed(me, other)
	var c = choices.get(seat)
	if c is String and c in ok:
		return c
	if c == null:
		events.append({"t": race.t, "missed_turn": seat})
	else:
		events.append({"t": race.t, "refused": seat, "option": str(c)})
	return me["option"] if me["option"] in ok else "cruise"

static func _sorted(a: Array) -> Array:
	var out := a.duplicate()
	out.sort()
	return out

func _send(v: Dictionary) -> void:
	print(JSON.stringify(v, "", false, true))

func _fail(message: String) -> void:
	printerr("race_adapter: " + message)
	quit(2)

## The next message, or null when the input ends. On Windows a pipe read can come back empty while the app is
## still connected, so an empty read waits a little and tries again before taking the input as closed.
func _recv():
	while true:
		var nl := buf.find("\n")
		if nl >= 0:
			var line := buf.substr(0, nl).strip_edges()
			buf = buf.substr(nl + 1)
			if line != "":
				var j := JSON.new()
				return j.data if j.parse(line) == OK else {"type": "_bad", "why": "not JSON: " + line}
			continue
		if buf.strip_edges() != "":
			var whole := JSON.new()   # a read may hand over a whole line without its newline
			if whole.parse(buf.strip_edges()) == OK:
				buf = ""
				return whole.data
		var chunk := OS.read_string_from_stdin(1 << 20)
		var waited := 0
		while chunk == "" and waited < EMPTY_READ_WAIT_MS:
			OS.delay_msec(20)
			waited += 20
			chunk = OS.read_string_from_stdin(1 << 20)
		if chunk == "":
			return null
		buf += chunk
	return null
