# ==============================================================
# ========================= DEBUG LOG ==========================
# ==============================================================
# Single logging entry point for the whole project.
#
# Every line has the same shape so a session capture is easy to
# grep and compare:
#
#     [NSM][TAG] message
#     [NSM][TAG] WARNING: message
#
# Tags in use: SETUP, BOARD, FLOW, SCORE, SAVE, INPUT, TUTORIAL,
# UI. Keep tags short and stable: the tag is what you filter when
# you are chasing a bug.
#
# Static helpers only; never instantiate it:
#     DebugLog.info("SETUP", "level=3 seed=42")
#
# To silence the game output (for a release export), set
# `DebugLog.enabled = false` once at startup. Errors ignore the
# flag on purpose: an error must always be visible.

class_name DebugLog
extends RefCounted

const PREFIX: String = "[NSM]"

# Global switch for info/warn/section lines.
static var enabled: bool = true


# Normal information line.
static func info(tag: String, message: String) -> void:
	if enabled:
		print("%s [%s] %s" % [PREFIX, tag, message])


# Something did not look right but the game can continue.
static func warn(tag: String, message: String) -> void:
	if enabled:
		print("%s [%s] WARNING: %s" % [PREFIX, tag, message])


# Something is broken; always printed (also shows in the editor).
static func error(tag: String, message: String) -> void:
	push_error("%s [%s] %s" % [PREFIX, tag, message])


# Header used to separate phases in a long session log.
static func section(tag: String, title: String) -> void:
	if enabled:
		print("%s [%s] ===== %s =====" % [PREFIX, tag, title])
