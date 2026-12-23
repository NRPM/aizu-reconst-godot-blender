extends Node3D
## Map boundary: clamp limits (used by player.gd) + a ring of huge semi-transparent circled-X signs
## standing statically along the edge (vertical planes with fixed world coordinates, no billboarding).

const RECT := Rect2(-2095.0, -803.81, 2956.21, 2577.32)  # playable x/z limit, city-local coords
const MAX_Y := 150.0                                      # flight ceiling
const ICON_M := 34.0                                      # billboard height (m)
const SPACING := 90.0                                     # distance between icons along the edge (m)
const TEX_PX := 256
const ICON_COLOR := Color(1.0, 0.38, 0.30, 0.60)         # semi-transparent red-orange
const ICON_LAYER := 8                                     # layer 4 only: hidden from the minimap / big map
const ICON_SHADOW_OFF := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _ready() -> void:
	var tex := _make_icon(TEX_PX)
	var px := ICON_M / float(TEX_PX)
	var x0 := RECT.position.x
	var x1 := RECT.end.x
	var z0 := RECT.position.y
	var z1 := RECT.end.y
	var nx := int(round((x1 - x0) / SPACING))
	var nz := int(round((z1 - z0) / SPACING))
	for i in range(nx):
		var x := x0 + (x1 - x0) * float(i) / nx
		_add_icon(tex, px, Vector2(x, z0), 0.0)             # north edge: faces +z (into the map)
		_add_icon(tex, px, Vector2(x, z1), PI)              # south edge: faces -z
	for i in range(nz):
		var z := z0 + (z1 - z0) * float(i) / nz
		_add_icon(tex, px, Vector2(x0, z), PI * 0.5)        # west edge: faces +x
		_add_icon(tex, px, Vector2(x1, z), -PI * 0.5)       # east edge: faces -x


func _add_icon(tex: Texture2D, px: float, p: Vector2, yaw: float) -> void:
	var s := Sprite3D.new()
	s.texture = tex
	s.pixel_size = px
	s.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	s.shaded = false
	s.double_sided = true
	s.transparent = true
	s.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	s.cast_shadow = ICON_SHADOW_OFF
	s.modulate = ICON_COLOR
	s.layers = ICON_LAYER
	s.position = Vector3(p.x, ICON_M * 0.5, p.y)
	s.rotation = Vector3(0.0, yaw, 0.0)
	add_child(s)


func _make_icon(px: int) -> ImageTexture:
	## White circled X on a fully transparent background (alpha = coverage).
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	var c := (px - 1) * 0.5
	var ring_w := px * 0.085
	var rc := px * 0.46 - ring_w * 0.5
	var arm_w := px * 0.075
	var d := px * 0.235
	for y in range(px):
		for x in range(px):
			var fx := float(x) - c
			var fy := float(y) - c
			var sd_ring := absf(sqrt(fx * fx + fy * fy) - rc) - ring_w * 0.5
			var sd_x := minf(_seg_dist(fx, fy, -d, -d, d, d), _seg_dist(fx, fy, -d, d, d, -d)) - arm_w
			var cov := clampf(0.5 - minf(sd_ring, sd_x), 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, cov))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _seg_dist(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
	var dx := bx - ax
	var dy := by - ay
	var t := clampf(((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy), 0.0, 1.0)
	return sqrt(pow(px - (ax + dx * t), 2.0) + pow(py - (ay + dy * t), 2.0))
