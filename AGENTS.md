# AGENTS.md — Board rendering optimization

This document records the sector-based board renderer, the dirty APIs,
the active-cell animation registry and the visibility culling added on
top of the snow geyser work. Gameplay logic was intentionally left in
place: `BoardController`, `BaseBoardController` and `TileModel` keep
their rules; the only gameplay-side contract change is that
`BaseBoardController.apply_geyser_radius()` now returns the cells whose
visible geyser smoke overlay changed.

## Renderer architecture

- `scripts/views/TileRenderer.gd` keeps the board data, sprite cache,
  geyser smoke fade state and active-cell registry. It no longer owns a
  board-wide `_draw()`.
- `scripts/views/TileSector.gd` is the actual `CanvasItem` drawer. On
  `set_board()`, `TileRenderer` creates one child sector per 8x8 tile
  block (`SECTOR_SIZE = 8`). Border sectors are clipped to the board
  size (for example a 10x10 board produces `8x8`, `2x8`, `8x2` and
  `2x2` sectors). Sector rects cover every tile exactly once.
- Sectors are created row-major (top-to-bottom, then left-to-right).
  Each sector iterates its own tiles with the original `x` outer / `y`
  inner loop and the exact same layer order as the old monolithic
  renderer. The static player is still drawn inside the tile loop, so
  mountain/player overlap follows tile order and remains intact.
- `TileRenderer` keeps the public helpers used by the rest of the game
  (`init_renderer`, `set_board`, `set_player`, `get_player_texture`,
  `get_player_visual_transform`, `get_flag_visual_transform`, sprite
  name resolution, texture lookup, height/offset helpers, etc.).

## Dirty APIs

`TileRenderer` exposes the sector-aware redraw API:

- `mark_sector_dirty(cell)`: refreshes the smoke/fade target of that one
  cell and dirties only the sector that owns it. It is the normal API
  for single-tile visual changes (movement/player, flags, geyser cells).
- `mark_rect_dirty(rect)`: refreshes the smoke/fade targets of the cells
  inside the rectangle (clipped to the board) and dirties every sector
  intersecting it.
- `refresh_all()`: explicit full refresh. It re-syncs smoke/fade targets
  for the whole board once and dirties every sector. Use it for broad
  changes such as full vision updates or a restored/replaced board, not
  from `_process()` or `_draw()`.

No full-board smoke sync runs from a draw callback. Fade targets are
refreshed only when a cell is explicitly dirtied, during `refresh_all()`
or when `set_board()` builds a new board.

`Board.gd` wraps these as `refresh()`, `refresh_cells(cells)` and
`refresh_rect(rect)`. `GameManager.mark_board_cells_dirty(cells)` resolves
the active `TileRenderer` (directly or through `Board.tile_layer`) and
marks only the sectors owning those cells; it falls back to a generic
refresh only when no sector renderer exists (for example minimal test
doubles).

## Active-cell animation registry

- `TileRenderer` keeps `active_cells` (cell -> animation flags) and
  `set_process(false)` by default. `_process()` only visits cells in that
  registry; it never scans the board.
- When a cell's geyser smoke/fade target changes, the cell is registered
  with the `geyser_fade` animation id. When its fade finishes it is
  unregistered; when the registry becomes empty, `_process()` is turned
  off.
- `_process()` (and the test hook `update_geyser_smoke_fades(delta)`)
  advances only registered cells and dirties only the sectors of cells
  whose visual actually changed.
- Future animated hazards use the same registry:
  `register_active_cell(cell, animation_id)` /
  `unregister_active_cell(cell, animation_id)` and a branch in
  `_advance_active_cells()` keyed by that id. No full-board scan is
  needed.
- Normal pipe smoke (`smoke`) is not part of the geyser fade system and
  never registers as an active cell. `geyser_smoke` and
  `geyser_hotsmoke` fade/crossfade over `GEYSER_SMOKE_FADE_TIME = 0.5s`;
  pipe smoke stays instant.

## Geyser integration

- `BaseBoardController.apply_geyser_radius(board)` now collects and
  returns the `Vector2i` cells whose visible geyser smoke state actually
  changed. Height-blocked tiles and Mommy-cleared tiles (whose visible
  overlay stays empty while they remember the new kind) are not returned.
- `GeyserController` uses that returned list and calls
  `GameManager.mark_board_cells_dirty(changed_cells)` on phase
  transitions. A geyser fade therefore dirties only the sectors of its
  changed smoke cells, never the whole board. Per-second HP/frozen
  changes emit the HUD-only `hud_refresh_requested` signal and do not
  redraw any sector. Hot smoke thaws frozen at double boiling speed and
  applies the turn-based `burned` effect on its 2nd damage tick; burned
  turns advance in `GameRules` (HUD-only, no sector redraw) and cancel
  immediately on puddle-family tiles or frozen >= 1%.
- `Board.refresh()` remains available as a full `refresh_all()` for
  vision/reversion/regen paths that can change many tiles at once.

## Character status effect overlays

- `scripts/interface/game/CharacterEffects.gd` owns the character
  overlay shaders (`shaders/burned_effect.gdshader`,
  `shaders/frozen_effect.gdshader`). It applies the material to the
  moving `AnimSprite` and to a static `PlayerEffectOverlay` Sprite2D
  attached to the player's owning `TileSector`.
- `burned` is a unique on/off overlay (`burned_amount = 1` while active,
  removed when it ends); `frozen_amount` follows the player's frozen
  percentage (`get_frozen_percent() / 100.0`). Burned takes precedence
  and the two never stack.
- `TileRenderer.get_player_static_transform()` mirrors
  `TileSector._draw_player()` so the overlay lines up with the static
  player. The overlay inherits sector visibility and never dirties a
  sector: shader animation runs on the GPU with `TIME`. It hides while
  `hide_static_player` is true (movement uses `AnimSprite`) or when the
  player's tile is smoke. `Game` calls `CharacterEffects.reset()` on
  scene exit.

## Camera and Render Distance

- `TileRenderer.update_sector_visibility()` computes the visible tile
  rectangle through `BoardViewport` and toggles each sector's `visible`
  flag. It never dirties or redraws a sector. The last visible range is
  cached, so repeated calls are cheap.
- `CameraController` is bound to the tile renderer by `Game.gd`.
  `follow_to()`, `snap_to()` and `_process()` refresh visibility only.
  Camera movement therefore toggles sectors in/out without a redraw.
- `TileRenderer.set_render_margin()` (Render Distance 0–4) also only
  updates sector visibility. The margin is read from the save on game
  start.

## Call sites moved to sector dirtiness

- `Board.set_board()` relies on `TileRenderer.set_board()` dirtying the
  new sectors; it no longer calls `queue_redraw()` on the parent.
- `CharacterAnimator` dirties the old/new player cells on animation
  start/finish and tracks the last static player cell so teleports
  (`place_character`, reversion/regen) dirty both the old and new
  sectors. Puddle path waits remain `0.20s`; normal movement remains
  synchronous.
- `FlagAnimator` dirties the flag tile sector when hiding/restoring the
  static flag.
- `Game.play_damage_flash()` only changes `TileLayer.modulate`, which
  propagates to all sector children, so it needs no redraw.
- `GeyserController` dirties only returned changed cells as described
  above.
- `TileRenderer._process()` no longer scans the board and is disabled
  whenever no animated cells are registered.

## Why this optimizes the game

- Redraws are scoped to the 8x8 sector(s) touched by a change instead of
  the entire board; a geyser transition touches at most the sectors
  covering its smoke cells, and player/flag changes touch one sector.
- Off-screen sectors are hidden by visibility toggling, so camera motion
  and Render Distance changes cost no draw work.
- The animation loop is O(active cells), not O(board tiles), and costs
  nothing when no smoke fades are running.
- Smoke fade targets are synced only for dirty cells, avoiding a
  board-wide scan on every draw/refresh.

## Verification

```bash
godot --headless --path . res://tests/RunTests.tscn
```

The suite covers sector counts/clipped border rects, dirty isolation,
`mark_rect_dirty`, `refresh_all`, active-cell registration and process
disable, geyser fade sector isolation, `apply_geyser_radius` changed-cell
returns, HUD-only geyser effects, and camera/Render Distance visibility
without redraw.
