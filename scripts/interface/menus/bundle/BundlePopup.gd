# ==============================================================
# ====================== BUNDLE POPUP ==========================
# ==============================================================
# Displays the bundle image, the keychain grid and a red cancel button
# that lets the player leave without taking anything.
#
# Flow:
#   1. The bundle starts closed. Clicking it opens the grid.
#   2. Picking a keychain takes it (or, with a full inventory, opens a
#      swap grid with the equipped non-cursed keychains).
#   3. Cancel in the grid leaves the bundle; cancel in the swap grid
#      goes back to the keychain grid.
#
# The BundleUIManager (RefCounted) owns this scene: it instantiates it,
# calls `show_bundle(...)`, and listens to `keychain_taken`,
# `swap_confirmed` and `closed`.

extends CanvasLayer

signal keychain_taken(keychain: Dictionary)
signal swap_confirmed(new_keychain: Dictionary, old_keychain_id: String)
signal closed

const CARD_SCENE := "res://scenes/menu/bundle/KeychainCard.tscn"
const BUNDLE_PATH := "res://assets/hud/game/bundles/%s.png"
const BUNDLE_OPEN_PATH := "res://assets/hud/game/bundles/%s_open.png"
const NONE_ICON_PATH := "res://assets/hud/game/keychains/keychain_none.png"
const FONT_PATH := "res://assets/font/Shampoos-Regular.ttf"

@onready var _bundle_image: TextureRect = $Center/VBox/BundleImage
@onready var _title: Label = $Center/VBox/TitleLabel
@onready var _grid: GridContainer = $Center/VBox/KeychainGrid
@onready var _cancel_button: Button = $Center/VBox/CancelButton

var _tier_key: String = ""
var _keychains: Array = []
var _swappable: Array = []
var _pending_keychain: Dictionary = {}
var _locale_manager = null
var _card_scene: PackedScene = null
var _is_open: bool = false
var _bundle_opened: bool = false
var _inventory_full: bool = false
var _swap_mode: bool = false


func _ready() -> void:
	_card_scene = load(CARD_SCENE)
	_bundle_image.gui_input.connect(_on_bundle_image_gui_input)
	_bundle_image.mouse_entered.connect(_on_bundle_hover)
	_bundle_image.mouse_exited.connect(_on_bundle_unhover)
	_cancel_button.pressed.connect(_on_cancel_pressed)

	var font: FontFile = load(FONT_PATH)
	_title.add_theme_font_override("font", font)
	_title.add_theme_font_size_override("font_size", 28)
	_cancel_button.add_theme_font_override("font", font)
	_cancel_button.add_theme_font_size_override("font_size", 28)

	visible = false


# Shows the bundle in the "closed" state (image visible, grid hidden).
func show_bundle(tier_key: String, keychains: Array, locale_manager, inventory_full: bool = false, swappable: Array = []) -> void:
	_tier_key = tier_key
	_keychains = keychains
	_swappable = swappable
	_locale_manager = locale_manager
	_inventory_full = inventory_full
	_swap_mode = false
	_pending_keychain = {}
	_is_open = true
	_bundle_opened = false

	# ScrapBundle has no art yet: use the generic bundle icon until the
	# scrap system gets its own asset.
	var asset_key: String = tier_key
	if not ResourceLoader.exists(BUNDLE_PATH % tier_key):
		asset_key = "bundle"

	_bundle_image.texture = load(BUNDLE_PATH % asset_key)
	_bundle_image.visible = true
	_bundle_image.modulate = Color(1, 1, 1, 1)
	_bundle_image.scale = Vector2.ONE
	_grid.visible = false
	_clear_grid()

	_title.visible = false
	_title.text = ""
	_cancel_button.text = _get_text("ui.cancel", "Cancel")
	_cancel_button.visible = true
	visible = true


# ======================= OPEN =======================

func _on_bundle_image_gui_input(event: InputEvent) -> void:
	if not _is_open or _bundle_opened:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_open_bundle()


func _open_bundle() -> void:
	_bundle_opened = true
	var asset_key: String = _tier_key
	if not ResourceLoader.exists(BUNDLE_OPEN_PATH % _tier_key):
		asset_key = "bundle"
	_bundle_image.texture = load(BUNDLE_OPEN_PATH % asset_key)
	AudioManager.play_click_sfx()

	# Wait 300ms (matching JS), then swap to the grid.
	await get_tree().create_timer(0.3).timeout
	if not _is_open:
		return

	if _keychains.is_empty():
		_show_empty()
		return

	_bundle_image.visible = false
	_show_keychains()


# Empty roll: show the "no keychain" art instead of a blank popup.
func _show_empty() -> void:
	_clear_grid()
	_grid.visible = false
	_bundle_image.texture = load(NONE_ICON_PATH)
	_bundle_image.visible = true
	_title.text = _get_text("bundle.nothingFound", "Nothing found...")
	_title.visible = true
	_cancel_button.visible = true


func _show_keychains() -> void:
	_swap_mode = false
	_clear_grid()
	_grid.columns = 3
	_grid.visible = true
	_title.visible = false
	_cancel_button.visible = true
	_cancel_button.text = _get_text("ui.cancel", "Cancel")

	for data in _keychains:
		var card: Control = _card_scene.instantiate()
		_grid.add_child(card)
		card.setup(data, _locale_manager, "compact")
		card.pressed.connect(_on_card_pressed.bind(data, card))


# Removes the cards right away (not just queue_free) so a grid rebuild
# from swap mode back to the bundle list cannot briefly show both sets.
func _clear_grid() -> void:
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()


# ======================= TAKE / SWAP =======================

func _on_card_pressed(data: Dictionary, card: Control) -> void:
	if not _is_open or _swap_mode:
		return

	if _inventory_full:
		_show_swap_candidates(data)
		return

	# Mark the card as taken and emit the signal.
	card.play_taken(func():
		_is_open = false
		visible = false
		keychain_taken.emit(data)
		closed.emit()
	)


# Full inventory: show the equipped, non-cursed keychains. Picking one
# replaces it with the bundle keychain the player clicked.
func _show_swap_candidates(new_keychain: Dictionary) -> void:
	_pending_keychain = new_keychain
	_swap_mode = true
	_clear_grid()
	_grid.columns = 3
	_grid.visible = true
	_title.visible = true
	_cancel_button.visible = true
	_cancel_button.text = _get_text("ui.cancel", "Cancel")

	if _swappable.is_empty():
		_title.text = _get_text("bundle.swapEmpty", "No keychain can be swapped.")
		return

	_title.text = _get_text("bundle.swapTitle", "Choose a keychain to swap out:")
	for data in _swappable:
		var card: Control = _card_scene.instantiate()
		_grid.add_child(card)
		card.setup(data, _locale_manager, "compact")
		card.pressed.connect(_on_swap_card_pressed.bind(str(data.get("id", ""))))


func _on_swap_card_pressed(old_keychain_id: String) -> void:
	if not _is_open or not _swap_mode or _pending_keychain.is_empty():
		return
	AudioManager.play_click_sfx()
	# The manager removes the old copy, adds the new one and frees us.
	swap_confirmed.emit(_pending_keychain, old_keychain_id)


# ======================= CANCEL =======================

func _on_cancel_pressed() -> void:
	AudioManager.play_click_sfx()

	# In swap mode the red button only backs out of the swap: the
	# bundle is still there and the player can pick another keychain
	# or cancel the whole bundle on the next press.
	if _swap_mode:
		_show_keychains()
		return

	_is_open = false
	visible = false
	closed.emit()


# ======================= HOVER FEEDBACK =======================

func _on_bundle_hover() -> void:
	AudioManager.play_hover_sfx()
	var tween := create_tween()
	tween.tween_property(_bundle_image, "scale", Vector2(1.05, 1.05), 0.12)
	tween.parallel().tween_property(_bundle_image, "modulate", Color(1.25, 1.25, 1.25, 1), 0.12)


func _on_bundle_unhover() -> void:
	var tween := create_tween()
	tween.tween_property(_bundle_image, "scale", Vector2.ONE, 0.12)
	tween.parallel().tween_property(_bundle_image, "modulate", Color(1, 1, 1, 1), 0.12)


# ======================= TEXT =======================

func _get_text(key: String, fallback: String) -> String:
	if _locale_manager != null:
		var r = _locale_manager.get_translation(key)
		if r is String and r != "" and r != key:
			return r
	return fallback
