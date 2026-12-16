extends RefCounted

# Minimal GameManager stand-in for ScoreboardManager tests.
# Covers the multiplier/grade code and the Legacy button config.

var config: Dictionary = {}
var played_level: int = 1
var hardcore: bool = false
var debug_run: bool = false
var difficulty: String = "classic"


func is_hardcore_enabled() -> bool:
	return hardcore


func get_played_level() -> int:
	return played_level


func is_debug_level_run() -> bool:
	return debug_run


func get_legacy_difficulty() -> String:
	return difficulty
