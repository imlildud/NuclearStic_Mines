# ==============================================================
# ======================= TILE MODEL ===========================
# ==============================================================
# Manages the state and properties of a single tile in the game grid.

class_name TileModel
extends RefCounted

# ========== VIEW STATUS ==========
var hide: bool = true                 # Hide the content of the tile (undiscovered)
var unhideable: bool = false          # Never hide the content

# ========== START & GOAL TILES ==========
var start: bool = false               # Define if the tile is the starting position
var flaggoal: bool = false            # Define if the tile is a tutorial goal

# ========== PAL STATUS ==========
var pal_alive: bool = false           # If the pal is alive (can be rescued)
var pal_type: String = "none"         # Type of pal (charlie, joni, etc.)

# ========== MAP CONDITIONS ==========
var secure: bool = false              # Define if the tile is a secure area
var securehidden: bool = false        # Define if the tile is a secure hidden area
var flagged: bool = false             # Define if the tile has a flag marker
var jumpflagged: bool = false         # Define if the tile has a jump flag marker
var marked: bool = false              # Define if the tile is marked as a hazard
var treasure: bool = false            # Define if the tile has a treasure
var clot: bool = false                # Blamer blood clot (separate from hazardtype)

# ========== MEMORY MARKERS ==========
# 'a' | 'b' | 'c' | "" (empty string = none, since GDScript has no null String)
var memory_marker: String = ""

# ========== TILE HEIGHT ==========
var height: int = 0                   # 0 = default height (terrain elevation)

# ========== OBSTACLE ==========
var obstacletype: String = "none"     # Define the type of obstacle on the tile
var spike_state: String = "off"       # Define states of spike obstacle
var fragile_ice_strength: int = 1     # Remaining steps before fragile_ice breaks (2 reinforced)
var fragile_ice_stealth_bonus: bool = false # True once stealth added its +2 steps

# ========== HEAT ==========
var heat: bool = false                # Tile radiates heat (fireplace / chimney / aura)
var chimney_state: String = "off"     # Chimney phase: off / on

# ========== HAZARD PROPERTIES ==========
var hazardcount: int = 0              # Number of hazards adjacent to the tile
var smoke: bool = false               # Flag for normal pipe smoke presence
var heavy_smoke: bool = false         # Heavy Pipe smoke presence (non-flammable)
var flammable: bool = true            # Stored tile property (heavy_smoke sets it off)
var smoke_cleared: bool = false       # Smoke cleared tracker (Mommy ability)
var cleared_smoke: bool = false       # Normal smoke saved while cleared
var cleared_heavy_smoke: bool = false # Heavy smoke saved while cleared
var cleared_geyser_smoke: String = "" # Geyser smoke saved while cleared
var geyser_state: String = "off"      # Geyser phase: off / boiling / on
var geyser_smoke: String = ""         # Smoke kind on the tile: "" / boiling / on
var damageratio: bool = false         # Flag for damage radius presence
var damageratio_kind: String = "toxic" # Damage radius source: toxic / nitrogen
var detectionratio: bool = false      # Flag for detection radius presence
var hazardtype: String = "none"       # Type of hazard on the tile
var hazardlive: bool = false          # Flag indicating if hazard is active


# ======================= HIDE =======================

func is_hide() -> bool:
	return hide

func set_hide(v: bool) -> void:
	hide = v

func is_unhideable() -> bool:
	return unhideable

func set_unhideable(v: bool) -> void:
	unhideable = v


# ======================= START =======================

func is_start() -> bool:
	return start

func set_start(v: bool) -> void:
	start = v


# ======================= PAL =======================

func get_pal_type() -> String:
	return pal_type

func set_pal_type(v: String) -> void:
	pal_type = v

func is_pal_alive() -> bool:
	return pal_alive

func set_pal_alive(v: bool) -> void:
	pal_alive = v


# ======================= FLAG GOAL =======================

func is_flaggoal() -> bool:
	return flaggoal

func set_flaggoal(v: bool) -> void:
	flaggoal = v


# ======================= SECURE =======================

func is_secure() -> bool:
	return secure

func set_secure(v: bool) -> void:
	secure = v

func is_securehidden() -> bool:
	return securehidden

func set_securehidden(v: bool) -> void:
	securehidden = v


# ======================= FLAGGED =======================

func is_flagged() -> bool:
	return flagged

func set_flagged(v: bool) -> void:
	flagged = v

func is_jumpflagged() -> bool:
	return jumpflagged

func set_jumpflagged(v: bool) -> void:
	jumpflagged = v


# ======================= MEMORY MARKER =======================

func get_memory_marker() -> String:
	return memory_marker

func set_memory_marker(v: String) -> void:
	memory_marker = v

func has_memory_marker() -> bool:
	return memory_marker != ""

func clear_memory_marker() -> void:
	memory_marker = ""


# ======================= MARKED =======================

func is_marked() -> bool:
	return marked

# A marked hazard is always visible: it never gets hidden by vision.
func set_marked(v: bool) -> void:
	marked = v
	if v:
		unhideable = true
		hide = false


# ======================= TREASURE =======================

func have_treasure() -> bool:
	return treasure

func set_treasure(v: bool) -> void:
	treasure = v


# ======================= BLOOD CLOT =======================

func has_clot() -> bool:
	return clot

# Clots are a separate tile flag, never a hazardtype: flag counts,
# hazard counts and auto-marking ignore them.
func set_clot(v: bool) -> void:
	clot = v


# ======================= HEIGHT =======================

func get_tileheight() -> int:
	return height

func set_tileheight(v: int) -> void:
	height = v


# ======================= OBSTACLE =======================

func get_obstacletype() -> String:
	return obstacletype

func set_obstacletype(v: String) -> void:
	obstacletype = v
	if v != "fragile_ice":
		fragile_ice_strength = 1
		fragile_ice_stealth_bonus = false

func get_spike_state() -> String:
	return spike_state

func set_spike_state(v: String) -> void:
	spike_state = v

func get_fragile_ice_strength() -> int:
	return fragile_ice_strength

func set_fragile_ice_strength(v: int) -> void:
	fragile_ice_strength = maxi(v, 1)

func has_fragile_ice_stealth_bonus() -> bool:
	return fragile_ice_stealth_bonus

func set_fragile_ice_stealth_bonus(v: bool) -> void:
	fragile_ice_stealth_bonus = v


# ======================= HEAT =======================

func is_heat() -> bool:
	return heat

# Chimney obstacle phase. A lit chimney ("on") radiates heat.png over
# a 3x3 radius; "off" does not.
func get_chimney_state() -> String:
	return chimney_state

func set_chimney_state(v: String) -> void:
	if v in ["off", "on"]:
		chimney_state = v
	else:
		chimney_state = "off"

func is_chimney_on() -> bool:
	return chimney_state == "on"

# While lit, the heat overlay is always visible: it uses the
# unhideable flag (and clears hide) until the fireplace goes out, then
# returns to normal fog visibility.
func set_heat(v: bool) -> void:
	heat = v
	if v:
		unhideable = true
		hide = false
	else:
		if not marked:
			unhideable = false
		# Mirror update_vision(): only persistent/secure tiles stay visible.
		if pal_type == "joni":
			hide = true
		elif not start and pal_type == "none" and not secure and not unhideable:
			hide = true


# ======================= HAZARD COUNT =======================

func get_hazardcount() -> int:
	return hazardcount

func increment_hazardcount() -> void:
	hazardcount += 1

func set_hazardcount(v: int) -> void:
	hazardcount = v


# ======================= SMOKE =======================

# Normal pipe smoke, heavy smoke and geyser smoke behave as smoke for
# rendering, visibility and Mommy's ability. Each kind is kept separately
# so clearing one never destroys the others or converts their effects.
func is_smoke() -> bool:
	return smoke or heavy_smoke or geyser_smoke != ""

func set_smoke(v: bool) -> void:
	smoke = v

func is_heavy_smoke() -> bool:
	return heavy_smoke

# Heavy smoke is non-flammable: store `flammable = off` while present so
# upcoming fire/oil synergies can read the tile property directly.
func set_heavy_smoke(v: bool) -> void:
	heavy_smoke = v
	flammable = not v

func is_flammable() -> bool:
	return flammable

func set_flammable(v: bool) -> void:
	flammable = v

func was_smoke_cleared() -> bool:
	return smoke_cleared

func set_smoke_cleared(v: bool) -> void:
	smoke_cleared = v

func get_smoke_sprite_name() -> String:
	if geyser_smoke == "on":
		return "geyser_hotsmoke"
	if geyser_smoke == "boiling":
		return "geyser_smoke"
	if heavy_smoke:
		return "heavy_smoke"
	if smoke:
		return "smoke"
	return ""

# Called when Mommy's ability clears the smoke on this tile.
func clear_smoke_for_mommy() -> void:
	cleared_smoke = smoke
	cleared_heavy_smoke = heavy_smoke
	cleared_geyser_smoke = geyser_smoke
	smoke = false
	heavy_smoke = false
	flammable = true
	geyser_smoke = ""
	smoke_cleared = true

# Restores what Mommy cleared when she moves away.
func restore_cleared_smoke() -> void:
	if not smoke_cleared:
		return
	smoke = cleared_smoke
	heavy_smoke = cleared_heavy_smoke
	flammable = not heavy_smoke
	geyser_smoke = cleared_geyser_smoke
	cleared_smoke = false
	cleared_heavy_smoke = false
	cleared_geyser_smoke = ""
	smoke_cleared = false


# ======================= GEYSER =======================

func get_geyser_state() -> String:
	return geyser_state

func set_geyser_state(v: String) -> void:
	if v in ["off", "boiling", "on"]:
		geyser_state = v
	else:
		geyser_state = "off"

func get_geyser_smoke_state() -> String:
	return geyser_smoke

func set_geyser_smoke_state(v: String) -> void:
	if v in ["boiling", "on"]:
		geyser_smoke = v
	else:
		geyser_smoke = ""

func has_geyser_smoke() -> bool:
	return geyser_smoke != ""


# ======================= DAMAGE RATIO =======================

func get_damageratio() -> bool:
	return damageratio

func set_damageratio(v: bool) -> void:
	damageratio = v
	if not v:
		damageratio_kind = "toxic"

func get_damageratio_kind() -> String:
	return damageratio_kind

func set_damageratio_kind(v: String) -> void:
	if v in ["toxic", "nitrogen"]:
		damageratio_kind = v
	else:
		damageratio_kind = "toxic"


# ======================= DETECTION RATIO =======================

func get_detectionratio() -> bool:
	return detectionratio

func set_detectionratio(v: bool) -> void:
	detectionratio = v


# ======================= HAZARD TYPE =======================

func get_hazardtype() -> String:
	return hazardtype

func set_hazardtype(v: String) -> void:
	hazardtype = v


# ======================= HAZARD LIVE =======================

func is_hazardlive() -> bool:
	return hazardlive

func set_hazardlive(v: bool) -> void:
	hazardlive = v
