# Snow test board: every Snow hazard/obstacle at heights 0-4,
# synergy pairs, and a display of tile states. Played with Chef.
extends BaseBoardController
class_name SnowTestController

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
	var obstacles := ["natural", "fireplace", "ice_puddle", "ice_spikes", "fragile_ice", "pit"]
	for i in obstacles.size():
		var y := 3 + i * 2
		for h in range(5):
			board[h][y].set_obstacletype(obstacles[i])
			board[h][y].set_tileheight(h)

	# Hazards by column, heights 0-4 down rows 3,5,7,9,11
	var hazards := ["mine", "stalagmite", "geyser", "eggs", "nitrogen_barrel"]
	for i in hazards.size():
		var x := 6 + i * 2
		for h in range(5):
			var y := 3 + h * 2
			board[x][y].set_hazardtype(hazards[i])
			board[x][y].set_tileheight(h)

	# Synergy pairs, side by side to step through
	board[17][3].set_hazardtype("stalagmite")
	board[18][3].set_obstacletype("fireplace")
	board[17][5].set_hazardtype("geyser")
	board[18][5].set_obstacletype("ice_puddle")
	board[17][7].set_hazardtype("nitrogen_barrel")
	board[18][7].set_obstacletype("fireplace")
	board[17][9].set_obstacletype("fragile_ice")
	board[18][9].set_obstacletype("ice_spikes")
	board[17][11].set_hazardtype("eggs")
	board[18][11].set_obstacletype("fireplace")

	# Tile states display
	board[0][16].set_flagged(true)
	board[1][16].set_marked(true)
	board[2][16].set_jumpflagged(true)
	board[3][16].set_flaggoal(true)
	board[5][16].set_hazardtype("eggs")
	board[6][16].set_hazardtype("eggs")
	board[6][16].set_marked(true)
	board[7][16].set_hazardtype("eggs")
	board[7][16].set_jumpflagged(true)
	for i in range(9):
		board[5 + i][18].set_hazardcount(i + 1)
	_apply_radius_effect(board, 17, 16, "set_smoke", true)
	_apply_radius_effect(board, 17, 20, "set_damageratio", true)
	_apply_radius_effect(board, 21, 16, "set_hide", true)
	board[21][16].set_hazardtype("mine")

	# Pals
	board[1][21].set_pal_type("charlie")
	board[1][21].set_pal_alive(true)
	board[3][21].set_pal_type("joni")
	board[3][21].set_pal_alive(true)
	board[2][22].set_pal_type("ru")
	board[2][22].set_pal_alive(true)
	# Fireplace heat, placed manually in a cross
	for pos in [[18,3],[18,7],[18,11]]:
		board[pos[0]][pos[1]].set_heat(true)
		for d in [[-1,0],[1,0],[0,-1],[0,1]]:
			var hx: int = pos[0] + d[0]
			var hy: int = pos[1] + d[1]
			if hx >= 0 and hx < 24 and hy >= 0 and hy < 24:
				board[hx][hy].set_heat(true)

	# Nitrogen radius, placed manually around each nitrogen_barrel:
	# damageratio with kind "nitrogen", skipping higher tiles
	for pos in [[17,7]]:
		var source_height: int = board[pos[0]][pos[1]].get_tileheight()
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				var nx: int = pos[0] + dx
				var ny: int = pos[1] + dy
				if nx >= 0 and nx < 24 and ny >= 0 and ny < 24 \
						and board[nx][ny].get_tileheight() <= source_height:
					board[nx][ny].set_damageratio(true)
					board[nx][ny].set_damageratio_kind("nitrogen")

	# All hazards visible for testing
	for x in range(24):
		for y in range(24):
			if board[x][y].get_hazardtype() != "none":
				board[x][y].set_unhideable(true)
	return board

func _apply_radius_effect(board: Array, x: int, y: int, method_name: String, value) -> void:
	var board_size: int = board.size()
	var directions := [[-1,0],[1,0],[0,-1],[0,1],[-1,1],[-1,-1],[1,1],[1,-1]]
	board[x][y].call(method_name, value)
	for d in directions:
		var nx: int = x + d[0]
		var ny: int = y + d[1]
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
