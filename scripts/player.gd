extends CharacterBody3D
## First-person player: capsule collider + camera.
## Move with WASD or arrow keys, Shift sprints, F toggles fly mode (Q/E descend/ascend),
## Shift while flying doubles the fly speed. Mouse looks around (click to capture, Esc releases).
## Position is clamped to the map boundary rectangle (scripts/boundary.gd) and the flight ceiling.

const Boundary := preload("res://scripts/boundary.gd")

@export var walk_speed := 4.5
@export var sprint_speed := 9.0
@export var fly_speed_multiplier := 4.0     # fly speed = sprint_speed * 4
@export var fly_sprint_multiplier := 2.0    # Shift while flying doubles it
@export var gravity := 18.0
@export var mouse_sensitivity := 0.0022
@export var pitch_limit := 1.5

var flying := false
var _pitch := 0.0
var _web_look := false          # web fallback mouse-look active (works even if pointer lock is blocked)
var _web_was_locked := false
var _web_can_lock := true
var _js_down_cb: JavaScriptObject

@onready var _cam: Camera3D = $Camera3D


func _ready() -> void:
	if OS.has_feature("web"):
		_install_web_pointer_lock()
	else:
		_capture_mouse(true)


func _process(_delta: float) -> void:
	if not OS.has_feature("web"):
		return
	# Input.mouse_mode on web queries the browser live (document.pointerLockElement === canvas)
	var locked := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if locked:
		_web_look = true
	elif _web_was_locked:
		_web_look = false            # browser released the lock (Esc) -> stop looking
	_web_was_locked = locked
	var can_lock := is_processing_unhandled_input()
	if can_lock != _web_can_lock:
		_web_can_lock = can_lock
		JavaScriptBridge.eval("window.__aizuCanLock = %s;" % ("true" if can_lock else "false"))


func _unhandled_input(event: InputEvent) -> void:
	var looking := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or (OS.has_feature("web") and _web_look)
	if event is InputEventMouseMotion and looking:
		var mm := event as InputEventMouseMotion
		rotate_y(-mm.relative.x * mouse_sensitivity)
		_pitch = clampf(_pitch - mm.relative.y * mouse_sensitivity, -pitch_limit, pitch_limit)
		_cam.rotation.x = _pitch
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED or OS.has_feature("web"):
			if OS.has_feature("web"):
				_web_look = true      # fallback: look works even if the browser blocks pointer lock
			_capture_mouse(true)
	elif event is InputEventKey and event.pressed and not event.echo:
		var key := (event as InputEventKey).physical_keycode
		if key == KEY_F:
			_set_flying(not flying)
		elif key == KEY_ESCAPE:
			_capture_mouse(false)


func is_web_look_active() -> bool:
	return _web_look


func _capture_mouse(on: bool) -> void:
	if DisplayServer.get_name() == "headless":
		return
	if not on:
		_web_look = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE


func _on_web_pointer_down(_args: Array) -> void:
	if _web_can_lock:
		_web_look = true


func _install_web_pointer_lock() -> void:
	# Ask for pointer lock straight from the DOM mousedown handler: the browser only honours
	# requestPointerLock() inside a real user gesture, and Godot's input dispatch can be late.
	# Also enable the GDScript mouse-look fallback from the same handler so the game stays
	# playable even if pointer lock is refused (e.g. restricted iframe policy).
	_js_down_cb = JavaScriptBridge.create_callback(_on_web_pointer_down)
	JavaScriptBridge.get_interface("window").__aizuOnDown = _js_down_cb
	JavaScriptBridge.eval("""
(function () {
	const c = document.getElementById('canvas') || document.querySelector('canvas');
	if (!c || window.__aizuLockInstalled) return;
	window.__aizuLockInstalled = true;
	window.__aizuCanLock = true;
	c.addEventListener('mousedown', function (ev) {
		if (ev.button !== 0 || window.__aizuCanLock === false) return;
		if (window.__aizuOnDown) window.__aizuOnDown();
		try {
			c.focus();
			if (document.pointerLockElement !== c) {
				const p = c.requestPointerLock();
				if (p && p.catch) p.catch(function () {});
			}
		} catch (e) {}
	}, true);
})();
""")


func _set_flying(on: bool) -> void:
	flying = on
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING if on else CharacterBody3D.MOTION_MODE_GROUNDED
	velocity = Vector3.ZERO


func _physics_process(delta: float) -> void:
	var move := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		move.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		move.y += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		move.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		move.x += 1.0
	var shift := Input.is_physical_key_pressed(KEY_SHIFT)

	if flying:
		var speed := sprint_speed * fly_speed_multiplier * (fly_sprint_multiplier if shift else 1.0)
		var cb := _cam.global_transform.basis
		var dir := cb.x * move.x + cb.z * move.y      # camera -Z is forward
		if Input.is_physical_key_pressed(KEY_E):
			dir.y += 1.0
		if Input.is_physical_key_pressed(KEY_Q):
			dir.y -= 1.0
		if dir.length_squared() > 0.001:
			dir = dir.normalized()
		velocity = dir * speed
		move_and_slide()
		_clamp_to_map(true)
		return

	var speed := sprint_speed if shift else walk_speed
	var b := global_transform.basis
	var dir := b.x * move.x + b.z * move.y
	dir.y = 0.0
	if dir.length_squared() > 0.001:
		dir = dir.normalized()
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= gravity * delta
	move_and_slide()
	_clamp_to_map(false)


func _clamp_to_map(flying_now: bool) -> void:
	var r: Rect2 = Boundary.RECT
	position.x = clampf(position.x, r.position.x, r.end.x)
	position.z = clampf(position.z, r.position.y, r.end.y)
	if flying_now:
		position.y = minf(position.y, Boundary.MAX_Y)
