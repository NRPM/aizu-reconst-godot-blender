shader_type spatial;
// Vector ground-shadow decal: multiplies the (sunlit) ground lightmap by the ambient/sun ratio.
// The shadow polygons are unioned offline (no overlaps), so plain blend_mul darkens exactly once.
render_mode unshaded, blend_mul, cull_disabled, fog_disabled, shadows_disabled;

uniform vec3 tint = vec3(0.104, 0.216, 0.411);

void fragment() {
	ALBEDO = tint;
	ALPHA = 1.0;
}
