extends CanvasLayer
## Fullscreen map (M): live top-down north-up view with pan (left-drag), zoom (wheel / right-side
## buttons), landmark labels (JP + EN, hover highlights), and GPS waypoint placement (right-click) +
## route. Freezes the player and releases the mouse while open; M or Esc closes it.
## Reads ../Gps and ../AizuCity/Player; hides ../Hud and ../Minimap while open.

const OPEN_VIEW_M := 560.0      # metres of city shown vertically when opened
const MIN_VIEW_M := 70.0
const MAX_VIEW_M := 1700.0
const ZOOM_STEP := 1.25
const MARGIN := 16.0
const CAM_H := 60.0
const BOUNDS := Rect2(-2175.0, -834.0, 3070.0, 2622.0)
const JP_SIZE := 15
const EN_SIZE := 11
const ROUTE_COL := Color(0.22, 0.80, 1.0)
const CASING_COL := Color(0.02, 0.04, 0.07, 0.85)
const WP_COL := Color(1.0, 0.36, 0.26)
const ARROW_COL := Color(1.0, 0.86, 0.25)
const LABEL_COL := Color(0.96, 0.97, 1.0)
const OUTLINE_COL := Color(0.03, 0.05, 0.08, 0.92)
const HOVER_COL := Color(1.0, 0.86, 0.30)


class Overlay extends Control:
	var m: Node

	func _draw() -> void:
		if m != null:
			m._render(self)


var _open := false
var _root: Control
var _overlay: Overlay
var _sv: SubViewport
var _rig: Node3D
var _cam: Camera3D
var _player: Node3D
var _gps: Node
var _hud: CanvasLayer
var _minimap: CanvasLayer
var _font: SystemFont
var _landmarks: Array = []       # [Vector2 pos, JP, EN]
var _rects: Array = []           # hover rect per landmark (Rect2)
var _sp := PackedVector2Array()  # screen position per landmark
var _wj := PackedFloat32Array()
var _we := PackedFloat32Array()
var _center := Vector2.ZERO
var _view_m := OPEN_VIEW_M
var _dragging := false
var _last_mouse := Vector2.ZERO
var _hover := -1
var _hud_was_visible := true
var _minimap_was_visible := true
var _dist_label: Label
var _hint_label: Label


func _ready() -> void:
	_player = get_node_or_null(^"../AizuCity/Player")
	_gps = get_node_or_null(^"../Gps")
	_hud = get_node_or_null(^"../Hud") as CanvasLayer
	_minimap = get_node_or_null(^"../Minimap") as CanvasLayer
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["Noto Sans CJK JP", "Noto Sans JP", "Noto Sans CJK SC", "sans-serif"])
	_load_landmarks()
	_build()
	visible = false


func _load_landmarks() -> void:
	var data = JSON.parse_string(FileAccess.get_file_as_string("res://data/landmarks.json"))
	if data == null or not data.has("landmarks"):
		return
	for r in data["landmarks"]:
		_landmarks.append([Vector2(float(r[0]), float(r[1])), String(r[2]), String(r[3])])


func is_open() -> bool:
	return _open


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := (event as InputEventKey).physical_keycode
	if k == KEY_M:
		if _open:
			close_map()
		else:
			open_map()
		get_viewport().set_input_as_handled()
	elif k == KEY_ESCAPE and _open:
		close_map()
		get_viewport().set_input_as_handled()


func open_map() -> void:
	if _open:
		return
	_open = true
	visible = true
	_view_m = OPEN_VIEW_M
	_hover = -1
	_dragging = false
	if _player != null:
		var p: Vector3 = _player.global_position
		_center = Vector2(p.x, p.z)
	_clamp_center()
	if _hud != null:
		_hud_was_visible = _hud.visible
		_hud.visible = false
	if _minimap != null:
		_minimap_was_visible = _minimap.visible
		_minimap.visible = false
	if _player != null:
		_player.set_physics_process(false)
		_player.set_process_unhandled_input(false)
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_layout()
	_overlay.queue_redraw()


func close_map() -> void:
	if not _open:
		return
	_open = false
	visible = false
	_sv.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if _hud != null:
		_hud.visible = _hud_was_visible
	if _minimap != null:
		_minimap.visible = _minimap_was_visible
	if _player != null:
		_player.set_physics_process(true)
		_player.set_process_unhandled_input(true)
		if _player.has_method("_capture_mouse"):
			_player.call("_capture_mouse", true)


func _process(_delta: float) -> void:
	if not _open:
		return
	if _rig != null:
		_rig.position = Vector3(_center.x, 0.0, _center.y)
		_cam.size = _view_m
	_update_status()
	_layout()
	_overlay.queue_redraw()


# ------------------------------------------------------------------ layout / coordinate transforms
func _px_per_m() -> float:
	var sz: Vector2 = _root.size
	return (sz.y if sz.y > 1.0 else 720.0) / _view_m


func _w2s(w: Vector2) -> Vector2:
	var sz: Vector2 = _root.size
	var s := _px_per_m()
	return Vector2((w.x - _center.x) * s + sz.x * 0.5, (w.y - _center.y) * s + sz.y * 0.5)


func _s2w(p: Vector2) -> Vector2:
	var sz: Vector2 = _root.size
	var s := _px_per_m()
	return Vector2((p.x - sz.x * 0.5) / s + _center.x, (p.y - sz.y * 0.5) / s + _center.y)


func _clamp_center() -> void:
	var sz: Vector2 = _root.size
	var aspect: float = (sz.x / sz.y) if sz.y > 1.0 else 16.0 / 9.0
	var half_w: float = _view_m * aspect * 0.5
	var half_h: float = _view_m * 0.5
	if half_w * 2.0 >= BOUNDS.size.x:
		_center.x = BOUNDS.position.x + BOUNDS.size.x * 0.5
	else:
		_center.x = clampf(_center.x, BOUNDS.position.x + half_w, BOUNDS.end.x - half_w)
	if half_h * 2.0 >= BOUNDS.size.y:
		_center.y = BOUNDS.position.y + BOUNDS.size.y * 0.5
	else:
		_center.y = clampf(_center.y, BOUNDS.position.y + half_h, BOUNDS.end.y - half_h)


func _layout() -> void:
	var n := _landmarks.size()
	if _rects.size() != n:
		_rects.resize(n)
		_sp.resize(n)
		_wj.resize(n)
		_we.resize(n)
	var sz: Vector2 = _root.size
	for i in range(n):
		_sp[i] = _w2s(_landmarks[i][0])
		_rects[i] = Rect2()
		_wj[i] = 0.0
		_we[i] = 0.0
	if _font == null:
		return
	# centre-out priority: labels nearest the middle of the screen win when two would overlap
	var order: Array = []
	for i in range(n):
		var sp := _sp[i]
		if sp.x < -140.0 or sp.x > sz.x + 140.0 or sp.y < -70.0 or sp.y > sz.y + 70.0:
			continue
		order.append([sp.distance_squared_to(sz * 0.5), i])
	order.sort_custom(func(a, b): return a[0] < b[0])
	var placed: Array = []
	for it in order:
		var i: int = it[1]
		var sp := _sp[i]
		var jp: String = _landmarks[i][1]
		var en: String = _landmarks[i][2]
		var wj: float = _font.get_string_size(jp, HORIZONTAL_ALIGNMENT_LEFT, -1, JP_SIZE).x
		var we: float = _font.get_string_size(en, HORIZONTAL_ALIGNMENT_LEFT, -1, EN_SIZE).x
		var wm := maxf(wj, we)
		var r := Rect2(sp.x - wm * 0.5 - 5.0, sp.y + 3.0, wm + 10.0, JP_SIZE + EN_SIZE + 9.0)
		var clash := false
		for q in placed:
			if (q as Rect2).intersects(r):
				clash = true
				break
		if clash:
			continue
		placed.append(r)
		_rects[i] = r
		_wj[i] = wj
		_we[i] = we


func _label_at(p: Vector2) -> int:
	for i in range(_rects.size()):
		if (_rects[i] as Rect2).has_point(p):
			return i
	return -1


func _update_status() -> void:
	if _dist_label == null:
		return
	var active: bool = _gps != null and _gps.waypoint != null
	if active:
		var rem: float = float(_gps.remaining)
		var txt := ("%d m" % roundi(rem)) if rem < 1000.0 else ("%.1f km" % (rem / 1000.0))
		_dist_label.text = "Waypoint: " + txt
		_dist_label.add_theme_color_override("font_color", Color(1.0, 0.90, 0.55))
	else:
		_dist_label.text = "No waypoint — right-click the map to set one"
		_dist_label.add_theme_color_override("font_color", Color(0.82, 0.86, 0.92))


# ------------------------------------------------------------------ input
func _on_gui_input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(mb.position, 1.0 / ZOOM_STEP)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(mb.position, ZOOM_STEP)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
			_last_mouse = mb.position
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_right_click(mb.position)
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging:
			_center -= (mm.position - _last_mouse) / _px_per_m()
			_last_mouse = mm.position
			_clamp_center()
		var h := _label_at(mm.position)
		if h != _hover:
			_hover = h
			_overlay.queue_redraw()


func _right_click(pos: Vector2) -> void:
	if _gps == null:
		return
	var wp = _gps.waypoint
	if wp != null and _w2s(wp as Vector2).distance_to(pos) <= 18.0:
		_gps.clear_waypoint()
	else:
		_gps.set_waypoint(_s2w(pos))


func _zoom_at(pos: Vector2, factor: float) -> void:
	var before := _s2w(pos)
	_view_m = clampf(_view_m * factor, MIN_VIEW_M, MAX_VIEW_M)
	var after := _s2w(pos)
	_center += before - after
	_clamp_center()


func _zoom_center(factor: float) -> void:
	_view_m = clampf(_view_m * factor, MIN_VIEW_M, MAX_VIEW_M)
	_clamp_center()


# ------------------------------------------------------------------ drawing
func _render(ci: CanvasItem) -> void:
	if not _open:
		return
	var n := _landmarks.size()

	# route + waypoint
	if _gps != null and _gps.waypoint != null:
		var route: PackedVector2Array = _gps.route
		if route.size() >= 2:
			var mp := PackedVector2Array()
			mp.resize(route.size())
			for i in range(route.size()):
				mp[i] = _w2s(route[i])
			ci.draw_polyline(mp, CASING_COL, 8.0, true)
			ci.draw_polyline(mp, ROUTE_COL, 5.0, true)
		var wm := _w2s(_gps.waypoint as Vector2)
		ci.draw_circle(wm, 9.0, CASING_COL)
		ci.draw_circle(wm, 7.0, WP_COL)
		ci.draw_circle(wm, 2.5, Color(1, 1, 1, 0.95))

	# landmark dots + labels (hovered one drawn last, highlighted)
	for i in range(n):
		if (_rects[i] as Rect2).size.x <= 0.0:
			continue
		var sp := _sp[i]
		ci.draw_circle(sp, 4.6, CASING_COL)
		ci.draw_circle(sp, 3.2, Color(1.0, 0.88, 0.42))
		if i == _hover:
			continue
		var lm: Array = _landmarks[i]
		_draw_label(ci, i, LABEL_COL, JP_SIZE, EN_SIZE)
	if _hover >= 0 and _hover < n and (_rects[_hover] as Rect2).size.x > 0.0:
		var r: Rect2 = (_rects[_hover] as Rect2).grow(2.0)
		ci.draw_rect(r, Color(0.09, 0.12, 0.17, 0.92), true)
		ci.draw_rect(r, Color(1.0, 0.85, 0.32, 0.95), false, 2.0)
		_draw_label(ci, _hover, HOVER_COL, JP_SIZE + 1, EN_SIZE + 1)

	# player arrow (rotated to heading; north-up map)
	if _player != null:
		var p3: Vector3 = _player.global_position
		var sp := _w2s(Vector2(p3.x, p3.z))
		var b: Basis = _player.global_transform.basis
		var fs := Vector2(-b.z.x, -b.z.z)
		fs = fs.normalized() if fs.length() > 1e-5 else Vector2(0, -1)
		var rt := Vector2(-fs.y, fs.x)
		var pts := PackedVector2Array([
			sp + fs * 14.0, sp - fs * 12.0 + rt * 9.5, sp - fs * 5.0, sp - fs * 12.0 - rt * 9.5,
		])
		var sh := PackedVector2Array()
		for q in pts:
			sh.append(q + Vector2(2.0, 2.5))
		ci.draw_colored_polygon(sh, Color(0, 0, 0, 0.45))
		ci.draw_colored_polygon(pts, ARROW_COL)
		var ln := pts.duplicate()
		ln.append(pts[0])
		ci.draw_polyline(ln, Color(0.06, 0.07, 0.09), 2.0, true)

	# compass (north up)
	if _font != null:
		ci.draw_string_outline(_font, Vector2(22.0, 40.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, 5, OUTLINE_COL)
		ci.draw_string(_font, Vector2(22.0, 40.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, LABEL_COL)
		var ax := 46.0
		ci.draw_colored_polygon(PackedVector2Array([Vector2(ax, 24.0), Vector2(ax + 6.0, 40.0), Vector2(ax - 6.0, 40.0)]), LABEL_COL)


func _draw_label(ci: CanvasItem, i: int, col: Color, jp_size: int, en_size: int) -> void:
	if _font == null:
		return
	var lm: Array = _landmarks[i]
	var sp := _sp[i]
	var jp: String = lm[1]
	var en: String = lm[2]
	var wj: float = _font.get_string_size(jp, HORIZONTAL_ALIGNMENT_LEFT, -1, jp_size).x
	var we: float = _font.get_string_size(en, HORIZONTAL_ALIGNMENT_LEFT, -1, en_size).x
	var y_jp: float = sp.y + 4.0 + _font.get_ascent(jp_size)
	var y_en: float = y_jp + 1.5 + _font.get_ascent(en_size) * 0.9
	ci.draw_string_outline(_font, Vector2(sp.x - wj * 0.5, y_jp), jp, HORIZONTAL_ALIGNMENT_LEFT, -1, jp_size, 4, OUTLINE_COL)
	ci.draw_string(_font, Vector2(sp.x - wj * 0.5, y_jp), jp, HORIZONTAL_ALIGNMENT_LEFT, -1, jp_size, col)
	ci.draw_string_outline(_font, Vector2(sp.x - we * 0.5, y_en), en, HORIZONTAL_ALIGNMENT_LEFT, -1, en_size, 3, OUTLINE_COL)
	ci.draw_string(_font, Vector2(sp.x - we * 0.5, y_en), en, HORIZONTAL_ALIGNMENT_LEFT, -1, en_size, col)


# ------------------------------------------------------------------ UI
func _build() -> void:
	_root = Control.new()
	_root.name = "MapRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.gui_input.connect(_on_gui_input)
	add_child(_root)

	var svc := SubViewportContainer.new()
	svc.stretch = true
	svc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	svc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(svc)
	_sv = SubViewport.new()
	_sv.own_world_3d = false
	_sv.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_sv.msaa_3d = Viewport.MSAA_2X
	_sv.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	svc.add_child(_sv)
	_rig = Node3D.new()
	_sv.add_child(_rig)
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = OPEN_VIEW_M
	_cam.near = 0.5
	_cam.far = 300.0
	_cam.position = Vector3(0.0, CAM_H, 0.0)
	_cam.rotation.x = -PI * 0.5
	_cam.current = true
	_cam.cull_mask = 1        # layer 1 only: no sun (layer 2 -> no shadows) and no cars / pedestrians (layer 3)
	_cam.environment = _map_env()
	_rig.add_child(_cam)

	_overlay = Overlay.new()
	_overlay.m = self
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_overlay)

	# zoom buttons (right side)
	var zb := VBoxContainer.new()
	zb.anchor_left = 1.0
	zb.anchor_right = 1.0
	zb.anchor_top = 0.5
	zb.anchor_bottom = 0.5
	zb.offset_left = -MARGIN - 54.0
	zb.offset_right = -MARGIN
	zb.offset_top = -60.0
	zb.offset_bottom = 60.0
	zb.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	zb.grow_vertical = Control.GROW_DIRECTION_BOTH
	zb.add_theme_constant_override("separation", 12)
	_root.add_child(zb)
	zb.add_child(_zoom_button("+", 1.0 / ZOOM_STEP))
	zb.add_child(_zoom_button("−", ZOOM_STEP))

	# status / hint panel (bottom centre)
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.08, 0.11, 0.80)
	sb.border_color = Color(1, 1, 1, 0.22)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", sb)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = 0.0
	panel.offset_right = 0.0
	panel.offset_top = -MARGIN
	panel.offset_bottom = -MARGIN
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_root.add_child(panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 2)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(vb)
	_dist_label = Label.new()
	_dist_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_dist_label.add_theme_font_override("font", _font)
	_dist_label.add_theme_font_size_override("font_size", 16)
	_dist_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(_dist_label)
	_hint_label = Label.new()
	_hint_label.text = "Drag to pan  ·  Wheel or + − to zoom  ·  Right-click: set waypoint (right-click it again to clear)  ·  M / Esc: close"
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.add_theme_font_override("font", _font)
	_hint_label.add_theme_font_size_override("font_size", 12)
	_hint_label.add_theme_color_override("font_color", Color(0.74, 0.79, 0.86))
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(_hint_label)


func _zoom_button(text: String, factor: float) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(54.0, 54.0)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", _font)
	b.add_theme_font_size_override("font_size", 28)
	b.add_theme_color_override("font_color", Color(0.96, 0.97, 1.0))
	b.add_theme_color_override("font_hover_color", Color(1.0, 0.92, 0.6))
	b.add_theme_stylebox_override("normal", _btn_box(Color(0.06, 0.08, 0.11, 0.88), Color(0.96, 0.97, 1.0, 0.9)))
	b.add_theme_stylebox_override("hover", _btn_box(Color(0.14, 0.18, 0.24, 0.95), Color(1.0, 0.86, 0.3, 1.0)))
	b.add_theme_stylebox_override("pressed", _btn_box(Color(0.04, 0.05, 0.07, 1.0), Color(1.0, 0.86, 0.3, 1.0)))
	b.pressed.connect(func() -> void: _zoom_center(factor))
	return b


func _btn_box(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(8)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 6
	return sb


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
