shader_type canvas_item;

// Slight screen blur used behind the zone welcome banner. Reads the
// already-rendered frame (a BackBufferCopy in the scene keeps it fresh),
// so the game board and HUD under the banner appear softly out of focus.

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform float blur_radius : hint_range(0.0, 8.0) = 2.5;
uniform float darkness : hint_range(0.0, 1.0) = 0.18;
// 0 = fully transparent (no effect), 1 = full blur/darkening.
uniform float fade : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 px = SCREEN_PIXEL_SIZE * blur_radius;

	// 3x3 weighted blur (1-2-1 kernel).
	vec3 color = texture(screen_texture, uv).rgb * 4.0;
	color += texture(screen_texture, uv + vec2(px.x, 0.0)).rgb * 2.0;
	color += texture(screen_texture, uv - vec2(px.x, 0.0)).rgb * 2.0;
	color += texture(screen_texture, uv + vec2(0.0, px.y)).rgb * 2.0;
	color += texture(screen_texture, uv - vec2(0.0, px.y)).rgb * 2.0;
	color += texture(screen_texture, uv + px).rgb;
	color += texture(screen_texture, uv - px).rgb;
	color += texture(screen_texture, uv + vec2(px.x, -px.y)).rgb;
	color += texture(screen_texture, uv + vec2(-px.x, px.y)).rgb;
	color /= 16.0;

	COLOR = vec4(color * (1.0 - darkness), fade);
}
