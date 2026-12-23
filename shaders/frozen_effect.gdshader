// frozen_effect.gdshader — frozen status effect, on the CHARACTER SPRITE only.
// Goes in the material of the character Sprite2D (not a fullscreen rect).
// Progressive: the higher frozen_amount, the bluer the character, the more
// ice covers the body (it climbs from the feet up), the colder the rim and
// the more cold particles fall around it.
//
// Hook up:  mat.set_shader_parameter("frozen_amount", frozen_percent / 100.0)
// (0.0 = no effect, 1.0 = 100% frozen). When the effect ends, remove the
// material from the sprite (sprite.material = null): the padded quad below
// costs a bit of fill rate while it is assigned.
//
// Needs a Sprite2D that shows the WHOLE texture (no hframes/vframes/region).
// `padding` grows the sprite quad so the outline and the falling particles
// can be drawn outside the body without being clipped.
// The sprite's modulate (damage flash) is respected.
shader_type canvas_item;

uniform float frozen_amount : hint_range(0.0, 1.0) = 0.0;
uniform float padding : hint_range(0.0, 0.8) = 0.35;
uniform vec3 ice_dark : source_color = vec3(0.10, 0.25, 0.58);
uniform vec3 ice_mid : source_color = vec3(0.35, 0.70, 0.98);
uniform vec3 ice_light : source_color = vec3(0.88, 0.97, 1.0);
uniform float shiver_px : hint_range(0.0, 4.0) = 1.5;
uniform float particle_speed : hint_range(0.0, 3.0) = 0.6;
uniform float particle_size : hint_range(0.0, 0.2) = 0.05;
uniform float facet_scale : hint_range(2.0, 16.0) = 6.0;

const int PARTICLE_COUNT = 8;

varying vec4 v_modulate;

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

// 1 inside the real texture, 0 in the padded area outside it.
float in_bounds(vec2 uv) {
	vec2 b = step(vec2(0.0), uv) * step(uv, vec2(1.0));
	return b.x * b.y;
}

void vertex() {
	v_modulate = COLOR;
	// Grow the quad by `padding` on every side; UV now goes from -padding
	// to 1 + padding, the real texture stays at 0..1.
	vec2 size = 1.0 / TEXTURE_PIXEL_SIZE;
	VERTEX += (UV - 0.5) * 2.0 * padding * size;
	UV = (UV - 0.5) * (1.0 + 2.0 * padding) + 0.5;
	// Shiver: small stepped jitter (cartoony), only at high frozen %.
	float amp = shiver_px * smoothstep(0.25, 1.0, frozen_amount);
	VERTEX.x += (hash11(floor(TIME * 22.0)) - 0.5) * 2.0 * amp;
}

void fragment() {
	vec2 uv = UV;
	vec2 inb = step(vec2(0.0), uv) * step(uv, vec2(1.0));
	vec4 base = texture(TEXTURE, uv) * v_modulate;
	base.a *= inb.x * inb.y;

	vec3 rgb = base.rgb;
	float a = base.a;
	float out_a = a;
	float f = frozen_amount;

	if (f > 0.001) {
		// ---- Silhouette edge (4 taps): inner rim + outer outline ----
		vec2 o = TEXTURE_PIXEL_SIZE * (1.0 + 2.0 * f);
		vec2 p_r = uv + vec2(o.x, 0.0);
		vec2 p_l = uv - vec2(o.x, 0.0);
		vec2 p_d = uv + vec2(0.0, o.y);
		vec2 p_u = uv - vec2(0.0, o.y);
		float a_r = texture(TEXTURE, p_r).a * in_bounds(p_r);
		float a_l = texture(TEXTURE, p_l).a * in_bounds(p_l);
		float a_d = texture(TEXTURE, p_d).a * in_bounds(p_d);
		float a_u = texture(TEXTURE, p_u).a * in_bounds(p_u);
		float inner_rim = a * (1.0 - min(min(a_r, a_l), min(a_d, a_u)));
		float outer_rim = (1.0 - a) * max(max(a_r, a_l), max(a_d, a_u));

		// ---- Blue cel-shaded body: 3 bands (dark / mid / light) ----
		rgb *= mix(vec3(1.0), vec3(0.75, 0.90, 1.20), smoothstep(0.0, 0.4, f));
		float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
		float q = clamp(floor(luma * 3.0), 0.0, 2.0);
		vec3 cel = mix(mix(ice_dark, ice_mid, step(0.5, q)), ice_light, step(1.5, q));
		rgb = mix(rgb, cel, f * 0.8);

		// ---- Ice shards climbing from the feet (triangle lattice) ----
		float edge_y = 1.0 - f * 1.15;
		float zz = (abs(fract(uv.x * 7.0) - 0.5) * 2.0 - 0.5) * 0.05; // jagged top line
		float cover = smoothstep(-0.015, 0.015, uv.y - (edge_y + zz)) * smoothstep(0.0, 0.08, f);
		vec2 g = uv * facet_scale;
		g.x += g.y * 0.5;
		vec2 fr = fract(g);
		float tri = step(1.0, fr.x + fr.y);
		float h = hash21(floor(g) + tri * 17.0);
		float d = min(min(fr.x, fr.y), abs(fr.x + fr.y - 1.0) * 0.7071);
		float line = 1.0 - smoothstep(0.0, 0.07, d);
		vec3 shard = mix(ice_mid, ice_light, step(0.5, h));
		shard = mix(shard, ice_dark, step(0.82, h) * 0.5);
		shard = mix(shard, vec3(1.0), line * 0.85);
		rgb = mix(rgb, shard, cover * 0.62);

		// ---- Frost rim on the inside of the silhouette ----
		rgb = mix(rgb, ice_light, inner_rim * smoothstep(0.0, 0.2, f) * 0.9);

		// ---- Twinkling 4-point sparkles on the body ----
		vec2 sc = uv * 7.0;
		vec2 cell = floor(sc);
		float hs = hash21(cell);
		vec2 sp = fract(sc) - 0.5 - (vec2(hash21(cell + 3.1), hash21(cell + 7.7)) - 0.5) * 0.5;
		float tw = max(0.0, sin(TIME * 3.0 + hs * 40.0));
		float sr = 0.16 * tw;
		float star = step(sqrt(abs(sp.x)) + sqrt(abs(sp.y)), sqrt(sr));
		star *= step(hs, f * 0.7) * step(0.5, a);
		rgb = mix(rgb, vec3(1.0), star);

		// ---- Cold particles: ice diamonds that fall and shrink ----
		float aspect = TEXTURE_PIXEL_SIZE.y / TEXTURE_PIXEL_SIZE.x;
		float aa = fwidth(uv.y);
		float pm = 0.0;
		float pc = 0.0;
		for (int i = 0; i < PARTICLE_COUNT; i++) {
			float fi = float(i);
			// One more particle for every 1/8 of frozen %.
			if (f * float(PARTICLE_COUNT) > fi) {
				float h1 = hash11(fi * 3.17 + 1.0);
				float h2 = hash11(fi * 5.91 + 2.0);
				float h3 = hash11(fi * 7.43 + 3.0);
				float life = fract(TIME * particle_speed * (0.6 + 0.8 * h1) + h2);
				vec2 pos = vec2(mix(-0.05, 1.05, h3) + sin(TIME * 2.0 + h2 * 6.2832) * 0.04,
						mix(0.15, 1.2, life));
				float sz = particle_size * (0.6 + 0.8 * h1) * smoothstep(0.0, 0.12, life) * (1.0 - life);
				vec2 dv = uv - pos;
				dv.x *= aspect;
				float dd = abs(dv.x) + abs(dv.y);
				pm = max(pm, 1.0 - smoothstep(sz - aa, sz, dd));
				pc = max(pc, 1.0 - smoothstep(sz * 0.5 - aa, sz * 0.5, dd));
			}
		}

		// ---- Compose: outline, then particles on top ----
		float ol = outer_rim * smoothstep(0.0, 0.15, f);
		rgb = mix(ice_light, rgb, a);          // outside the body = outline color
		out_a = max(a, ol * v_modulate.a);
		vec3 pcol = mix(mix(ice_mid, ice_light, 0.5), vec3(1.0), pc);
		float pa = pm * v_modulate.a;
		rgb = mix(rgb, pcol, pa);
		out_a = max(out_a, pa);
	}

	COLOR = vec4(rgb, out_a);
}
