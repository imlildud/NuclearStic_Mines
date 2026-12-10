# ==============================================================
# ========================= MAIN ==============================
# ==============================================================
# Root scene of the game. Loads the main menu on startup.
# All scene transitions go through this node so we have a single
# entry point.

extends Node

const MAIN_MENU_SCENE := "res://scenes/menu/MainMenu.tscn"


# Load the main menu as the first scene.
func _ready() -> void:
	# Apply the saved graphics settings (FPS cap, VSync, render
	# scale...) before anything is loaded, so the whole session runs
	# with the player's choice.
	GraphicsSettings.apply_saved()
	get_tree().change_scene_to_file.call_deferred(MAIN_MENU_SCENE)
