# ==============================================================
# ======================= SEEDED RANDOM ========================
# ==============================================================
# Single implementation of the deterministic LCG (linear
# congruential generator) used by the board, the bundles, the
# Punchcard preview and the Custom randomizer.
#
# The constants and the formula match the web version, so a given
# seed produces the same sequence as 1.0.2. Do not change them
# unless you intentionally break seed/save compatibility:
#
#     state = (state * 9301 + 49297) % 233280
#     value = state / 233280
#
# Before this file the same four lines were copied in four places,
# which is exactly how two RNGs drift apart. Use `create()` when a
# Callable is handy, or `next(state)` when the caller already keeps
# the mutable state Dictionary.

class_name SeededRandom
extends RefCounted

const MULTIPLIER: int = 9301
const INCREMENT: int = 49297
const MODULUS: int = 233280


# Advances an integer state and returns the new raw integer.
static func step(state: int) -> int:
	return (state * MULTIPLIER + INCREMENT) % MODULUS


# Converts a raw LCG state into a float in [0, 1).
static func to_float(state: int) -> float:
	return float(state) / float(MODULUS)


# Advances a Dictionary state ({"seed": int}) and returns [0, 1).
# The Dictionary is mutated in place, so callers that share it see
# the same sequence (Daily bundles do this).
static func next(state: Dictionary) -> float:
	state["seed"] = step(int(state["seed"]))
	return to_float(int(state["seed"]))


# Returns a Callable that yields a new float in [0, 1) per call.
static func create(seed_value: int) -> Callable:
	var state: Dictionary = {"seed": seed_value}
	return func() -> float:
		return SeededRandom.next(state)
