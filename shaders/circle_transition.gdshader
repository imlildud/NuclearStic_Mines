shader_type canvas_item;

uniform float radius : hint_range(0.0, 1.3) = 1.3;
uniform vec4 circle_color : source_color = vec4(0.05, 0.03, 0.02, 1.0);
uniform float edge_softness : hint_range(0.0, 0.1) = 0.02;

// Logo size on screen = radius * LOGO_SCALE (in screen heights).
const float LOGO_SCALE = 1.4;
// The logo is concave (gap between flag and mine), so scaling it alone
// leaves the screen corners covered. Instead of a circle taking over,
// the logo itself dilates in the last part: the edge stays the logo's
// shape, never a circle, until it grows past the screen.
const float DILATE_START = 0.6;
const float DILATE_END = 1.3;
const float DILATE_MAX = 0.8;

// Logo shape is defined in the pixel space of the 512x512 icon.
const float ICON_SIZE = 512.0;
// Icon point that sits at the screen center (and where the logo shrinks to).
const vec2 ICON_CENTER = vec2(280.0, 255.0);

// Approximate ellipse SDF (good gradient near the edge).
float sd_ellipse(vec2 p, vec2 r) {
	float k0 = length(p / r);
	float k1 = length(p / (r * r));
	return k0 * (k0 - 1.0) / max(k1, 1e-5);
}

float smin(float a, float b, float k) {
	float h = max(k - abs(a - b), 0.0) / k;
	return min(a, b) - h * h * k * 0.25;
}

float sd_segment(vec2 p, vec2 a, vec2 b, float r) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h) - r;
}

// Waving banner: top/bottom edges slide down then up (one sine period).
float sd_flag(vec2 p) {
	float t = clamp((p.x - 118.0) / 290.0, 0.0, 1.0);
	float wave = 8.0 * sin(t * 6.2832);
	float top = mix(24.0, 62.0, t) + wave;
	float bot = mix(156.0, 96.0, t) + wave;
	float xl = mix(112.0, 150.0, clamp((p.y - 26.0) / 130.0, 0.0, 1.0));
	return max(max(top - p.y, p.y - bot), max(xl - p.x, p.x - 408.0));
}

float sd_logo(vec2 p) {
	// Mine: dome + wide base, blended into one blob.
	float body = smin(
		sd_ellipse(p - vec2(280.0, 388.0), vec2(174.0, 98.0)),
		sd_ellipse(p - vec2(265.0, 315.0), vec2(150.0, 80.0)),
		40.0);
	float pole = sd_segment(p, vec2(168.0, 140.0), vec2(205.0, 255.0), 19.0);
	return min(body, min(pole, sd_flag(p)));
}

void fragment() {
	vec4 col = vec4(0.0);

	if (radius <= 0.001) {
		// Fully closed: solid cover.
		col = circle_color;
	} else if (radius < 1.299) {
		// In between: logo hole (fully open stays transparent, no math).
		vec2 centered = UV - vec2(0.5);
		centered.x *= 16.0 / 9.0;

		// Logo hole (distance in screen units, negative inside the logo).
		float s = radius * LOGO_SCALE;
		vec2 p = centered / s * ICON_SIZE + ICON_CENTER;
		float d = sd_logo(p) / ICON_SIZE * s;

		// Dilate the logo so it finishes opening the screen. The edge
		// is the logo's own shape grown outward, never a circle.
		float t = clamp((radius - DILATE_START) / (DILATE_END - DILATE_START), 0.0, 1.0);
		d -= t * DILATE_MAX;

		float cover = smoothstep(0.0, edge_softness, d);
		col = vec4(circle_color.rgb, cover * circle_color.a);
	}

	COLOR = col;
}
