extends SceneTree
## JacMatchLog writes lines the trainer reads.  Godot_console --headless --path godot -s res://tests/match_log_test.gd -- <out.jsonl>

var fails := 0

func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		print("FAIL ", what)

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "user://match_log_test.jsonl"
	if FileAccess.file_exists(out):
		DirAccess.remove_absolute(out)
	for m in 3:
		var log := JacMatchLog.new("g%d" % m, ["red", "blue"])
		log.labels["rush"] = "Café \"rush\""
		log.set_tags("red", {"start": "north", "faction": "DIR"})
		log.match_tags["map"] = "islands"
		check(log.row("red", 0.0, "rush", {"army_share": 0.5, "en_air": 0.25}), "row 1")
		check(log.row("red", 30.0, "air_power", {"army_share": 0.6, "en_air": 1.0 / 3.0}), "row 2")
		if m == 1:
			log.set_fixed("blue", "turtle")
		check(log.append_to(out, null if m == 2 else "red", 61.5) == OK, "append %d" % m)
	var bad := JacMatchLog.new("x", ["a"])
	check(not bad.row("a", 0.0, "bad id", {}), "bad option refused")
	check(not bad.row("a", 0.0, "ok", {"f": NAN}), "NaN refused")
	check(not bad.row("a", NAN, "ok", {}), "NaN time refused")
	check(not bad.set_tags("A", {"s": "n"}) and not bad.set_tags("a", {"s": ""}), "unknown team and empty tag refused")
	check(JacMatchLog.tag_text(1.0) == "1" and JacMatchLog.tag_text(2.5) == "" and JacMatchLog.tag_text(1e15) == "", "numeric tags written like Luau")
	check(JacMatchLog.tag_text(-9223372036854775807 - 1) == "" and JacMatchLog.tag_text(-999999999999999) == "-999999999999999" and JacMatchLog.tag_text(-1000000000000000) == "", "both integer bounds refused like Luau (Astra bug 105)")
	check(bad.row("a", 5.0, "ok", {}) and not bad.row("a", 4.0, "ok", {}), "time order refused")
	check(bad.append_to(out + ".bad", "A", 10.0) == ERR_INVALID_PARAMETER and not FileAccess.file_exists(out + ".bad"), "unknown winner writes nothing")
	check(bad.finish("a", 1.0) == "", "short length refused")
	var lines := FileAccess.get_file_as_string(out).strip_edges().split("\n")
	check(lines.size() == 3, "three lines")
	var back = JSON.parse_string(lines[0])
	check(back is Dictionary and back["winner"] == "red" and back["sides"][1]["rows"] is Array, "line parses")
	check(back["sides"][0]["tags"]["start"] == "north" and back["tags"]["map"] == "islands", "tags")
	check(JSON.parse_string(lines[2])["winner"] == null, "draw is null")
	print("MATCHLOG godot: %d failed" % fails)
	quit(1 if fails > 0 else 0)
