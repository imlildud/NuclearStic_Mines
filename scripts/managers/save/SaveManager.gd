# ==============================================================
# ====================== SAVE MANAGER ==========================
# ==============================================================
# Handles all persistence operations for game configuration,
# progress saving, and automatic cleanup of old daily entries.
#
# All SaveManager-controlled keys and values are encrypted before
# being written to disk.
#
# Old plaintext saves are still readable and are automatically
# migrated to the encrypted format when they are saved again.
#
# AUTOLOAD: Available as `SaveManager` from any scene.
# Storage file: user://save_data.cfg

extends Node

# ======================= CONSTANTS =======================

const SAVE_PATH: String = "user://save_data.cfg"
const SAVE_SECTION: String = "data"
const _GRAPHICS_QUALITIES := ["low", "medium", "high"]


# ======================= STORAGE HELPERS =======================

# In-memory mirror of user://save_data.cfg. Before this, get_value()
# loaded the whole ConfigFile from disk on every call, and the HUD /
# menu ask for settings many times per action.
#
# The file only changes through this manager. Import/export writes it
# directly, so Configuration calls invalidate_cache() afterwards.
var _config: ConfigFile = null


# Returns the cached ConfigFile, loading it from disk on first use.
func _get_config() -> ConfigFile:
	if _config == null:
		_config = ConfigFile.new()
		_config.load(SAVE_PATH)
	return _config


# Drops the in-memory copy. Call it after anything writes the save
# file outside SaveManager (import/export, storage wipe).
func invalidate_cache() -> void:
	_config = null
	# Re-run the one-time Legacy runs migration against the imported file.
	_legacy_runs_migrated = false


# Returns the encrypted storage key for a logical key.
func get_storage_key(key: String) -> String:
	return CryptoManager.encrypt_key(key)


# Get a value from storage.
# The encrypted key is checked first.
# The plaintext key is checked second for backwards compatibility.
func get_value(key: String) -> String:
	var config := _get_config()

	var encrypted_key: String = get_storage_key(key)
	if config.has_section_key(SAVE_SECTION, encrypted_key):
		var encrypted_value: String = config.get_value(SAVE_SECTION, encrypted_key)
		var decrypted: String = CryptoManager.decrypt_string(encrypted_value)
		if decrypted != "":
			return decrypted
		push_warning("Failed to decrypt key: " + key)
		return ""

	# Backwards compatibility with old unencrypted saves
	if config.has_section_key(SAVE_SECTION, key):
		return str(config.get_value(SAVE_SECTION, key))

	return ""


# Save a string value using an encrypted key and encrypted value.
func set_value(key: String, value) -> void:
	var config := _get_config()

	var encrypted_key: String = get_storage_key(key)
	var encrypted_value: String = CryptoManager.encrypt_string(str(value))

	config.set_value(SAVE_SECTION, encrypted_key, encrypted_value)

	# Remove the old plaintext entry after successful migration
	if encrypted_key != key:
		if config.has_section_key(SAVE_SECTION, key):
			config.erase_section_key(SAVE_SECTION, key)

	config.save(SAVE_PATH)


# Remove a value using both encrypted and legacy keys.
func remove_value(key: String) -> void:
	var config := _get_config()

	var encrypted_key: String = get_storage_key(key)
	if config.has_section_key(SAVE_SECTION, encrypted_key):
		config.erase_section_key(SAVE_SECTION, encrypted_key)
	if config.has_section_key(SAVE_SECTION, key):
		config.erase_section_key(SAVE_SECTION, key)

	config.save(SAVE_PATH)


# Get a JSON value.
func get_json(key: String, default_value = null):
	var value: String = get_value(key)
	if value == "":
		return default_value

	var parsed = JSON.parse_string(value)
	if parsed == null:
		push_error("Failed to parse JSON for: " + key)
		return default_value
	return parsed


# Save a JSON value.
func set_json(key: String, value) -> void:
	set_value(key, JSON.stringify(value))


# ======================= GAME CONFIGURATION =======================

# Load game configuration.
# Returns the config Dictionary, or an empty Dictionary if missing.
func load_config() -> Dictionary:
	var config_json: String = get_value("gameConfig")
	if config_json == "":
		return {}
	var parsed = JSON.parse_string(config_json)
	if parsed == null:
		return {}
	return parsed


# Save game configuration.
func save_config(config: Dictionary) -> void:
	set_value("gameConfig", JSON.stringify(config))


# ======================= USERNAME =======================

# Get the saved username.
func get_username() -> String:
	return get_value("username")


# Set the username.
func set_username(name: String) -> void:
	set_value("username", name)


# ======================= TOTAL POINTS =======================

# Get total accumulated points across all games.
func get_total_points() -> int:
	var points: String = get_value("totalPoints")
	return int(points) if points != "" else 0


# Add points to total (can be negative). Returns the new total.
func add_points(points: int) -> int:
	var current: int = get_total_points()
	var new_total: int = current + points
	set_value("totalPoints", new_total)
	DebugLog.info("SAVE", "[SaveManager] Points added: %d | Total: %d" % [points, new_total])
	return new_total


# Set total points directly.
func set_total_points(points: int) -> void:
	set_value("totalPoints", points)
	DebugLog.info("SAVE", "[SaveManager] Total points set to: %d" % points)


# Get last score from the last game.
func get_last_score() -> int:
	var score: String = get_value("lastScore")
	return int(score) if score != "" else 0


# Set last score.
func set_last_score(score: int) -> void:
	set_value("lastScore", score)


# Get old total points (saved before starting a game).
func get_old_total_points() -> int:
	var points: String = get_value("oldTotalPoints")
	return int(points) if points != "" else 0


# Set old total points (call when starting a game).
func set_old_total_points(points: int) -> void:
	set_value("oldTotalPoints", points)
	DebugLog.info("SAVE", "[SaveManager] Old total points saved: %d" % points)


# Sync old total points with current total points.
func sync_old_total_points() -> int:
	var current: int = get_total_points()
	set_old_total_points(current)
	return current


# ======================= HARDCORE TOTAL POINTS =======================

# Get hardcore total accumulated points.
func get_hardcore_total_points() -> int:
	var points: String = get_value("hardcoreTotalPoints")
	return int(points) if points != "" else 0


# Add points to hardcore total (can be negative).
func add_hardcore_points(points: int) -> int:
	var current: int = get_hardcore_total_points()
	var new_total: int = current + points
	set_value("hardcoreTotalPoints", new_total)
	DebugLog.info("SAVE", "[SaveManager] Hardcore points added: %d | Total: %d" % [points, new_total])
	return new_total


# Set hardcore total points directly.
func set_hardcore_total_points(points: int) -> void:
	set_value("hardcoreTotalPoints", points)
	DebugLog.info("SAVE", "[SaveManager] Hardcore total points set to: %d" % points)


# Get old hardcore total points.
func get_old_hardcore_total_points() -> int:
	var points: String = get_value("oldHardcoreTotalPoints")
	return int(points) if points != "" else 0


# Set old hardcore total points.
func set_old_hardcore_total_points(points: int) -> void:
	set_value("oldHardcoreTotalPoints", points)
	DebugLog.info("SAVE", "[SaveManager] Old hardcore total points saved: %d" % points)


# Sync old hardcore total points with current.
func sync_old_hardcore_total_points() -> int:
	var current: int = get_hardcore_total_points()
	set_old_hardcore_total_points(current)
	return current


# ======================= LEGACY MODE PROGRESS =======================

# Get current legacy level.
func get_legacy_level() -> int:
	var level: String = get_value("legacy_level")
	return int(level) if level != "" else 1


# Set legacy level. `update_high` is false for Pacifist, which must not
# move the Legacy record badge.
func set_legacy_level(level: int, update_high: bool = true) -> void:
	set_value("legacy_level", level)
	if update_high:
		update_legacy_high_score(level)


# Get legacy high score (highest level ever reached).
func get_legacy_high_score() -> int:
	var high_score: String = get_value("legacy_highscore")
	return int(high_score) if high_score != "" else 1


# Update legacy high score if the new level is higher.
func update_legacy_high_score(level: int) -> void:
	var current_high: int = get_legacy_high_score()
	if level > current_high:
		set_value("legacy_highscore", level)
		DebugLog.info("SAVE", "[SaveManager] New legacy high score: %d" % level)


# Clear legacy progress (when losing).
func clear_legacy_progress() -> void:
	remove_value("legacy_level")
	set_value("legacy_level", 1)


# Reset legacy high score.
func reset_legacy_high_score() -> void:
	remove_value("legacy_highscore")
	DebugLog.info("SAVE", "[SaveManager] Legacy high score reset")


# ======================= HARDCORE MODE PROGRESS =======================

# Get current hardcore level.
func get_hardcore_level() -> int:
	var level: String = get_value("hardcore_level")
	return int(level) if level != "" else 1


# Set hardcore level. Also updates the high score.
func set_hardcore_level(level: int) -> void:
	set_value("hardcore_level", level)
	update_hardcore_high_score(level)


# Get hardcore high score (highest level ever reached).
func get_hardcore_high_score() -> int:
	var high_score: String = get_value("hardcore_highscore")
	return int(high_score) if high_score != "" else 1


# Update hardcore high score if the new level is higher.
func update_hardcore_high_score(level: int) -> void:
	var current_high: int = get_hardcore_high_score()
	if level > current_high:
		set_value("hardcore_highscore", level)
		DebugLog.info("SAVE", "[SaveManager] New hardcore high score: %d" % level)


# Clear hardcore progress (when losing).
func clear_hardcore_progress() -> void:
	remove_value("hardcore_level")
	set_value("hardcore_level", 1)


# Reset hardcore high score.
func reset_hardcore_high_score() -> void:
	remove_value("hardcore_highscore")
	DebugLog.info("SAVE", "[SaveManager] Hardcore high score reset")


# ======================= HARDCORE CHARACTER =======================

# Get saved hardcore character.
func get_hardcore_character() -> String:
	return get_value("hardcoreCharacter")


# Set hardcore character.
func set_hardcore_character(char: String) -> void:
	set_value("hardcoreCharacter", char)
	DebugLog.info("SAVE", "[SaveManager] Hardcore character saved: " + char)


# Clear hardcore character.
func clear_hardcore_character() -> void:
	remove_value("hardcoreCharacter")
	DebugLog.info("SAVE", "[SaveManager] Hardcore character cleared")


# ======================= HARDCORE HEALTH =======================

# Get saved hardcore health. Returns -1 if not set.
func get_hardcore_health() -> int:
	var hp: String = get_value("hardcoreHealth")
	return int(hp) if hp != "" else -1


# Set hardcore health.
func set_hardcore_health(hp: int) -> void:
	set_value("hardcoreHealth", hp)
	DebugLog.info("SAVE", "[SaveManager] Hardcore health saved: %d" % hp)


# Clear hardcore health.
func clear_hardcore_health() -> void:
	remove_value("hardcoreHealth")
	DebugLog.info("SAVE", "[SaveManager] Hardcore health cleared")


# Clear ALL hardcore data.
func clear_hardcore_all() -> void:
	clear_hardcore_keychains()
	clear_hardcore_keychain_uses()
	clear_hardcore_character()
	clear_hardcore_health()
	DebugLog.info("SAVE", "[SaveManager] All hardcore data cleared")


# ======================= LEGACY RUNS (PASSPORT) =======================

# Legacy keeps several concurrent runs, identified by an id. Each run
# stores its own difficulty, level, current character, the per-character
# state (alive flag + keychains + uses) and an optional Stuffed box:
#
#   legacyRuns: {
#     "run_123": {
#       "id": "run_123",
#       "difficulty": "pacifist" | "classic" | "hardcore",
#       "level": int,
#       "character": String,            # current/last character
#       "alive_characters": Array,      # cache for the Passport row
#       "characters": {
#         "chef": {"alive": bool, "keychains": Array, "keychain_uses": Dictionary,
#                  "health": int, "armor": int},
#         ...
#       },
#       "stuffed_keychains": Array,     # per-run Stuffed box
#       "health": int,                  # Hardcore only (-1 = unset)
#       "started": bool,                # the run has actually entered a game
#       "created_at": float,
#       "updated_at": float,            # last played, for the list order
#     }
#   }
#
# The rest of the game still reads the old legacy_level / hardcore_*
# keys. `apply_legacy_run()` mirrors the active run into them so the
# current session code keeps working. The old keychain getters/setters
# below are run-scoped wrappers around the active character.

const LEGACY_DIFFICULTIES: Array = ["pacifist", "classic", "hardcore"]
const LEGACY_CHARACTERS: Array = ["chef", "mosquito", "mommy", "scout"]
const LEGACY_KEYCHAIN_SLOTS := {"pacifist": 5, "classic": 5, "hardcore": 3}
const LEGACY_RUNS_KEY := "legacyRuns"
const ACTIVE_LEGACY_RUN_KEY := "activeLegacyRunId"
const LEGACY_RUNS_MIGRATED_KEY := "legacyRunsMigrated"
const MAX_LEGACY_RUNS := 20

var _legacy_runs_migrated: bool = false
# One-shot hand-off from a Classic death to MainMenu: after returning to
# the menu, reopen this run's punchcard so the player can pick another
# living character immediately. Volatile on purpose (same process).
var _pending_legacy_run_launch: String = ""


# Difficulty of the run currently loaded in a game session ("" when the
# session started outside a Passport run, e.g. Daily/Custom/tutorial).
func get_active_legacy_difficulty() -> String:
	var run: Dictionary = get_active_legacy_run()
	return str(run.get("difficulty", "")) if not run.is_empty() else ""


# Id of the run currently loaded in a game session ("" when there is none).
func get_active_legacy_run_id() -> String:
	var run_id: String = get_value(ACTIVE_LEGACY_RUN_KEY)
	if run_id == "":
		return ""
	return run_id if get_legacy_runs().has(run_id) else ""


func set_active_legacy_run_id(run_id: String) -> void:
	set_value(ACTIVE_LEGACY_RUN_KEY, run_id)


# Ask MainMenu to reopen a run's punchcard after returning from a game.
# Used by Classic death: the player continues with the next living
# character without walking through the Passport again.
func request_legacy_run_launch(run_id: String) -> void:
	_pending_legacy_run_launch = run_id


func consume_pending_legacy_run_launch() -> String:
	var run_id: String = _pending_legacy_run_launch
	_pending_legacy_run_launch = ""
	return run_id


func get_active_legacy_run() -> Dictionary:
	return get_legacy_run(get_active_legacy_run_id())


# All live runs, keyed by run id.
func get_legacy_runs() -> Dictionary:
	_migrate_legacy_runs()
	var runs = get_json(LEGACY_RUNS_KEY, {})
	return runs if runs is Dictionary else {}


# Runs ordered by the most recently played first (Passport Continue list).
func get_legacy_runs_sorted() -> Array:
	var runs: Array = get_legacy_runs().values()
	runs.sort_custom(_sort_runs_recent_first)
	return runs


func _sort_runs_recent_first(a, b) -> bool:
	return float(a.get("updated_at", 0.0)) > float(b.get("updated_at", 0.0))


func count_legacy_runs() -> int:
	return get_legacy_runs().size()


# One run (empty dictionary when the id does not exist).
func get_legacy_run(run_id: String) -> Dictionary:
	if run_id == "":
		return {}
	var run = get_legacy_runs().get(run_id, {})
	return run if run is Dictionary else {}


func has_legacy_run(run_id: String) -> bool:
	return not get_legacy_run(run_id).is_empty()


func set_legacy_run(run_id: String, run: Dictionary) -> void:
	if run_id == "":
		return
	var runs: Dictionary = get_legacy_runs()
	var data: Dictionary = run.duplicate(true)
	data["id"] = run_id
	var difficulty: String = str(data.get("difficulty", "classic"))
	runs[run_id] = _normalize_run(data, difficulty)
	set_json(LEGACY_RUNS_KEY, runs)


# Deletes a run and its whole character/keychain state. If it was the
# active run, the session pointer is cleared too.
func delete_legacy_run(run_id: String) -> void:
	var runs: Dictionary = get_legacy_runs()
	if not runs.has(run_id):
		return
	runs.erase(run_id)
	set_json(LEGACY_RUNS_KEY, runs)
	if get_value(ACTIVE_LEGACY_RUN_KEY) == run_id:
		remove_value(ACTIVE_LEGACY_RUN_KEY)
	if _pending_legacy_run_launch == run_id:
		_pending_legacy_run_launch = ""
	DebugLog.info("SAVE", "[SaveManager] Legacy run deleted: " + run_id)


# Start a new run at level 1. The Passport creates it with an empty
# character because the Punchcard still owns the character pick; the
# row falls back to the default icon, and the punchcard Start fills it
# through sync_legacy_run_from_config().
# Returns {} when the 20-run limit is reached.
func create_legacy_run(difficulty: String, character: String = "") -> Dictionary:
	if not LEGACY_DIFFICULTIES.has(difficulty):
		difficulty = "classic"
	var runs: Dictionary = get_legacy_runs()
	if runs.size() >= MAX_LEGACY_RUNS:
		DebugLog.warn("SAVE", "[SaveManager] Legacy run limit reached (%d)" % MAX_LEGACY_RUNS)
		return {}

	var now: float = Time.get_unix_time_from_system()
	var run: Dictionary = {
		"difficulty": difficulty,
		"level": 1,
		"character": character,
		"alive_characters": [],
		"characters": {},
		"stuffed_keychains": [],
		"health": -1,
		"started": false,
		"created_at": now,
		"updated_at": now,
	}
	run = _normalize_run(run, difficulty)
	var run_id: String = _new_run_id(runs)
	run["id"] = run_id
	runs[run_id] = run
	set_json(LEGACY_RUNS_KEY, runs)
	DebugLog.info("SAVE", "[SaveManager] Legacy run created: %s (%s)" % [run_id, difficulty])
	return run


# How many keychains the Passport shows for this difficulty.
func get_legacy_keychain_slots(difficulty: String) -> int:
	return int(LEGACY_KEYCHAIN_SLOTS.get(difficulty, 5))


# Store what the Punchcard is about to launch (level + character) and
# mirror it into the old global keys used by the game session.
func sync_legacy_run_from_config(run_id: String, config: Dictionary) -> Dictionary:
	var run: Dictionary = get_legacy_run(run_id)
	if run.is_empty():
		return {}

	var difficulty: String = str(run.get("difficulty", "classic"))
	run["level"] = maxi(int(config.get("level", run.get("level", 1))), 1)
	# Reaching this point means the punchcard handed the run to the game.
	# The Passport only lists level-1 runs that have actually started.
	run["started"] = true

	var character: String = str(config.get("character", run.get("character", "")))
	# Hardcore locks the first chosen character for the life of the run.
	if difficulty == "hardcore" and str(run.get("character", "")) != "":
		character = str(run.get("character", ""))
	if character != "":
		var characters: Dictionary = run.get("characters", {})
		if not (characters is Dictionary):
			characters = {}
		var state: Dictionary = _normalize_character_state(
			characters.get(character, _default_character_state()))
		# A dead Classic character cannot be mounted again.
		if difficulty == "classic" and not bool(state.get("alive", true)):
			push_warning("[SaveManager] Dead character selected in Classic run: " + character)
		else:
			run["character"] = character
			if difficulty == "classic":
				var alive: Array = run.get("alive_characters", [])
				if not alive.has(character):
					alive.append(character)
				run["alive_characters"] = alive
			elif difficulty == "hardcore":
				run["alive_characters"] = [character]
		characters[character] = state
		run["characters"] = characters

	run["updated_at"] = Time.get_unix_time_from_system()
	set_legacy_run(run_id, run)
	run = get_legacy_run(run_id)
	apply_legacy_run(run)
	return run


# Victory progression: the run keeps its own level.
func update_legacy_run_progress(run_id: String, level: int, character: String = "") -> void:
	var run: Dictionary = get_legacy_run(run_id)
	if run.is_empty():
		return
	run["level"] = maxi(level, 1)
	run["started"] = true
	if character != "":
		var difficulty: String = str(run.get("difficulty", "classic"))
		var characters: Dictionary = run.get("characters", {})
		if not (characters is Dictionary):
			characters = {}
		if not characters.has(character):
			characters[character] = _default_character_state()
		run["character"] = character
		if difficulty == "classic":
			var alive: Array = run.get("alive_characters", [])
			if not alive.has(character):
				alive.append(character)
			run["alive_characters"] = alive
		elif difficulty == "hardcore":
			run["alive_characters"] = [character]
		run["characters"] = characters
	run["updated_at"] = Time.get_unix_time_from_system()
	set_legacy_run(run_id, run)


# Pacifist finished level 100: keep the run visible in the Passport but
# mark it completed so the Punchcard stops offering Start.
func complete_legacy_run(run_id: String) -> void:
	var run: Dictionary = get_legacy_run(run_id)
	if run.is_empty():
		return
	run["completed"] = true
	run["updated_at"] = Time.get_unix_time_from_system()
	set_legacy_run(run_id, run)


# Victory/Continue: keep the active run in sync with what the game
# session just advanced to. Called by GameModeManager; the run is the
# source of truth for the Passport list.
func record_active_legacy_run_progress(level: int, character: String = "") -> void:
	var run_id: String = get_active_legacy_run_id()
	if run_id == "":
		return
	update_legacy_run_progress(run_id, level, character)


# The current character of the active run (used by the legacy/hardcore
# keychain wrappers below).
func set_active_legacy_character(character: String) -> void:
	if character == "":
		return
	var run_id: String = get_active_legacy_run_id()
	if run_id == "":
		return
	var run: Dictionary = get_legacy_run(run_id)
	if run.is_empty():
		return
	var difficulty: String = str(run.get("difficulty", "classic"))
	if difficulty == "hardcore" and str(run.get("character", "")) not in ["", character]:
		return
	var characters: Dictionary = run.get("characters", {})
	if not (characters is Dictionary):
		characters = {}
	if not characters.has(character):
		characters[character] = _default_character_state()
	run["character"] = character
	run["characters"] = characters
	run["updated_at"] = Time.get_unix_time_from_system()
	set_legacy_run(run_id, run)


# Mark the last-played timestamp (Passport orders by this).
func touch_legacy_run(run_id: String) -> void:
	var run: Dictionary = get_legacy_run(run_id)
	if run.is_empty():
		return
	run["updated_at"] = Time.get_unix_time_from_system()
	set_legacy_run(run_id, run)


# ======================= PER-CHARACTER STATE =======================

func get_legacy_character_state(run_id: String, character: String) -> Dictionary:
	var run: Dictionary = get_legacy_run(run_id)
	var characters = run.get("characters", {})
	if characters is Dictionary and characters.has(character):
		return _normalize_character_state(characters[character])
	return _default_character_state()


func set_legacy_character_state(run_id: String, character: String, state: Dictionary) -> void:
	var run: Dictionary = get_legacy_run(run_id)
	if run.is_empty() or character == "":
		return
	var characters: Dictionary = run.get("characters", {})
	if not (characters is Dictionary):
		characters = {}
	characters[character] = _normalize_character_state(state)
	run["characters"] = characters
	run["updated_at"] = Time.get_unix_time_from_system()
	set_legacy_run(run_id, run)


func get_legacy_character_keychains(run_id: String, character: String) -> Array:
	return get_legacy_character_state(run_id, character).get("keychains", [])


func get_legacy_character_keychain_uses(run_id: String, character: String) -> Dictionary:
	return get_legacy_character_state(run_id, character).get("keychain_uses", {})


func set_legacy_character_keychains(run_id: String, character: String, keychains: Array, uses: Dictionary) -> void:
	var state: Dictionary = get_legacy_character_state(run_id, character)
	state["keychains"] = keychains.duplicate()
	state["keychain_uses"] = uses.duplicate(true)
	set_legacy_character_state(run_id, character, state)


# HP/AP/SP are per character inside the run, so two Classic characters
# can be left at different vitals after different levels. -1 means unset.
func get_legacy_character_vitals(run_id: String, character: String) -> Dictionary:
	var state: Dictionary = get_legacy_character_state(run_id, character)
	return {
		"health": int(state.get("health", -1)),
		"armor": int(state.get("armor", -1)),
		"soft": int(state.get("soft", -1)),
	}


func set_legacy_character_vitals(run_id: String, character: String, health: int, armor: int, soft: int = -1) -> void:
	var state: Dictionary = get_legacy_character_state(run_id, character)
	state["health"] = health
	state["armor"] = armor
	state["soft"] = soft
	set_legacy_character_state(run_id, character, state)


# ======================= ZONE BANNERS =======================

# Biomes whose welcome banner already played in this run. Stored inside
# the run, so a brand new run sees every zone intro again while Continue,
# Next, Retry and Reversion keep the same set. Debug runs never call
# these because they must not touch a real run.
func get_legacy_run_seen_zones(run_id: String) -> Array:
	var run: Dictionary = get_legacy_run(run_id)
	var zones = run.get("seen_zones", [])
	return zones if zones is Array else []


func has_legacy_run_seen_zone(run_id: String, zone: String) -> bool:
	return zone != "" and get_legacy_run_seen_zones(run_id).has(zone)


func mark_legacy_run_zone_seen(run_id: String, zone: String) -> void:
	if run_id == "" or zone == "":
		return
	var run: Dictionary = get_legacy_run(run_id)
	if run.is_empty():
		return
	var zones: Array = run.get("seen_zones", [])
	if not (zones is Array):
		zones = []
	if zones.has(zone):
		return
	zones.append(zone)
	run["seen_zones"] = zones
	set_legacy_run(run_id, run)


func clear_legacy_character_keychains(run_id: String, character: String) -> void:
	var state: Dictionary = get_legacy_character_state(run_id, character)
	state["keychains"] = []
	state["keychain_uses"] = {}
	set_legacy_character_state(run_id, character, state)


# Classic death: the character leaves the roster and loses the kit.
func mark_legacy_character_dead(run_id: String, character: String) -> void:
	var run: Dictionary = get_legacy_run(run_id)
	if run.is_empty() or character == "":
		return
	var characters: Dictionary = run.get("characters", {})
	if not (characters is Dictionary):
		characters = {}
	var state: Dictionary = _normalize_character_state(
		characters.get(character, _default_character_state()))
	state["alive"] = false
	state["keychains"] = []
	state["keychain_uses"] = {}
	characters[character] = state
	run["characters"] = characters

	var alive: Array = run.get("alive_characters", [])
	if alive is Array:
		alive.erase(character)
	run["alive_characters"] = alive
	if str(run.get("character", "")) == character:
		run["character"] = str(alive[0]) if not alive.is_empty() else ""
	run["updated_at"] = Time.get_unix_time_from_system()
	set_legacy_run(run_id, run)
	DebugLog.info("SAVE", "[SaveManager] Classic character dead: %s (%s)" % [character, run_id])


func get_legacy_alive_characters(run_id: String) -> Array:
	var run: Dictionary = get_legacy_run(run_id)
	var alive = run.get("alive_characters", [])
	return alive if alive is Array else []


func set_legacy_run_health(run_id: String, hp: int) -> void:
	var run: Dictionary = get_legacy_run(run_id)
	if run.is_empty():
		return
	run["health"] = hp
	set_legacy_run(run_id, run)


# ======================= STUFFED (PER RUN) =======================

func get_run_stuffed_keychains(run_id: String) -> Array:
	var run: Dictionary = get_legacy_run(run_id)
	var stuffed = run.get("stuffed_keychains", [])
	return stuffed if stuffed is Array else []


func set_run_stuffed_keychains(run_id: String, keychains: Array) -> void:
	var run: Dictionary = get_legacy_run(run_id)
	if run.is_empty():
		return
	run["stuffed_keychains"] = keychains.duplicate()
	set_legacy_run(run_id, run)


func clear_run_stuffed_keychains(run_id: String) -> void:
	set_run_stuffed_keychains(run_id, [])


# Mirror a run into the legacy/hardcore keys the game session reads.
# Hardcore is a run difficulty now; the old global flag is kept in sync
# only so the existing stats/progression code keeps working.
func apply_legacy_run(run: Dictionary) -> void:
	var difficulty: String = str(run.get("difficulty", "classic"))
	var level: int = maxi(int(run.get("level", 1)), 1)
	var character: String = str(run.get("character", ""))
	var hardcore: bool = difficulty == "hardcore"
	var run_id: String = str(run.get("id", ""))

	if run_id != "":
		set_active_legacy_run_id(run_id)
	set_hardcore_enabled(hardcore)
	if hardcore:
		set_hardcore_level(level)
		if character != "":
			set_hardcore_character(character)
		else:
			clear_hardcore_character()
		var health: int = int(run.get("health", -1))
		if health >= 0:
			set_hardcore_health(health)
		else:
			clear_hardcore_health()
	else:
		# Pacifist must not move the Legacy record badge; Classic does.
		set_legacy_level(level, difficulty != "pacifist")


# ======================= RUN HELPERS =======================

func _default_character_state() -> Dictionary:
	return {
		"alive": true,
		"keychains": [],
		"keychain_uses": {},
		"health": -1,
		"armor": -1,
		"soft": -1,
	}


func _normalize_character_state(state) -> Dictionary:
	var data: Dictionary = state.duplicate(true) if state is Dictionary else {}
	data["alive"] = bool(data.get("alive", true))
	var keychains = data.get("keychains", [])
	data["keychains"] = keychains.duplicate() if keychains is Array else []
	var uses = data.get("keychain_uses", {})
	data["keychain_uses"] = uses.duplicate(true) if uses is Dictionary else {}
	data["health"] = int(data.get("health", -1))
	data["armor"] = int(data.get("armor", -1))
	data["soft"] = int(data.get("soft", -1))
	return data


func _normalize_run(run: Dictionary, difficulty: String) -> Dictionary:
	var data: Dictionary = run.duplicate(true)
	var now: float = Time.get_unix_time_from_system()
	data["difficulty"] = difficulty
	data["level"] = maxi(int(data.get("level", 1)), 1)
	data["character"] = str(data.get("character", ""))
	data["created_at"] = float(data.get("created_at", now))
	data["updated_at"] = float(data.get("updated_at", data["created_at"]))
	data["health"] = int(data.get("health", -1))
	data["started"] = bool(data.get("started", int(data["level"]) >= 2))
	var stuffed = data.get("stuffed_keychains", [])
	data["stuffed_keychains"] = stuffed.duplicate() if stuffed is Array else []

	var characters: Dictionary = data.get("characters", {})
	if not (characters is Dictionary):
		characters = {}
	for character_id in characters.keys():
		characters[character_id] = _normalize_character_state(characters[character_id])

	var alive: Array = []
	if difficulty == "hardcore":
		if data["character"] != "":
			if not characters.has(data["character"]):
				characters[data["character"]] = _default_character_state()
			alive = [data["character"]]
	else:
		for character_id in LEGACY_CHARACTERS:
			if not characters.has(character_id):
				characters[character_id] = _default_character_state()
			if bool(characters[character_id].get("alive", true)):
				alive.append(character_id)
		# Keep a legacy non-roster character selectable if it is current.
		if data["character"] != "" and not characters.has(data["character"]):
			characters[data["character"]] = _default_character_state()
			alive.append(data["character"])

	data["characters"] = characters
	data["alive_characters"] = alive
	return data


func _new_run_id(runs: Dictionary) -> String:
	var base: String = "run_%d" % Time.get_ticks_usec()
	var run_id: String = base
	var suffix: int = 1
	while runs.has(run_id):
		suffix += 1
		run_id = "%s_%d" % [base, suffix]
	return run_id


# ======================= MIGRATION =======================

# One-time conversion from the old `legacyRuns` keyed by difficulty and
# from the pre-Passport single-run keys. Safe to call on every read.
func _migrate_legacy_runs() -> void:
	if _legacy_runs_migrated:
		return
	_legacy_runs_migrated = true
	if get_value(LEGACY_RUNS_MIGRATED_KEY) == "true":
		return

	var raw = get_json(LEGACY_RUNS_KEY, {})
	if not (raw is Dictionary):
		raw = {}
	var migrated: Dictionary = {}
	var by_difficulty: Dictionary = {}
	var changed: bool = false

	for key in raw.keys():
		var run = raw[key]
		if not (run is Dictionary):
			changed = true
			continue
		var difficulty: String = str(run.get("difficulty", key))
		if not LEGACY_DIFFICULTIES.has(difficulty):
			changed = true
			continue
		var run_id: String = str(key)
		if LEGACY_DIFFICULTIES.has(run_id):
			run_id = _new_run_id(migrated)
			changed = true
		run = _normalize_run(run, difficulty)
		run["id"] = run_id
		migrated[run_id] = run
		by_difficulty[difficulty] = run_id

	# Pre-Passport saves only had one normal (legacy_*) and one Hardcore
	# progress block. Rebuild one run of each so that progress is not lost.
	var legacy_keychains = get_json("legacyKeychains", [])
	var legacy_uses = get_json("legacyKeychainUses", {})
	var legacy_level: int = get_legacy_level()
	var has_legacy: bool = (legacy_keychains is Array and not legacy_keychains.is_empty()) \
		or (legacy_uses is Dictionary and not legacy_uses.is_empty()) \
		or legacy_level > 1
	if not by_difficulty.has("classic") and not by_difficulty.has("pacifist") and has_legacy:
		var created: Dictionary = _normalize_run({
			"difficulty": "classic",
			"level": legacy_level,
			"character": "chef",
			"alive_characters": [],
			"characters": {},
			"stuffed_keychains": [],
			"health": -1,
			"created_at": Time.get_unix_time_from_system(),
			"updated_at": Time.get_unix_time_from_system(),
		}, "classic")
		var created_id: String = _new_run_id(migrated)
		created["id"] = created_id
		migrated[created_id] = created
		by_difficulty["classic"] = created_id
		changed = true

	var hardcore_keychains = get_json("hardcoreKeychains", [])
	var hardcore_uses = get_json("hardcoreKeychainUses", {})
	var hardcore_character: String = get_hardcore_character()
	var hardcore_level: int = get_hardcore_level()
	var has_hardcore: bool = (hardcore_keychains is Array and not hardcore_keychains.is_empty()) \
		or (hardcore_uses is Dictionary and not hardcore_uses.is_empty()) \
		or hardcore_character != "" \
		or hardcore_level > 1
	if not by_difficulty.has("hardcore") and has_hardcore:
		var hc_char: String = hardcore_character if hardcore_character != "" else "chef"
		var created: Dictionary = _normalize_run({
			"difficulty": "hardcore",
			"level": hardcore_level,
			"character": hc_char,
			"alive_characters": [hc_char],
			"characters": {},
			"stuffed_keychains": [],
			"health": get_hardcore_health(),
			"created_at": Time.get_unix_time_from_system(),
			"updated_at": Time.get_unix_time_from_system(),
		}, "hardcore")
		var created_id: String = _new_run_id(migrated)
		created["id"] = created_id
		migrated[created_id] = created
		by_difficulty["hardcore"] = created_id
		changed = true

	# Give the old keychains to the run they belonged to.
	if legacy_keychains is Array and not legacy_keychains.is_empty():
		var target_id: String = str(by_difficulty.get("classic", by_difficulty.get("pacifist", "")))
		if target_id != "":
			var run: Dictionary = migrated[target_id]
			var character: String = str(run.get("character", ""))
			if character == "":
				character = "chef"
			var characters: Dictionary = run.get("characters", {})
			if not (characters is Dictionary):
				characters = {}
			var state: Dictionary = _normalize_character_state(
				characters.get(character, _default_character_state()))
			state["keychains"] = legacy_keychains.duplicate()
			if legacy_uses is Dictionary:
				state["keychain_uses"] = legacy_uses.duplicate(true)
			characters[character] = state
			run["characters"] = characters
			run["character"] = character
			migrated[target_id] = _normalize_run(run, str(run.get("difficulty", "classic")))
			changed = true
		remove_value("legacyKeychains")
		remove_value("legacyKeychainUses")

	if hardcore_keychains is Array and not hardcore_keychains.is_empty():
		var target_id: String = str(by_difficulty.get("hardcore", ""))
		if target_id != "":
			var run: Dictionary = migrated[target_id]
			var character: String = str(run.get("character", ""))
			if character == "":
				character = "chef"
			var characters: Dictionary = run.get("characters", {})
			if not (characters is Dictionary):
				characters = {}
			var state: Dictionary = _normalize_character_state(
				characters.get(character, _default_character_state()))
			state["keychains"] = hardcore_keychains.duplicate()
			if hardcore_uses is Dictionary:
				state["keychain_uses"] = hardcore_uses.duplicate(true)
			characters[character] = state
			run["characters"] = characters
			run["character"] = character
			migrated[target_id] = _normalize_run(run, "hardcore")
			changed = true
		remove_value("hardcoreKeychains")
		remove_value("hardcoreKeychainUses")

	var legacy_stuffed = get_json("legacyStuffedKeychains", [])
	if legacy_stuffed is Array and not legacy_stuffed.is_empty():
		var target_id: String = str(by_difficulty.get("classic", by_difficulty.get("pacifist", "")))
		if target_id != "":
			migrated[target_id]["stuffed_keychains"] = legacy_stuffed.duplicate()
			changed = true
		remove_value("legacyStuffedKeychains")

	var hardcore_stuffed = get_json("hardcoreStuffedKeychains", [])
	if hardcore_stuffed is Array and not hardcore_stuffed.is_empty():
		var target_id: String = str(by_difficulty.get("hardcore", ""))
		if target_id != "":
			migrated[target_id]["stuffed_keychains"] = hardcore_stuffed.duplicate()
			changed = true
		remove_value("hardcoreStuffedKeychains")

	var old_difficulty: String = get_value("activeLegacyDifficulty")
	if old_difficulty != "" and by_difficulty.has(old_difficulty):
		set_value(ACTIVE_LEGACY_RUN_KEY, str(by_difficulty[old_difficulty]))
	remove_value("activeLegacyDifficulty")

	if changed or not migrated.is_empty() or not raw.is_empty():
		set_json(LEGACY_RUNS_KEY, migrated)
	set_value(LEGACY_RUNS_MIGRATED_KEY, "true")
	DebugLog.info("SAVE", "[SaveManager] Legacy runs migrated: %d" % migrated.size())


# ======================= DAILY MODE =======================

# Get today's date string (YYYY-MM-DD).
func get_today_string() -> String:
	return Time.get_date_string_from_system()


# Check if daily was attempted today.
func is_daily_attempted_today() -> bool:
	var today: String = get_today_string()
	var last_played: String = get_value("lastDailyPlayed")
	return last_played == today


# Mark daily as completed today.
func mark_daily_completed() -> void:
	var today: String = get_today_string()
	set_value("lastDailyPlayed", today)
	update_daily_streak(true)
	DebugLog.info("SAVE", "[SaveManager] Daily marked as completed for: " + today)


# Mark daily as failed today.
func mark_daily_failed() -> void:
	var today: String = get_today_string()
	set_value("lastDailyPlayed", today)
	update_daily_streak(false)
	DebugLog.info("SAVE", "[SaveManager] Daily marked as failed for: " + today)


# ======================= DAILY STREAK =======================

# Get current daily streak (consecutive wins).
func get_daily_streak() -> int:
	var streak: String = get_value("daily_streak")
	return int(streak) if streak != "" else 0


# Set daily streak.
func set_daily_streak(streak: int) -> void:
	set_value("daily_streak", streak)
	DebugLog.info("SAVE", "[SaveManager] Daily streak updated: %d" % streak)


# Update streak based on today's result.
func update_daily_streak(completed: bool) -> void:
	DebugLog.info("SAVE", "[SaveManager] updateDailyStreak - completed: %s" % completed)

	if completed:
		var current_streak: int = get_daily_streak()
		var new_streak: int = current_streak + 1
		set_daily_streak(new_streak)
		update_daily_record()
		DebugLog.info("SAVE", "[SaveManager] Streak increased from %d to %d" % [current_streak, new_streak])
	else:
		set_daily_streak(0)
		DebugLog.info("SAVE", "[SaveManager] Streak reset to 0 due to loss")


# Get the highest daily streak ever achieved.
func get_daily_record() -> int:
	var record: String = get_value("dailyRecord")
	return int(record) if record != "" else 0


# Set daily record (only if higher). Returns true if updated.
func set_daily_record(streak: int) -> bool:
	var current: int = get_daily_record()
	if streak > current:
		set_value("dailyRecord", streak)
		DebugLog.info("SAVE", "[SaveManager] New daily record: %d" % streak)
		return true
	return false


# Update the daily record based on the current streak.
func update_daily_record() -> bool:
	return set_daily_record(get_daily_streak())


# ======================= AVATAR =======================

# Get the saved avatar ID (1-6).
func get_avatar() -> int:
	var avatar: String = get_value("avatar")
	return int(avatar) if avatar != "" else 1


# Set avatar ID.
func set_avatar(id: int) -> void:
	set_value("avatar", id)


# ======================= SECRET CODES =======================

# Check if a secret code is activated.
func is_secret_code_activated(code: String) -> bool:
	return get_value("secret_%s" % code) == "true"


# Activate a secret code.
func activate_secret_code(code: String) -> void:
	set_value("secret_%s" % code, "true")
	DebugLog.info("SAVE", "[SaveManager] Secret code activated: " + code)


# Deactivate a secret code.
func deactivate_secret_code(code: String) -> void:
	remove_value("secret_%s" % code)


# Get all activated codes.
func get_activated_codes() -> Array:
	var codes: Array = []
	if is_secret_code_activated("back2school"):
		codes.append("back2school")
	if is_secret_code_activated("masiosare"):
		codes.append("masiosare")
	if is_secret_code_activated("debugthis"):
		codes.append("debugthis")
	return codes


# ======================= DEBUG MODE =======================

func is_debug_mode_enabled() -> bool:
	return get_value("debug_mode") == "true"


func set_debug_mode(enabled: bool) -> void:
	set_value("debug_mode", "true" if enabled else "false")


# ======================= TUTORIAL =======================

# Check if the tutorial has been completed.
func is_tutorial_completed() -> bool:
	return get_value("tutorialCompleted") == "true"


# Mark the tutorial as completed (or not).
func set_tutorial_completed(completed: bool = true) -> void:
	set_value("tutorialCompleted", "true" if completed else "false")


# Reset the tutorial (so it shows again).
func reset_tutorial() -> void:
	remove_value("tutorialCompleted")


# ======================= LEGACY KEYCHAINS =======================
# These getters/setters are run-scoped wrappers: they read and write the
# active run's current character. KeychainManager keeps calling them, so
# its save/load flow did not need to change. Pacifist, Classic and
# Hardcore each keep their own inventory because each run stores it.

func get_legacy_keychains() -> Array:
	var run_id: String = get_active_legacy_run_id()
	if run_id == "":
		return []
	var run: Dictionary = get_legacy_run(run_id)
	var character: String = str(run.get("character", ""))
	if character == "":
		return []
	return get_legacy_character_keychains(run_id, character)


# Set legacy keychains for the active character.
func set_legacy_keychains(keychains: Array) -> void:
	var run_id: String = get_active_legacy_run_id()
	if run_id == "":
		return
	var run: Dictionary = get_legacy_run(run_id)
	var character: String = str(run.get("character", ""))
	if character == "":
		return
	var uses: Dictionary = get_legacy_character_keychain_uses(run_id, character)
	set_legacy_character_keychains(run_id, character, keychains, uses)
	DebugLog.info("SAVE", str("[SaveManager] Legacy keychains saved: ") + str(keychains))


# Clear legacy keychains for the active character (Classic death).
func clear_legacy_keychains() -> void:
	var run_id: String = get_active_legacy_run_id()
	if run_id == "":
		return
	var run: Dictionary = get_legacy_run(run_id)
	var character: String = str(run.get("character", ""))
	if character == "":
		return
	clear_legacy_character_keychains(run_id, character)
	DebugLog.info("SAVE", "[SaveManager] Legacy keychains cleared")


# Get saved legacy keychain uses for the active character.
func get_legacy_keychain_uses() -> Dictionary:
	var run_id: String = get_active_legacy_run_id()
	if run_id == "":
		return {}
	var run: Dictionary = get_legacy_run(run_id)
	var character: String = str(run.get("character", ""))
	if character == "":
		return {}
	return get_legacy_character_keychain_uses(run_id, character)


# Set legacy keychain uses for the active character.
func set_legacy_keychain_uses(uses: Dictionary) -> void:
	var run_id: String = get_active_legacy_run_id()
	if run_id == "":
		return
	var run: Dictionary = get_legacy_run(run_id)
	var character: String = str(run.get("character", ""))
	if character == "":
		return
	var keychains: Array = get_legacy_character_keychains(run_id, character)
	set_legacy_character_keychains(run_id, character, keychains, uses)
	DebugLog.info("SAVE", str("[SaveManager] Legacy keychain uses saved: ") + str(uses))


# Clear legacy keychain uses for the active character (Classic death).
func clear_legacy_keychain_uses() -> void:
	var run_id: String = get_active_legacy_run_id()
	if run_id == "":
		return
	var run: Dictionary = get_legacy_run(run_id)
	var character: String = str(run.get("character", ""))
	if character == "":
		return
	var keychains: Array = get_legacy_character_keychains(run_id, character)
	set_legacy_character_keychains(run_id, character, keychains, {})
	DebugLog.info("SAVE", "[SaveManager] Legacy keychain uses cleared")


# ======================= STUFFED KEYCHAINS =======================

# Stuffed is per run now (each run has its own box).
func get_legacy_stuffed_keychains() -> Array:
	var run_id: String = get_active_legacy_run_id()
	return get_run_stuffed_keychains(run_id) if run_id != "" else []


func set_legacy_stuffed_keychains(keychains: Array) -> void:
	var run_id: String = get_active_legacy_run_id()
	if run_id == "":
		return
	set_run_stuffed_keychains(run_id, keychains)
	DebugLog.info("SAVE", str("[SaveManager] Legacy stuffed keychains saved: ") + str(keychains))


func clear_legacy_stuffed_keychains() -> void:
	var run_id: String = get_active_legacy_run_id()
	if run_id == "":
		return
	clear_run_stuffed_keychains(run_id)
	DebugLog.info("SAVE", "[SaveManager] Legacy stuffed keychains cleared")


# Hardcore uses the same per-run box; the run is deleted on death.
func get_hardcore_stuffed_keychains() -> Array:
	return get_legacy_stuffed_keychains()


func set_hardcore_stuffed_keychains(keychains: Array) -> void:
	set_legacy_stuffed_keychains(keychains)


func clear_hardcore_stuffed_keychains() -> void:
	clear_legacy_stuffed_keychains()


# ======================= HARDCORE KEYCHAINS =======================
# Hardcore is a run difficulty now, so these delegate to the active run.

func get_hardcore_keychains() -> Array:
	return get_legacy_keychains()


func set_hardcore_keychains(keychains: Array) -> void:
	set_legacy_keychains(keychains)


func clear_hardcore_keychains() -> void:
	clear_legacy_keychains()


func get_hardcore_keychain_uses() -> Dictionary:
	return get_legacy_keychain_uses()


func set_hardcore_keychain_uses(uses: Dictionary) -> void:
	set_legacy_keychain_uses(uses)


func clear_hardcore_keychain_uses() -> void:
	clear_legacy_keychain_uses()


# ======================= CUSTOM KEYCHAINS =======================

# Get saved custom keychains.
func get_custom_keychains() -> Array:
	return get_json("customKeychains", [])


# Set custom keychains.
func set_custom_keychains(keychains: Array) -> void:
	set_json("customKeychains", keychains)
	DebugLog.info("SAVE", str("[SaveManager] Custom keychains saved: ") + str(keychains))


# ======================= SETTINGS =======================

# Get the saved language preference.
func get_language() -> String:
	var lang: String = get_value("language")
	return lang if lang != "" else "en"


# Set the language preference.
func set_language(lang: String) -> void:
	set_value("language", lang)


# Get the SFX enabled state.
func is_sfx_enabled() -> bool:
	var value: String = get_value("sfxEnabled")
	return value != "false" if value != "" else true


# Set the SFX enabled state.
func set_sfx_enabled(enabled: bool) -> void:
	set_value("sfxEnabled", "true" if enabled else "false")


# Get the music volume (0-100).
func get_music_volume() -> int:
	var volume: String = get_value("musicVolume")
	return int(volume) if volume != "" else 50


# Set the music volume.
func set_music_volume(volume: int) -> void:
	set_value("musicVolume", clampi(volume, 0, 100))


# Get the SFX volume (0-100).
func get_sfx_volume() -> int:
	var volume: String = get_value("sfxVolume")
	return int(volume) if volume != "" else 50


# Set the SFX volume.
func set_sfx_volume(volume: int) -> void:
	set_value("sfxVolume", clampi(volume, 0, 100))


# Get the render distance (extra tiles drawn beyond the visible
# area, 0-4). Default 2 on desktop, 1 on mobile (the mobile Low
# preset). The display names (Low/Medium/Long/XtraLong) live in
# Configuration.gd, not here.
func get_render_distance() -> int:
	var distance: String = get_value("renderDistance")
	if distance != "":
		return clampi(int(distance), 0, 4)
	return 1 if _is_mobile_platform() else 2


# Set the render distance (extra tiles drawn beyond the visible
# area, 0-4).
func set_render_distance(distance: int) -> void:
	set_value("renderDistance", clampi(distance, 0, 4))


# ======================= GRAPHICS =======================
# Values read/written by GraphicsSettings.gd. The platform defaults
# here are the last-resort fallback; the preset table lives in
# GraphicsSettings.


# Quality preset: low / medium / high / custom.
func get_graphics_preset() -> String:
	var preset: String = get_value("graphicsPreset")
	if preset == "custom" or _GRAPHICS_QUALITIES.has(preset):
		return preset
	return "low" if _is_mobile_platform() else "high"


func set_graphics_preset(preset: String) -> void:
	set_value("graphicsPreset", preset)


# Frame rate cap. 0 = unlimited.
func get_max_fps() -> int:
	var value: String = get_value("maxFps")
	if value == "":
		return 30 if _is_mobile_platform() else 60
	return clampi(int(value), 0, 240)


func set_max_fps(fps: int) -> void:
	set_value("maxFps", clampi(int(fps), 0, 240))


# Render scale, 50-100 (percent).
func get_resolution_scale() -> int:
	var value: String = get_value("resolutionScale")
	if value == "":
		return 50 if _is_mobile_platform() else 100
	return clampi(int(value), 50, 100)


func set_resolution_scale(scale: int) -> void:
	set_value("resolutionScale", clampi(int(scale), 50, 100))


# Texture quality: low / medium / high.
func get_texture_quality() -> String:
	var value: String = get_value("textureQuality")
	if _GRAPHICS_QUALITIES.has(value):
		return value
	return "low" if _is_mobile_platform() else "high"


func set_texture_quality(quality: String) -> void:
	set_value("textureQuality", quality if _GRAPHICS_QUALITIES.has(quality) else "high")


# Effects quality: low / medium / high.
func get_effects_quality() -> String:
	var value: String = get_value("effectsQuality")
	if _GRAPHICS_QUALITIES.has(value):
		return value
	return "low" if _is_mobile_platform() else "high"


func set_effects_quality(quality: String) -> void:
	set_value("effectsQuality", quality if _GRAPHICS_QUALITIES.has(quality) else "high")


# ======================= TOUCH BUTTONS =======================

# Get the touch button setting. If the player never set it, the
# default depends on the platform: on mobile (Android/iOS, or a web
# export running on a mobile browser) touch controls are on, on PC
# they are off. Once the player toggles the option, the saved value
# wins and the platform default never overrides it.
func get_touch_enabled() -> bool:
	var value: String = get_value("touchEnabled")
	if value == "":
		return _is_mobile_platform()
	return value != "false"


# True on Android/iOS (native or web export). Touchscreen laptops
# still count as PC: they have a keyboard, so touch stays off.
func _is_mobile_platform() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")


# Set the touch button setting.
func set_touch_enabled(enabled: bool) -> void:
	set_value("touchEnabled", "true" if enabled else "false")


# ======================= FALL DAMAGE =======================

# Get the fall damage setting.
func is_fall_damage_enabled() -> bool:
	var value: String = get_value("fallDamageEnabled")
	return value == "true"


# Set the fall damage setting.
func set_fall_damage_enabled(enabled: bool) -> void:
	set_value("fallDamageEnabled", "true" if enabled else "false")


# ======================= FLOATING EFFECT ICONS =======================

# Get the floating status-icon setting. Default is ON: effects show
# in a row below the character portrait instead of over it.
func get_floating_icons_enabled() -> bool:
	var value: String = get_value("floatingIconsEnabled")
	if value == "":
		return true
	return value != "false"


# Set the floating status-icon setting.
func set_floating_icons_enabled(enabled: bool) -> void:
	set_value("floatingIconsEnabled", "true" if enabled else "false")


# ======================= HARDCORE =======================

# Get the hardcore mode setting.
func is_hardcore_enabled() -> bool:
	var value: String = get_value("hardcoreEnabled")
	return value == "true"


# Set the hardcore mode setting.
func set_hardcore_enabled(enabled: bool) -> void:
	set_value("hardcoreEnabled", "true" if enabled else "false")


# ======================= UTILITY =======================

# Clear EVERYTHING — nuclear option.
func clear_all_game_data() -> void:
	var dir := DirAccess.open("user://")
	if dir != null:
		for file in dir.get_files():
			dir.remove(file)
	invalidate_cache()
	DebugLog.info("SAVE", "complete storage wipe executed")


# Get the total size of storage (for debugging).
func get_storage_size() -> int:
	var dir := DirAccess.open("user://")
	if dir == null:
		return 0
	var total: int = 0
	for file in dir.get_files():
		total += FileAccess.get_file_as_string("user://" + file).length()
	return total


# Log all stored keys (for debugging).
func log_all_keys() -> void:
	DebugLog.section("SAVE", "storage contents")
	var config := _get_config()
	if not config.has_section(SAVE_SECTION):
		DebugLog.info("SAVE", "(empty)")
		return
	for key in config.get_section_keys(SAVE_SECTION):
		var value = config.get_value(SAVE_SECTION, key)
		DebugLog.info("SAVE", "%s: %s" % [key, str(value)])
	DebugLog.info("SAVE", "total size: ~%d KB" % int(get_storage_size() / 1024.0))
