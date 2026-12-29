# ==============================================================
# =================== BASE BOARD CONTROLLER ====================
# ==============================================================
# Abstract base class for all board controllers.
# Provides common methods for board generation, hazard placement,
# vision system, and hazard regeneration.
# Child classes should override generation-specific methods.

class_name BaseBoardController
extends RefCounted

# ======================= CONSTRUCTOR =======================

var player = null                # Reference to player character (CharacterModel)
var game_manager = null          # Reference to GameManager

# Flag to indicate if this controller uses procedural generation
var is_procedural: bool = true

# Current biome used to filter the hazard/obstacle pools.
var zone: String = "all"

# ======================= SEED SYSTEM =======================
var seed_value = null
var _seed_state: int = 0
var _has_seed: bool = false


# ======================= SEED METHODS =======================
# Set seed for deterministic generation.
func set_seed(s: int) -> void:
	seed_value = s
	_seed_state = s
	_has_seed = true
	DebugLog.info("BOARD", "seed set to %s" % s)


# Seeded pseudo-random generator. The LCG lives in SeededRandom so
# the board and the bundles cannot drift apart.
func _seeded_rand() -> float:
	_seed_state = SeededRandom.step(_seed_state)
	return SeededRandom.to_float(_seed_state)


# Get random number between 0 and 1 (uses seed if available).
func random() -> float:
	if _has_seed:
		return _seeded_rand()
	return randf()


# Generate random integer between min and max (inclusive).
func rand_int(min_v: int, max_v: int) -> int:
	return floori(random() * float(max_v - min_v + 1)) + min_v


# ======================= ABSTRACT METHODS =======================
func generate_board(_board_size: int) -> Array:
	push_error("generateBoard() must be implemented by child class")
	return []

func generate_start_and_pal(board: Array, _num_pals: int, _level: int) -> Array:
	push_error("generateStartAndPal() must be implemented by child class")
	return board

func set_safe_tiles(board: Array, _size: int) -> Array:
	push_error("setSafeTiles() must be implemented by child class")
	return board

func generate_heights(board: Array, _level: int, _size: int) -> Array:
	return board  # Default: no heights

func generate_obstacles(board: Array, _level: int, _size: int) -> Array:
	return board  # Default: no obstacles

func generate_hazards(board: Array, _total_hazards: int, _level: int, _size: int) -> Array:
	return board  # Default: no hazards

func track_hazard_count(board: Array, _size: int) -> Array:
	return board  # Default: no counting


# ======================= COMMON UTILITY =======================
# Create empty board with TileModel instances.
func create_empty_board(board_size: int) -> Array:
	var board: Array = []
	for _i in range(board_size):
		var row: Array = []
		for _j in range(board_size):
			row.append(TileModel.new())
		board.append(row)
	return board

# Apply radius with height check (does NOT affect higher tiles).
# Calls `method` with `true` on every tile whose height <= source height.
func apply_radius_with_height_check(tile, board: Array, x: int, y: int, method_name: String) -> void:
	var board_size: int = board.size()
	var source_height: int = tile.get_tileheight()

	var directions := [
		[-1, 0], [1, 0], [0, -1], [0, 1],
		[-1, 1], [-1, -1], [1, 1], [1, -1], [0, 0]
	]

	for d in directions:
		var nx: int = x + d[0]
		var ny: int = y + d[1]
		if nx >= 0 and nx < board_size and ny >= 0 and ny < board_size:
			var target_tile = board[nx][ny]
			if target_tile.get_tileheight() <= source_height:
				target_tile.call(method_name, true)


# ======================= HAZARD REGENERATION (Common) =======================
# Regenerate hazards after player actions (flagging, etc.)
func regenerate_hazards(board: Array, _total_hazards: int, level: int, size: int) -> Array:
	var board_size: int = size
	var has_concentration: bool = player.has_keychain("concentration")
	reset_hazard_count(board)
	var remaining_hazards: int = 0
	var failed_flags: int = 0
	var failed_jump_flags: int = 0

	for i in range(board_size):
		for j in range(board_size):
			var tile = board[i][j]

			if tile.get_hazardtype() != "none":
				# ===== NORMAL FLAG → MARKED =====
				if tile.is_flagged() or tile.is_jumpflagged():
					tile.set_marked(true)
					tile.set_unhideable(true)
					tile.set_flagged(false)
					if has_concentration:
						reveal_concentration(board, i, j, board_size)
					continue

				# ===== SCOUT: JUMP FLAG MARKED =====
				if tile.is_jumpflagged() and tile.is_marked():
					continue

				if tile.is_marked():
					continue

				tile.set_hazardtype("none")
				tile.set_marked(false)
				if not tile.is_heat():
					tile.set_unhideable(false)
				remaining_hazards += 1

			if tile.is_flagged() and tile.get_hazardtype() == "none":
				tile.set_flagged(false)
				failed_flags += 1

			if tile.is_jumpflagged() and tile.get_hazardtype() == "none" and not tile.is_marked():
				failed_jump_flags += 1

	player.increment_failed_flags(failed_flags)
	player.increment_jump_failed_flags(failed_jump_flags)

	# ===== PARDON: failed flags return to the inventory =====
	# The failed penalty stays in failed_flags (so the scoreboard still
	# subtracts it), but the player can place those flags again.
	if failed_flags > 0 and player.has_keychain("pardon"):
		player.increment_flags(failed_flags)
		DebugLog.info("BOARD", "[Pardon] Returned %d failed flags" % failed_flags)

	return generate_hazards(board, remaining_hazards, level, size)


# ======================= TILE SYNERGIES (Common) =======================
# Cross-shaped fireplace heat offsets (center + four cardinal neighbors).
const HEAT_CROSS_OFFSETS: Array = [
	Vector2i(0, 0), Vector2i(0, -1), Vector2i(0, 1),
	Vector2i(-1, 0), Vector2i(1, 0),
]

# 3x3 heat radius emitted by an active (on) chimney.
const CHIMNEY_HEAT_OFFSETS: Array = [
	Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1),
	Vector2i(-1, 0), Vector2i(0, 0), Vector2i(1, 0),
	Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1),
]


static func _append_unique_cell(cells: Array, cell: Vector2i) -> void:
	if not cells.has(cell):
		cells.append(cell)


# True when any lit fireplace of the same height covers the given tile
# with its heat cross.
static func _has_lit_fireplace_covering(board: Array, x: int, y: int) -> bool:
	var size: int = board.size()
	var target_height: int = board[x][y].get_tileheight()
	for off in HEAT_CROSS_OFFSETS:
		var nx: int = x + off.x
		var ny: int = y + off.y
		if nx < 0 or nx >= size or ny < 0 or ny >= size:
			continue
		var tile = board[nx][ny]
		if tile != null and tile.get_obstacletype() == "fireplace" \
			and tile.get_tileheight() == target_height:
			return true
	return false


# True when any active ("on") chimney covers the given tile with its
# 3x3 heat radius. Chimney heat spreads independently of the heights
# of the surrounding tiles, unlike geyser/pipe radii.
static func _has_lit_chimney_covering(board: Array, x: int, y: int) -> bool:
	var size: int = board.size()
	for off in CHIMNEY_HEAT_OFFSETS:
		var nx: int = x + off.x
		var ny: int = y + off.y
		if nx < 0 or nx >= size or ny < 0 or ny >= size:
			continue
		var tile = board[nx][ny]
		if tile != null and tile.get_obstacletype() == "chimney" \
			and tile.get_chimney_state() == "on":
			return true
	return false


# True when a lit fireplace or an active chimney keeps this tile hot.
static func _has_lit_heat_source_covering(board: Array, x: int, y: int) -> bool:
	return _has_lit_fireplace_covering(board, x, y) \
		or _has_lit_chimney_covering(board, x, y)


# Recomputes the heat overlays emitted by chimneys. Every covered tile
# turns hot while at least one active chimney (or lit fireplace) reaches
# it, and cools down when no source remains. Heat synergies are then
# applied to the affected cells (fragile ice weakens, stalagmite melts).
# Returns only the cells whose visible state changed.
static func apply_chimney_heat(board: Array) -> Array:
	var changed: Array = []
	if board.is_empty():
		return changed
	var size: int = board.size()
	var cells: Dictionary = {}
	for i in range(size):
		for j in range(board[i].size()):
			var source = board[i][j]
			if source == null or source.get_obstacletype() != "chimney":
				continue
			for off in CHIMNEY_HEAT_OFFSETS:
				var nx: int = i + off.x
				var ny: int = j + off.y
				if nx < 0 or nx >= size or ny < 0 or ny >= board[nx].size():
					continue
				cells[Vector2i(nx, ny)] = true

	for cell in cells.keys():
		var tile = board[cell.x][cell.y]
		if tile == null:
			continue
		var was_heat: bool = tile.has_heat_overlay()
		var should_heat: bool = _has_lit_heat_source_covering(board, cell.x, cell.y)
		if was_heat != should_heat:
			tile.set_heat(should_heat)
			_append_unique_cell(changed, cell)

	for cell in cells.keys():
		var synergy_changes: Array = apply_tile_synergies(board, cell.x, cell.y)
		for changed_cell in synergy_changes:
			_append_unique_cell(changed, changed_cell)
	return changed


# Compatibility alias mirroring apply_geyser_radius / apply_pipe_radius.
static func apply_chimney_radius(board: Array) -> Array:
	return apply_chimney_heat(board)


# Extinguishes a lit fireplace and recomputes the heat cross, keeping
# shared tiles warm when another lit fireplace still covers them. Any
# fragile ice that was heated by the cross is left weakened. Returns the
# cells whose visible state changed.
static func extinguish_fireplace(board: Array, x: int, y: int) -> Array:
	var changed: Array = []
	var size: int = board.size()
	if x < 0 or x >= size or y < 0 or y >= size:
		return changed
	var source_tile = board[x][y]
	if source_tile == null or source_tile.get_obstacletype() != "fireplace":
		return changed

	source_tile.set_obstacletype("fireplace_off")
	_append_unique_cell(changed, Vector2i(x, y))

	var source_height: int = source_tile.get_tileheight()
	for off in HEAT_CROSS_OFFSETS:
		var nx: int = x + off.x
		var ny: int = y + off.y
		if nx < 0 or nx >= size or ny < 0 or ny >= size:
			continue
		var tile = board[nx][ny]
		if tile == null or tile.get_tileheight() != source_height:
			continue
		var was_heat: bool = tile.has_heat_overlay()
		var should_heat: bool = _has_lit_heat_source_covering(board, nx, ny)
		if (was_heat or should_heat) and tile.get_obstacletype() == "fragile_ice":
			tile.set_obstacletype("fragile_ice_broken")
			_append_unique_cell(changed, Vector2i(nx, ny))
		if should_heat != was_heat:
			tile.set_heat(should_heat)
			_append_unique_cell(changed, Vector2i(nx, ny))
	# Re-evaluate synergies on the cross so heavy_hotsmoke cools back to
	# heavy_smoke when the extinguished fireplace was its only heat.
	for off in HEAT_CROSS_OFFSETS:
		var nx: int = x + off.x
		var ny: int = y + off.y
		if nx < 0 or nx >= size or ny < 0 or ny >= size:
			continue
		var tile = board[nx][ny]
		if tile == null or tile.get_tileheight() != source_height:
			continue
		var synergy_changes: Array = apply_tile_synergies(board, nx, ny)
		for changed_cell in synergy_changes:
			_append_unique_cell(changed, changed_cell)
	return changed


# Applies every tile-to-tile synergy to one cell:
#   - geyser_hotsmoke evaporates ice_puddle/puddle (-> none), melts
#     fragile_ice into pit and stalagmite into no hazard
#   - geyser_smoke turns ice_puddle into puddle
#   - nitrogen extinguishes a lit fireplace and reinforces fragile ice
#     (2 steps before breaking)
#   - heat weakens fragile_ice into fragile_ice_broken and melts
#     stalagmite into a normal puddle
# Returns the cells whose visible state changed, including neighbor
# cells whose hazardcount changed when a stalagmite melts.
static func apply_tile_synergies(board: Array, x: int, y: int) -> Array:
	var changed: Array = []
	if board.is_empty() or x < 0 or x >= board.size():
		return changed
	if y < 0 or y >= board[x].size():
		return changed
	var tile = board[x][y]
	if tile == null:
		return changed

	var obstacle: String = tile.get_obstacletype()
	var smoke_kind: String = tile.get_geyser_smoke_state()
	var hazard: String = tile.get_hazardtype()
	var hazard_changed: bool = false

	# Heat touching heavy smoke turns it into heavy_hotsmoke: it stops
	# extinguishing oil and ignites the oil it covers instead. When the
	# heat is gone it cools back to normal heavy_smoke (not permanent).
	if tile.is_heavy_smoke():
		if tile.is_heat():
			if not tile.is_heavy_hotsmoke():
				tile.set_heavy_hotsmoke(true)
				_append_unique_cell(changed, Vector2i(x, y))
		elif tile.is_heavy_hotsmoke():
			tile.set_heavy_hotsmoke(false)
			_append_unique_cell(changed, Vector2i(x, y))

	if smoke_kind == "on":
		if obstacle == "ice_puddle" or obstacle == "puddle":
			tile.set_obstacletype("none")
			obstacle = "none"
			_append_unique_cell(changed, Vector2i(x, y))
		elif obstacle == "fragile_ice":
			tile.set_obstacletype("pit")
			obstacle = "pit"
			_append_unique_cell(changed, Vector2i(x, y))
		if hazard == "stalagmite":
			tile.set_hazardtype("none")
			tile.set_marked(false)
			tile.set_flagged(false)
			tile.set_jumpflagged(false)
			if not tile.is_heat():
				tile.set_unhideable(false)
			hazard = "none"
			hazard_changed = true
			_append_unique_cell(changed, Vector2i(x, y))
	elif smoke_kind == "boiling":
		if obstacle == "ice_puddle":
			tile.set_obstacletype("puddle")
			obstacle = "puddle"
			_append_unique_cell(changed, Vector2i(x, y))

	var is_nitrogen: bool = tile.get_damageratio() \
		and tile.get_damageratio_kind() == "nitrogen"
	if is_nitrogen:
		if obstacle == "fireplace":
			var extinguished: Array = extinguish_fireplace(board, x, y)
			for cell in extinguished:
				_append_unique_cell(changed, cell)
			obstacle = tile.get_obstacletype()
		if obstacle == "fragile_ice":
			if tile.get_fragile_ice_strength() < 2:
				tile.set_fragile_ice_strength(2)

	if tile.is_heat():
		if obstacle == "fragile_ice":
			tile.set_obstacletype("fragile_ice_broken")
			obstacle = "fragile_ice_broken"
			_append_unique_cell(changed, Vector2i(x, y))
		if hazard == "stalagmite":
			tile.set_hazardtype("none")
			tile.set_marked(false)
			tile.set_flagged(false)
			tile.set_jumpflagged(false)
			if obstacle == "none":
				tile.set_obstacletype("puddle")
				obstacle = "puddle"
			hazard = "none"
			hazard_changed = true
			_append_unique_cell(changed, Vector2i(x, y))

	if hazard_changed:
		var count_changes: Array = recalculate_hazard_count(board)
		for cell in count_changes:
			_append_unique_cell(changed, cell)

	return changed


# Recomputes every tile's hazard adjacency count from scratch without
# touching any other tile state. Returns the cells whose hazardcount
# changed, so callers can dirty only the affected sectors.
static func recalculate_hazard_count(board: Array) -> Array:
	var changed: Array = []
	var board_size: int = board.size()
	var old_counts: Array = []
	for i in range(board_size):
		var row: Array = []
		for j in range(board_size):
			row.append(board[i][j].get_hazardcount())
			board[i][j].set_hazardcount(0)
		old_counts.append(row)

	var directions := [
		[-1, 0], [1, 0], [0, -1], [0, 1],
		[-1, 1], [-1, -1], [1, 1], [1, -1]
	]
	for i in range(board_size):
		for j in range(board_size):
			if board[i][j].get_hazardtype() == "none":
				continue
			for d in directions:
				var nx: int = i + d[0]
				var ny: int = j + d[1]
				if nx >= 0 and nx < board_size and ny >= 0 and ny < board_size:
					board[nx][ny].increment_hazardcount()

	for i in range(board_size):
		for j in range(board_size):
			if board[i][j].get_hazardcount() != old_counts[i][j]:
				_append_unique_cell(changed, Vector2i(i, j))
	return changed


# Runs apply_tile_synergies over the whole board. Returns the cells
# whose visible state changed.
static func apply_board_synergies(board: Array) -> Array:
	var changed: Array = []
	for i in range(board.size()):
		for j in range(board[i].size()):
			var tile_changes: Array = apply_tile_synergies(board, i, j)
			for cell in tile_changes:
				_append_unique_cell(changed, cell)
	return changed


# Recomputes every geyser smoke overlay from the geyser phases currently
# stored on the board. The 3x3 radius includes the geyser tile itself and
# only affects tiles whose height is <= the geyser's height. A hot geyser
# ("on") wins over a boiling one on overlapping smoke. Tiles whose smoke
# was cleared by Mommy stay clear and remember the new geyser smoke kind.
#
# Tile synergies are resolved after the smoke states update, so hot
# smoke can evaporate ice and boiling smoke can turn ice_puddle into
# puddle on the same transition.
#
# Returns the list of Vector2i cells whose visible state changed, so the
# renderer can dirty only the sectors that own them.
static func apply_geyser_radius(board: Array) -> Array:
	var board_size: int = board.size()
	var directions := [
		[-1, 0], [1, 0], [0, -1], [0, 1],
		[-1, 1], [-1, -1], [1, 1], [1, -1], [0, 0]
	]

	var desired: Array = []
	for i in range(board_size):
		var row: Array = []
		row.resize(board_size)
		row.fill("")
		desired.append(row)

	for i in range(board_size):
		for j in range(board_size):
			var tile = board[i][j]
			if tile.get_hazardtype() != "geyser":
				continue
			var state: String = tile.get_geyser_state()
			if state != "boiling" and state != "on":
				continue
			var source_height: int = tile.get_tileheight()
			for d in directions:
				var nx: int = i + d[0]
				var ny: int = j + d[1]
				if nx < 0 or nx >= board_size or ny < 0 or ny >= board_size:
					continue
				if board[nx][ny].get_tileheight() <= source_height:
					if state == "on" or desired[nx][ny] != "on":
						desired[nx][ny] = state

	var changed_cells: Array = []
	for i in range(board_size):
		for j in range(board_size):
			var tile = board[i][j]
			var value: String = str(desired[i][j])
			var before: String = tile.get_geyser_smoke_state()
			if tile.was_smoke_cleared():
				tile.cleared_geyser_smoke = value
				tile.set_geyser_smoke_state("")
			else:
				tile.set_geyser_smoke_state(value)
			if tile.get_geyser_smoke_state() != before:
				_append_unique_cell(changed_cells, Vector2i(i, j))
			var synergy_changes: Array = apply_tile_synergies(board, i, j)
			for cell in synergy_changes:
				_append_unique_cell(changed_cells, cell)
	return changed_cells


# Recomputes every 3x3 pipe smoke overlay from the pipe hazards currently
# stored on the board, respecting tile height. Normal pipes and marked
# heavy pipes emit normal `smoke`; unmarked heavy pipes emit `heavy_smoke`
# (non-flammable). Tiles whose smoke was cleared by Mommy keep no overlay
# and remember the desired kinds for when she moves away.
#
# Returns the list of Vector2i cells whose visible smoke changed.
static func apply_pipe_radius(board: Array) -> Array:
	var board_size: int = board.size()
	var directions := [
		[-1, 0], [1, 0], [0, -1], [0, 1],
		[-1, 1], [-1, -1], [1, 1], [1, -1], [0, 0]
	]

	var desired_normal: Array = []
	var desired_heavy: Array = []
	for i in range(board_size):
		var normal_row: Array = []
		var heavy_row: Array = []
		normal_row.resize(board_size)
		heavy_row.resize(board_size)
		normal_row.fill(false)
		heavy_row.fill(false)
		desired_normal.append(normal_row)
		desired_heavy.append(heavy_row)

	for i in range(board_size):
		for j in range(board_size):
			var tile = board[i][j]
			var hazard_type: String = tile.get_hazardtype()
			if hazard_type != "pipe" and hazard_type != "heavy_pipe":
				continue
			var is_heavy: bool = hazard_type == "heavy_pipe" and not tile.is_marked()
			var source_height: int = tile.get_tileheight()
			for d in directions:
				var nx: int = i + d[0]
				var ny: int = j + d[1]
				if nx < 0 or nx >= board_size or ny < 0 or ny >= board_size:
					continue
				if board[nx][ny].get_tileheight() <= source_height:
					if is_heavy:
						desired_heavy[nx][ny] = true
					else:
						desired_normal[nx][ny] = true

	var changed_cells: Array = []
	for i in range(board_size):
		for j in range(board_size):
			var tile = board[i][j]
			var before: String = tile.get_smoke_sprite_name()
			if tile.was_smoke_cleared():
				tile.cleared_smoke = bool(desired_normal[i][j])
				tile.cleared_heavy_smoke = bool(desired_heavy[i][j])
			else:
				tile.set_smoke(bool(desired_normal[i][j]))
				tile.set_heavy_smoke(bool(desired_heavy[i][j]))
				# Heavy smoke born already touching heat becomes hot smoke.
				if tile.is_heavy_smoke() and tile.is_heat() and not tile.is_heavy_hotsmoke():
					apply_tile_synergies(board, i, j)
			if tile.get_smoke_sprite_name() != before:
				_append_unique_cell(changed_cells, Vector2i(i, j))
	return changed_cells


# Reset hazard counts and radius flags.
func reset_hazard_count(board: Array) -> Array:
	var board_size: int = board.size()
	var had_chimney: bool = false
	for i in range(board_size):
		for j in range(board_size):
			var tile = board[i][j]
			tile.set_hazardcount(0)
			tile.set_damageratio(false)
			tile.set_damageratio_kind("toxic")
			tile.set_smoke(false)
			tile.set_heavy_smoke(false)
			tile.set_heavy_hotsmoke(false)
			tile.set_geyser_smoke_state("")
			if tile.get_obstacletype() == "oil":
				tile.set_oil_fuel(0.0)
			if tile.get_hazardtype() == "geyser":
				tile.set_geyser_state("off")
			if tile.get_obstacletype() == "chimney":
				tile.set_chimney_state("off")
				had_chimney = true
			tile.set_detectionratio(false)
			if tile.is_hazardlive():
				tile.set_hazardlive(false)
	# Every chimney starts off after a hazard reset; recompute their
	# heat radii so stale overlays never trigger heat synergies on the
	# freshly generated hazards.
	if had_chimney:
		apply_chimney_heat(board)
	return board


# ======================= VISION SYSTEM (Common) =======================

# Update tile visibility based on character position.
func update_vision(board: Array, character) -> void:
	var board_size: int = board.size()
	var vision_x: int = character.get_pos_x()
	var vision_y: int = character.get_pos_y()
	var vision_range: int = character.get_vision()

	# Hide all non-secure tiles first
	for i in range(board_size):
		for j in range(board_size):
			var tile = board[i][j]
			if tile.get_pal_type() == "joni":
				tile.set_hide(true)
			elif not tile.is_start() and tile.get_pal_type() == "none" and not tile.is_secure() and not tile.is_unhideable():
				tile.set_hide(true)

	# Reveal player's current tile
	board[vision_x][vision_y].set_hide(false)

	var min_x: int = maxi(0, vision_x - vision_range)
	var max_x: int = mini(board_size - 1, vision_x + vision_range)
	var min_y: int = maxi(0, vision_y - vision_range)
	var max_y: int = mini(board_size - 1, vision_y + vision_range)

	var directions := [[-1, 0], [1, 0], [0, -1], [0, 1]]

	# Reveal in cardinal directions
	for d in directions:
		if board[vision_x][vision_y].get_hazardcount() > 0:
			break

		var x: int = vision_x
		var y: int = vision_y

		while true:
			x += d[0]
			y += d[1]

			if x < min_x or x > max_x or y < min_y or y > max_y:
				break

			var tile = board[x][y]
			if tile.get_hazardtype() != "none":
				break

			tile.set_hide(false)

			if tile.get_hazardcount() > 0:
				break

	# Fill the rounded rest of the range (the circle between the rays).
	# Full vision has never blocked on tile height, so pass a ceiling
	# above every possible height.
	_reveal_vision_disk(
		board, Vector2i(vision_x, vision_y), vision_range,
		min_x, max_x, min_y, max_y, 99
	)


# Alternative vision update (used after player movement).
func update_vision_around_player(board: Array, character) -> void:
	var board_size: int = board.size()
	var vision_x: int = character.get_pos_x()
	var vision_y: int = character.get_pos_y()
	var vision_range: int = character.get_vision()

	var min_x: int = maxi(0, vision_x - vision_range)
	var max_x: int = mini(board_size - 1, vision_x + vision_range)
	var min_y: int = maxi(0, vision_y - vision_range)
	var max_y: int = mini(board_size - 1, vision_y + vision_range)

	var has_vision: bool = character.has_keychain("vision")
	var has_horizon: bool = character.has_keychain("horizon")
	var has_topography: bool = character.has_keychain("topography")
	var max_height_diff: int = 2 if has_topography else 1

	# Hide all non-secure tiles in range first
	for i in range(min_x, max_x + 1):
		for j in range(min_y, max_y + 1):
			var tile = board[i][j]

			if tile.is_unhideable():
				tile.set_hide(false)
				continue

			if has_horizon and tile.get_obstacletype() == "natural":
				tile.set_hide(false)
				continue

			if not tile.is_start() and tile.get_pal_type() == "none" and not tile.is_secure():
				if not has_vision:
					tile.set_hide(true)

	var player_tile = board[vision_x][vision_y]
	var player_height: int = player_tile.get_tileheight()
	var player_hazard_count: int = player_tile.get_hazardcount()

	if player_hazard_count > 0:
		player_tile.set_hide(false)
		return

	player_tile.set_hide(false)

	# Reveal in cardinal directions with height blocking
	var directions := [[-1, 0], [1, 0], [0, -1], [0, 1]]

	for d in directions:
		var x: int = vision_x
		var y: int = vision_y
		var height_blocked: bool = false

		while true:
			x += d[0]
			y += d[1]
			if x < min_x or x > max_x or y < min_y or y > max_y:
				break

			var tile = board[x][y]

			# ===== TOPOGRAPHY: Allow seeing up to 2 levels above =====
			if tile.get_tileheight() > player_height + max_height_diff:
				height_blocked = true
				break
			if tile.get_hazardtype() != "none":
				break
			if tile.is_unhideable():
				tile.set_hide(false)
				continue
			if has_horizon and tile.get_obstacletype() == "natural":
				tile.set_hide(false)
			else:
				tile.set_hide(false)

			if tile.get_hazardcount() > 0:
				break
		if height_blocked:
			continue

	# Fill the rounded rest of the range (the circle between the rays).
	# Height still blocks here, so the disk never sees over a mountain
	# the rays could not see over.
	_reveal_vision_disk(
		board, Vector2i(vision_x, vision_y), vision_range,
		min_x, max_x, min_y, max_y, player_height + max_height_diff
	)


# Reveals the rounded rest of the vision range: a filled disk instead of
# just a cross with one diagonal tile. The radius uses
# dx² + dy² <= r² + r, so the four "shoulder" tiles (r, 1) fit in and the
# border looks circular. Each tile gets a Bresenham line-of-sight check,
# so hazards, live hazards and (when the caller sets it) taller tiles
# still cast their usual shadows.
func _reveal_vision_disk(board: Array, center: Vector2i, vision_range: int, min_x: int, max_x: int, min_y: int, max_y: int, height_limit: int) -> void:
	var radius_sq: int = vision_range * vision_range + vision_range

	for x in range(min_x, max_x + 1):
		for y in range(min_y, max_y + 1):
			if x == center.x and y == center.y:
				continue

			var dx: int = x - center.x
			var dy: int = y - center.y
			if dx * dx + dy * dy > radius_sq:
				continue

			var tile = board[x][y]
			if tile.get_hazardtype() != "none":
				continue
			if tile.get_tileheight() > height_limit:
				continue
			if _vision_line_blocked(board, center, Vector2i(x, y), height_limit):
				continue

			tile.set_hide(false)


# True when an intermediate tile blocks the straight line from `from`
# to `to`. Endpoints are not tested here: the caller already vets the
# destination and the origin is the player.
func _vision_line_blocked(board: Array, from: Vector2i, to: Vector2i, height_limit: int) -> bool:
	var x: int = from.x
	var y: int = from.y
	var dx: int = absi(to.x - x)
	var dy: int = absi(to.y - y)
	var sx: int = 1 if x < to.x else -1
	var sy: int = 1 if y < to.y else -1
	var err: int = dx - dy

	while x != to.x or y != to.y:
		var e2: int = err * 2
		if e2 > -dy:
			err -= dy
			x += sx
		if e2 < dx:
			err += dx
			y += sy

		if x == to.x and y == to.y:
			return false

		var tile = board[x][y]
		if tile.get_hazardtype() != "none":
			return true
		if tile.get_hazardcount() > 0:
			return true
		if tile.get_tileheight() > height_limit:
			return true

	return false


# ===== CONCENTRATION HELPER =====
# Returns the number of tiles revealed.
func reveal_concentration(board: Array, x: int, y: int, size: int) -> int:
	var directions := [
		[-1,-1], [-1,0], [-1,1],
		[0,-1],  [0,0],  [0,1],
		[1,-1],  [1,0],  [1,1]
	]

	var revealed_count: int = 0
	for d in directions:
		var nx: int = x + d[0]
		var ny: int = y + d[1]
		if nx >= 0 and nx < size and ny >= 0 and ny < size:
			var tile = board[nx][ny]
			var hazard_type: String = tile.get_hazardtype()
			if hazard_type != "none":
				DebugLog.info("BOARD", "concentration skips (%d,%d) hazard=%s" % [nx, ny, hazard_type])
				continue

			tile.set_unhideable(true)
			tile.set_hide(false)
			revealed_count += 1

	return revealed_count


# ======================= GAME MANAGER SETTER =======================

func set_game_manager(gm) -> void:
	game_manager = gm


# Sets the biome used by the zone-filtered generation tables.
func set_zone(v: String) -> void:
	zone = v if v != "" else "all"
