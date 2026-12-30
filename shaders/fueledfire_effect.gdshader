// fueledfire_effect.gdshader — fire on OIL TILES, driven by the tile's fuel.
// Procedural (no texture). Volumetric look: two layers of flames (a darker,
// wider one behind and the bright one in front) for depth, a smooth
// red > orange > yellow > white-hot gradient inside the flame, a dark inked
// rim for definition, and real light: the flames glow and light up the
// floor around them (premultiplied blending, so the glow adds on top of
// the tile instead of just painting over it).
// Still light: 3 noise lookups and 3 embers per pixel, no textures.
//
// Tiles are drawn with draw_texture_rect() inside TileSector._draw(), so a
// shader cannot be put on a single tile. Instead each sector draws the fire
// through a shared QuadMesh with this ShaderMaterial at the oil/obstacle
// layer (right after the oil sprite, BEFORE flags, the character, smoke and
// the HUD). The quad extends one tile UP, so flames overlap the tile above.
//
// IMPORTANT: CanvasItem.draw_mesh() uses the CanvasItem's material, NOT the
// Mesh's material (in Godot 4 the mesh material is ignored by draw_mesh).
// The TileSector owns this ShaderMaterial; its fragment() passes normal
// sprites/players through untouched and only runs the fire branch for the
// fire quads. The QuadMesh also carries the same material for reference.
//
//   var quad := QuadMesh.new()
//   quad.size = Vector2(TILE_SIZE * 1.5, TILE_SIZE * 2.0)
//   quad.material = <ShaderMaterial with this shader>
//   sector.material = <same ShaderMaterial>
//   # inside TileSector._draw(), at the oil layer:
//   # tile top-left = (draw_x - obj_offset.x, draw_y - obj_offset.y),
//   # size = obj_size (same numbers TileSector uses for its sprites).
//   # The quad is centered half a tile above the tile center:
//   var center := top_left + Vector2(obj_size, obj_size) * 0.5 + Vector2(0, -obj_size * 0.5)
//   var s := obj_size / TILE_SIZE
//   draw_mesh(quad, null,
//       Transform2D(0.0, Vector2(s, s), 0.0, center),
//       Color(fuel / 100.0, cell_seed, 0.0, 1.0))
//
// Per-tile data travels as the modulate COLOR of draw_mesh:
//   r = fuel 0..1 (tile fuel / 100)
//   g = seed 0..1 (fixed per cell, e.g. fposmod(cell.x * 0.137 + cell.y * 0.291, 1.0))
//   b = 0 marks a fire draw; every normal sprite/player draw uses blue 1
//   a = 1 (modulate alpha 0 would hide the mesh before the shader runs)
// It makes every tile's flames different and desyncs the flicker between tiles.
//
// The position of every pixel inside the tile comes from VERTEX (geometry),
// NOT from UV: QuadMesh has its UV flipped when drawn in 2D, which made the
// first version of this fire come out upside down.
//
// How fuel looks:
//   low fuel : a few short red/orange tongues and a faint glow on the tile
//   ~50%+    : taller, wider flames, the yellow core shows up
//   100%     : full flames over the tile, bright glow, embers flying up,
//              flame tops overlap the tile above
//   falling  : same visuals backwards, flames shrink and go red/dim
shader_type canvas_item;
render_mode blend_premul_alpha;

// Tile size in pixels, in the mesh space of the QuadMesh (quad.size = 1.5 x 2.0 of this).
uniform float tile_px = 90.0;
uniform vec3 fire_dark : source_color = vec3(0.78, 0.10, 0.03);
uniform vec3 fire_mid : source_color = vec3(1.0, 0.47, 0.06);
uniform vec3 fire_light : source_color = vec3(1.0, 0.86, 0.25);
uniform vec3 fire_core : source_color = vec3(1.0, 0.96, 0.78);
// Where the flames stand inside the tile (0 = top edge, 1 = bottom edge).
uniform float flame_base_y : hint_range(0.4, 1.0) = 0.75;
// Height (in tiles) and half width of the flames at 100% fuel.
uniform float flame_height : hint_range(0.3, 1.5) = 1.2;
uniform float flame_half_width : hint_range(0.1, 0.6) = 0.42;
uniform float flame_speed : hint_range(0.0, 6.0) = 2.6;
uniform float glow_strength : hint_range(0.0, 1.0) = 0.6;   // light on the tile floor
uniform float halo_strength : hint_range(0.0, 1.0) = 0.55; // soft glow around the flames
// -1 = use the per-tile fuel from modulate COLOR. 0..1 = force a fuel value (testing only).
uniform float fuel_test : hint_range(-1.0, 1.0) = -1.0;

varying float v_fuel;
varying float v_seed;
varying float v_is_fire;
varying vec2 v_tp;      // position in tile space: tile = [0,1]x[0,1], y grows DOWN

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

float hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// Flame color from the inside out: x = 0 (edge) .. 1 (hottest).
vec3 fire_ramp(float x) {
	vec3 c = mix(fire_dark, fire_mid, smoothstep(0.0, 0.45, x));
	c = mix(c, fire_light, smoothstep(0.35, 0.8, x));
	return mix(c, fire_core, smoothstep(0.8, 1.0, x));
}

void vertex() {
	v_is_fire = step(COLOR.b, 0.5);
	v_fuel = COLOR.r;
	v_seed = COLOR.g;
	// The quad is centered on its origin and the tile is its lower half
	// (the tile center is half a tile BELOW the quad center).
	v_tp = vec2(VERTEX.x / tile_px + 0.5, VERTEX.y / tile_px);
}

void fragment() {
	// Normal TileSector sprites/player come through with blue = 1.
	// In canvas_item fragment(), COLOR already holds texture * modulate.
	if (v_is_fire < 0.5) {
		// This shader uses premultiplied blending, so premultiply the
		// regular sprite output to keep the default alpha look.
		COLOR = vec4(COLOR.rgb * COLOR.a, COLOR.a);
	} else {
		float f = clamp(fuel_test >= 0.0 ? fuel_test : v_fuel, 0.0, 1.0);
		vec4 col = vec4(0.0);     // premultiplied: rgb is already multiplied by a

		if (f > 0.003) {
			float t = TIME;
			vec2 tp = v_tp;
			float seed = v_seed;
			float phase = seed * 6.2832;
			float fade = smoothstep(0.0, 0.12, f);          // soft start at fuel ~0
			float g = pow(f, 0.7);                          // flame growth
			float hgt = mix(0.32, flame_height, g);
			float hw = mix(0.2, flame_half_width, g);
			float gain = mix(1.2, 1.5, f);                  // less fuel = weaker field
			float sway = sin(t * 3.0 + tp.y * 5.0 + phase) * 0.3;

			// ---- Light on the tile floor (added on top, not painted) ----
			vec2 gq = (tp - vec2(0.5, 0.62)) * vec2(1.5, 1.8);
			float fl = clamp(1.0 - dot(gq, gq), 0.0, 1.0);
			fl = fl * fl * f * glow_strength * (0.85 + 0.15 * sin(t * 8.0 + phase));
			vec3 light = fire_mid * (fl * 0.45);

			// ---- Back layer: wider, darker, slower (gives depth) ----
			float yb = (flame_base_y - tp.y) / (hgt * 1.05);
			float xb = (tp.x - 0.5) / (hw * 1.15);
			float shape_b = clamp(1.0 - yb, 0.0, 1.0) * clamp(1.0 - xb * xb, 0.0, 1.0)
					* smoothstep(-0.08, 0.14, yb);
			float nb = vnoise(vec2(tp.x * 7.0 + seed * 17.0 + 31.0 + sway, tp.y * 2.6 + t * flame_speed * 0.7));
			float lb = shape_b * gain * 0.92 - nb * 0.95;
			float ab = smoothstep(0.12, 0.24, lb) * 0.75 * fade;
			vec3 cb = mix(fire_dark * 0.8, fire_mid, clamp(lb * 1.2, 0.0, 1.0));
			vec3 pm = cb * ab;
			float a = ab;

			// ---- Front layer: tongue field eaten away by rising noise ----
			float yr = (flame_base_y - tp.y) / hgt;         // 0 at the base, 1 at the top
			float xr = (tp.x - 0.5) / hw;                   // -1 .. 1 across the flame
			float shape = clamp(1.0 - yr, 0.0, 1.0) * clamp(1.0 - xr * xr, 0.0, 1.0);
			shape *= smoothstep(-0.08, 0.14, yr);           // soft cut at the base
			vec2 np = vec2(tp.x * 9.0 + seed * 17.0 + sway, tp.y * 3.2 + t * flame_speed);
			float n = 0.65 * vnoise(np) + 0.35 * vnoise(np * 2.3 + vec2(3.7, 0.0));
			float lf = shape * gain - n * 0.95;
			float af = smoothstep(0.07, 0.13, lf) * fade;
			// Smooth gradient inside, dark inked rim on the silhouette.
			vec3 cf = fire_ramp(clamp(lf / 0.95, 0.0, 1.0));
			cf = mix(cf, fire_dark * 0.55, (1.0 - smoothstep(0.10, 0.24, lf)) * 0.7);
			cf *= mix(0.75, 1.0, smoothstep(0.0, 0.4, f));  // dying fire is darker
			pm = cf * af + pm * (1.0 - af);
			a = af + a * (1.0 - af);

			// ---- Glow around the flames (only near the flame body) ----
			float gate = smoothstep(0.02, 0.25, shape);
			float wisp = smoothstep(-0.2, 0.07, lf) * (1.0 - af) * 0.35 * fade * gate;
			float halo = smoothstep(-0.4, 0.1, lf) * (1.0 - af) * f * halo_strength * 0.35 * fade * gate;
			light += fire_mid * (wisp * 0.9 + halo);

			// ---- Embers: 3 little diamonds that rise and shrink (fuel > 40%) ----
			float aa = fwidth(tp.y);
			float em = 0.0;
			for (int i = 0; i < 3; i++) {
				float fi = float(i);
				float h1 = hash11(fi * 3.17 + 11.0 + seed * 5.0);
				float h2 = hash11(fi * 5.91 + 12.0 + seed * 7.0);
				float life = fract(t * (0.5 + 0.5 * h1) + h2);
				vec2 pos = vec2(0.5 + (h1 - 0.5) * hw * 1.6 + sin(t * 3.0 + h2 * 6.2832) * 0.05,
						flame_base_y - 0.1 - life * (hgt + 0.3));
				float sz = 0.035 * (0.6 + 0.8 * h2) * smoothstep(0.0, 0.1, life) * (1.0 - life);
				vec2 dv = tp - pos;
				em = max(em, 1.0 - smoothstep(sz - aa, sz, abs(dv.x) + abs(dv.y)));
			}
			em *= smoothstep(0.4, 0.6, f);
			pm = mix(fire_light, fire_dark, 0.3) * em + pm * (1.0 - em);
			a = em + a * (1.0 - em);

			col = vec4(pm + light, a);
		}

		COLOR = col;
		if (max(col.a, max(col.r, max(col.g, col.b))) < 0.004) {
			discard;
		}
	}
}
