# ==============================================================
# =============== BLESSING SELECTION POPUP =====================
# ==============================================================
# Grid of the cursed keychains the player is carrying. Blessing breaks
# exactly one of them per use; with more than one curse this popup asks
# which bond to sever. Cancel leaves every curse in place and spends
# nothing.

extends CanvasLayer

signal curse_selected(keychain_id: String)
signal cancelled

const CARD_SCENE := "res://scenes/menu/bundle/KeychainCard.tscn"
const FONT_PATH := "res://assets/font/Shampoos-Regular.ttf"

@onready var _title: Label = $Center/VBox/TitleLabel
@onready var _grid: GridContainer = $Center/VBox/Grid
@onready var _cancel_button: Button = $Center/VBox/CancelButton

var _locale_manager = null


func _ready() -> void:
	visible = false
	_cancel_button.pressed.connect(_on_cancel_pressed)

	var font: FontFile = load(FONT_PATH)
	_title.add_theme_font_override("font", font)
	_title.add_theme_font_size_override("font_size", 28)
	_cancel_button.add_theme_font_override("font", font)
	_cancel_button.add_theme_font_size_override("font_size", 22)


# Shows the grid for the given cursed keychain ids.
func show_popup(curses: Array, locale_manager) -> void:
	_locale_manager = locale_manager

	_title.text = _get_text("bundle.blessingTitle", "Choose a curse to break:")
	_cancel_button.text = _get_text("ui.cancel", "Cancel")

	_clear_grid()
	for keychain_id in curses:
		var data: Dictionary = {"id": keychain_id, "rareza": "cursed"}
		var card: Control = load(CARD_SCENE).instantiate()
		_grid.add_child(card)
		card.setup(data, locale_manager, "compact")
		card.pressed.connect(_on_card_pressed.bind(keychain_id))

	visible = true


func close() -> void:
	visible = false
	_clear_grid()


func _on_card_pressed(keychain_id: String) -> void:
	AudioManager.play_click_sfx()
	curse_selected.emit(keychain_id)
	close()


func _on_cancel_pressed() -> void:
	AudioManager.play_click_sfx()
	cancelled.emit()
	close()


func _clear_grid() -> void:
	for child in _grid.get_children():
		child.queue_free()


func _get_text(key: String, fallback: String) -> String:
	if _locale_manager != null:
		var r = _locale_manager.get_translation(key)
		if r is String and r != "" and r != key:
			return r
	return fallback
