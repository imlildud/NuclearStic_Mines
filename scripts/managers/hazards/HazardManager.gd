# ==============================================================
# ==================== HAZARD MANAGER ===========================
# ==============================================================
# Handles hazard regeneration.
#
# Called from GameManager.handle_input when the player has
# Regeneration active (e.g. after rescuing a pal).
# Regenerates hazards, recalculates hazard counts, updates vision,
# and clears the regen flag.

extends RefCounted
class_name HazardManager

var game_manager = null


func _init(gm = null) -> void:
	game_manager = gm


# Regenerates hazards based on the current mode and level.
func regenerate(game) -> void:
	DebugLog.info("BOARD", "Regenerating hazards - Rescued: %d" % game.player.get_rescued())

	var hazard_amount: int
	var hazard_intensity: int
	var size: int

	var config: Dictionary = game.config
	var player = game.player
	var board_ctrl = game.board_ctrl
	var current_level: int = game.current_level
	var logical_level: int = DifficultyScaler.get_logical_level(current_level)
	var is_hardcore: bool = game.is_hardcore_enabled()

	if config.get("mode") == "legacy":
		if is_hardcore:
			size = config.get("size", 12)
			hazard_intensity = config.get("hazards", 0)
			hazard_amount = DifficultyScaler.get_hazard_count_by_size(size)
			DebugLog.info("BOARD", "[Hardcore Regen] Size: %d, Amount: %d" % [size, hazard_amount])
		else:
			size = DifficultyScaler.get_board_size(logical_level)
			hazard_amount = DifficultyScaler.get_hazard_count(logical_level)
			hazard_intensity = logical_level
	else:
		size = config.get("size", 8)
		hazard_amount = DifficultyScaler.get_hazard_count_by_size(size)
		hazard_intensity = config.get("hazards", 0)

	if board_ctrl.has_method("set_zone"):
		var zone: String = str(config.get("zone", ""))
		if zone == "" and game.has_method("get_zone"):
			zone = str(game.get_zone())
		if zone == "":
			zone = "all"
		board_ctrl.set_zone(zone)
	board_ctrl.regenerate_hazards(game.board, hazard_amount, hazard_intensity, size)
	board_ctrl.track_hazard_count(game.board)
	if game.has_method("get_geyser_controller"):
		var geyser_controller = game.get_geyser_controller()
		if geyser_controller != null:
			geyser_controller.setup_board(game.board)
	if game.has_method("get_chimney_controller"):
		var chimney_controller = game.get_chimney_controller()
		if chimney_controller != null:
			chimney_controller.setup_board(game.board)
	if game.has_method("get_blamer_controller"):
		var blamer_controller = game.get_blamer_controller()
		if blamer_controller != null:
			blamer_controller.restore_board(game.board)
	if game.has_method("get_smoker_controller"):
		var smoker_controller = game.get_smoker_controller()
		if smoker_controller != null:
			smoker_controller.restore_board(game.board)
	if game.has_method("get_heavy_smoke_controller"):
		var smoke_controller = game.get_heavy_smoke_controller()
		if smoke_controller != null and smoke_controller.has_method("restore_board"):
			smoke_controller.restore_board(game.board)
	if game.has_method("get_oil_controller"):
		var oil_controller = game.get_oil_controller()
		if oil_controller != null and oil_controller.has_method("restore_board"):
			oil_controller.restore_board(game.board)
	board_ctrl.update_vision(game.board, player)
	player.set_regen(false)
