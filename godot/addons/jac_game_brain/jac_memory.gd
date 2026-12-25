class_name JacMemory
extends RefCounted
## What the player did in recent matches: a rolling average per trait (0..1). Your game decides the traits
## ("rushed", "turtled", "air_heavy") and keeps this on the device, e.g. with to_dict() in its save file.

var matches := 0
var traits: Dictionary = {}

func _init(data: Dictionary = {}) -> void:
	matches = int(data.get("matches", 0))
	traits = Dictionary(data.get("traits", {})).duplicate()

func remember(t: Dictionary, weight: float = 0.35) -> void:
	var keys := t.keys()
	keys.sort()
	for k in keys:
		var old := float(traits.get(k, 0.0))
		traits[k] = old + (float(t[k]) - old) * weight
	matches += 1

func to_dict() -> Dictionary:
	return {"matches": matches, "traits": traits.duplicate()}
