extends RefCounted

# Minimal GameManager stand-in for ScoreboardManager tests.
# Only the three members the multiplier/grade code touches.

var config: Dictionary = {}
var played_level: int = 1
var hardcore: bool = false


func is_hardcore_enabled() -> bool:
	return hardcore


func get_played_level() -> int:
	return played_level
