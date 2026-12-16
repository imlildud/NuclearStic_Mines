# ==============================================================
# ==================== BUNDLE UI MANAGER =======================
# ==============================================================
# Orchestrator for BundlePopup. It rolls the tier, the keychain/empty
# split and the keychain list, then wires the popup signals. No UI code
# here.
#
# Public API:
#   - show_bundle_popup(tile_x, tile_y)
#   - close()
#
# Scene instances are parented to GameManager (a Node) so they can
# use get_tree() for timers and tweens.

extends RefCounted
class_name BundleUIManager

const BUNDLE_POPUP_SCENE := "res://scenes/menu/bundle/BundlePopup.tscn"

var game_manager = null
var bundle_manager = null
var audio_manager = null
var locale_manager = null
var is_open: bool = false
var current_bundle: Dictionary = {}
var current_keychains: Array = []
var selected_count: int = 0
var total_keychains: int = 0

# Active scene instance (parented to GameManager).
var _bundle_popup: CanvasLayer = null


func _init(gm = null, bm = null, audio = null) -> void:
	game_manager = gm
	bundle_manager = bm
	audio_manager = audio


func set_locale_manager(lm) -> void:
	locale_manager = lm


func get_text(key: String) -> String:
	if locale_manager != null:
		var r = locale_manager.get_translation(key)
		if r is String and r != "":
			return r
	return key


# ======================= SHOW BUNDLE =======================

func show_bundle_popup(tile_x: int, tile_y: int) -> void:
	if is_open:
		return

	var player = game_manager.get_player()
	var max_size: int = player.max_inventory_size if player.max_inventory_size > 0 else 5
	var is_inventory_full: bool = player.inventory.size() >= max_size

	var tier_key: String = bundle_manager.get_tier()
	var tier: Dictionary = bundle_manager.bundle_tiers[tier_key]

	# Two independent rolls: does this bundle contain keychains, and if
	# so which ones. An empty roll keeps the bundle visible but gives
	# nothing, like the table in docs/EXTRAS.md.
	var keychains: Array = []
	if bundle_manager.roll_keychain_drop(tier_key):
		keychains = bundle_manager.get_bundle_keychains(tier_key)

	var swappable: Array = _get_swappable_keychains(player) if is_inventory_full else []

	current_bundle = {"tierKey": tier_key, "tier": tier, "keychains": keychains}
	current_keychains = keychains
	is_open = true
	selected_count = 0
	total_keychains = keychains.size()

	game_manager.set_game_input_locked(true)
	_show_bundle_scene(tier_key, keychains, is_inventory_full, swappable)


func _show_bundle_scene(tier_key: String, keychains: Array, is_inventory_full: bool, swappable: Array) -> void:
	_bundle_popup = load(BUNDLE_POPUP_SCENE).instantiate()
	game_manager.add_child(_bundle_popup)
	_bundle_popup.keychain_taken.connect(_on_keychain_taken)
	_bundle_popup.swap_confirmed.connect(_on_swap_confirmed)
	_bundle_popup.closed.connect(_on_bundle_closed)
	_bundle_popup.show_bundle(tier_key, keychains, locale_manager, is_inventory_full, swappable)


# Equipped keychains the player is allowed to swap out. Curses are
# bound to the player, so they never appear here. Duplicates are shown
# once (the model drops the most depleted copy).
func _get_swappable_keychains(player) -> Array:
	var result: Array = []
	var seen: Dictionary = {}
	for keychain_id in player.inventory:
		if seen.has(keychain_id):
			continue
		if bundle_manager.is_cursed(keychain_id):
			continue
		var data: Dictionary = bundle_manager.get_keychain_data(keychain_id)
		if data.is_empty():
			continue
		seen[keychain_id] = true
		result.append(data)
	return result


func _on_bundle_closed() -> void:
	if _bundle_popup != null:
		_bundle_popup.queue_free()
		_bundle_popup = null
	is_open = false
	game_manager.set_game_input_locked(false)


func _on_keychain_taken(keychain: Dictionary) -> void:
	var player = game_manager.get_player()
	player.add_keychain(keychain["id"])

	KeychainConfig.init_keychain_uses_for_player(player)
	game_manager.get_flag_mode_manager().update_swamp_button_ui()
	game_manager.get_reversion_manager().update_button_ui()
	# Passive keychains apply immediately, not on the next level.
	game_manager.refresh_keychain_effects()

	if audio_manager != null:
		audio_manager.play_rescue_sfx()

	selected_count += 1
	is_open = false
	game_manager.set_game_input_locked(false)


# Full inventory: the new keychain replaces one equipped, non-cursed
# keychain. The model removes the most depleted copy so a swap never
# throws away the copy with the most charges.
func _on_swap_confirmed(new_keychain: Dictionary, old_keychain_id: String) -> void:
	var player = game_manager.get_player()
	player.remove_keychain_copy(old_keychain_id)
	player.add_keychain(new_keychain["id"])

	KeychainConfig.init_keychain_uses_for_player(player)
	game_manager.get_flag_mode_manager().update_swamp_button_ui()
	game_manager.get_reversion_manager().update_button_ui()
	game_manager.refresh_keychain_effects()

	if audio_manager != null:
		audio_manager.play_rescue_sfx()

	selected_count += 1
	is_open = false
	game_manager.set_game_input_locked(false)

	if _bundle_popup != null:
		_bundle_popup.queue_free()
		_bundle_popup = null


# ======================= CLOSE =======================

func close() -> void:
	if _bundle_popup != null:
		_bundle_popup.queue_free()
		_bundle_popup = null

	is_open = false
	game_manager.set_game_input_locked(false)
