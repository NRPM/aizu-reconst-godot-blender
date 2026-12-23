extends CanvasLayer
## Bottom-left minimap: a top-down orthographic view that rotates with the player so the player's
## heading is always up; the player marker is a fixed, slightly tall arrow in the centre.
## Drawn on top: the GPS route + waypoint and the remaining distance (reads ../Gps).

const SIZE_PX := 224              # inner viewport edge on screen (px)
const RENDER_PX := 336            # supersampled minimap viewport edge (1.5x of 224)
const VIEW_M := 170.0             # metres of the city shown across the minimap
const MARGIN := 16                # distance from the screen corner
const BORDER := 5                 # thick frame so the map stands out from the scene
const CAM_H := 45.0               # camera height above the player (ortho, so only near/far matter)


class Arrow extends Control:
	# 22 px tall x 17 px wide (slightly taller than wide), pointing up = player heading.
	const UP := 12.0
	const DOWN := 10.0
	const HALF_W := 8.5

	func _draw() -> void:
		var c := size * 0.5
		var pts := PackedVector2Array([
			c + Vector2(0.0, -UP), c + Vector2(HALF_W, DOWN),
			c + Vector2(0.0, 4.5), c + Vector2(-HALF_W, DOWN),
		])
		var sh := PackedVector2Array()
		for p in pts:
			sh.append(p + Vector2(1.5, 2.0))
		draw_colored_polygon(sh, Color(0.0, 0.0, 0.0, 0.45))
		draw_colored_polygon(pts, Color(1.0, 0.86, 0.25))
		var line := pts.duplicate()
		line.append(pts[0])
		draw_polyline(line, Color(0.06, 0.07, 0.09), 2.0, true)


class RouteLayer extends Control:
	# Rotating map overlay: GPS route, waypoint marker and remaining distance.
	const ROUTE_COL := Color(0.22, 0.80, 1.0)
	const CASING_COL := Color(0.02, 0.04, 0.07, 0.85)
	const WP_COL := Color(1.0, 0.36, 0.26)
	const DIST_COL := Color(1.0, 0.93, 0.6)
	var gps: Node
	var player: Node3D
	var view_m := 170.0

	func _draw() -> void:
		if gps == null or player == null:
			return
		var wp = gps.waypoint
		if wp == null:
			return
		var p3: Vector3 = player.global_position
		var pc := Vector2(p3.x, p3.z)
		var b: Basis = player.global_transform.basis
		var fwd := Vector2(-b.z.x, -b.z.z)
		fwd = fwd.normalized() if fwd.length() > 1e-5 else Vector2(0, -1)
		var right := Vector2(-fwd.y, fwd.x)
		var s := size.x / view_m
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5 - 2.0
		var route: PackedVector2Array = gps.route
		if route.size() >= 2:
			var mp := PackedVector2Array()
			mp.resize(route.size())
			for i in range(route.size()):
				var d: Vector2 = route[i] - pc
				mp[i] = c + Vector2(d.dot(right), -d.dot(fwd)) * s
			var run := PackedVector2Array()
			for i in range(route.size() - 1):
				var seg := _clip_seg(mp[i], mp[i + 1], c, r)
				if seg.is_empty():
					_draw_run(run)
					run = PackedVector2Array()
					continue
				if run.is_empty() or run[run.size() - 1].distance_to(seg[0]) > 0.05:
					_draw_run(run)
					run = PackedVector2Array([seg[0]])
				run.append(seg[1])
			_draw_run(run)
		var dw: Vector2 = (wp as Vector2) - pc
		var wm: Vector2 = c + Vector2(dw.dot(right), -dw.dot(fwd)) * s
		# off-map waypoint: pin the marker onto the white border ring so its direction stays visible
		var off := wm - c
		var inner := minf(size.x, size.y) * 0.5 - 2.0          # visible map disc radius (route clip)
		if off.length() > inner:
			var rim := minf(size.x, size.y) * 0.5 + 2.5         # centre of the 5 px white border
			wm = c + off.normalized() * rim
		draw_circle(wm, 7.5, CASING_COL)
		draw_circle(wm, 5.5, WP_COL)
		draw_circle(wm, 1.8, Color(1, 1, 1, 0.95))
		var rem: float = float(gps.remaining)
		var txt := ("%d m" % roundi(rem)) if rem < 1000.0 else ("%.1f km" % (rem / 1000.0))
		var font := ThemeDB.fallback_font
		var ts := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 15)
		var tp := Vector2(c.x - ts.x * 0.5, c.y + r - 16.0)
		draw_string_outline(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 5, Color(0.03, 0.05, 0.08, 0.95))
		draw_string(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, DIST_COL)

	func _draw_run(run: PackedVector2Array) -> void:
		if run.size() < 2:
			return
		draw_polyline(run, CASING_COL, 7.0, true)
		draw_polyline(run, ROUTE_COL, 4.0, true)

	func _clip_seg(a: Vector2, b: Vector2, c: Vector2, r: float) -> Array:
		# segment/circle intersection -> clipped endpoint pair (empty when fully outside)
		var d := b - a
		var f := a - c
		var qa := d.dot(d)
		if qa < 1e-9:
			return [a, b] if f.length() <= r else []
		var qb := 2.0 * f.dot(d)
		var qc := f.dot(f) - r * r
		var disc := qb * qb - 4.0 * qa * qc
		if disc <= 0.0:
			return []
		var sq := sqrt(disc)
		var t0 := clampf((-qb - sq) / (2.0 * qa), 0.0, 1.0)
		var t1 := clampf((-qb + sq) / (2.0 * qa), 0.0, 1.0)
		if t1 - t0 < 1e-5:
			return []
		return [a + d * t0, a + d * t1]


var _rig: Node3D
var _sv: SubViewport
var _tick := 0
var _cam: Camera3D
var _player: Node3D
var _gps: Node
var _route: RouteLayer


func _ready() -> void:
	_build()
	_player = get_node_or_null(^"../AizuCity/Player")
	_gps = get_node_or_null(^"../Gps")
	if _route != null:
		_route.gps = _gps
		_route.player = _player


func _process(_delta: float) -> void:
	if _rig == null or _player == null:
		return
	_rig.global_transform = Transform3D(Basis(Vector3.UP, _player.global_rotation.y), _player.global_position)
	_tick += 1
	if _sv != null and _tick % 2 == 0:
		_sv.render_target_update_mode = SubViewport.UPDATE_ONCE     # minimise viewport refreshes at 30 Hz
	if _route != null:
		_route.queue_redraw()


func _build() -> void:
	var anchor := MarginContainer.new()
	anchor.name = "MinimapRoot"
	anchor.anchor_left = 0.0
	anchor.anchor_right = 0.0
	anchor.anchor_top = 1.0
	anchor.anchor_bottom = 1.0
	anchor.offset_left = MARGIN
	anchor.offset_right = MARGIN
	anchor.offset_top = -MARGIN
	anchor.offset_bottom = -MARGIN
	anchor.grow_horizontal = Control.GROW_DIRECTION_END
	anchor.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(anchor)

	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.07, 0.10, 1.0)
	sb.border_color = Color(0.96, 0.97, 1.0, 1.0)
	sb.set_border_width_all(BORDER)
	sb.set_corner_radius_all((SIZE_PX + 2 * BORDER) / 2)   # full circle: outer radius = panel half-size
	sb.corner_detail = 32
	sb.anti_aliasing = true
	sb.set_content_margin_all(BORDER)
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.55)
	sb.shadow_size = 8
	panel.add_theme_stylebox_override("panel", sb)
	anchor.add_child(panel)

	var frame := Control.new()
	frame.custom_minimum_size = Vector2(SIZE_PX, SIZE_PX)
	panel.add_child(frame)

	# supersampled viewport (336x336 -> 224x224 on screen) with MSAA: sharp, anti-aliased map
	var sv := SubViewport.new()
	sv.size = Vector2i(RENDER_PX, RENDER_PX)
	sv.own_world_3d = false
	sv.render_target_update_mode = SubViewport.UPDATE_ONCE
	sv.msaa_3d = Viewport.MSAA_2X
	sv.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_sv = sv
	frame.add_child(sv)
	var view := TextureRect.new()
	view.name = "View"
	view.texture = sv.get_texture()
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_SCALE
	view.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	view.material = _circle_mask_material()
	frame.add_child(view)

	_rig = Node3D.new()
	sv.add_child(_rig)
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = VIEW_M
	_cam.near = 0.5
	_cam.far = 200.0
	_cam.position = Vector3(0.0, CAM_H, 0.0)
	_cam.rotation.x = -PI * 0.5
	_cam.current = true
	_cam.cull_mask = 1        # layer 1 only: no sun (layer 2 -> no shadows) and no cars / pedestrians (layer 3)
	_cam.environment = _map_env()
	_rig.add_child(_cam)

	_route = RouteLayer.new()
	_route.view_m = VIEW_M
	_route.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.add_child(_route)

	var arrow := Arrow.new()
	arrow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.add_child(arrow)
	_ignore_mouse(anchor)


func _circle_mask_material() -> ShaderMaterial:
	# discards the view texture outside the inscribed circle (soft 1.5 px edge at 224 px)
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float rr = length(UV - vec2(0.5));
	float a = 1.0 - smoothstep(0.5 - 1.5 / 224.0, 0.5, rr);
	COLOR = vec4(c.rgb, c.a * a);
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


func _map_env() -> Environment:
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.07, 0.09, 0.12)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.82, 0.86, 0.95)
	e.ambient_light_energy = 0.70
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.fog_enabled = false
	return e


func _ignore_mouse(n: Node) -> void:
	if n is Control:
		(n as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c in n.get_children():
		_ignore_mouse(c)
