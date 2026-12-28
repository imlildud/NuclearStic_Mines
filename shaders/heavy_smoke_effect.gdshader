// heavy_smoke_effect.gdshader — heavy black smoke covering the WHOLE screen,
// on top of the HUD too.
//
// Setup: a ColorRect with anchors preset FULL_RECT and mouse_filter = IGNORE,
// inside a CanvasLayer ABOVE the HUD (HUD is layer 10, so use e.g. layer 20).
// Assign this shader in its material and put heavy_smoke.png in the
// `smoke_texture` uniform of the material.
//
// Hook up:  mat.set_shader_parameter("smoke_amount", amount)
//   0.0 = clear screen, 1.0 = fully covered by black smoke.
// Tween it up for the smoke bomb / gas hit and tween it back down to clear it:
// the smoke grows in billowing patches and dissolves the same way.
// When it reaches 0.0, hide the ColorRect (visible = false) so it costs nothing.
//
// Look: two layers of the smoke texture (mirrored, so no seams) drifting
// slowly in different directions and breathing, plus soft noise that makes
// the edge of the smoke ragged and adds dark-gray wisps while it is covering.
shader_type canvas_item;

uniform sampler2D smoke_texture : filter_linear;
uniform float smoke_amount : hint_range(0.0, 1.0) = 0.0;
uniform float max_opacity : hint_range(0.0, 1.0) = 1.0;
uniform vec3 smoke_color : source_color = vec3(0.02, 0.02, 0.025);
uniform vec3 wisp_color : source_color = vec3(0.17, 0.16, 0.18);
uniform float drift_speed : hint_range(0.0, 0.5) = 0.04;
uniform float edge_softness : hint_range(0.02, 0.4) = 0.12;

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

// Mirrors uv so the texture can drift forever with no seams (the texture is
// not tileable). It also keeps uv inside the 8%..92% area of the texture:
// the outer 6% of the PNG fades to transparent and would show as thin
// light lines where the mirror folds.
vec2 mirror(vec2 p) {
	return 0.08 + 0.84 * (1.0 - abs(1.0 - mod(p, 2.0)));
}

void fragment() {
	// No 'return' inside fragment(): Godot does not allow it.
	vec4 col = vec4(0.0);
	float s = smoke_amount;

	if (s > 0.001) {
		vec2 uv = UV;
		float t = TIME;

		// Fluid wobble shared by both layers.
		vec2 w = vec2(sin(uv.y * 3.0 + t * 0.4), cos(uv.x * 3.0 + t * 0.35)) * 0.025;

		// Layer A: slow, breathing. Zoomed out (x2.2) so several puffs of the
		// texture fit on the screen.
		vec2 pa = (uv - 0.5) * 2.2 * (1.0 + 0.05 * sin(t * 0.5)) + 0.5 + w
				+ vec2(t * drift_speed, t * drift_speed * 0.6);
		// Layer B: rotated 90 degrees, even bigger, drifting the other way.
		vec2 q = (uv - 0.5) * 3.0;
		vec2 pb = vec2(-q.y, q.x) + 0.5 - w * 1.5
				- vec2(t * drift_speed * 0.7, -t * drift_speed * 0.5);
		float da = texture(smoke_texture, mirror(pa)).a;
		float db = texture(smoke_texture, mirror(pb)).a;
		// The PNG is almost opaque everywhere, so its painterly density
		// variation (about 0.8..1.0) is stretched to 0..1 to be useful.
		float dens = clamp((0.65 * da + 0.35 * db - 0.78) / 0.2, 0.0, 1.0);

		// Billowing noise (two octaves, drifting) breaks the flat plateau of
		// the texture so the smoke grows and dissolves in patches.
		vec2 np = uv * vec2(4.0, 2.4) + vec2(t * 0.05, -t * 0.03);
		float wn = 0.6 * vnoise(np) + 0.4 * vnoise(np * 2.3 + vec2(7.1, 3.3));
		float wc = clamp((wn - 0.5) * 1.8 + 0.5, 0.0, 1.0);
		float h = dens * 0.55 + wc * 0.45;

		// The smoke_amount slider sweeps a threshold through that height field.
		float thr = mix(1.0, 0.45, s);
		float alpha = smoothstep(thr, thr + edge_softness, h);
		// Guarantee a fully black screen at the top of the range.
		alpha = max(alpha, smoothstep(0.75, 0.95, s));

		// Near-black smoke with slightly lighter swirling wisps.
		float wisp = smoothstep(0.5, 0.95, wn) * (1.0 - da * 0.6);
		vec3 rgb = mix(smoke_color, wisp_color, wisp * 0.7);

		col = vec4(rgb, alpha * max_opacity);
	}

	COLOR = col;
}
