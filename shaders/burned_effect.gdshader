// burned_effect.gdshader — burned status effect, on the CHARACTER SPRITE only.
// Goes in the material of the character Sprite2D (not a fullscreen rect).
// Burned has NO progression: it is just on or off. burned_amount is only a
// fade so the effect can ease in/out (tween 0 -> 1 when it starts and
// 1 -> 0 when it ends, or just set 1.0 / 0.0 for a hard switch).
//
// Hook up:  mat.set_shader_parameter("burned_amount", 1.0)
// When the effect ends, remove the material from the sprite
// (sprite.material = null): the padded quad below costs a bit of fill rate
// while it is assigned.
//
// Look: warm orange body with glowing rim, cel-shaded (3 tone) flames that
// lick up around the character, flame tongues on the body and embers that
// rise and shrink.
//
// Needs a Sprite2D that shows the WHOLE texture (no hframes/vframes/region).
// `padding` grows the sprite quad so flames and embers can be drawn outside
// the body without being clipped. The sprite's modulate (damage flash) is
// respected.
shader_type canvas_item;

uniform float burned_amount : hint_range(0.0, 1.0) = 0.0;
uniform float padding : hint_range(0.0, 0.8) = 0.4;
uniform vec3 fire_dark : source_color = vec3(0.78, 0.10, 0.03);
uniform vec3 fire_mid : source_color = vec3(1.0, 0.47, 0.06);
uniform vec3 fire_light : source_color = vec3(1.0, 0.86, 0.25);
uniform float flame_height : hint_range(0.0, 0.5) = 0.22;
uniform float flame_speed : hint_range(0.0, 6.0) = 2.2;
uniform float ember_speed : hint_range(0.0, 3.0) = 0.8;
uniform float ember_size : hint_range(0.0, 0.2) = 0.04;

const int EMBER_COUNT = 6;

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
}

void fragment() {
	vec2 uv = UV;
	vec2 inb = step(vec2(0.0), uv) * step(uv, vec2(1.0));
	vec4 base = texture(TEXTURE, uv) * v_modulate;
	base.a *= inb.x * inb.y;

	vec3 rgb = base.rgb;
	float a = base.a;
	float out_a = a;
	float b = burned_amount;

	if (b > 0.001) {
		// ---- Silhouette edge (4 taps) for the hot rim ----
		vec2 o = TEXTURE_PIXEL_SIZE * 2.5;
		vec2 p_r = uv + vec2(o.x, 0.0);
		vec2 p_l = uv - vec2(o.x, 0.0);
		vec2 p_d = uv + vec2(0.0, o.y);
		vec2 p_u = uv - vec2(0.0, o.y);
		float a_r = texture(TEXTURE, p_r).a * in_bounds(p_r);
		float a_l = texture(TEXTURE, p_l).a * in_bounds(p_l);
		float a_d = texture(TEXTURE, p_d).a * in_bounds(p_d);
		float a_u = texture(TEXTURE, p_u).a * in_bounds(p_u);
		float inner_rim = a * (1.0 - min(min(a_r, a_l), min(a_d, a_u)));

		// ---- Warm body + pulsing glow on the rim ----
		rgb *= mix(vec3(1.0), vec3(1.25, 0.82, 0.55), b * 0.8);
		float pulse = 0.55 + 0.45 * sin(TIME * 9.0);
		rgb += fire_mid * inner_rim * pulse * 0.8 * b;

		// ---- Flame tongues licking over the body (translucent) ----
		float nb = vnoise(vec2(uv.x * 6.0, uv.y * 4.5 + TIME * flame_speed * 0.8));
		float t1 = smoothstep(0.64, 0.67, nb);
		float t2 = smoothstep(0.77, 0.80, nb);
		vec3 tcol = mix(fire_dark, fire_mid, t2);
		rgb = mix(rgb, tcol, t1 * 0.4 * a * b);

		// ---- Flames around the body: silhouette extended upwards ----
		// Taps look below/diagonal: if the body is there, this pixel is
		// above/next to it, so a flame can stand on it.
		float ext = 0.0;
		for (int i = 1; i <= 4; i++) {
			float t = float(i) / 4.0;
			vec2 p = uv + vec2(0.0, flame_height * t);
			ext = max(ext, texture(TEXTURE, p).a * in_bounds(p) * (1.0 - t * 0.75));
		}
		float hx = flame_height * 0.25;
		float hy = flame_height * 0.5;
		vec2 ph1 = uv + vec2(hx, hy);
		vec2 ph2 = uv + vec2(-hx, hy);
		ext = max(ext, max(texture(TEXTURE, ph1).a * in_bounds(ph1), texture(TEXTURE, ph2).a * in_bounds(ph2)) * 0.45);
		ext *= b;

		// Two octaves of noise scrolling upwards, with a slight sway.
		vec2 np = vec2(uv.x * 10.0 + sin(TIME * 3.0 + uv.y * 6.0) * 0.3, uv.y * 4.0 + TIME * flame_speed);
		float n = 0.65 * vnoise(np) + 0.35 * vnoise(np * 2.3 + vec2(3.7, 0.0));
		float level = ext * 1.25 - n * 0.9;
		// Hard 3-tone bands (cartoony): red, orange, yellow core.
		float f1 = smoothstep(0.14, 0.17, level);
		float f2 = smoothstep(0.38, 0.41, level);
		float f3 = smoothstep(0.60, 0.63, level);
		vec3 fcol = mix(mix(fire_dark, fire_mid, f2), fire_light, f3);
		float fa = f1 * (1.0 - a);

		rgb = mix(fcol, rgb, a);               // outside the body = flame color
		out_a = max(a, fa * v_modulate.a);

		// ---- Embers: little diamonds that rise, cool down and shrink ----
		float aspect = TEXTURE_PIXEL_SIZE.y / TEXTURE_PIXEL_SIZE.x;
		float aa = fwidth(uv.y);
		float em = 0.0;
		vec3 ecol = fire_light;
		for (int i = 0; i < EMBER_COUNT; i++) {
			float fi = float(i);
			float h1 = hash11(fi * 3.17 + 11.0);
			float h2 = hash11(fi * 5.91 + 12.0);
			float h3 = hash11(fi * 7.43 + 13.0);
			float life = fract(TIME * ember_speed * (0.6 + 0.8 * h1) + h2);
			vec2 pos = vec2(mix(0.1, 0.9, h3) + sin(TIME * 3.0 + h2 * 6.2832) * 0.05,
					mix(0.8, -0.25, life));
			float sz = ember_size * (0.6 + 0.8 * h1) * smoothstep(0.0, 0.1, life) * (1.0 - life);
			vec2 dv = uv - pos;
			dv.x *= aspect;
			float m = 1.0 - smoothstep(sz - aa, sz, abs(dv.x) + abs(dv.y));
			// Hot (yellow) at the start, red by the end of its life.
			ecol = mix(ecol, mix(fire_light, fire_dark, life), step(em, m) * step(0.001, m));
			em = max(em, m);
		}
		float ea = em * b * v_modulate.a;
		rgb = mix(rgb, ecol, ea);
		out_a = max(out_a, ea);
	}

	COLOR = vec4(rgb, out_a);
}
