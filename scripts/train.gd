@tool
extends Node3D
## One-man train: the 2-car set from res://assets/one_man_train.glb shuttling along the 只見線 main
## line (res://data/train.json). Lives under AizuCity, so local coordinates match the city data
## space. The cars stay coupled (lead_car towards the path end) and reverse at each terminus after
## a short dwell; wheels roll by distance travelled / radius.

const PATH_FILE := "res://data/train.json"
const MODEL := "res://assets/one_man_train.glb"
const BlobShadow := preload("res://scripts/blob_shadow.gd")
const CRUISE := 11.0          # m/s (~40 km/h)
const ACCEL := 0.9            # m/s^2
const BRAKE := 0.9            # m/s^2
const DWELL_TIME := 6.0       # pause at each terminus
const CAR_SPACING := 12.0     # centre-to-centre distance of the coupled cars
const HALF_LEN := 6.45        # half a car plus end margin to the terminus
const RAIL_Y := 0.255         # rail head height in the city
const WHEEL_BOTTOM := 0.28    # wheel bottom height in the model (root at 0)
const WHEEL_RADIUS := 0.42

var _pts := PackedVector2Array()
var _cum := PackedFloat32Array()
var _total := 0.0
var _cars: Array = []          # {node: Node3D, wheels: Array, s: float, dist: float}
var _speed := 0.0
var _dir := 1.0
var _dwell := 0.0
var _built := false


func _ready() -> void:
	_build()


func _build() -> void:
	for ch in get_children():
		remove_child(ch)
		ch.free()
	_cars.clear()
	_pts = PackedVector2Array()
	_pts.clear()
	_cum.clear()
	_built = false
	if not FileAccess.file_exists(PATH_FILE) or not ResourceLoader.exists(MODEL):
		return
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PATH_FILE))
	if data == null or not data.has("path") or (data["path"] as Array).size() < 2:
		return
	for p in data["path"]:
		_pts.append(Vector2(float(p[0]), float(p[1])))
	_cum.resize(_pts.size())
	var acc := 0.0
	_cum[0] = 0.0
	for k in range(1, _pts.size()):
		acc += _pts[k - 1].distance_to(_pts[k])
		_cum[k] = acc
	_total = acc
	var inst: Node = (load(MODEL) as PackedScene).instantiate()
	add_child(inst)
	for v in inst.get_children():
		if not (v is Node3D):
			continue
		var wheels: Array = []
		for ch in v.get_children():
			if ch is MeshInstance3D and String(ch.name).begins_with("wheel"):
				wheels.append(ch)
		_cars.append({"node": v, "wheels": wheels, "s": 0.0, "dist": 0.0})
	if _cars.size() < 2:
		return
	# start at the south end heading north (towards the path end): lead_car in front, trailer behind
	_cars[0]["s"] = HALF_LEN + CAR_SPACING
	_cars[1]["s"] = HALF_LEN
	_dir = 1.0
	_speed = CRUISE
	_dwell = 0.0
	var blob_mat := BlobShadow.make_material(0.5)
	var blob_mesh := BlobShadow.make_quad(blob_mat)
	for c in _cars:
		var bn := MeshInstance3D.new()
		bn.name = "blob_shadow"
		bn.mesh = blob_mesh
		bn.material_override = blob_mat
		bn.layers = 4
		bn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bn.position = Vector3(0.0, 0.13, 0.0)
		bn.scale = Vector3(3.7, 1.0, 14.6)
		(c["node"] as Node3D).add_child(bn)
	_built = true
	_update_cars()


func _sample(s: float) -> Vector2:
	if s <= 0.0:
		return _pts[0]
	if s >= _total:
		return _pts[_pts.size() - 1]
	var k := _cum.bsearch(s)
	if k <= 0:
		return _pts[0]
	var a := _pts[k - 1]
	var b := _pts[k]
	var seg := _cum[k] - _cum[k - 1]
	return a.lerp(b, (s - _cum[k - 1]) / maxf(seg, 1e-6))


func _tangent_at(s: float) -> Vector2:
	# central difference over +-3 m: smooth heading through the coarse polyline corners
	var a := _sample(maxf(s - 3.0, 0.0))
	var b := _sample(minf(s + 3.0, _total))
	var t := b - a
	return t.normalized() if t.length_squared() > 1e-8 else Vector2(0, 1)


func _update_cars() -> void:
	for c in _cars:
		var cs: float = c["s"]
		var pos := _sample(cs)
		var tan := _tangent_at(cs)  # cars always face the path-end direction (push-pull at termini)
		(c["node"] as Node3D).transform = Transform3D(Basis(Vector3.UP, atan2(tan.x, tan.y)),
			Vector3(pos.x, RAIL_Y - WHEEL_BOTTOM, pos.y))
		for w in c["wheels"]:
			(w as Node3D).rotation.x = float(c["dist"]) / WHEEL_RADIUS


func _process(delta: float) -> void:
	if not _built or delta <= 0.0:
		return
	if _dwell > 0.0:
		_dwell -= delta
		if _dwell <= 0.0:
			_dir = -_dir
		return
	# the front car of travel: lead_car (0) heading towards the path end, trailer_car (1) coming back
	var front: Dictionary = _cars[0] if _dir > 0.0 else _cars[1]
	var limit_s: float = (_total - HALF_LEN) if _dir > 0.0 else HALF_LEN
	var room: float = absf(limit_s - float(front["s"]))
	var target: float = minf(CRUISE, sqrt(2.0 * BRAKE * maxf(room, 0.0)))
	_speed = move_toward(_speed, target, (ACCEL if target > _speed else BRAKE) * delta)
	var step: float = minf(_speed * delta, room)
	if step > 0.0:
		for c in _cars:
			c["s"] = float(c["s"]) + _dir * step
			c["dist"] = float(c["dist"]) + _dir * step
		if step >= room - 0.0001:
			_speed = 0.0
	_update_cars()
	if absf(limit_s - float(front["s"])) <= 0.05:
		_dwell = DWELL_TIME
