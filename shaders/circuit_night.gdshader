shader_type canvas_item;

// Endless night: deep-blue filter over the game view. It gets dark
// enough to feel like night while keeping the board readable.
// Lives on a CanvasLayer below the HUD, so the UI keeps its own colors.

uniform float intensity : hint_range(0.0, 1.0) = 0.65;
uniform vec3 night_tint : source_color = vec3(0.38, 0.48, 0.85);
uniform float brightness : hint_range(0.0, 1.0) = 0.7;
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.5;

uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;

void fragment() {
	vec4 base = texture(screen_texture, SCREEN_UV);

	// Pull the reds and greens down harder than the blues so the scene
	// turns cold, then dim the whole thing.
	vec3 night = mix(base.rgb, base.rgb * night_tint, intensity);
	night *= brightness;

	// Stronger vignette than the sunset: the edges fade into the dark.
	float distance_to_center = distance(SCREEN_UV, vec2(0.5));
	float edge = smoothstep(0.3, 0.9, distance_to_center);
	night *= 1.0 - edge * vignette_strength;

	COLOR = vec4(night, base.a);
}
