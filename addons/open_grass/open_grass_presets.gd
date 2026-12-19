class_name OpenGrassPresets
extends RefCounted
## Grass types (the look) and quality levels (the cost). Every grass sets the same keys, so switching is clean.

enum Head { PLUME, FEATHER, EAR, FLOWER, CATTAIL }

const KEYS: Array[StringName] = [&"density", &"blade_height", &"blade_width", &"clumping", &"dryness", &"root_color",
	&"tip_color", &"dry_color", &"seed_heads", &"head_shape", &"head_color", &"head_color_2", &"backlight", &"arch", &"flexibility"]

# density, height, width, clumping, dryness, root, tip, dry, heads, shape, head colour, 2nd head colour, backlight, arch, flexibility
const GRASSES := {
	"steppe": [210.0, 1.0, 0.016, 0.4, 0.8, Color(0.24, 0.19, 0.08), Color(0.70, 0.57, 0.27), Color(0.86, 0.71, 0.40),
		0.10, Head.PLUME, Color(0.90, 0.78, 0.50), Color(0.82, 0.66, 0.38), 0.8, 0.65, 1.0],
	"feather_grass": [170.0, 0.85, 0.010, 0.75, 0.55, Color(0.20, 0.19, 0.09), Color(0.62, 0.60, 0.36), Color(0.80, 0.72, 0.48),
		0.28, Head.FEATHER, Color(0.93, 0.90, 0.78), Color(0.84, 0.80, 0.66), 1.2, 0.85, 1.15],
	"prairie": [130.0, 1.35, 0.020, 0.55, 0.75, Color(0.22, 0.12, 0.05), Color(0.66, 0.42, 0.17), Color(0.78, 0.50, 0.22),
		0.18, Head.PLUME, Color(0.62, 0.30, 0.16), Color(0.76, 0.48, 0.24), 0.8, 0.45, 0.8],
	"meadow": [190.0, 0.55, 0.022, 0.35, 0.18, Color(0.07, 0.14, 0.04), Color(0.38, 0.56, 0.18), Color(0.64, 0.62, 0.30),
		0.08, Head.PLUME, Color(0.72, 0.70, 0.42), Color(0.60, 0.64, 0.34), 0.9, 0.5, 0.9],
	"wildflowers": [170.0, 0.45, 0.022, 0.5, 0.10, Color(0.06, 0.13, 0.04), Color(0.33, 0.52, 0.17), Color(0.56, 0.60, 0.28),
		0.09, Head.FLOWER, Color(0.95, 0.93, 0.86), Color(0.62, 0.40, 0.90), 0.7, 0.35, 0.7],
	"lawn": [300.0, 0.11, 0.012, 0.0, 0.08, Color(0.07, 0.16, 0.04), Color(0.30, 0.52, 0.14), Color(0.52, 0.58, 0.22),
		0.0, Head.PLUME, Color.WHITE, Color.WHITE, 0.5, 0.25, 0.25],
	"fescue_tussock": [150.0, 0.45, 0.009, 1.0, 0.2, Color(0.09, 0.13, 0.09), Color(0.42, 0.55, 0.42), Color(0.68, 0.64, 0.42),
		0.06, Head.PLUME, Color(0.70, 0.62, 0.40), Color(0.58, 0.54, 0.36), 0.6, 0.75, 0.6],
	"rye": [150.0, 1.15, 0.013, 0.05, 0.85, Color(0.26, 0.19, 0.07), Color(0.72, 0.58, 0.25), Color(0.82, 0.66, 0.30),
		0.45, Head.EAR, Color(0.88, 0.68, 0.30), Color(0.80, 0.62, 0.28), 0.8, 0.12, 0.7],
	"reeds": [75.0, 1.45, 0.030, 0.8, 0.3, Color(0.07, 0.11, 0.04), Color(0.36, 0.48, 0.20), Color(0.68, 0.58, 0.30),
		0.10, Head.CATTAIL, Color(0.20, 0.10, 0.045), Color(0.28, 0.16, 0.07), 0.7, 0.2, 0.55],
	"winter_stubble": [140.0, 0.26, 0.014, 0.8, 1.0, Color(0.30, 0.25, 0.18), Color(0.66, 0.60, 0.48), Color(0.82, 0.78, 0.68),
		0.0, Head.PLUME, Color.WHITE, Color.WHITE, 0.6, 0.4, 0.4],
}

# density_scale, radius (m), full density distance (m), lod_bias (extra mesh simplification)
const QUALITY := {
	"low": [0.30, 40.0, 7.0, 1],
	"medium": [0.55, 65.0, 9.0, 0],
	"high": [1.0, 90.0, 12.0, 0],
	"ultra": [1.4, 130.0, 18.0, 0],
}
