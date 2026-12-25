extends Node
## The project's main scene. Normally it opens the race example. With --parity (after --), as in an exported build
##     JacGameBrain.exe -- --parity C:\path\to\tests\fixtures --out C:\path\to\parity.txt
## it replays every fixture instead, writes the PARITY lines to --out (default user://parity_results.txt) and quits
## with exit code 1 if anything failed.

func _ready() -> void:
	var argv := OS.get_cmdline_user_args()
	if "--parity" in argv:
		var runner = load("res://tests/parity_runner.gd")
		var a: Dictionary = runner.parse_args(argv)
		var r: Dictionary = runner.new().run_all(a["dir"], a["only"])
		var out: String = a["out"] if a["out"] != "" else "user://parity_results.txt"
		runner.write_lines(out, r["lines"])
		print("PARITY results written to ", ProjectSettings.globalize_path(out))
		get_tree().quit(1 if int(r["failed"]) > 0 else 0)
		return
	get_tree().change_scene_to_file.call_deferred("res://examples/starter_race/race.tscn")
