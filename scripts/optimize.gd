extends Node
## Startup performance budget for the city: cheaper sun shadows (range + splits), no shadow casting
## for grass and far-background tiles, and a draw distance on grass. Geometry, colours and lighting are
## untouched; only what is worth rendering/shadowing at distance is trimmed.

const OcclusionScript := preload("res://scripts/occlusion.gd")
const GRASS_RANGE := 75.0
const NO_SHADOW_PREFIXES := ["grass_", "far_", "terrain_", "landuse_", "roads_", "rail_", "dress_", "tile_"]


func _ready() -> void:
	var sun := get_node_or_null(^"../Sun") as DirectionalLight3D
	if sun != null:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun.directional_shadow_max_distance = 500.0
	var aizu := get_node_or_null(^"../AizuCity")
	if aizu == null:
		return
	for c in aizu.get_children():
		if not (c is GeometryInstance3D):
			continue
		var gi := c as GeometryInstance3D
		var n := String(c.name)
		if n.begins_with("grass_"):
			gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			gi.visibility_range_end = GRASS_RANGE
			gi.visibility_range_end_margin = 8.0
			gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			continue
		for pre in NO_SHADOW_PREFIXES:
			if n.begins_with(pre):
				gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				break
	var occ := OcclusionScript.new()
	occ.name = "Occlusion"
	occ.setup(aizu)
	add_child(occ)
