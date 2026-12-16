shader_type canvas_item;

// Circuit 2: warm orange / sunset filter over the game view.
// Lives on a CanvasLayer below the HUD, so the UI keeps its own colors.

uniform float intensity : hint_range(0.0, 1.0) = 0.55;
uniform vec3 sunset_tint : source_color = vec3(1.0, 0.72, 0.38);
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.35;

uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;

void fragment() {
	vec4 base = texture(screen_texture, SCREEN_UV);

	// Warm the scene without crushing the darks: the tint is mixed in,
	// not multiplied, so the board stays readable.
	vec3 warm = mix(base.rgb, base.rgb * sunset_tint, intensity);

	// Soft sunset vignette around the edges of the play area.
	float distance_to_center = distance(SCREEN_UV, vec2(0.5));
	float edge = smoothstep(0.35, 0.85, distance_to_center);
	warm *= 1.0 - edge * vignette_strength;

	COLOR = vec4(warm, base.a);
}
