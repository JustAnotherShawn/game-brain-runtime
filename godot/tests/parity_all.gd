extends SceneTree
## Replays every fixture in tests/fixtures through the Godot runtime and checks it against the Python reference
## (see parity_runner.gd): parity.json, profiles.json, rosters.json, starters.json and sims.json.
##
##     Godot_console --headless --path godot -s res://tests/parity_all.gd -- [FIXTURES_DIR] [--out FILE] [--only NAME]
##
## Prints one line per fixture, "PARITY <fixture>: <n> checked, <failed> failed", and exits 1 if anything failed.
## --out also writes the PARITY lines to a file.

const Runner := preload("res://tests/parity_runner.gd")

func _initialize() -> void:
	var a := Runner.parse_args(OS.get_cmdline_user_args())
	var r: Dictionary = Runner.new().run_all(a["dir"], a["only"])
	if a["out"] != "":
		Runner.write_lines(a["out"], r["lines"])
	quit(1 if int(r["failed"]) > 0 else 0)
