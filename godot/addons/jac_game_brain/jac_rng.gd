class_name JacRng
extends RefCounted
## Park-Miller "minimal standard" generator (48271, mod 2^31 - 1), the same in every runtime of Just Another
## Classifier's game brain. Every product fits a double and a 64-bit integer exactly, so GDScript, Python, Luau and
## Rust produce the same sequence from the same seed. The seed is spread first (JacBrain.seed_state).
##
##     var rng := JacRng.new(42)
##     var roll := rng.randf()      # 0..1
##     var pick := rng.randi(6)     # 0..5

const M := 2147483647

var s: int = 1

func _init(seed: int = 1) -> void:
	s = JacBrain.seed_state(seed)

func next() -> int:
	s = (s * 48271) % M
	return s

func randf() -> float:
	return float(next()) / float(M)

func randi(n: int) -> int:
	return next() % n
