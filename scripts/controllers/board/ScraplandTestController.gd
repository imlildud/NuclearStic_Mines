# Scrapland test board: every Scrapland hazard/obstacle at heights 0-4,
# synergy arena, and a display of tile states. Played with Chef.
extends BaseBoardController
class_name ScraplandTestController

func _init(player_ref = null) -> void:
	player = player_ref
	is_procedural = false

func generate_board(_board_size: int = 24) -> Array:
	return get_test_board()

func get_test_board() -> Array:
	var board: Array = create_empty_board(24)
	board[12][0].set_start(true)
	for x in range(13, 24):
		board[x][0].set_treasure(true)

	# Obstacles by row, heights 0-4 across columns 0-4
	var obstacles := ["natural", "chimney", "oil", "puddle", "scrap_spikes", "pit"]
	for i in obstacles.size():
		var y := 3 + i * 2
		for h in range(5):
			board[h][y].set_obstacletype(obstacles[i])
			board[h][y].set_tileheight(h)

	# Hazards by column, heights 0-4 down rows 3,5,7,9,11
	var hazards := ["mine", "armoredtus", "heavy_pipe", "cockroach_nest", "oil_barrel"]
	for i in hazards.size():
		var x := 6 + i * 2
		for h in range(5):
			var y := 3 + h * 2
			board[x][y].set_hazardtype(hazards[i])
			board[x][y].set_tileheight(h)

	# Synergy pairs, side by side to step through
	board[17][3].set_hazardtype("armoredtus")
	board[18][3].set_obstacletype("scrap_spikes")
	board[17][5].set_hazardtype("heavy_pipe")
	board[18][5].set_obstacletype("oil")
	board[17][7].set_obstacletype("chimney")
	board[18][7].set_obstacletype("oil")
	board[17][9].set_hazardtype("oil_barrel")
	board[18][9].set_obstacletype("puddle")
	board[17][11].set_obstacletype("oil")
	board[18][11].set_obstacletype("puddle")

	# Synergy arena: last half of the board, every Scrapland synergy in play
	# 1. Chimney + oil line: heat ignites the chain, wave runs one way
	board[2][14].set_obstacletype("chimney")
	for x in range(3, 9):
		board[x][14].set_obstacletype("oil")
		board[x][15].set_obstacletype("oil")
	# 2. Heavy pipe + oil: heavy_smoke cuts the fire passage
	board[12][14].set_hazardtype("heavy_pipe")
	for x in range(13, 18):
		board[x][14].set_obstacletype("oil")
	# 3. Oil + puddle: stepping puddle cleans Fueled
	board[3][19].set_obstacletype("oil")
	board[4][19].set_obstacletype("oil")
	board[5][19].set_obstacletype("puddle")
	# 4. Oil barrel: generates its 3x3 oil on spawn
	board[9][19].set_hazardtype("oil_barrel")
	# 5. Chimney + heavy pipe: heat turns heavy_smoke into heavy_hotsmoke
	board[14][19].set_obstacletype("chimney")
	board[16][19].set_hazardtype("heavy_pipe")
	# 6. Scrap spikes + armoredtus: both pierce SP, AP stops them
	board[20][19].set_obstacletype("scrap_spikes")
	board[21][19].set_hazardtype("armoredtus")
	# Fuel forms: how the chain runs in different oil shapes
	# Straight line, 6 long
	for x in range(2, 8):
		board[x][17].set_obstacletype("oil")
	board[14][15].set_obstacletype("oil")
	board[2][17].set_obstacletype("chimney")
	board[12][16].set_obstacletype("chimney")
	# L shape with one turn
	for x in range(10, 14):
		board[x][17].set_obstacletype("oil")
	for y in range(18, 21):
		board[13][y].set_obstacletype("oil")
	board[10][17].set_obstacletype("chimney")
	# Wide line, 2 thick
	for x in range(16, 22):
		board[x][17].set_obstacletype("oil")
		board[x][18].set_obstacletype("oil")
	board[16][17].set_obstacletype("chimney")
	# Isolated oil, no chain
	board[8][20].set_obstacletype("oil")
	# Oil line crossing a puddle: puddle cuts the chain
	for x in range(16, 22):
		board[x][20].set_obstacletype("oil")
	board[19][20].set_obstacletype("puddle")
	board[16][20].set_obstacletype("chimney")
	board[2][22].set_pal_type("ru")
	board[2][22].set_pal_alive(true)

	# Manual radius effects, arena only: in test mode hazards do not
	# generate smoke and barrels do not generate oil by themselves.
	# Heavy pipe smoke 3x3
	_apply_radius_effect(board, 12, 14, "set_heavy_smoke", true)
	board[15][17].set_heavy_smoke(false)
	board[15][18].set_heavy_smoke(false)
	board[15][19].set_heavy_smoke(false)
	# Single heavy_smoke cutting an oil, to see the fire stop
	board[22][17].set_heavy_smoke(true)
	board[22][17].set_obstacletype("oil")
	board[23][17].set_obstacletype("oil")
	# Oil barrel 3x3 oil, only where the tile is empty
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			var bx: int = 9 + dx
			var by: int = 19 + dy
			if board[bx][by].get_obstacletype() == "none" \
					and board[bx][by].get_hazardtype() == "none":
				board[bx][by].set_obstacletype("oil")

	# All hazards visible for testing
	for x in range(24):
		for y in range(24):
			if board[x][y].get_hazardtype() != "none":
				board[x][y].set_unhideable(true)
	return board

func _apply_radius_effect(board: Array, x: int, y: int, method_name: String, value) -> void:
	var board_size: int = board.size()
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			var nx: int = x + dx
			var ny: int = y + dy
			if nx >= 0 and nx < board_size and ny >= 0 and ny < board_size:
				board[nx][ny].call(method_name, value)

func generate_start_and_goal(board: Array, _num_goals: int = 3, _level: int = 24) -> Array:
	return board

func set_safe_tiles(board: Array, _size: int = 24) -> Array:
	return board

func generate_heights(board: Array, _level: int = 24, _size: int = 24) -> Array:
	return board

func generate_obstacles(board: Array, _level: int = 24, _size: int = 24) -> Array:
	return board

func generate_hazards(board: Array, _total_hazards: int = 0, _level: int = 24, _size: int = 24) -> Array:
	return board

func track_hazard_count(board: Array, _size: int = 24) -> Array:
	return board
