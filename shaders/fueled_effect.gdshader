// fueled_effect.gdshader — fueled status effect (soaked in oil), on the
// CHARACTER SPRITE only.
// Goes in the material of the character Sprite2D (not a fullscreen rect).
// Progressive like frozen: the higher fueled_amount, the more oil covers
// the character (blotches that merge into a full coat), the more opaque
// and glossy the coat is, and the more thick oil drops hang and fall.
// At low % only a few translucent oily patches are visible.
//
// Hook up:  mat.set_shader_parameter("fueled_amount", fueled_percent / 100.0)
// (0.0 = no effect, 1.0 = 100% fueled). When the effect ends, remove the
// material from the sprite (sprite.material = null): the padded quad below
// costs a bit of fill rate while it is assigned.
//
// Look: near-black oil with hard-edged (cartoony) glossy highlights that
// crawl down slowly, a faint purple/green rainbow sheen like a real oil
// slick, slow vertical flow streaks and heavy teardrops that swell on the
// body, hang for a moment and then fall.
//
// Needs a Sprite2D that shows the WHOLE texture (no hframes/vframes/region).
// `padding` grows the sprite quad so the drops can fall outside the body
// without being clipped. The sprite's modulate (damage flash) is respected.
shader_type canvas_item;

uniform float fueled_amount : hint_range(0.0, 1.0) = 0.0;
uniform float padding : hint_range(0.0, 0.8) = 0.35;
uniform vec3 oil_dark : source_color = vec3(0.03, 0.025, 0.045);
uniform vec3 oil_mid : source_color = vec3(0.15, 0.12, 0.20);
uniform vec3 oil_light : source_color = vec3(0.50, 0.42, 0.68);
uniform float iridescence : hint_range(0.0, 1.0) = 0.25;
uniform float flow_speed : hint_range(0.0, 0.5) = 0.08;
uniform float drip_speed : hint_range(0.0, 1.0) = 0.22;
uniform float drop_size : hint_range(0.0, 0.15) = 0.024;

const int DROP_COUNT = 8;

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

// Teardrop SDF: round body at the origin with a tail pointing UP (y is down).
float teardrop(vec2 p, float r, float stretch) {
	float dc = length(p) - r;
	float t = clamp(-p.y / max(r * stretch, 0.0001), 0.0, 1.0);
	float dt = max(abs(p.x) - r * (1.0 - t), max(p.y, -p.y - r * stretch));
	return min(dc, dt);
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
	vec4 base = texture(TEXTURE, uv) * v_modulate;
	base.a *= in_bounds(uv);

	vec3 rgb = base.rgb;
	float a = base.a;
	float out_a = a;
	float f = fueled_amount;

	if (f > 0.001) {
		// ---- Silhouette edge (4 taps): glossy inner rim + dark outline ----
		vec2 o = TEXTURE_PIXEL_SIZE * (1.0 + 1.5 * f);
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

		// ---- Coverage: blotches that merge into a full coat as f rises ----
		// The noise crawls down very slowly (thick, viscous oil).
		float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
		float nc = 0.6 * vnoise(vec2(uv.x * 5.0, uv.y * 4.0 - TIME * flow_speed))
				+ 0.4 * vnoise(vec2(uv.x * 11.0 + 5.0, uv.y * 8.0 - TIME * flow_speed * 1.5));
		float lvl = f * 1.25 + 0.1 * smoothstep(0.0, 0.2, f);
		float coverage = smoothstep(nc, nc + 0.04, lvl);
		// Less % = more translucent coat.
		float coat = coverage * mix(0.45, 0.95, f);

		// ---- Oil color: dark base keeping a hint of the original shading ----
		vec3 oil = mix(oil_dark, oil_mid, luma * 0.7);
		// Slow vertical flow streaks.
		float st = vnoise(vec2(uv.x * 16.0, uv.y * 1.5 - TIME * flow_speed * 0.8) + 40.0);
		oil = mix(oil, oil_mid * 1.5, smoothstep(0.62, 0.66, st) * 0.6);
		// Hard-edged gloss highlights with a faint rainbow slick inside.
		float gn = vnoise(vec2(uv.x * 4.5, uv.y * 6.0 - TIME * flow_speed * 1.2) + 20.0);
		float gloss = smoothstep(0.68, 0.71, gn);
		vec3 irid = 0.5 + 0.5 * cos(6.2832 * (gn * 1.5 + vec3(0.0, 0.33, 0.67)));
		oil = mix(oil, mix(oil_light, irid, iridescence), gloss * 0.7);

		rgb = mix(rgb, oil, coat);
		rgb = mix(rgb, oil_light, inner_rim * coat * 0.6);

		// ---- Dark outline: the coat adds thickness (only at high %) ----
		float ol = outer_rim * smoothstep(0.2, 0.6, f);
		rgb = mix(oil_dark, rgb, a);           // outside the body = outline color
		out_a = max(a, ol * v_modulate.a);

		// ---- Thick drops: swell on the body, hang, then fall slowly ----
		float aspect = TEXTURE_PIXEL_SIZE.y / TEXTURE_PIXEL_SIZE.x;
		float aa = fwidth(uv.y);
		vec3 drop_col = oil_dark;
		float drop_a = 0.0;
		for (int i = 0; i < DROP_COUNT; i++) {
			float fi = float(i);
			// One more drop for every 1/8 of fueled %.
			if (f * float(DROP_COUNT) > fi) {
				float h1 = hash11(fi * 3.17 + 21.0);
				float h2 = hash11(fi * 5.91 + 22.0);
				float t = TIME * drip_speed * (0.7 + 0.6 * h1) + h2;
				float life = fract(t);
				// New random spot every cycle, so drops do not repeat.
				float cyc = floor(t);
				float hx = hash21(vec2(fi * 1.37 + 3.1, cyc * 0.73 + 1.7));
				float hy = hash21(vec2(fi * 2.11 + 9.3, cyc * 1.19 + 4.2));
				vec2 hang = vec2(mix(0.22, 0.78, hx), mix(0.55, 0.9, hy));
				// A drop only forms where there is body under it.
				float on_body = step(0.5, texture(TEXTURE, hang).a * in_bounds(hang));
				// Hangs and swells first, then falls with gravity (slow start).
				float fall = smoothstep(0.4, 1.0, life);
				fall *= fall;
				vec2 pos = hang + vec2(0.0, fall * 0.45);
				float r = drop_size * (0.7 + 0.6 * h2) * (0.5 + 0.5 * f)
						* smoothstep(0.0, 0.35, life) * (1.0 - smoothstep(0.92, 1.0, life));
				// Long neck while it hangs from the body, shorter once it falls.
				float stretch = mix(3.0, 1.6, smoothstep(0.35, 0.55, life));
				vec2 dv = uv - pos;
				dv.x *= aspect;
				float d = teardrop(dv, r, stretch);
				float m = (1.0 - smoothstep(-aa, aa, d)) * on_body;
				// Cartoony shading: dark core, lighter rim, white glint.
				vec3 c = mix(oil_dark, oil_light * 0.8, smoothstep(-0.35 * r, 0.0, d));
				float glint = 1.0 - smoothstep(0.0, aa * 2.0, length(dv - vec2(-0.35, -0.3) * r) - 0.22 * r);
				c = mix(c, vec3(0.92, 0.88, 1.0), glint * 0.9);
				drop_col = mix(drop_col, c, m);
				drop_a = max(drop_a, m);
			}
		}
		float da = drop_a * mix(0.55, 1.0, f) * v_modulate.a;
		rgb = mix(rgb, drop_col, da);
		out_a = max(out_a, da);
	}

	COLOR = vec4(rgb, out_a);
}
