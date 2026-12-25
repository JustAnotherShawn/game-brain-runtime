extends RefCounted
## Three players, every match a draw; a tag named "team" must not mix with the real teams.
func teams(index): return ["a", "b", "c"]
func play_match(log, index, seed, tree):
	log.set_tags("a", {"team": "x", "row": "row|north"})
	log.set_tags("b", {"team": "y", "row": "row|south"})
	log.row("a", 0.0, "go", {"f": 0.5})
	return {"winner": null, "length": 10.0}
