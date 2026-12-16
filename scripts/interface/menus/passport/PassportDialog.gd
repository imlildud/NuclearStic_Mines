# ==============================================================
# ====================== PASSPORT DIALOG =======================
# ==============================================================
# Custom confirmation / info modal for the Passport. Uses the same
# welcome.png paper card, Shampoos font and green/red button styles
# as the other modal scenes instead of Godot's default dialog.
#
# Delete: red confirm + green cancel.
# Info (run limit): green OK only.

extends CanvasLayer

signal confirmed
signal canceled

@onready var _title: Label = $Root/Card/TitleLabel
@onready var _message: RichTextLabel = $Root/Card/MessageText
@onready var _danger_button: Button = $Root/Card/Buttons/DangerButton
@onready var _ok_button: Button = $Root/Card/Buttons/OkButton
@onready var _cancel_button: Button = $Root/Card/Buttons/CancelButton

const FONT_PATH := "res://assets/font/Shampoos-Regular.ttf"


func _ready() -> void:
	visible = false
	_danger_button.pressed.connect(_on_confirmed)
	_ok_button.pressed.connect(_on_confirmed)
	_cancel_button.pressed.connect(_on_canceled)

	var font: FontFile = load(FONT_PATH)
	_title.add_theme_font_override("font", font)
	_message.add_theme_font_override("normal_font", font)
	_danger_button.add_theme_font_override("font", font)
	_ok_button.add_theme_font_override("font", font)
	_cancel_button.add_theme_font_override("font", font)

	ButtonFeedback.attach(_danger_button)
	ButtonFeedback.attach(_ok_button)
	ButtonFeedback.attach(_cancel_button)


# Delete confirmation: two buttons, red for the destructive action.
func show_confirm(title: String, text: String, confirm_text: String, cancel_text: String) -> void:
	_title.text = title
	_message.text = text
	_danger_button.text = confirm_text
	_cancel_button.text = cancel_text
	_danger_button.visible = true
	_ok_button.visible = false
	_cancel_button.visible = true
	visible = true


# Single-button information modal (e.g. the 20-run limit).
func show_info(title: String, text: String, ok_text: String) -> void:
	_title.text = title
	_message.text = text
	_ok_button.text = ok_text
	_danger_button.visible = false
	_ok_button.visible = true
	_cancel_button.visible = false
	visible = true


func close() -> void:
	visible = false


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_on_canceled()


func _on_confirmed() -> void:
	AudioManager.play_click_sfx()
	visible = false
	confirmed.emit()


func _on_canceled() -> void:
	AudioManager.play_click_sfx()
	visible = false
	canceled.emit()
