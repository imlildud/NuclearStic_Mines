# ==============================================================
# =================== KEYCHAIN CONFIG ===========================
# ==============================================================
# Centralized configuration for all keychain properties.
#
# Two categories:
#   - LIMITED USES: keychains that have a max use count and are
#     consumed over time (revelation, descent, salvation, purity,
#     reversion).
#   - PASSIVE: keychains that are always active while in inventory.
#
# All methods are static: call as `KeychainConfig.has_uses("reversion")`.

class_name KeychainConfig
extends RefCounted

# ======================= DATA =======================

# Keychains with limited uses: id -> max_uses
const USES: Dictionary = {
	# Typical
	"warmly": 1,
	# Abnormal
	"purity": 20,
	"descent": 9,
	# Extravagant
	"revelation": 10,
	"salvation": 3,
	"softance": 1,
	# Unheard
	"reversion": 3,
	"power": 3,
	"resistance": 1,
	# Platinum
	"skip": 1,
	"favor": 6,
	"blessing": 1,
	"ignorance": 3,
}

# Keychains that are passive (no uses consumed).
const PASSIVE: Array = [
	# Typical
	"horizon", "home", "topography", "memory", "safekeeping",
	# Abnormal
	"protection","destiny", "ascent", "glassy",
	# Extravagant
	"stealth", "concentration", "pardon",
	# Unheard
	"vision", "continuity", "credit", "trifecta",
	# Cursed
	"judgment", "link", "oblivion", "delirium", "pact",
	# Platinum
	"greed", "fortune", "stuffed",
]


# ======================= QUERIES =======================

# Returns true if the keychain has limited uses.
static func has_uses(id: String) -> bool:
	return USES.has(id)


# Returns the max uses for a keychain. Returns 0 if it has none.
static func get_max_uses(id: String) -> int:
	return int(USES.get(id, 0))


# Returns true if the keychain is passive.
static func is_passive(id: String) -> bool:
	return PASSIVE.has(id)


# ======================= PLAYER INITIALIZATION =======================

# Initializes the limited-use keychains in the player's inventory.
# Preserves uses already set (e.g. from a loaded save).
static func init_keychain_uses_for_player(player) -> void:
	if player == null:
		return

	for id in USES.keys():
		if player.inventory.has(id):
			# Only initialize if not already set (preserve saved uses).
			# Pact keeps depleted keychains at 0, so an explicit 0 is a
			# real state and must not be refilled.
			if not player.keychain_uses.has(id):
				player.init_keychain_uses(id, USES[id])
			elif player.keychain_uses[id] == 0 and not player.has_keychain("pact"):
				player.init_keychain_uses(id, USES[id])
