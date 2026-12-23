# ==============================================================
# ==================== LEVEL CONFIGURATOR =======================
# ==============================================================
# Handles board configuration and level setup.
#
# Called from GameManager.start_game() and GameManager.retry_level().
# It dispatches by mode (tutorial, test, legacy, custom/daily) and
# fills `game.board` with the generated board.
#
# NOTE: Uses DifficultyScaler for size/hazard/pal/zone values on the
# legacy and custom paths. Tutorial and test paths are fixed sizes.

extends RefCounted
class_name LevelConfigurator

var game_manager = null


func _init(gm = null) -> void:
	game_manager = gm


# Configures the board for the current game.
func configure(game) -> void:
	var size: int
	var pals: int
	var hazard_amount: int
	var hazard_intensity: int
	var height_intensity: int
	var obstacle_intensity: int
	var zone: String
	var child_level: int

	var config: Dictionary = game.config
	var player = game.player
	var board_ctrl = game.board_ctrl
	var char_ctrl = game.char_ctrl
	var current_level: int = game.current_level
	var is_hardcore: bool = game.is_hardcore_enabled()

	# Legacy stores the display level in `current_level`; the board is
	# built from the logical level so it stops growing every 10 levels.
	# Daily/Custom ignore both and keep using their config values.
	var logical_level: int = DifficultyScaler.get_logical_level(current_level)
	var run_id: String = str(config.get("run_id", ""))

	# ===== TUTORIAL MODE =====
	if config.get("mode") == "tutorial":
		game.board = board_ctrl.generate_board(5)
		char_ctrl.get_start_coords(game.board)
		board_ctrl.update_vision(game.board, player)
		return

	# ===== TEST MODE =====
	if config.get("mode") == "test":
		if board_ctrl.has_method("set_zone"):
			board_ctrl.set_zone(str(config.get("zone", "all")))
		game.board = board_ctrl.generate_board(24)
		char_ctrl.get_start_coords(game.board)
		board_ctrl.update_vision(game.board, player)
		return

	# ===== LEGACY MODE =====
	if config.get("mode") == "legacy":
		var display_zone: String = DifficultyScaler.get_zone_by_level(current_level, run_id)
		if is_hardcore:
			# Hardcore keeps its harsher parameters, but they follow
			# the logical level now (same circuits as Classic).
			size = 12 + logical_level
			pals = DifficultyScaler.get_pal_count(logical_level) + 4
			hazard_amount = DifficultyScaler.get_hazard_count_by_size(size)
			hazard_intensity = 5 + logical_level
			height_intensity = 10 + logical_level
			obstacle_intensity = 10 + logical_level
			zone = display_zone
			child_level = logical_level
		else:
			size = DifficultyScaler.get_board_size(logical_level)
			hazard_amount = DifficultyScaler.get_hazard_count(logical_level)
			pals = DifficultyScaler.get_pal_count(logical_level)
			height_intensity = logical_level
			obstacle_intensity = logical_level
			zone = display_zone
			child_level = logical_level

	# ===== CUSTOM / DAILY MODE =====
	else:
		size = config.get("size", 8)
		pals = config.get("pals", 1)
		hazard_amount = DifficultyScaler.get_hazard_count_by_size(size)
		hazard_intensity = config.get("hazards", 0)
		height_intensity = config.get("obstacles", 0)
		obstacle_intensity = config.get("obstacles", 0)
		zone = config.get("zone", "backyard")
		child_level = 10

	# Generate board
	game.board = board_ctrl.generate_board(size)
	if config.get("seed", null) != null:
		board_ctrl.set_seed(config["seed"])
		DebugLog.info("BOARD", "seed=%s" % str(config["seed"]))

	# The zone is computed above. Write it back so the renderer, music
	# and the level-start modal all read the same value. Before this,
	# the local `zone` was only printed and Legacy relied on whatever
	# PunchcardPanel had stored.
	config["zone"] = zone
	if board_ctrl.has_method("set_zone"):
		board_ctrl.set_zone(zone)

	game.board = board_ctrl.generate_start_and_pal(game.board, pals, child_level)
	game.board = board_ctrl.set_safe_tiles(game.board, size)
	game.board = board_ctrl.generate_heights(game.board, height_intensity, size)
	game.board = board_ctrl.generate_obstacles(game.board, obstacle_intensity, size)
	game.board = board_ctrl.generate_hazards(game.board, hazard_amount, hazard_intensity, size)
	game.board = board_ctrl.track_hazard_count(game.board, size)

	if config.get("mode") == "legacy":
		game.board = board_ctrl.generate_treasures(game.board, size)

	char_ctrl.set_character_pals(pals)
	char_ctrl.get_start_coords(game.board)
	board_ctrl.update_vision(game.board, player)

	DebugLog.info("BOARD", "mode=%s seed=%s size=%d pals=%d hazards=%d zone=%s character=%s" % [
		str(config.get("mode")),
		str(config.get("seed")),
		size,
		pals,
		hazard_amount,
		zone,
		str(config.get("character"))
	])
