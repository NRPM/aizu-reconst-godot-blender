extends CharacterBody3D
## First-person player: capsule collider + camera.
## Move with WASD or arrow keys, Shift sprints, F toggles fly mode (Q/E descend/ascend),
## Shift while flying doubles the fly speed. Mouse looks around (click to capture, Esc releases).

@export var walk_speed := 4.5
@export var sprint_speed := 9.0
@export var fly_speed_multiplier := 4.0     # fly speed = sprint_speed * 4
@export var fly_sprint_multiplier := 2.0    # Shift while flying doubles it
@export var gravity := 18.0
@export var mouse_sensitivity := 0.0022
@export var pitch_limit := 1.5

var flying := false
var _pitch := 0.0

@onready var _cam: Camera3D = $Camera3D


func _ready() -> void:
	_capture_mouse(true)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		rotate_y(-mm.relative.x * mouse_sensitivity)
		_pitch = clampf(_pitch - mm.relative.y * mouse_sensitivity, -pitch_limit, pitch_limit)
		_cam.rotation.x = _pitch
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		_capture_mouse(true)
	elif event is InputEventKey and event.pressed and not event.echo:
		var key := (event as InputEventKey).physical_keycode
		if key == KEY_F:
			_set_flying(not flying)
		elif key == KEY_ESCAPE:
			_capture_mouse(false)


func _capture_mouse(on: bool) -> void:
	if DisplayServer.get_name() == "headless":
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE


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
