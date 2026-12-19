class_name OpenGrassTrails
extends RefCounted
## Where the grass was trodden: a square window of cells that wraps around the camera. A cell holds the direction the grass lies,
## how flat it is and when it was pressed, so nothing is written while it recovers.

const CELLS := 256

var size := 128.0 ## metres across
var recovery := 40.0 ## seconds to stand up again, 0 = never
var now := 1.0
var image := Image.create_empty(CELLS, CELLS, false, Image.FORMAT_RGBAF)
var texture: ImageTexture = ImageTexture.create_from_image(image)
var changed := false
var _origin := Vector2i(-CELLS / 2, -CELLS / 2) # world cell at the window's lowest corner

func cell() -> float:
	return size / CELLS

func center() -> Vector2:
	return Vector2(_origin + Vector2i(CELLS / 2, CELLS / 2)) * cell()

func clear() -> void:
	image.fill(Color(0, 0, 0, 0))
	changed = true

## Moves the window with the focus, forgetting the cells that fall out of it.
func follow(focus: Vector2) -> void:
	var want := Vector2i((focus / cell()).floor()) - Vector2i(CELLS / 2, CELLS / 2)
	var d := want - _origin
	if maxi(absi(d.x), absi(d.y)) < 8:
		return
	if maxi(absi(d.x), absi(d.y)) >= CELLS:
		clear()
	else:
		for i in absi(d.x):
			var x := _origin.x + i if d.x > 0 else _origin.x + CELLS - 1 - i
			image.fill_rect(Rect2i(posmod(x, CELLS), 0, 1, CELLS), Color(0, 0, 0, 0))
		for i in absi(d.y):
			var y := _origin.y + i if d.y > 0 else _origin.y + CELLS - 1 - i
			image.fill_rect(Rect2i(0, posmod(y, CELLS), CELLS, 1), Color(0, 0, 0, 0))
		changed = true
	_origin = want

## Presses a disc flat. A zero direction lays the grass outwards from the middle (a blast, a landing).
func stamp(at: Vector2, radius: float, direction := Vector2.ZERO, strength := 1.0) -> void:
	var c := cell()
	var low := Vector2i(((at - Vector2(radius, radius)) / c).floor()).max(_origin)
	var high := Vector2i(((at + Vector2(radius, radius)) / c).floor()).min(_origin + Vector2i(CELLS - 1, CELLS - 1))
	for y in range(low.y, high.y + 1):
		for x in range(low.x, high.x + 1):
			var out := (Vector2(x, y) + Vector2(0.5, 0.5)) * c - at
			var d := out.length()
			var k := strength * (1.0 - smoothstep(radius * 0.6, radius + c * 0.5, d))
			var px := posmod(x, CELLS)
			var py := posmod(y, CELLS)
			if k <= 0.01 or k < _amount(image.get_pixel(px, py)) - 0.05:
				continue
			var dir := out / maxf(d, 0.001)
			if direction != Vector2.ZERO:
				dir = (direction + dir * 0.35).normalized()
			image.set_pixel(px, py, Color(dir.x, dir.y, k, now))
			changed = true

## 0 standing, 1 flat.
func amount_at(at: Vector2) -> float:
	var p := Vector2i((at / cell()).floor())
	if p.x < _origin.x or p.y < _origin.y or p.x >= _origin.x + CELLS or p.y >= _origin.y + CELLS:
		return 0.0
	return _amount(image.get_pixel(posmod(p.x, CELLS), posmod(p.y, CELLS)))

func _amount(v: Color) -> float:
	if v.b <= 0.0:
		return 0.0
	return v.b if recovery <= 0.0 else v.b * (1.0 - smoothstep(recovery * 0.4, recovery, now - v.a))

func upload() -> void:
	if changed:
		changed = false
		texture.update(image)
