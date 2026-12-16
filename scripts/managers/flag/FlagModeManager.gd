# ==============================================================
# ==================== FLAG MODE MANAGER ========================
# ==============================================================
# Manages flag modes:
#   0 = Normal (place flags)
#   1 = Revelation (reveal a tile, 10 uses)
#   2 = Memory (place lettered markers a/b/c, 3 per level)
#   3 = Purity (clean a damage-ratio tile, 20 uses)
#   4 = Softance (1 use, +1 SP)
#   5 = Resistance (1 use, +1 AP)
#   6..11 = Warmly / Power / Blessing / Ignorance / Favor / Skip
#           (warmly, power, ignorance, favor and skip are implemented;
#            blessing is TODO)
#
# Mode metadata lives in MODES so availability, the HUD count and the
# depleted check all come from one table instead of parallel matches.
# The available modes depend on which keychains the player has.

extends RefCounted
class_name FlagModeManager

# ======================= SIGNALS =======================

# Emitted when the flag UI should update (icon + count).
signal update_flag_ui(icon_file: String, text: String, is_active: bool)

# Emitted when the swamp button state changes.
signal update_swamp_button(state_class: String)

# ======================= MODE IDS =======================

const MODE_NORMAL: int = 0
const MODE_REVELATION: int = 1
const MODE_MEMORY: int = 2
const MODE_PURITY: int = 3
const MODE_SOFTANCE: int = 4
const MODE_RESISTANCE: int = 5
const MODE_WARMLY: int = 6
const MODE_POWER: int = 7
const MODE_BLESSING: int = 8
const MODE_IGNORANCE: int = 9
const MODE_FAVOR: int = 10
const MODE_SKIP: int = 11

# Mode order used by the F cycle. Mode 0 is always first and is added
# separately, so it is not in this list.
const MODE_ORDER: Array = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]

# mode -> { keychain id, HUD icon file }
const MODES: Dictionary = {
	1:  {"keychain": "revelation", "icon": "remainingreveals.png"},
	2:  {"keychain": "memory",     "icon": "remainingmemories.png"},
	3:  {"keychain": "purity",     "icon": "remainingcleans.png"},
	4:  {"keychain": "softance",   "icon": "remainingsoftance.png"},
	5:  {"keychain": "resistance", "icon": "remainingresistance.png"},
	6:  {"keychain": "warmly",     "icon": "remainingsoup.png"},
	7:  {"keychain": "power",      "icon": "remainingpower.png"},
	8:  {"keychain": "blessing",   "icon": "remainingbless.png"},
	9:  {"keychain": "ignorance",  "icon": "remainingignorance.png"},
	10: {"keychain": "favor",      "icon": "remainingfavors.png"},
	11: {"keychain": "skip",       "icon": "remainingskip.png"},
}

# ======================= STATE =======================

var game_manager = null
var flag_mode: int = MODE_NORMAL
var memory_markers: int = 3


func _init(gm = null) -> void:
	game_manager = gm


# ======================= GETTERS / SETTERS =======================

func get_flag_mode() -> int:
	return flag_mode


func set_flag_mode(mode: int) -> void:
	flag_mode = mode
	update_ui()
	DebugLog.info("FLAG", "[FlagMode] Mode set to: %d" % mode)


# ======================= AVAILABLE MODES =======================

# Returns the list of modes the player can currently use.
# Mode 0 (normal) is always available.
func get_available_modes() -> Array:
	var player = game_manager.get_player()
	if player == null:
		return [MODE_NORMAL]

	var modes: Array = [MODE_NORMAL]
	for mode in MODE_ORDER:
		var keychain_id: String = MODES[mode]["keychain"]
		if not player.has_keychain(keychain_id):
			continue
		# Limited-use keychains must still have a charge left. Memory
		# has no uses, so it is always available while equipped.
		# Pact keeps a 0-use keychain usable (paid with HP).
		if KeychainConfig.has_uses(keychain_id) and player.get_keychain_uses(keychain_id) <= 0:
			if not player.has_keychain("pact"):
				continue
		modes.append(mode)

	return modes


# Returns true if the player has any non-normal mode available.
func has_any_mode() -> bool:
	return get_available_modes().size() > 1


# Cycles to the next available mode.
func cycle_mode() -> void:
	var available: Array = get_available_modes()
	var current_index: int = available.find(flag_mode)
	if current_index == -1:
		current_index = 0
	var next_index: int = (current_index + 1) % available.size()
	set_flag_mode(available[next_index])


# ======================= UI UPDATE =======================

# Single source of truth for the icon/count shown by the flag slot.
# HUD._update_flags() consumes this too, so adding a mode only touches
# the MODES table above.
func get_mode_info(mode: int = -1) -> Dictionary:
	if mode < 0:
		mode = flag_mode

	var player = game_manager.get_player()

	if mode == MODE_NORMAL or not MODES.has(mode):
		return {
			"icon": "remainingflags.png",
			"text": str(player.get_flags()) if player != null else "0",
			"is_active": false,
		}

	var keychain_id: String = MODES[mode]["keychain"]
	var text: String = "0"
	if mode == MODE_MEMORY:
		text = str(maxi(0, 3 - count_memory_markers()))
	elif player != null:
		text = str(player.get_keychain_uses(keychain_id))

	return {
		"icon": MODES[mode]["icon"],
		"text": text,
		"is_active": true,
	}


# Emits the current flag UI state (icon + count) to the UI scene.
func update_ui() -> void:
	var info: Dictionary = get_mode_info()
	update_flag_ui.emit(info["icon"], info["text"], info["is_active"])
	update_swamp_button_ui()


# Emits the swamp button state to the UI scene.
func update_swamp_button_ui() -> void:
	var has_modes: bool = has_any_mode()
	var is_active: bool = flag_mode != MODE_NORMAL

	if has_modes and is_active:
		update_swamp_button.emit("active")
	elif has_modes:
		update_swamp_button.emit("")
	else:
		update_swamp_button.emit("disabled")


# ======================= MEMORY MARKERS =======================

# Counts how many memory markers are currently on the board.
func count_memory_markers() -> int:
	var board: Array = game_manager.get_board()
	if board.is_empty():
		return 0
	var count: int = 0
	for i in range(board.size()):
		for j in range(board.size()):
			if board[i][j].has_memory_marker():
				count += 1
	return count


# Clears all memory markers from the board.
func reset_memory_markers() -> void:
	var board: Array = game_manager.get_board()
	if board.is_empty():
		return
	for i in range(board.size()):
		for j in range(board.size()):
			board[i][j].clear_memory_marker()
	update_ui()


# ======================= DEPLETION CHECK =======================

# Called after a mode is used. If the current mode's keychain is
# depleted, switches back to Normal mode and updates the UI.
func check_depleted() -> void:
	var player = game_manager.get_player()
	if player == null:
		return

	if not MODES.has(flag_mode):
		return

	var keychain_id: String = MODES[flag_mode]["keychain"]
	if not KeychainConfig.has_uses(keychain_id):
		return

	if player.get_keychain_uses(keychain_id) <= 0:
		# Pact keeps the keychain at 0 uses and the mode selectable;
		# the next use is paid with HP. If damage removed it from the
		# inventory, fall through to Normal.
		if player.has_keychain("pact") and player.has_keychain(keychain_id):
			return
		DebugLog.info("FLAG", "[FlagMode] %s depleted, switching to normal" % keychain_id)
		set_flag_mode(MODE_NORMAL)
		update_ui()
		update_swamp_button_ui()
