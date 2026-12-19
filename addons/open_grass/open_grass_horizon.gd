class_name OpenGrassHorizon
extends RefCounted
## What the camera cannot see past. For each direction round it and each distance, the steepest slope up to the ground there
## ((height - camera height) / distance). A tile whose tallest blade stays under that slope is hidden behind the terrain.
## The table is built in slices from a camera position, so walking never costs a frame. Tiles are tested against the
## position it was built for: RESERVE and MARGIN make the test err on the side of drawing.

const AZIMUTHS := 128
const DISTANCES := 48
## Ground samples per distance bin: ridges narrower than a bin still count.
const SAMPLES_PER_BIN := 2
## Metres the camera may be from the table's position before it is not trusted.
const RESERVE := 3.0
## Metres the camera walks before a new table is built.
const REBUILD_DISTANCE := 1.5
## Added to a tile's slope, so a tile skimming the horizon is drawn.
const MARGIN := 0.03

var origin := Vector3.ZERO ## camera position the table was built for
var step := 2.0 ## metres per distance bin
var valid := false
## slopes[azimuth * DISTANCES + k]: steepest slope of the ground up to (k + 1) * step metres away
var slopes := PackedFloat32Array()

## The table as a texture image: DISTANCES wide, AZIMUTHS high, one float each.
func image() -> Image:
	return Image.create_from_data(DISTANCES, AZIMUTHS, false, Image.FORMAT_RF, slopes.to_byte_array())

var _next := PackedFloat32Array()
var _next_origin := Vector3.ZERO
var _next_step := 2.0
var _row := AZIMUTHS # next azimuth to build; AZIMUTHS: nothing being built

func _init() -> void:
	slopes.resize(AZIMUTHS * DISTANCES)
	_next.resize(AZIMUTHS * DISTANCES)

func invalidate() -> void:
	valid = false
	_row = AZIMUTHS

func building() -> bool:
	return _row < AZIMUTHS

## True if the table is too old or too far from here, and no new one is being built.
func wants_update(at: Vector3) -> bool:
	return not building() and (not valid or at.distance_to(origin) > REBUILD_DISTANCE)

## Whether tiles may be tested against the table from this camera position.
func trusts(at: Vector3) -> bool:
	return valid and at.distance_to(origin) <= RESERVE

## Starts a table for this position, seeing as far as reach metres.
func begin(at: Vector3, reach: float) -> void:
	_next_origin = at
	_next_step = maxf(reach, 8.0) / DISTANCES
	_row = 0

## Builds some directions of the table; ground is a Callable (x, z) -> world height. True when the table was finished.
func build(ground: Callable, rows: int) -> bool:
	var last := mini(_row + rows, AZIMUTHS)
	for a in range(_row, last):
		var angle := (a + 0.5) / AZIMUTHS * TAU
		var dx := cos(angle)
		var dz := sin(angle)
		var run := -INF
		for k in DISTANCES:
			for j in SAMPLES_PER_BIN:
				var d := (k + (j + 1.0) / SAMPLES_PER_BIN) * _next_step
				var h: float = ground.call(_next_origin.x + dx * d, _next_origin.z + dz * d)
				run = maxf(run, (h - _next_origin.y) / d)
			_next[a * DISTANCES + k] = run
	_row = last
	if _row < AZIMUTHS:
		return false
	var done := slopes
	slopes = _next
	_next = done
	origin = _next_origin
	step = _next_step
	valid = true
	return true

## True if everything in this square of the world (x, z) up to this height is behind the terrain.
func hides(square: Rect2, top: float) -> bool:
	var ox := origin.x
	var oz := origin.z
	var nx := clampf(ox, square.position.x, square.end.x) - ox
	var nz := clampf(oz, square.position.y, square.end.y) - oz
	var near := sqrt(nx * nx + nz * nz) - RESERVE
	# only the ground that is surely nearer than the square can hide it
	var k := mini(floori(near / step) - 1, DISTANCES - 1)
	if k < 0:
		return false
	var far := 0.0
	var base := atan2(square.get_center().y - oz, square.get_center().x - ox)
	var lo := 0.0
	var hi := 0.0
	for corner in 4:
		var cx := square.position.x if (corner & 1) == 0 else square.end.x
		var cz := square.position.y if (corner & 2) == 0 else square.end.y
		far = maxf(far, Vector2(cx - ox, cz - oz).length())
		var turn := angle_difference(base, atan2(cz - oz, cx - ox))
		lo = minf(lo, turn)
		hi = maxf(hi, turn)
	# a tile above the camera is steepest at its near edge, one below it at its far edge
	var rise := top - origin.y
	var slope := maxf(rise / maxf(near, 1.0), rise / (far + RESERVE)) + MARGIN
	var pad := atan2(RESERVE, near + RESERVE) + TAU / AZIMUTHS
	var first := floori((base + lo - pad) / TAU * AZIMUTHS)
	var last := floori((base + hi + pad) / TAU * AZIMUTHS)
	for a in range(first, last + 1):
		if slope >= slopes[posmod(a, AZIMUTHS) * DISTANCES + k]:
			return false
	return true
