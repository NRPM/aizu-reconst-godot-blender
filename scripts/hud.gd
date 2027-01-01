extends CanvasLayer
## On-screen control help (top-left). H hides / shows it; the Mode row follows Player.flying.

const PANEL_BG := Color(0.07, 0.09, 0.12, 0.62)
const KEY_BG := Color(1.0, 1.0, 1.0, 0.13)
const KEY_LINE := Color(1.0, 1.0, 1.0, 0.30)
const TEXT_COL := Color(0.95, 0.96, 0.98)
const DIM_COL := Color(0.72, 0.77, 0.84)
const WALK_COL := Color(0.62, 0.92, 0.70)
const FLY_COL := Color(0.62, 0.82, 1.0)
const ROWS := [
	[["W", "A", "S", "D"], "Move (arrow keys too)"],
	[["Shift"], "Sprint / fly faster"],
	[["F"], "Toggle fly mode"],
	[["Q", "E"], "Fly: down / up"],
	[["Mouse"], "Look around"],
	[["Esc"], "Release cursor (click to recapture)"],
	[["M"], "Open / close map"],
	[["H"], "Hide / show this help"],
]

var _mode_label: Label
var _player: Node
var _was_flying := false
var _hint: Label
var _web := false


func _ready() -> void:
	_build()
	_web = OS.has_feature("web")
	if _web:
		_build_web_hint()
	_player = get_node_or_null(^"../AizuCity/Player")
	_sync_mode()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo \
			and (event as InputEventKey).physical_keycode == KEY_H:
		visible = not visible
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	_sync_mode()
	if _hint != null:
		var active := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		if not active and _player != null and _player.has_method("is_web_look_active"):
			active = bool(_player.call("is_web_look_active"))
		_hint.visible = not active


func _sync_mode() -> void:
	if _mode_label == null:
		return
	var flying: bool = _player != null and bool(_player.get("flying"))
	if flying == _was_flying and _mode_label.text != "":
		return
	_was_flying = flying
	_mode_label.text = "Flying" if flying else "Walking"
	_mode_label.add_theme_color_override("font_color", FLY_COL if flying else WALK_COL)


func _build() -> void:
	var margin := MarginContainer.new()
	margin.name = "HudRoot"
	margin.position = Vector2(16, 16)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _box(PANEL_BG, Color(1, 1, 1, 0.14), 10, 14, 11, 14, 11))
	margin.add_child(panel)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)
	vbox.add_child(_label("CONTROLS", 11, DIM_COL))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 5)
	vbox.add_child(grid)
	for r in ROWS:
		grid.add_child(_keys(r[0]))
		grid.add_child(_label(r[1], 14, TEXT_COL))
	grid.add_child(_keys(["Mode"]))
	_mode_label = _label("", 14, WALK_COL)
	grid.add_child(_mode_label)
	_ignore_mouse(margin)


func _build_web_hint() -> void:
	# bottom-centre "click to play" prompt, shown while the browser hasn't locked the pointer
	_hint = Label.new()
	_hint.text = "Click to play — mouse will be captured"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hint.add_theme_font_size_override("font_size", 22)
	_hint.add_theme_color_override("font_color", TEXT_COL)
	_hint.add_theme_color_override("font_outline_color", Color(0.03, 0.05, 0.08, 0.95))
	_hint.add_theme_constant_override("outline_size", 8)
	_hint.anchor_left = 0.0
	_hint.anchor_right = 1.0
	_hint.anchor_top = 1.0
	_hint.anchor_bottom = 1.0
	_hint.offset_top = -104.0
	_hint.offset_bottom = -56.0
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hint)


func _keys(names: Array) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 4)
	for nm in names:
		var cap := PanelContainer.new()
		cap.add_theme_stylebox_override("panel", _box(KEY_BG, KEY_LINE, 4, 6, 1, 6, 2))
		cap.add_child(_label(String(nm), 13, TEXT_COL))
		hb.add_child(cap)
	return hb


func _label(text: String, size: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _box(bg: Color, border: Color, radius: int, ml: int, mt: int, mr: int, mb: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = ml
	sb.content_margin_top = mt
	sb.content_margin_right = mr
	sb.content_margin_bottom = mb
	return sb


func _ignore_mouse(n: Node) -> void:
	if n is Control:
		(n as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c in n.get_children():
		_ignore_mouse(c)
