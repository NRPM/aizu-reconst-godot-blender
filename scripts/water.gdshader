shader_type spatial;
// Simple stylised water: gentle vertex wave displacement + animated fragment ripples with white
// light-streak highlights. Opaque, unshaded (tonemap still applied by the renderer).
render_mode unshaded, cull_disabled;

uniform vec3 base_color = vec3(0.11, 0.42, 0.76);
uniform float wave_height = 0.042;     // max up/down displacement (m); base y -0.055 -> [-0.097, -0.013]
uniform float wave_speed = 0.55;
uniform float ripple_strength = 0.55;

varying vec3 world_pos;

// integer-style hash (no sin lattice) + value noise + rotated-octave fbm to avoid visible tiling
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
			mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x), u.y);
}

const mat2 ROT = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));

float fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		s += a * vnoise(p);
		p = ROT * p * 2.03 + 17.3;
		a *= 0.5;
	}
	return s;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// gentle up/down swells: two long sines + one mid-frequency wave (normalised to +-1)
	float w = sin(world_pos.x * 0.11 + world_pos.z * 0.07 + TIME * wave_speed) * 0.55
			+ sin(world_pos.x * 0.05 - world_pos.z * 0.09 + TIME * wave_speed * 0.73 + 2.0) * 0.35
			+ sin(world_pos.x * 0.29 + world_pos.z * 0.21 + TIME * wave_speed * 1.45 + 1.1) * 0.35;
	VERTEX.y += (w / 1.25) * wave_height;
}

void fragment() {
	vec2 p = world_pos.xz;
	float t = TIME * wave_speed;
	vec2 flow = vec2(t * 0.35, -t * 0.22);
	// organic domain warp: breaks up the noise lattice so ripples don't read as tiles
	vec2 warp = vec2(fbm(p * 0.16 + flow), fbm(p * 0.16 - flow + vec2(3.7, 1.9))) - 0.45;
	vec2 pw = p + warp * 4.5;
	// gentle surface shading from the ripple gradient (pseudo normal)
	float h = fbm(pw * 0.18 + vec2(t * 0.25, 0.0));
	float hx = fbm((pw + vec2(0.6, 0.0)) * 0.18 + vec2(t * 0.25, 0.0));
	float hz = fbm((pw + vec2(0.0, 0.6)) * 0.18 + vec2(t * 0.25, 0.0));
	vec2 grad = vec2(hx - h, hz - h);
	vec3 n = normalize(vec3(-grad.x * 3.2, 1.0, -grad.y * 3.2));
	vec3 sun_dir = normalize(vec3(-0.5166, 0.7423, -0.4267));
	vec3 col = base_color * (0.86 + 0.14 * dot(n, sun_dir));
	// white ripple highlights: warped bright crest patches + stretched refraction streaks
	float rBase = fbm(pw * 0.55 + flow * 1.6);
	float rFine = fbm(pw * 1.45 - flow * 2.1 + 5.2);
	float crest = smoothstep(0.56, 0.78, rBase * 0.75 + rFine * 0.45);
	vec2 sp = vec2(pw.x * 0.55 - pw.y * 0.35, pw.x * 0.25 + pw.y * 0.95);
	float streakN = fbm(sp * vec2(0.70, 2.60) + flow * 1.1);
	float streak = smoothstep(0.62, 0.78, streakN * (0.60 + 0.60 * rFine));
	float glint = clamp(crest * 0.50 + streak * 0.55, 0.0, 1.0) * ripple_strength;
	col = mix(col, vec3(0.92, 0.97, 1.0), glint);
	ALBEDO = col;
}
