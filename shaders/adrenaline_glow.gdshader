shader_type canvas_item;

// adrenaline_glow.gdshader — Power keychain fullscreen filter.
// Makes the gameplay view brighter and glowy while the adrenaline buff
// is active: a cheap 8-tap ring bloom on the bright pixels, a lift in
// brightness/saturation and a subtle heartbeat pulse.
// Sits below the HUD so the board glows but the UI stays crisp.

uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform float bloom_radius : hint_range(0.0, 16.0) = 5.0;
uniform float bloom_threshold : hint_range(0.0, 1.0) = 0.45;
uniform float bloom_strength : hint_range(0.0, 3.0) = 1.4;
uniform float brightness_boost : hint_range(0.0, 1.0) = 0.18;
uniform float saturation_boost : hint_range(0.0, 1.0) = 0.22;
uniform float pulse_speed : hint_range(0.0, 10.0) = 4.2;
uniform float pulse_amount : hint_range(0.0, 1.0) = 0.15;
uniform vec3 glow_tint : source_color = vec3(1.0, 0.88, 0.55);

void fragment() {
	vec4 base = texture(screen_texture, SCREEN_UV);
	vec2 px = SCREEN_PIXEL_SIZE * bloom_radius;
	vec3 threshold = vec3(bloom_threshold);

	// Ring of 8 neighbours: only pixels above the threshold feed the
	// bloom, so dark outlines stay crisp while lights halo outward.
	vec3 glow = max(texture(screen_texture, SCREEN_UV + vec2(px.x, 0.0)).rgb - threshold, vec3(0.0));
	glow += max(texture(screen_texture, SCREEN_UV - vec2(px.x, 0.0)).rgb - threshold, vec3(0.0));
	glow += max(texture(screen_texture, SCREEN_UV + vec2(0.0, px.y)).rgb - threshold, vec3(0.0));
	glow += max(texture(screen_texture, SCREEN_UV - vec2(0.0, px.y)).rgb - threshold, vec3(0.0));
	glow += max(texture(screen_texture, SCREEN_UV + px).rgb - threshold, vec3(0.0));
	glow += max(texture(screen_texture, SCREEN_UV - px).rgb - threshold, vec3(0.0));
	glow += max(texture(screen_texture, SCREEN_UV + vec2(px.x, -px.y)).rgb - threshold, vec3(0.0));
	glow += max(texture(screen_texture, SCREEN_UV + vec2(-px.x, px.y)).rgb - threshold, vec3(0.0));
	glow /= 8.0;

	// Adrenaline rush: a gentle pulse on top of the steady boost.
	float pulse = 1.0 + pulse_amount * sin(TIME * pulse_speed);
	float k = intensity * pulse;

	vec3 col = base.rgb;
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(vec3(lum), col, 1.0 + saturation_boost * k);
	col *= 1.0 + brightness_boost * k;
	col += glow * glow_tint * bloom_strength * k;
	col += glow_tint * (0.035 * k);

	COLOR = vec4(col, base.a);
}
