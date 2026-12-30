# ==============================================================
# ===================== BOARD CONTROLLER =======================
# ==============================================================
# Handles procedural board generation for standard game modes.
# Extends BaseBoardController and overrides generation methods.
#
# All randomness goes through `random()` / `rand_int()` from the base
# class so a seed produces the same board every time.

extends BaseBoardController
class_name BoardController

# ======================= GENERATION TABLES =======================
# Each entry declares:
#   type: tile asset name and hazard/obstacle id
#   family: shared behaviour (cactus, pipe, nest, barrel, spikes...)
#   zone: biome it belongs to, or "all" for global entries
#   weight: relative pick weight (normalized after filtering)
#   min_level: logical level gate
# Optional effect fields:
#   effect / effect_chance / fortune_chance / effect_amount / effect_turns
#   penetration: "none" (AP+SP stop it), "sp" (bypasses SP), "sp_ap" (both)
const HAZARD_TYPES: Array = [
	{"type": "mine", "family": "mine", "zone": "all", "weight": 0.3, "min_level": 0},
	{"type": "cactus", "family": "cactus", "zone": "desert", "weight": 0.3, "min_level": 0,
		"effect": "bleeding", "effect_chance": 0.15, "fortune_chance": 0.07},
	{"type": "pipe", "family": "pipe", "zone": "desert", "weight": 0.15, "min_level": 5},
	{"type": "nest", "family": "nest", "zone": "desert", "weight": 0.02, "min_level": 8},
	{"type": "barrel", "family": "barrel", "zone": "desert", "weight": 0.1, "min_level": 10,
		"effect": "poisoned", "effect_chance": 0.30, "fortune_chance": 0.15},
	{"type": "stalagmite", "family": "cactus", "zone": "snow", "weight": 0.3, "min_level": 0,
		"effect": "frozen", "effect_amount": 25},
	{"type": "geyser", "family": "pipe", "zone": "snow", "weight": 0.15, "min_level": 5},
	{"type": "eggs", "family": "nest", "zone": "snow", "weight": 0.02, "min_level": 8},
	{"type": "nitrogen_barrel", "family": "barrel", "zone": "snow", "weight": 0.1, "min_level": 10,
		"effect": "frozen", "effect_amount": 100},
	{"type": "armoredtus", "family": "cactus", "zone": "scrapland", "weight": 0.3, "min_level": 0,
		"penetration": "sp", "effect": "poisoned", "effect_chance": 0.50, "fortune_chance": 0.25},
	{"type": "heavy_pipe", "family": "pipe", "zone": "scrapland", "weight": 0.15, "min_level": 5},
	{"type": "cockroach_nest", "family": "nest", "zone": "scrapland", "weight": 0.02, "min_level": 8},
	{"type": "oil_barrel", "family": "barrel", "zone": "scrapland", "weight": 0.1, "min_level": 10},
]

const OBSTACLE_TYPES: Array = [
	{"type": "natural", "family": "natural", "zone": "all", "weight": 0.45, "min_level": 3},
	{"type": "quicksand", "family": "trap", "zone": "desert", "weight": 0.35, "min_level": 5,
		"effect": "stucked", "effect_turns": 1},
	{"type": "puddle", "family": "puddle", "zone": "desert", "weight": 0.35, "min_level": 5},
	{"type": "spikes", "family": "spikes", "zone": "desert", "weight": 0.25, "min_level": 10,
		"penetration": "none", "effect": "bleeding", "effect_chance": 0.40, "fortune_chance": 0.20},
	{"type": "pit", "family": "pit", "zone": "all", "weight": 0.10, "min_level": 15},
	{"type": "ice_puddle", "family": "puddle", "zone": "snow", "weight": 0.35, "min_level": 5},
	{"type": "fireplace", "family": "fireplace", "zone": "snow", "weight": 0.35, "min_level": 5},
	{"type": "fragile_ice", "family": "fragile_ice", "zone": "snow", "weight": 0.20, "min_level": 8},
	{"type": "ice_spikes", "family": "spikes", "zone": "snow", "weight": 0.25, "min_level": 10,
		"penetration": "none", "effect": "frozen", "effect_amount": 50},
	{"type": "puddle", "family": "puddle", "zone": "scrapland", "weight": 0.30, "min_level": 5},
	{"type": "oil", "family": "puddle", "zone": "scrapland", "weight": 0.35, "min_level": 5},
	{"type": "chimney", "family": "fireplace", "zone": "scrapland", "weight": 0.35, "min_level": 5},
	{"type": "scrap_spikes", "family": "spikes", "zone": "scrapland", "weight": 0.25, "min_level": 10,
		"penetration": "sp", "effect": "poisoned", "effect_chance": 1.0},
]

# Instance copies so callers/tests can inspect them per board controller.
var hazard_types: Array = HAZARD_TYPES.duplicate(true)
var obstacle_types: Array = OBSTACLE_TYPES.duplicate(true)

const FIREPLACE_HEAT_OFFSETS: Array = [
	Vector2i(0, 0), Vector2i(0, -1), Vector2i(0, 1),
	Vector2i(-1, 0), Vector2i(1, 0),
]

const BARREL_RADIUS_OFFSETS: Array = [
	Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1),
	Vector2i(-1, 1), Vector2i(-1, -1), Vector2i(1, 1), Vector2i(1, -1),
	Vector2i(0, 0),
]

# Oil line shape. Width 2 means each path step paints a 2-cell ribbon
# (the path cell plus one perpendicular neighbor). The length was
# slightly increased and the generator biases oil/chimneys to spawn
# near each other so the chimney 3x3 heat can reach the oil.
const OIL_LINE_MIN_LENGTH: int = 4
const OIL_LINE_MAX_LENGTH: int = 7
const OIL_LINE_WIDTH: int = 2
const OIL_LINE_NEAR_CHIMNEY_RADIUS: int = 3


# Marks the 3x3 damage radius around a barrel (including the barrel
# tile itself), skipping tiles higher than the source. `kind` selects
# the overlay art and contact effect: "toxic" or "nitrogen".
func _apply_barrel_radius(board: Array, x: int, y: int, kind: String) -> void:
	var board_size: int = board.size()
	var source_height: int = board[x][y].get_tileheight()
	for off in BARREL_RADIUS_OFFSETS:
		var nx: int = x + off.x
		var ny: int = y + off.y
		if nx < 0 or nx >= board_size or ny < 0 or ny >= board_size:
			continue
		var target_tile = board[nx][ny]
		if target_tile.get_tileheight() <= source_height:
			target_tile.set_damageratio(true)
			target_tile.set_damageratio_kind(kind)
			apply_tile_synergies(board, nx, ny)


# Spreads regular Oil obstacles around an Oil Barrel on its 3x3
# footprint. Like the barrel damage radius, higher tiles are skipped.
# Occupied tiles (including the barrel's own hazard tile) are left
# untouched so existing content and the barrel sprite are preserved;
# existing oil keeps its current fuel state.
func _apply_oil_barrel_radius(board: Array, x: int, y: int) -> void:
	var board_size: int = board.size()
	var source_height: int = board[x][y].get_tileheight()
	for off in BARREL_RADIUS_OFFSETS:
		if off.x == 0 and off.y == 0:
			continue
		var nx: int = x + off.x
		var ny: int = y + off.y
		if nx < 0 or nx >= board_size or ny < 0 or ny >= board_size:
			continue
		var target_tile = board[nx][ny]
		if target_tile.get_tileheight() > source_height:
			continue
		if not _is_oil_line_cell_free(board, Vector2i(nx, ny), board_size):
			continue
		target_tile.set_obstacletype("oil")
		target_tile.set_oil_fuel(0.0)
		target_tile.set_oil_barrel_owner(Vector2i(x, y))


# Clears generated oil whose barrel hazard is gone or moved. Only oil
# tagged with that barrel's cell is touched, so oil lines and other
# barrels' oil survive.
func _cleanup_stale_oil_barrel_oil(board: Array) -> void:
	var board_size: int = board.size()
	for x in range(board_size):
		var column = board[x]
		if not (column is Array):
			continue
		for y in range(column.size()):
			var tile = column[y]
			if tile == null or not tile.is_oil():
				continue
			if not tile.has_method("is_oil_barrel_generated") or not tile.is_oil_barrel_generated():
				continue
			var owner: Vector2i = tile.get_oil_barrel_owner()
			var owner_valid: bool = owner.x >= 0 and owner.x < board_size \
				and board[owner.x] is Array and owner.y >= 0 and owner.y < board[owner.x].size()
			if owner_valid:
				var owner_tile = board[owner.x][owner.y]
				if owner_tile != null and owner_tile.get_hazardtype() == "oil_barrel":
					continue
			tile.set_obstacletype("none")
			tile.clear_oil_barrel_owner()


# Reconciles every Oil Barrel footprint with the current board: stale
# generated oil is removed and each existing barrel paints only free
# cells it still owns.
func _sync_oil_barrels(board: Array) -> void:
	if board.is_empty():
		return
	_cleanup_stale_oil_barrel_oil(board)
	for x in range(board.size()):
		var column = board[x]
		if not (column is Array):
			continue
		for y in range(column.size()):
			var tile = column[y]
			if tile != null and tile.get_hazardtype() == "oil_barrel":
				_apply_oil_barrel_radius(board, x, y)


# Lights heat.png on a fireplace's cross: its own tile and the four
# cardinal neighbors, but only neighbors that share the fireplace's
# height (in-bounds only). Heat immediately weakens fragile ice and
# melts stalagmite in the cross; if nitrogen is already present, the
# tile synergies extinguish the fireplace again.
static func apply_fireplace_heat(board: Array, x: int, y: int) -> void:
	var size: int = board.size()
	if x < 0 or x >= size or y < 0 or y >= size:
		return
	var source_height: int = board[x][y].get_tileheight()
	var lit_cells: Array = []
	for off in FIREPLACE_HEAT_OFFSETS:
		var nx: int = x + off.x
		var ny: int = y + off.y
		if nx < 0 or nx >= size or ny < 0 or ny >= size:
			continue
		var target_tile = board[nx][ny]
		if target_tile.get_tileheight() != source_height:
			continue
		target_tile.set_heat(true)
		lit_cells.append(Vector2i(nx, ny))
	for cell in lit_cells:
		apply_tile_synergies(board, cell.x, cell.y)


# Returns the hazard definition matching an exact type, or {}.
static func get_hazard_definition(hazard_type: String) -> Dictionary:
	for entry in HAZARD_TYPES:
		if entry.get("type", "") == hazard_type:
			return entry
	return {}


# Returns the obstacle definition matching an exact type, or {}.
static func get_obstacle_definition(obstacle_type: String) -> Dictionary:
	for entry in OBSTACLE_TYPES:
		if entry.get("type", "") == obstacle_type:
			return entry
	return {}


# Filters a generation table by the current zone and level, returning
# copies with normalized weights. A controller zone of "all" means no
# biome restriction (used by tests/tools before a zone is known).
func _valid_entries(table: Array, level: int) -> Array:
	var valid: Array = []
	for entry in table:
		var entry_zone: String = str(entry.get("zone", "all"))
		if zone != "all" and entry_zone != "all" and entry_zone != zone:
			continue
		if level < int(entry.get("min_level", 0)):
			continue
		valid.append(entry.duplicate(true))
	var total_weight: float = 0.0
	for entry in valid:
		total_weight += float(entry.get("weight", 0.0))
	if total_weight <= 0.0:
		return []
	for entry in valid:
		entry["weight"] = float(entry.get("weight", 0.0)) / total_weight
	return valid


func _init(player_ref = null) -> void:
	player = player_ref
	is_procedural = true

# ======================= BOARD GENERATION =======================

# Creates and returns an empty board of the given size.
# Does NOT place start, pals, hazards or anything — just tiles.
func generate_board(board_size: int) -> Array:
	return create_empty_board(board_size)


# Places the player start tile on a random edge and distributes
# `num_pals` rescue targets across the opposite half of the board.
# Pal types are filtered by `min_level`; unavailable pals are skipped.
# Returns the modified board.
func generate_start_and_pal(board: Array, num_pals: int, level: int) -> Array:
	var board_size: int = board.size()
	var probability: int = rand_int(0, 3)
	var edge_min: int = 0
	var edge_max: int = board_size - 1
	var random_pos: int = rand_int(0, board_size - 1)

	# Pal types with min level requirement
	var pal_types := [
		{"type": "charlie", "min_level": 0},
		{"type": "joni", "min_level": 5},
		{"type": "ru", "min_level": 10},
		{"type": "evy", "min_level": 9999},
		{"type": "zac", "min_level": 9999}
	]

	# Keep only the pals available at this level
	var valid_pals: Array = []
	for g in pal_types:
		if level >= g["min_level"]:
			valid_pals.append(g)

	# Pick which edge the player starts on (top, left, bottom, right)
	match probability:
		0: board[edge_min][random_pos].set_start(true)
		1: board[random_pos][edge_min].set_start(true)
		2: board[edge_max][random_pos].set_start(true)
		3: board[random_pos][edge_max].set_start(true)

	if valid_pals.is_empty():
		push_warning("No valid pals")
		return board

	# Place pals on the half of the board opposite to the start edge.
	# Attempts are capped to avoid infinite loops on small boards.
	var remaining_pals: int = num_pals
	var attempts: int = 0
	var max_attempts: int = 5000

	while remaining_pals > 0 and attempts < max_attempts:
		attempts += 1
		var pal_x: int = rand_int(0, board_size - 1)
		var pal_y: int = rand_int(0, board_size - 1)

		# Push the pal toward the opposite half of the board
		match probability:
			0:
				if pal_x <= board_size / 2:
					pal_x = floori(board_size / 2.0 + random() * (board_size / 2.0))
			1:
				if pal_y <= board_size / 2:
					pal_y = floori(board_size / 2.0 + random() * (board_size / 2.0))
			2:
				if pal_x >= board_size / 2:
					pal_x = floori(random() * (board_size / 2.0))
			3:
				if pal_y >= board_size / 2:
					pal_y = floori(random() * (board_size / 2.0))

		var tile = board[pal_x][pal_y]

		# Only place on free, non-start tiles
		if tile.get_pal_type() == "none" and not tile.is_start():
			var pal_index: int = rand_int(0, valid_pals.size() - 1)
			var chosen = valid_pals[pal_index]
			tile.set_pal_type(chosen["type"])
			tile.set_pal_alive(true)

			# Joni uses a hidden safe zone; everyone else uses a visible one
			if chosen["type"] == "joni":
				tile.set_securehidden(true)
			else:
				tile.set_secure(true)

			DebugLog.info("BOARD", "pal at [%d,%d]: %s" % [pal_x, pal_y, chosen["type"]])
			remaining_pals -= 1

		if attempts >= max_attempts:
			push_warning("Pal generation stopped by safety")

	return board


# Reveals the whole board and marks safe zones around the start
# and around every pal. Joni's pal uses `securehidden`, others use
# `secure`. Returns the modified board.
func set_safe_tiles(board: Array, _size: int) -> Array:
	var board_size: int = board.size()
	var directions := [
		[-1, 0], [1, 0], [0, -1], [0, 1],
		[-1, 1], [-1, -1], [1, 1], [1, -1]
	]

	for i in range(board_size):
		for j in range(board_size):
			board[i][j].set_hide(false)

			if board[i][j].get_pal_type() == "joni":
				for d in directions:
					var x: int = i + d[0]
					var y: int = j + d[1]
					if x >= 0 and x < board_size and y >= 0 and y < board_size:
						board[x][y].set_securehidden(true)
			elif board[i][j].is_start() or board[i][j].get_pal_type() != "none":
				for d in directions:
					var x: int = i + d[0]
					var y: int = j + d[1]
					if x >= 0 and x < board_size and y >= 0 and y < board_size:
						board[x][y].set_secure(true)

	return board


# Generates terrain heights starting at level 3.
# 1. Picks `total_heights` random free tiles and assigns a weighted
#    height type (1–4) that becomes more varied at higher levels.
# 2. Propagates the influence: each tall tile spreads a lower height
#    to neighbors in a random pattern, so hills look natural.
# Returns the modified board.
func generate_heights(board: Array, level: int, size: int) -> Array:
	var board_size: int = size

	if level >= 3:
		var total_heights: int = rand_int(5, floori(float(board_size - 1) / 2.0) + level)

		# Available height types with weights and min levels
		var height_types := [
			{"type": 1, "weight": 0.45, "min_level": 3},
			{"type": 2, "weight": 0.35, "min_level": 5},
			{"type": 3, "weight": 0.3, "min_level": 10},
			{"type": 4, "weight": 0.25, "min_level": 15}
		]

		# Filter by level and normalize weights to sum 1.0
		var valid_heights: Array = []
		for ht in height_types:
			if level >= ht["min_level"]:
				valid_heights.append(ht)

		var total_weight: float = 0.0
		for ht in valid_heights:
			total_weight += ht["weight"]
		for ht in valid_heights:
			ht["weight"] /= total_weight

		var remaining: int = total_heights

		# Place random height seeds
		while remaining > 0:
			var roll: float = random()
			var acc: float = 0.0
			var chosen_type: int = 1

			for ht in valid_heights:
				acc += ht["weight"]
				if roll <= acc:
					chosen_type = ht["type"]
					break

			var x: int = rand_int(0, board_size - 1)
			var y: int = rand_int(0, board_size - 1)
			var tile = board[x][y]

			# Only place on completely free tiles
			if not tile.is_start() and tile.get_pal_type() == "none" \
				and not tile.is_secure() and not tile.is_securehidden() \
				and not tile.is_marked() and tile.get_hazardtype() == "none" \
				and tile.get_obstacletype() == "none":
				tile.set_tileheight(chosen_type)
				remaining -= 1

	# Propagate height influence to neighbors (makes hills organic)
	for i in range(board_size):
		for j in range(board_size):
			var tile = board[i][j]

			if tile.get_tileheight() > 1:
				var height_founded: int = tile.get_tileheight()
				var pattern_type: int = rand_int(0, 5)
				var directions: Array = []

				# Six propagation patterns: cross, line, X, 2-step cross,
				# 2-step X, or a random far neighbor.
				match pattern_type:
					0:
						directions = [[-1,0],[1,0],[0,-1],[0,1],[-1,-1],[-1,1],[1,-1],[1,1]]
					1:
						directions = [[-1,0],[1,0],[0,-1],[0,1]]
					2:
						directions = [[-1,-1],[-1,1],[1,-1],[1,1]]
					3:
						directions = [[-2,0],[2,0],[0,-2],[0,2],[-1,0],[1,0],[0,-1],[0,1]]
					4:
						directions = [[-2,-2],[-2,2],[2,-2],[2,2],[-1,-1],[-1,1],[1,-1],[1,1]]
					5:
						var dx: int = rand_int(-4, 4)
						var dy: int = rand_int(-4, 4)
						directions = [[dx, dy]]

				# Spread a lower height to each neighbor
				for d in directions:
					var x: int = i + d[0]
					var y: int = j + d[1]
					if x >= 0 and x < board_size and y >= 0 and y < board_size:
						var target_tile = board[x][y]

						if not target_tile.is_start() \
							and target_tile.get_pal_type() == "none" \
							and not target_tile.is_secure() \
							and not target_tile.is_securehidden() \
							and not target_tile.is_marked() \
							and target_tile.get_hazardtype() == "none" \
							and target_tile.get_obstacletype() == "none":
							var new_height: int = maxi(1, height_founded - 1)
							target_tile.set_tileheight(new_height)

	return board


# Generates obstacles starting at level 3, filtering the obstacle
# table by the current biome (`zone`) and level. Returns the modified board.
func generate_obstacles(board: Array, level: int, size: int) -> Array:
	var board_size: int = size

	if level >= 3:
		var total_obstacles: int = rand_int(5, floori(float(board_size - 1) / 2.0) + level)
		var valid_obstacles: Array = _valid_entries(obstacle_types, level)
		if valid_obstacles.is_empty():
			return board

		var remaining: int = total_obstacles
		var attempts: int = 0
		var max_attempts: int = 5000
		while remaining > 0 and attempts < max_attempts:
			attempts += 1
			var roll: float = random()
			var acc: float = 0.0
			var chosen_type: String = str(valid_obstacles[0]["type"])

			for ot in valid_obstacles:
				acc += float(ot["weight"])
				if roll <= acc:
					chosen_type = str(ot["type"])
					break

			var x: int = rand_int(0, board_size - 1)
			var y: int = rand_int(0, board_size - 1)

			# Oil is never seeded cell by cell: a pick grows a whole
			# seeded ribbon/line and charges its planned width*length
			# to the obstacle budget. Start near an existing chimney
			# when possible so its heat can ignite the line.
			if chosen_type == "oil":
				var oil_start := Vector2i(x, y)
				var chimney_cells: Array = _collect_obstacle_cells(board, board_size, "chimney")
				if not chimney_cells.is_empty():
					var near_chimney: Vector2i = _pick_free_cell_near(
						board, board_size, chimney_cells, true, OIL_LINE_NEAR_CHIMNEY_RADIUS
					)
					if near_chimney.x >= 0:
						oil_start = near_chimney
				var line: Dictionary = _generate_oil_line(
					board, oil_start.x, oil_start.y, board_size
				)
				if line.get("cells", []).is_empty() and oil_start != Vector2i(x, y):
					line = _generate_oil_line(board, x, y, board_size)
				var line_length: int = int(line.get("length", 0))
				var line_cost: int = int(line.get("cost", line_length * OIL_LINE_WIDTH))
				var line_cells: Array = line.get("cells", [])
				if line_length <= 0 or line_cost <= 0 or line_cost > remaining or line_cells.is_empty():
					continue
				for cell in line_cells:
					var oil_tile = board[cell.x][cell.y]
					oil_tile.set_obstacletype("oil")
					oil_tile.set_oil_fuel(0.0)
				remaining -= line_cost
				continue

			# Chimneys also try to appear next to existing oil lines so
			# the pair interacts naturally once the chimney cycles on.
			if chosen_type == "chimney":
				var existing_oil: Array = _collect_obstacle_cells(board, board_size, "oil")
				if not existing_oil.is_empty():
					var near_oil: Vector2i = _pick_free_cell_near(
						board, board_size, existing_oil, false, OIL_LINE_NEAR_CHIMNEY_RADIUS
					)
					if near_oil.x >= 0:
						x = near_oil.x
						y = near_oil.y

			var tile = board[x][y]

			# Only place on completely free tiles
			if not tile.is_start() and tile.get_pal_type() == "none" \
				and not tile.is_secure() and not tile.is_securehidden() \
				and not tile.is_marked() and tile.get_hazardtype() == "none" \
				and tile.get_obstacletype() == "none":
				tile.set_obstacletype(chosen_type)
				if chosen_type == "fireplace":
					apply_fireplace_heat(board, x, y)
				elif chosen_type == "chimney":
					tile.set_chimney_state("off")
				remaining -= 1

	apply_board_synergies(board)
	return board


# Builds one seeded Oil ribbon/line without mutating the board.
#   - Length L = 4 + roll => 4..7 path steps.
#   - Width 2: every step paints the path cell plus one perpendicular
#     neighbor, so a full open line has 2*L oil cells.
#   - Initial direction is one of the 8 compass directions.
#   - Each step has a 25% chance to turn 45 degrees, at most once.
#   - Stops at the first occupied/out-of-bounds path tile or when
#     spacing fails; a blocked side cell only narrows that step.
#   - Every tile must be Chebyshev distance >= 4 from existing oil.
# Returns {"cells", "centerline", "length", "width", "cost"}.
# `length` is the planned centreline L and `cost` = L*width is the
# planned budget charge even if the line is cut short.
func _generate_oil_line(board: Array, start_x: int, start_y: int, board_size: int) -> Dictionary:
	var length: int = OIL_LINE_MIN_LENGTH + rand_int(
		0, OIL_LINE_MAX_LENGTH - OIL_LINE_MIN_LENGTH
	)
	var dirs: Array = [
		Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1),
		Vector2i(1, 0), Vector2i(1, -1), Vector2i(0, -1), Vector2i(-1, -1),
	]
	var dir_index: int = rand_int(0, 7)
	var initial_dir: Vector2i = dirs[dir_index]
	# Perpendicular side of the ribbon (constant for the whole line).
	var side := Vector2i(-initial_dir.y, initial_dir.x)
	var turned: bool = false
	var cells: Array = []
	var centerline: Array = []
	var cur := Vector2i(start_x, start_y)

	for step in range(length):
		if not _is_oil_line_cell_free(board, cur, board_size):
			break
		if not _oil_line_spacing_ok(board, cur, board_size):
			break
		centerline.append(cur)
		if not cells.has(cur):
			cells.append(cur)
		# The perpendicular width cell is optional: if an obstacle
		# blocks just that side, the path narrows instead of stopping.
		var side_cell: Vector2i = cur + side
		if _is_oil_line_cell_free(board, side_cell, board_size) \
			and _oil_line_spacing_ok(board, side_cell, board_size):
			if not cells.has(side_cell):
				cells.append(side_cell)
		if step >= length - 1:
			break
		if not turned and random() < 0.25:
			var turn: int = -1 if random() < 0.5 else 1
			dir_index = posmod(dir_index + turn, 8)
			turned = true
		var d: Vector2i = dirs[dir_index]
		cur += d

	return {
		"cells": cells,
		"centerline": centerline,
		"length": length,
		"width": OIL_LINE_WIDTH,
		"cost": length * OIL_LINE_WIDTH,
	}


# Tile is inside the board and completely free for an oil line.
func _is_oil_line_cell_free(board: Array, cell: Vector2i, board_size: int) -> bool:
	if cell.x < 0 or cell.x >= board_size or cell.y < 0 or cell.y >= board_size:
		return false
	var tile = board[cell.x][cell.y]
	if tile == null:
		return false
	return not tile.is_start() and tile.get_pal_type() == "none" \
		and not tile.is_secure() and not tile.is_securehidden() \
		and not tile.is_marked() and tile.get_hazardtype() == "none" \
		and tile.get_obstacletype() == "none"


# Collects cells of one obstacle type in row-major order (seeded).
func _collect_obstacle_cells(board: Array, board_size: int, obstacle_type: String) -> Array:
	var cells: Array = []
	for x in range(board_size):
		for y in range(board_size):
			var tile = board[x][y]
			if tile != null and tile.get_obstacletype() == obstacle_type:
				cells.append(Vector2i(x, y))
	return cells


# Picks a free cell within `max_distance` (Chebyshev) of any target
# cell, preferring the nearest ring and choosing randomly inside it
# through the board's seeded RNG. Returns (-1,-1) when none is free.
func _pick_free_cell_near(
	board: Array,
	board_size: int,
	targets: Array,
	require_oil_spacing: bool,
	max_distance: int
) -> Vector2i:
	if targets.is_empty():
		return Vector2i(-1, -1)
	var buckets: Dictionary = {}
	for x in range(board_size):
		for y in range(board_size):
			var cell := Vector2i(x, y)
			var best: int = max_distance + 1
			for target in targets:
				var dist: int = maxi(absi(x - target.x), absi(y - target.y))
				if dist < best:
					best = dist
			if best < 1 or best > max_distance:
				continue
			if not _is_oil_line_cell_free(board, cell, board_size):
				continue
			if require_oil_spacing and not _oil_line_spacing_ok(board, cell, board_size):
				continue
			if not buckets.has(best):
				buckets[best] = []
			buckets[best].append(cell)
	for dist in range(1, max_distance + 1):
		if buckets.has(dist):
			var bucket: Array = buckets[dist]
			return bucket[rand_int(0, bucket.size() - 1)]
	return Vector2i(-1, -1)


# No existing oil tile may be closer than 4 Chebyshev cells.
func _oil_line_spacing_ok(board: Array, cell: Vector2i, board_size: int) -> bool:
	for dx in range(-3, 4):
		for dy in range(-3, 4):
			var nx: int = cell.x + dx
			var ny: int = cell.y + dy
			if nx < 0 or nx >= board_size or ny < 0 or ny >= board_size:
				continue
			var tile = board[nx][ny]
			if tile != null and tile.get_obstacletype() == "oil":
				return false
	return true


# Generates hazards up to `total_hazards`, filtering the hazard table
# by the current biome (`zone`) and level. Also applies radius effects
# (smoke, damage, detection) with a height check so higher tiles are not
# affected. Returns the modified board.
func generate_hazards(board: Array, total_hazards: int, level: int, size: int) -> Array:
	var board_size: int = size
	_sync_oil_barrels(board)
	var valid_hazards: Array = _valid_entries(hazard_types, level)
	if valid_hazards.is_empty():
		return board

	var remaining: int = total_hazards
	var attempts: int = 0
	var max_attempts: int = 5000

	while remaining > 0 and attempts < max_attempts:
		attempts += 1
		var roll: float = random()
		var acc: float = 0.0
		var chosen_type: String = str(valid_hazards[0]["type"])

		for ht in valid_hazards:
			acc += float(ht["weight"])
			if roll <= acc:
				chosen_type = str(ht["type"])
				break

		var x: int = rand_int(0, board_size - 1)
		var y: int = rand_int(0, board_size - 1)
		var tile = board[x][y]

		# Only place on completely free tiles
		if not tile.is_start() and tile.get_pal_type() == "none" \
			and not tile.is_secure() and not tile.is_securehidden() \
			and not tile.is_marked() and tile.get_hazardtype() == "none" \
			and tile.get_obstacletype() == "none":

			tile.set_hazardtype(chosen_type)
			tile.set_hazardlive(false)
			tile.set_marked(false)
			tile.set_flagged(false)
			tile.set_jumpflagged(false)

			# Moving hazards start "alive"
			if chosen_type in ["deadbush", "bandit", "liberal", "dunecrawler"]:
				tile.set_hazardlive(true)

			# Geysers always start off: no smoke/radius until their cycle
			# advances them to boiling/on.
			if chosen_type == "geyser":
				tile.set_geyser_state("off")
				tile.set_geyser_smoke_state("")

			# Radius effects for specific hazard types
			if chosen_type == "barrel":
				_apply_barrel_radius(board, x, y, "toxic")
			if chosen_type == "nitrogen_barrel":
				_apply_barrel_radius(board, x, y, "nitrogen")
			if chosen_type == "oil_barrel":
				_apply_oil_barrel_radius(board, x, y)
			if chosen_type in ["spiderMine", "liberal", "sandsnake"]:
				apply_radius_with_height_check(tile, board, x, y, "set_detectionratio")

			# Heat overlays stay always-visible while their fireplace is lit.
			if not tile.is_heat():
				tile.set_unhideable(false)
			remaining -= 1

	if remaining > 0:
		push_warning("Only %d of %d can be placed" % [total_hazards - remaining, total_hazards])

	apply_pipe_radius(board)
	apply_board_synergies(board)
	return board


# Computes hazard adjacency counts and radius effects.
# Pass 1: every tile next to a hazard gets +1 hazardcount.
# Pass 2: barrel/spiderMine apply damage/detection radius,
#         but only to tiles whose height is <= the source height.
# Returns the modified board.
func track_hazard_count(board: Array, _size: int = 0) -> Array:
	var board_size: int = board.size()
	var directions := [
		[-1, 0], [1, 0], [0, -1], [0, 1],
		[-1, 1], [-1, -1], [1, 1], [1, -1]
	]

	# First pass: hazardcount (ignores height). Recompute from scratch
	# so repeated calls after runtime hazard removal never accumulate
	# ghost counts.
	recalculate_hazard_count(board)

	# Second pass: radius effects (respects height).
	for i in range(board_size):
		for j in range(board_size):
			var tile = board[i][j]
			var hazard_type: String = tile.get_hazardtype()
			var source_height: int = tile.get_tileheight()

			if hazard_type == "barrel":
				# Include the barrel tile itself ([0, 0]) so its toxic
				# radius matches the initial generation helper.
				_apply_barrel_radius(board, i, j, "toxic")

			if hazard_type == "nitrogen_barrel":
				_apply_barrel_radius(board, i, j, "nitrogen")

			if hazard_type == "spiderMine":
				for d in directions:
					var x: int = i + d[0]
					var y: int = j + d[1]
					if x >= 0 and x < board_size and y >= 0 and y < board_size:
						var target_tile = board[x][y]
						if target_tile.get_tileheight() <= source_height:
							target_tile.set_detectionratio(true)

	# Geyser smoke/radius is phase-dependent and recomputed from scratch,
	# as is pipe smoke (normal pipe and marked/unmarked heavy pipe).
	apply_geyser_radius(board)
	apply_pipe_radius(board)
	apply_chimney_heat(board)
	_sync_oil_barrels(board)
	return board


# Places 0–N treasure tiles on the board.
# Base probability and max count scale with board size; the Greed
# and Fortune keychains add +10% probability each, and Greed also
# adds +1 to the max count. Probability is capped at 95%.
# Returns the modified board.
func generate_treasures(board: Array, size: int) -> Array:
	var probability: float = 0.0
	var max_treasures: int = 0

	# ===== GREED & FORTUNE: Stacking effects =====
	var saved_keychains: Array = _get_legacy_keychains()
	var has_greed: bool = saved_keychains.has("greed")
	var has_fortune: bool = saved_keychains.has("fortune")

	# Base values by size
	var base_probability: float = 0.0
	var base_max_treasures: int = 0

	if size <= 8:
		base_probability = 0.35
		base_max_treasures = 1
	elif size <= 12:
		base_probability = 0.45
		base_max_treasures = 1
	elif size <= 16:
		base_probability = 0.55
		base_max_treasures = 2
	elif size <= 20:
		base_probability = 0.70
		base_max_treasures = 3
	else:
		base_probability = 0.80
		base_max_treasures = 3

	# Apply Greed (+10% probability, +1 max treasure)
	if has_greed:
		probability = base_probability + 0.10
		max_treasures = base_max_treasures + 1
	else:
		probability = base_probability
		max_treasures = base_max_treasures

	# Apply Fortune (+10% probability, stacks with Greed)
	if has_fortune:
		probability += 0.10

	# Cap probability at 95%
	probability = minf(probability, 0.95)

	DebugLog.info("BOARD", "treasure roll: greed=%s fortune=%s chance=%d%% max=%d" % [
		str(has_greed), str(has_fortune), int(round(probability * 100.0)), max_treasures
	])

	# Roll to see if any treasure spawns at all
	var r: float = random()
	if r > probability:
		DebugLog.info("BOARD", "no treasures this level")
		return board

	# Decide how many treasures (1 to max_treasures)
	var count: int = 1
	if max_treasures > 1 and random() < 0.5:
		count = mini(max_treasures, floori(random() * max_treasures) + 1)

	DebugLog.info("BOARD", "generating %d treasure(s)" % count)

	# Gather every valid tile for treasure placement
	var available_tiles: Array = []
	for i in range(board.size()):
		for j in range(board.size()):
			var tile = board[i][j]
			if not tile.is_start() \
				and tile.get_pal_type() == "none" \
				and tile.get_hazardtype() == "none" \
				and tile.get_obstacletype() == "none" \
				and not tile.have_treasure():
				available_tiles.append({"x": i, "y": j})

	# Pick `count` distinct tiles at random
	var selected: Array = []
	for _i in range(count):
		if available_tiles.is_empty():
			break
		var index: int = floori(random() * available_tiles.size())
		var pos = available_tiles[index]
		available_tiles.remove_at(index)
		selected.append(pos)

	# Apply treasure to each selected tile
	for pos in selected:
		board[pos["x"]][pos["y"]].set_treasure(true)
		DebugLog.info("BOARD", "treasure at (%d,%d)" % [pos["x"], pos["y"]])

	return board


# ======================= LEGACY KEYCHAINS HELPER =======================
# Returns the keychains equipped by the current player. Treasure
# generation uses this for the Greed/Fortune bonuses.
# NOTE: this used to call a non-existent GameManager.get_legacy_keychains(),
# so it always returned [] and the bonuses never applied.
func _get_legacy_keychains() -> Array:
	if game_manager != null and game_manager.player != null:
		return game_manager.player.inventory
	return []
