@tool
extends Node3D
## Pedestrians along the sidewalks, OSM footpaths and the castle-park paths (res://data/people.json),
## rendered with the rigged low-poly people set (res://assets/people/*.glb, walk cycle).
## Lives under AizuCity, so local coordinates match the city data space (x east, z south).
## The path graph was built clear of every traffic lane / turn curve (car half width + 0.35 m),
## buildings (0.45 m), water (0.6 m) and the rail corridor (3.3 m), so walkers never share space with cars.

const DATA := "res://data/people.json"
const KINDS := ["casual_woman", "construction_worker", "elderly_woman", "police_officer", "salaryman", "student"]
const KIND_WEIGHTS := [18.0, 5.0, 9.0, 3.0, 20.0, 18.0]
const STRIDE_SPEED := 1.25   # metres per second covered by one 2 s walk cycle at time_scale 1
const CASTLE_BOOST := 2.5    # castle-park paths (kind 2) are CASTLE_BOOST times denser with walkers
const SPAWN_MIN_FRAC := 0.40 # walkers never spawn closer than this fraction of spawn_radius to the camera
const FAR_POP_DIST := 110.0  # in-view spawns are only allowed beyond this 3D distance from the camera
const DROP_FACTOR := 1.30    # beyond this x spawn_radius a walker is a despawn candidate...
const HARD_DROP_FACTOR := 1.90  # ...and is removed regardless of view beyond this x spawn_radius
const SPAWN_TRIES := 16      # rejection samples per frame (spawn points are drawn by path length)
const BlobShadow := preload("res://scripts/blob_shadow.gd")

@export var max_people := 150
@export_range(40.0, 400.0, 1.0) var spawn_radius := 170.0

var _nodes: PackedVector2Array = PackedVector2Array()
var _edges: Array = []      # {a, b, pts: PackedVector2Array, cum: PackedFloat32Array, len, kind, y}
var _adj: Array = []        # per node: Array of [edge_id, dir]
var _cum_w: PackedFloat32Array = PackedFloat32Array()   # cumulative weighted arclength per edge
var _total_w := 0.0           # total weighted arclength of all edges
var _blob_mm: MultiMesh
var _scenes: Array = []     # [{scene, anim_len}]
var _keep := Vector2.ZERO
var _rng := RandomNumberGenerator.new()
var _walkers: Array = []    # {node, ap, edge, dir, s, speed, len, pos}
var _built := false


func _ready() -> void:
	if OS.has_feature("web"):
		max_people = mini(max_people, 70)     # smaller crowd on the web build
	_build()


func _build() -> void:
	for ch in get_children(true):
		remove_child(ch)
		ch.free()
	_walkers.clear()
	_nodes = PackedVector2Array()
	_edges.clear()
	_adj.clear()
	_cum_w.clear()
	_total_w = 0.0
	_scenes.clear()
	_built = false
	if not FileAccess.file_exists(DATA):
		return
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	if data == null or not data.has("edges"):
		return
	for p in data["nodes"]:
		_nodes.append(Vector2(float(p[0]), float(p[1])))
		_adj.append([])
	_keep = Vector2(float(data["keep"][0]), float(data["keep"][1]))
	var raw_pts: Array = data["pts"]
	for e in data["edges"]:
		var a: int = int(e[0])
		var b: int = int(e[1])
		var start: int = int(e[2])
		var count: int = int(e[3])
		var pts := PackedVector2Array([_nodes[a]])
		for k in range(count):
			var q = raw_pts[start + k]
			pts.append(Vector2(float(q[0]), float(q[1])))
		pts.append(_nodes[b])
		var cum := PackedFloat32Array([0.0])
		var acc := 0.0
		for k in range(1, pts.size()):
			acc += pts[k - 1].distance_to(pts[k])
			cum.append(acc)
		if acc < 0.5:
			continue
		var eid: int = _edges.size()
		_edges.append({"a": a, "b": b, "pts": pts, "cum": cum, "len": acc, "kind": int(e[4]), "y": float(e[5])})
		_adj[a].append([eid, 1])
		_adj[b].append([eid, -1])
		_total_w += acc * (CASTLE_BOOST if int(e[4]) == 2 else 1.0)
		_cum_w.append(_total_w)
	for k in KINDS:
		var path: String = "res://assets/people/%s.glb" % k
		if not ResourceLoader.exists(path):
			continue
		var ps: PackedScene = load(path)
		var inst: Node = ps.instantiate()
		var ap: AnimationPlayer = inst.find_child("AnimationPlayer", true, false)
		var alen := 2.0
		if ap != null and ap.has_animation("Animation"):
			var anim: Animation = ap.get_animation("Animation")
			anim.loop_mode = Animation.LOOP_LINEAR
			alen = anim.length
		inst.free()
		_scenes.append({"scene": ps, "anim_len": alen})
	if _scenes.is_empty() or _edges.is_empty():
		return
	_rng.seed = 0x9E0F1E
	var bmm := MultiMesh.new()
	bmm.transform_format = MultiMesh.TRANSFORM_3D
	bmm.mesh = BlobShadow.make_quad(BlobShadow.make_material(0.55))
	bmm.instance_count = max_people
	bmm.visible_instance_count = 0
	var bmmi := MultiMeshInstance3D.new()
	bmmi.name = "blobs"
	bmmi.multimesh = bmm
	bmmi.layers = 4
	bmmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(bmmi, false, Node.INTERNAL_MODE_BACK)
	_blob_mm = bmm
	_built = true


func _camera() -> Camera3D:
	if Engine.is_editor_hint():
		var ei: Object = Engine.get_singleton(&"EditorInterface")
		if ei == null:
			return null
		return ei.get_editor_viewport_3d(0).get_camera_3d()
	return get_viewport().get_camera_3d()


func _set_walker_layers(n: Node) -> void:
	# layer 3 only: walkers stay out of the minimap camera (cull_mask 1) but show in the game / map cameras
	if n is VisualInstance3D:
		(n as VisualInstance3D).layers = 4
	for c in n.get_children():
		_set_walker_layers(c)


func _in_view(cam: Camera3D, p: Vector2, h: float) -> bool:
	return cam != null and cam.is_position_in_frustum(global_transform * Vector3(p.x, h, p.y))


func _sample(e: Dictionary, d: float) -> Array:
	var pts: PackedVector2Array = e["pts"]
	var cum: PackedFloat32Array = e["cum"]
	var dd: float = clampf(d, 0.0, e["len"])
	var lo := 0
	var hi := cum.size() - 1
	while lo + 1 < hi:
		var mid := (lo + hi) >> 1
		if cum[mid] <= dd:
			lo = mid
		else:
			hi = mid
	var seg: float = cum[lo + 1] - cum[lo]
	var f: float = 0.0 if seg <= 1e-5 else (dd - cum[lo]) / seg
	var tan: Vector2 = (pts[lo + 1] - pts[lo]).normalized()
	return [pts[lo].lerp(pts[lo + 1], f), tan]


func _pick_kind() -> int:
	var tot := 0.0
	for w in KIND_WEIGHTS:
		tot += w
	var r := _rng.randf() * tot
	for i in range(KIND_WEIGHTS.size()):
		r -= KIND_WEIGHTS[i]
		if r <= 0.0:
			return i
	return KIND_WEIGHTS.size() - 1


func _spawn(focus: Vector2, radius: float, cam: Camera3D) -> bool:
	# walkers are drawn uniformly along the whole path network (by arclength, castle paths weighted by
	# CASTLE_BOOST) and kept only when the point falls within the spawn disc around the camera, so the
	# density per metre of street is the same everywhere instead of clustering on a few blocks
	var eid := -1
	var s_poly := 0.0
	var pos := Vector2.ZERO
	var min_r: float = radius * SPAWN_MIN_FRAC
	for attempt in 24:
		var pick := _rng.randf() * _total_w
		var idx := _cum_w.bsearch(pick)
		if idx >= _edges.size():
			idx = _edges.size() - 1
		eid = idx
		var e: Dictionary = _edges[eid]
		s_poly = _rng.randf() * float(e["len"])
		pos = _sample(e, s_poly)[0]
		var d_focus: float = pos.distance_to(focus)
		if d_focus > radius or d_focus < min_r:
			eid = -1
			continue
		if _in_view(cam, pos, 1.0) and cam.global_position.distance_to(
				global_transform * Vector3(pos.x, 1.0, pos.y)) < FAR_POP_DIST:
			eid = -1  # in view and near: keep sampling for an off-screen / far spot
			continue
		break
	if eid < 0:
		return false
	for w in _walkers:
		if (w["pos"] as Vector2).distance_to(pos) < 1.3:
			return false
	var e: Dictionary = _edges[eid]
	var dir := 1.0 if _rng.randf() < 0.5 else -1.0
	var ki := _pick_kind()
	if ki >= _scenes.size():
		ki = _rng.randi_range(0, _scenes.size() - 1)
	var model: Dictionary = _scenes[ki]
	var node: Node3D = (model["scene"] as PackedScene).instantiate()
	add_child(node)
	_set_walker_layers(node)
	var ap: AnimationPlayer = node.find_child("AnimationPlayer", true, false)
	var castle: bool = int(e["kind"]) == 2
	var speed := _rng.randf_range(0.85, 1.25) if castle else _rng.randf_range(1.15, 1.55)
	if ap != null and ap.has_animation("Animation"):
		ap.play("Animation")
		ap.seek(_rng.randf() * float(model["anim_len"]), true)
		ap.speed_scale = speed / STRIDE_SPEED
	var wd := {"node": node, "ap": ap, "edge": eid, "dir": dir,
		"s": s_poly if dir > 0.0 else float(e["len"]) - s_poly, "speed": speed,
		"len": float(e["len"]), "pos": pos}
	_place(wd)
	_walkers.append(wd)
	return true


func _place(w: Dictionary) -> void:
	var e: Dictionary = _edges[int(w["edge"])]
	var d: float = float(w["s"]) if float(w["dir"]) > 0.0 else float(w["len"]) - float(w["s"])
	var sr := _sample(e, d)
	w["pos"] = sr[0]
	var t: Vector2 = (sr[1] as Vector2) * float(w["dir"])
	var node: Node3D = w["node"]
	node.position = Vector3((sr[0] as Vector2).x, float(e["y"]), (sr[0] as Vector2).y)
	node.rotation.y = atan2(t.x, t.y)


func _advance(w: Dictionary, delta: float, focus: Vector2, cam: Camera3D) -> bool:
	var e: Dictionary = _edges[int(w["edge"])]
	var s: float = float(w["s"]) + float(w["speed"]) * delta
	var e_len: float = float(w["len"])
	if s >= e_len:
		# arrived at the node: pick the next edge, preferring to walk on (not straight back)
		var dir: float = float(w["dir"])
		var node_id: int = int(e["b"]) if dir > 0.0 else int(e["a"])
		var pts: PackedVector2Array = e["pts"]
		var in_tan: Vector2 = (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized() * dir
		var cands: Array = []
		var weights: Array = []
		var total := 0.0
		for c in _adj[node_id]:
			if int(c[0]) == int(w["edge"]):
				continue
			var ce: Dictionary = _edges[int(c[0])]
			var cp: PackedVector2Array = ce["pts"]
			var cdir: float = float(c[1])
			var out_tan: Vector2 = ((cp[1] - cp[0]).normalized() if cdir > 0.0 else (cp[cp.size() - 2] - cp[cp.size() - 1]).normalized())
			var wt: float = 0.15 + pow(maxf(in_tan.dot(out_tan), 0.0), 3.0)
			cands.append(c)
			weights.append(wt)
			total += wt
		if total > 0.0:
			var pick := _rng.randf() * total
			var chosen: Array = cands[0]
			for i in range(cands.size()):
				pick -= float(weights[i])
				if pick <= 0.0:
					chosen = cands[i]
					break
			w["edge"] = int(chosen[0])
			w["dir"] = float(chosen[1])
			w["len"] = float(_edges[int(chosen[0])]["len"])
			w["s"] = s - e_len
		else:
			# dead end: turn around on the same edge (s counts from the node just reached)
			w["dir"] = -dir
			w["s"] = s - e_len
	else:
		w["s"] = s
	_place(w)
	# the new position after a turn-around must not exceed the edge
	if float(w["s"]) <= 0.0:
		w["s"] = 0.0
	# keep the walker until it is out of view (or beyond the hard radius) so nobody vanishes on screen
	var p: Vector2 = w["pos"]
	var d: float = p.distance_to(focus)
	if d <= spawn_radius * DROP_FACTOR:
		return true
	if d > spawn_radius * HARD_DROP_FACTOR:
		return false
	return _in_view(cam, p, 1.0)


func _process(delta: float) -> void:
	if not _built:
		if not Engine.is_editor_hint() and _edges.is_empty():
			_build()
		if not _built:
			return
	if delta <= 0.0:
		return
	var cam := _camera()
	if cam == null:
		return
	var local_cam: Vector3 = global_transform.affine_inverse() * cam.global_position
	var focus := Vector2(local_cam.x, local_cam.z)
	var radius: float = spawn_radius * 0.92
	for k in SPAWN_TRIES:
		if _walkers.size() >= max_people:
			break
		_spawn(focus, radius, cam)
	for i in range(_walkers.size() - 1, -1, -1):
		var w: Dictionary = _walkers[i]
		if not _advance(w, delta, focus, cam):
			(w["node"] as Node3D).queue_free()
			_walkers.remove_at(i)
	if _blob_mm != null:
		for i in range(_walkers.size()):
			var wn: Node3D = _walkers[i]["node"]
			var wp: Vector3 = wn.position
			var bb := Basis(Vector3.UP, wn.rotation.y) * Basis.from_scale(Vector3(1.05, 1.0, 0.85))
			_blob_mm.set_instance_transform(i, Transform3D(bb, Vector3(wp.x, wp.y + 0.03, wp.z)))
		_blob_mm.visible_instance_count = _walkers.size()


func get_walker_count() -> int:
	return _walkers.size()
