@tool
extends Node3D
## Ambient traffic: cars from res://assets/cars.glb drive the lane graph in res://data/traffic.json
## (built offline by build_traffic_graph.py: nodes + directed lane edges with left-hand offsets).
## Kinematic lane simulation (no physics): junctions are joined with cubic Bézier turns, cars
## yield before the junction until their turn's nodes are reserved, keep following gaps and wait
## for a clear gap in the target lane, so they never overlap. One MultiMesh per vehicle type.
## The node lives under AizuCity so its local coordinates match the city data space.

const ROAD_Y := 0.092           # carriageway surface is 0.090
const CELL := 100.0
const RNG_SEED := 0xCA25
const HEADWAY := 1.2            # seconds of following distance at speed
const MIN_GAP := 0.8            # bumper gap where the car comes to rest
const MAX_STEER := 0.6          # front wheel steering clamp (rad)
const STEER_RATE := 12.0        # steering smoothing (1/s)
const EXIT_MIN_GAP := 0.4       # free bumper gap required on the target lane before entering a turn
const RES_CLEAR_DIST := 8.0     # hold the junction reservation until this far past the curve end
const RES_HOLD_TIME := 2.5      # ...or this long (a car stuck in a queue right after a turn must let go)
const REROUTE_AFTER := 9.0      # seconds blocked at a stop line before trying another allowed exit
const VANISH_AFTER := 28.0      # seconds blocked before removing the car (deadlock breaker, ring gridlock)
const CROSS_GAP := 2.6          # front bumper distance kept before the rail centre at level crossings
const TRAIN_WARN := 90.0        # a crossing closes this far ahead of the approaching train's front (~8 s at cruise;
								# covers a car accelerating from the stop line and clearing the rails on a slow turn)
const TRAIN_CLEAR := 4.0        # ...and opens once the train's rear is this far past it
const TRAIN_HALF := 6.0         # half length of a train car (+ margin) along the rail path
const ACCEL := 3.0
const BRAKE := 8.0
const STOP_MARGIN := 3.0        # front bumper distance kept before the junction lane end (clear of turning sweeps)
const SPAWN_MIN_FRAC := 0.40    # cars never spawn closer than this fraction of spawn_radius to the camera
const FAR_POP_DIST := 170.0     # in-view spawns are only allowed beyond this 3D distance from the camera
const DROP_FACTOR := 1.30       # beyond this x spawn_radius a car is a despawn candidate...
const HARD_DROP_FACTOR := 1.90  # ...and it is removed regardless of view beyond this x spawn_radius
const TURN_LAT_ACCEL := 4.5     # lateral acceleration budget (m/s²) -> turn speed limit
const TURN_NODE_R := 9.0        # junction nodes reserved around a turning car's curve
const CURVE_SAMPLES := 16       # arclength samples per turn curve
const BlobShadow := preload("res://scripts/blob_shadow.gd")

@export var data_path := "res://data/traffic.json"
@export var cars_path := "res://assets/cars.glb"
@export_range(8, 2000, 1) var max_cars := 80
@export_range(40.0, 600.0, 1.0) var spawn_radius := 320.0
@export var mix := {
	"hatchback": 24.0, "sedan": 20.0, "suv": 12.0, "taxi": 9.0, "pickup": 8.0,
	"box_truck": 8.0, "dump_truck": 4.0, "cement_mixer": 3.0, "police": 3.0,
	"ambulance": 3.0, "fire_truck": 2.0, "excavator": 1.0,
}

var _rng := RandomNumberGenerator.new()
var _node_pos := PackedVector2Array()
var _out_edges: Array = []        # node id -> Array of outgoing directed edge ids
var _edges: Array = []            # directed lane edges {from,to,dir,w,speed,max_width,start,end,path_len}
var _grid: Dictionary = {}        # Vector2i cell -> Array of directed edge ids
var _types: Array = []            # {name, mm, pool, count, width, length, wheels}
var _cars: Array = []             # active cars
var _car_seq := 0
var _node_resv: Array = []        # node id -> car id holding the junction (-1 = free)
var _by_edge: Dictionary = {}     # edge id -> car indices sorted by s (rebuilt per frame)
var _curves_from: Dictionary = {} # edge id -> car indices in its outgoing turn
var _curves_to: Dictionary = {}   # edge id -> car indices in turns entering it
var _bans: Dictionary = {}        # e_in*100000+e_out -> true: turn curve sweeps into a building
var _crossings: Dictionary = {}   # edge id -> Array of Vector2(s on lane, s on rail path)
var _rail_turn: Dictionary = {}    # e_in*100000+e_out -> Array of rail arclengths (turn sweeps the rails)
var _train_lo := INF              # closed rail arclength interval while the train passes crossings
var _train_hi := -INF
var _built := false


func _ready() -> void:
	if OS.has_feature("web"):
		max_cars = mini(max_cars, 60)         # fewer cars in the web build
	_build()


func _build() -> void:
	for c in get_children(true):
		remove_child(c)
		c.free()
	_types.clear()
	_cars.clear()
	_node_pos = PackedVector2Array()
	_out_edges.clear()
	_edges.clear()
	_grid.clear()
	_node_resv.clear()
	_bans.clear()
	_crossings.clear()
	_rail_turn.clear()
	_train_lo = INF
	_train_hi = -INF
	_by_edge.clear()
	_curves_from.clear()
	_curves_to.clear()
	_car_seq = 0
	_built = false
	if not FileAccess.file_exists(data_path) or not ResourceLoader.exists(cars_path):
		return
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(data_path))
	if data == null or not data.has("edges") or not data.has("nodes"):
		return

	# ---- lane graph: nodes + directed edges [from,to,dirx,dirz,sx,sz,ex,ez,plen,max_width,speed,w] ----
	for pt in data["nodes"]:
		_node_pos.append(Vector2(pt[0], pt[1]))
		_out_edges.append([])
	for a in data["edges"]:
		var start := Vector2(a[4], a[5])
		var end := Vector2(a[6], a[7])
		var eid: int = _edges.size()
		_edges.append({
			"from": int(a[0]), "to": int(a[1]), "dir": Vector2(a[2], a[3]),
			"start": start, "end": end, "path_len": float(a[8]),
			"max_width": float(a[9]), "speed": float(a[10]), "w": float(a[11]),
		})
		_out_edges[int(a[0])].append(eid)
		var mid: Vector2 = (start + end) * 0.5
		var cell := Vector2i(floori(mid.x / CELL), floori(mid.y / CELL))
		if not _grid.has(cell):
			_grid[cell] = []
		_grid[cell].append(eid)
	_node_resv.resize(_node_pos.size())
	_node_resv.fill(-1)
	for b in data.get("bans", []):
		_bans[int(b[0]) * 100000 + int(b[1])] = true
	for k in data.get("crossings", {}):
		var crs: Array = []
		for cr in data["crossings"][k]:
			crs.append(Vector2(float(cr[0]), float(cr[1])))
		_crossings[int(k)] = crs
	for k in data.get("rail_turns", {}):
		var rl: Array = []
		for rs in data["rail_turns"][k]:
			rl.append(float(rs))
		_rail_turn[int(k)] = rl

	# ---- vehicle models from the cars glb: root node = vehicle, children "body" + "wheel_*" ----
	var cars_ps: PackedScene = load(cars_path)
	if cars_ps == null:
		return
	var inst: Node = cars_ps.instantiate()
	var models := {}
	for v in inst.get_children():
		if not (v is Node3D):
			continue
		var body_mesh: Mesh = null
		var wheels: Array = []
		for ch in v.get_children():
			if not (ch is MeshInstance3D) or ch.mesh == null:
				continue
			var cname := String(ch.name)
			if cname.begins_with("body"):
				body_mesh = ch.mesh
			elif cname.begins_with("wheel"):
				var wb: AABB = ch.mesh.get_aabb()
				wheels.append({
					"mesh": ch.mesh, "xf": (ch as Node3D).transform,
					"radius": maxf(maxf(wb.size.y, wb.size.z) * 0.5, 0.05),
				})
		if body_mesh != null and not wheels.is_empty():
			models[String(v.name)] = {"body": body_mesh, "wheels": wheels}
	inst.free()
	var total_w := 0.0
	for k in mix:
		total_w += float(mix[k])
	if total_w <= 0.0:
		return

	# ---- one MultiMesh per vehicle type for the body, one per wheel slot for the wheels ----
	var blob_mat: StandardMaterial3D = BlobShadow.make_material(0.5)
	var blob_quad: PlaneMesh = BlobShadow.make_quad(blob_mat)
	_rng.seed = RNG_SEED
	for name in mix:
		if float(mix[name]) <= 0.0 or not models.has(name):
			continue
		var model: Dictionary = models[name]
		var body_mesh: Mesh = model["body"]
		var aabb: AABB = body_mesh.get_aabb()
		var pool: int = maxi(1, int(round(max_cars * float(mix[name]) / total_w)))
		var mm := _new_mm("mm_" + String(name), body_mesh, pool)
		var blob_mm := MultiMesh.new()
		blob_mm.transform_format = MultiMesh.TRANSFORM_3D
		blob_mm.mesh = blob_quad
		blob_mm.instance_count = pool
		blob_mm.visible_instance_count = 0
		var blob_mmi := MultiMeshInstance3D.new()
		blob_mmi.name = "blob_" + String(name)
		blob_mmi.multimesh = blob_mm
		blob_mmi.material_override = blob_mat
		blob_mmi.layers = 4
		blob_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(blob_mmi, false, Node.INTERNAL_MODE_BACK)
		var wheel_slots: Array = []
		var model_wheels: Array = model["wheels"]
		var steer_ok: bool = String(name) != "excavator"
		var front_z := -INF
		var rear_z := INF
		for wi in range(model_wheels.size()):
			var wd: Dictionary = model_wheels[wi]
			var wlocal: Transform3D = wd["xf"]
			front_z = maxf(front_z, wlocal.origin.z)
			rear_z = minf(rear_z, wlocal.origin.z)
			wheel_slots.append({
				"mm": _new_mm("mm_%s_w%d" % [String(name), wi], wd["mesh"], pool),
				"xf": wlocal, "radius": wd["radius"], "front": wlocal.origin.z > 0.05,
			})
		_types.append({
			"name": String(name), "mm": mm, "pool": pool, "count": 0,
			"width": aabb.size.x, "length": aabb.size.z, "wheels": wheel_slots,
			"steer": steer_ok, "wheelbase": maxf(front_z - rear_z, 0.5),
			"blob": blob_mm, "blob_scale": Vector3(aabb.size.x * 1.25 + 0.35, 1.0, aabb.size.z * 1.18 + 0.45),
			"allowed": _allowed_edges(aabb.size.z * 2.0 + 1.0, aabb.size.x),
		})
	_built = true


## Lanes this vehicle class can use, reduced to the greatest set in which every lane has a legal
## continuation: an unbanned forward lane, or a U-turn at a dead end whose reverse lane continues.
func _allowed_edges(need: float, width: float) -> Dictionary:
	var allowed := {}
	for j in range(_edges.size()):
		var e: Dictionary = _edges[j]
		if e["path_len"] >= need and e["max_width"] >= width:
			allowed[j] = true
	var changed := true
	while changed:
		changed = false
		for j in allowed.keys():
			var e: Dictionary = _edges[j]
			var ok := false
			for k in _out_edges[e["to"]]:
				if not allowed.has(k) or _edges[k]["to"] == e["from"]:
					continue
				if not _bans.has(j * 100000 + k):
					ok = true
					break
			if not ok:
				# dead end for this vehicle: a U-turn is fine only if the reverse lane itself
				# continues somewhere (no back-and-forth ping-pong on isolated stubs)
				for k in _out_edges[e["to"]]:
					if _edges[k]["to"] != e["from"] or not allowed.has(k) or _bans.has(j * 100000 + k):
						continue
					for m in _out_edges[_edges[k]["to"]]:
						if m == j or not allowed.has(m) or _edges[m]["to"] == k:
							continue
						if not _bans.has(k * 100000 + m):
							ok = true
							break
					if ok:
						break
			if not ok:
				allowed.erase(j)
				changed = true
	return allowed


func _new_mm(node_name: String, mesh: Mesh, pool: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = pool
	mm.visible_instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.layers = 4          # layer 3 only: kept out of the minimap camera (cull_mask 1), visible to the game/map cameras
	add_child(mmi, false, Node.INTERNAL_MODE_BACK)
	return mm


static func _bez(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var u := 1.0 - t
	return p0 * (u * u * u) + p1 * (3.0 * u * u * t) + p2 * (3.0 * u * t * t) + p3 * (t * t * t)


static func _bez_tan(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var u := 1.0 - t
	var tg: Vector2 = (p1 - p0) * (3.0 * u * u) + (p2 - p1) * (6.0 * u * t) + (p3 - p2) * (3.0 * t * t)
	return tg.normalized() if tg.length_squared() > 1e-8 else Vector2(1, 0)


func _turn_curve(e_in: int, e_out: int) -> Dictionary:
	var ei: Dictionary = _edges[e_in]
	var eo: Dictionary = _edges[e_out]
	var p0: Vector2 = ei["end"]
	var p3: Vector2 = eo["start"]
	var d_in: Vector2 = ei["dir"]
	var d_out: Vector2 = eo["dir"]
	var span: float = p0.distance_to(p3)
	if span < 0.05:
		return {"p0": p0, "p1": p0, "p2": p3, "p3": p3, "pts": PackedVector2Array([p0, p3]),
			"cum": PackedFloat32Array([0.0, 0.0]), "len": 0.0, "vmax": 100.0, "nodes": [eo["from"]]}
	var ang: float = acos(clampf(d_in.dot(d_out), -1.0, 1.0))
	var p1: Vector2
	var p2: Vector2
	# corner turn: quadratic Bézier whose control point is the intersection of the two lane tangents
	# (expressed as an equivalent cubic Bézier) — curvature stays gentle and symmetric even when the
	# lane offsets of the two roads differ.
	var cross: float = d_in.x * d_out.y - d_in.y * d_out.x
	var shaped := false
	if absf(cross) > 0.05 and ang > deg_to_rad(8.0):
		var rel: Vector2 = p3 - p0
		var t_in: float = (rel.x * d_out.y - rel.y * d_out.x) / cross
		if t_in > 0.3:
			var q: Vector2 = p0 + d_in * t_in
			if (p3 - q).dot(d_out) > 0.3:
				p1 = p0 + (q - p0) * (2.0 / 3.0)
				p2 = p3 + (q - p3) * (2.0 / 3.0)
				shaped = true
	if not shaped:
		# straight / lane-shift: chord-proportional handles; sharp turns: circular-arc handles
		var k: float = clampf(span * 0.35, 0.3, 6.0)
		if ang > deg_to_rad(8.0):
			var radius: float = span / (2.0 * sin(ang * 0.5))
			k = clampf((4.0 / 3.0) * tan(ang * 0.25) * radius, 0.2, 8.0)
		p1 = p0 + d_in * k
		p2 = p3 - d_out * k
	# arclength samples so cars move along the curve at constant speed
	var pts := PackedVector2Array([p0])
	var cum := PackedFloat32Array([0.0])
	var prev := p0
	var acc := 0.0
	for n in range(1, CURVE_SAMPLES + 1):
		var pt: Vector2 = _bez(p0, p1, p2, p3, float(n) / float(CURVE_SAMPLES))
		acc += prev.distance_to(pt)
		pts.append(pt)
		cum.append(acc)
		prev = pt
	var length: float = maxf(acc, 0.05)
	# slow down for sharp turns: lateral acceleration = v² * curvature (use the peak curvature)
	var kappa_max := 0.0
	var prev_a := atan2(d_in.x, d_in.y)
	for i in range(1, CURVE_SAMPLES + 1):
		var tv: Vector2 = _bez_tan(p0, p1, p2, p3, float(i) / float(CURVE_SAMPLES))
		var a := atan2(tv.x, tv.y)
		var ds: float = cum[i] - cum[i - 1]
		if ds > 1e-4:
			kappa_max = maxf(kappa_max, absf(wrapf(a - prev_a, -PI, PI)) / ds)
		prev_a = a
	var vturn: float = sqrt(TURN_LAT_ACCEL / kappa_max) if kappa_max > 1e-4 else 100.0
	var mid: Vector2 = _bez(p0, p1, p2, p3, 0.5)
	var nodes: Array = []
	for nid in range(_node_pos.size()):
		var np: Vector2 = _node_pos[nid]
		if np.distance_to(p0) < TURN_NODE_R or np.distance_to(p3) < TURN_NODE_R or np.distance_to(mid) < TURN_NODE_R:
			nodes.append(nid)
	return {"p0": p0, "p1": p1, "p2": p2, "p3": p3, "pts": pts, "cum": cum, "len": length,
		"vmax": clampf(vturn, 1.5, 100.0), "nodes": nodes}


## Position and heading at arclength d along a turn curve: [Vector2 pos, Vector2 tangent].
func _curve_sample(curve: Dictionary, d: float) -> Array:
	var cum: PackedFloat32Array = curve["cum"]
	var pts: PackedVector2Array = curve["pts"]
	var dd: float = clampf(d, 0.0, float(cum[cum.size() - 1]))
	var lo := 0
	var hi := cum.size() - 1
	while lo + 1 < hi:
		var mid := (lo + hi) >> 1
		if cum[mid] <= dd:
			lo = mid
		else:
			hi = mid
	var seg: float = cum[lo + 1] - cum[lo]
	var f: float = 0.0 if seg <= 1e-6 else (dd - cum[lo]) / seg
	var t: float = lerpf(float(lo), float(lo + 1), f) / float(cum.size() - 1)
	return [pts[lo].lerp(pts[lo + 1], f), _bez_tan(curve["p0"], curve["p1"], curve["p2"], curve["p3"], t)]


func _camera() -> Camera3D:
	if Engine.is_editor_hint():
		var ei: Object = Engine.get_singleton(&"EditorInterface")
		if ei == null:
			return null
		var cam: Camera3D = ei.get_editor_viewport_3d(0).get_camera_3d()
		return cam
	return get_viewport().get_camera_3d()


func _in_view(cam: Camera3D, p: Vector2, h: float) -> bool:
	return cam != null and cam.is_position_in_frustum(global_transform * Vector3(p.x, h, p.y))


func _choose_next(c: Dictionary) -> void:
	# Only lanes of this type's allowed set are candidates (they fit the car and always have a
	# legal way out); if no forward lane is allowed, turn around on the same road. The car never
	# rolls into a lane it cannot leave (that used to deadlock junctions / overlap oncoming lanes).
	var e_id: int = c["edge"]
	var e: Dictionary = _edges[e_id]
	var cands: Array = _out_edges[e["to"]]
	var allowed: Dictionary = _types[int(c["type"])]["allowed"]
	var total := 0.0
	var weights: Array = []
	var reverse_id := -1
	var reverse_ok := false
	for j in cands:
		var ce: Dictionary = _edges[j]
		var w := 0.0
		if ce["to"] == e["from"]:
			reverse_id = j
			reverse_ok = allowed.has(j) and not _bans.has(e_id * 100000 + j)
		elif allowed.has(j) and not _bans.has(e_id * 100000 + j):
			w = 0.15 + pow(maxf(e["dir"].dot(ce["dir"]), 0.0), 3.0)
		weights.append(w)
		total += w
	if total <= 0.0 and reverse_ok:
		for i in range(cands.size()):
			if cands[i] == reverse_id:
				weights[i] = 1.0
				total = 1.0
				break
	if total <= 0.0:
		# dead-end fallback: prefer unbanned forward lanes, then any unbanned lane, never a banned turn
		weights.clear()
		for j in cands:
			var ce: Dictionary = _edges[j]
			var w := 0.0
			if ce["to"] != e["from"] and not _bans.has(e_id * 100000 + j):
				w = 0.15 + pow(maxf(e["dir"].dot(ce["dir"]), 0.0), 3.0)
			weights.append(w)
			total += w
		if total <= 0.0:
			weights.clear()
			for j in cands:
				var ce: Dictionary = _edges[j]
				var w := 0.0 if _bans.has(e_id * 100000 + j) else 0.15 + pow(maxf(e["dir"].dot(ce["dir"]), 0.0), 3.0)
				weights.append(w)
				total += w
		if total <= 0.0:
			weights.clear()
			for j in cands:
				weights.append(1.0)
			total = float(cands.size())
	var pick := _rng.randf() * total
	var chosen: int = cands[0]
	var acc := 0.0
	for i in range(cands.size()):
		acc += weights[i]
		if pick <= acc or i == cands.size() - 1:
			chosen = cands[i]
			break
	c["next_e"] = chosen
	c["curve"] = _turn_curve(e_id, chosen)


func _crossing_closed(rail_s: float) -> bool:
	return _train_lo < INF and rail_s >= _train_lo and rail_s <= _train_hi


func _first_on_edge(edge_id: int) -> Variant:
	if _by_edge.has(edge_id):
		var lst: Array = _by_edge[edge_id]
		if lst.size() > 0:
			return _cars[lst[0]]
	return null


## True while the train keeps this car from crossing the rails: a crossing ahead on its lane, a
## crossing right at the start of the target lane, or a turn that sweeps over the rails itself.
func _train_blocks(c: Dictionary) -> bool:
	for cr in _crossings.get(int(c["edge"]), []):
		if float(cr.x) > float(c["s"]) and _crossing_closed(float(cr.y)):
			return true
	var nxt_e: int = int(c["next_e"])
	for cr in _crossings.get(nxt_e, []):
		if float(cr.x) - float(c["half"]) - CROSS_GAP < 0.3 and _crossing_closed(float(cr.y)):
			return true
	for rs in _rail_turn.get(int(c["edge"]) * 100000 + nxt_e, []):
		if _crossing_closed(rs):
			return true
	return false


## True when every node in the curve's reservation set is free for this car: not held by another
## turning car and not occupied by traffic inside the junction zone of another edge.
func _can_enter(c: Dictionary) -> bool:
	for n in c["curve"].get("nodes", []):
		var r: int = _node_resv[n]
		if r != -1 and r != c["id"]:
			return false
	if _train_blocks(c):
		return false
	var nxt_e: int = int(c["next_e"])
	# don't block the box: the target lane must have room to stop for this car's curve-exit speed
	var first: Variant = _first_on_edge(nxt_e)
	if first != null:
		var need_gap: float = EXIT_MIN_GAP
		var dot: float = (_edges[int(c["edge"])]["dir"] as Vector2).dot(_edges[nxt_e]["dir"])
		if dot < 0.94:
			# actual turn: the lane must have room to stop for this car's curve-exit speed
			var v_exit: float = minf(float(_edges[nxt_e]["speed"]), float(c["curve"].get("vmax", 100.0)))
			var v_first: float = minf(float(first["speed"]), v_exit)
			need_gap += maxf(v_exit * v_exit - v_first * v_first, 0.0) / (2.0 * BRAKE)
		if float(first["s"]) - float(c["half"]) - float(first["half"]) < need_gap:
			return false
	return true


func _acquire(c: Dictionary) -> void:
	_release(c)  # drop any leftover hold from the previous turn before reserving the next junction
	var res: Array = []
	for n in c["curve"].get("nodes", []):
		if _node_resv[n] == -1 or _node_resv[n] == c["id"]:
			_node_resv[n] = c["id"]
			res.append(n)
	c["res_nodes"] = res
	c["res_hold"] = 0.0
	c["cleared"] = true


func _release(c: Dictionary) -> void:
	for n in c.get("res_nodes", []):
		_node_resv[n] = -1
	c["res_nodes"] = []


## Picks a different legal exit for a car stuck at a stop line; false if the junction has no other.
func _reroute(c: Dictionary) -> bool:
	var e_id: int = c["edge"]
	var e: Dictionary = _edges[e_id]
	var allowed: Dictionary = _types[int(c["type"])]["allowed"]
	var best := -1
	var best_dot := -2.0
	for j in _out_edges[e["to"]]:
		var ce: Dictionary = _edges[j]
		if j == int(c["next_e"]) or ce["to"] == e["from"] or not allowed.has(j) or _bans.has(e_id * 100000 + j):
			continue
		var d: float = (e["dir"] as Vector2).dot(ce["dir"])
		if d > best_dot:
			best_dot = d
			best = j
	if best < 0:
		return false
	c["next_e"] = best
	c["curve"] = _turn_curve(e_id, best)
	return true


func _spawn(ti: int, focus: Vector2, cam: Camera3D) -> bool:
	var t: Dictionary = _types[ti]
	var half: float = float(t["length"]) * 0.5
	var min_r: float = spawn_radius * SPAWN_MIN_FRAC
	for attempt in 14:
		var ang := _rng.randf() * TAU
		var rad := spawn_radius * 0.9 * sqrt(_rng.randf())
		if rad < min_r:
			continue  # never pop a car into existence close to the camera
		var q := focus + Vector2(cos(ang), sin(ang)) * rad
		var cell := Vector2i(floori(q.x / CELL), floori(q.y / CELL))
		if not _grid.has(cell):
			continue
		var list: Array = _grid[cell]
		var e_id: int = list[_rng.randi_range(0, list.size() - 1)]
		var e: Dictionary = _edges[e_id]
		var length: float = float(t["length"])
		var allowed: Dictionary = t["allowed"]
		if not allowed.has(e_id):
			continue
		var s := _rng.randf_range(half + 2.0, float(e["path_len"]) - half - STOP_MARGIN)
		if s > float(e["path_len"]) - half - STOP_MARGIN:
			continue
		var sp: Vector2 = e["start"] + e["dir"] * s
		if sp.distance_to(focus) < min_r:
			continue
		if _in_view(cam, sp, ROAD_Y + 0.8) and cam.global_position.distance_to(
				global_transform * Vector3(sp.x, ROAD_Y, sp.y)) < FAR_POP_DIST:
			continue  # in view and near: wait for an off-screen / far spot
		var clear := true
		for o in _cars:
			if (o["pos"] as Vector2).distance_to(sp) < 12.0:
				clear = false
				break
			if o["mode"] == 0 and o["edge"] == e_id and absf(o["s"] - s) < maxf(14.0, half + o["half"] + 8.0):
				clear = false
				break
			if o["mode"] == 1 and o["next_e"] == e_id:
				clear = false
				break
		if clear and _crossings.has(e_id):
			for cr in _crossings[e_id]:
				if _crossing_closed(float(cr.y)) and absf(s - float(cr.x)) < 12.0:
					clear = false
					break
		if not clear:
			continue
		_car_seq += 1
		var c := {
			"id": _car_seq, "type": ti, "mode": 0, "edge": e_id, "s": s, "speed": float(e["speed"]),
			"half": half, "len": length, "width": float(t["width"]), "need": length * 2.0 + 1.0, "cleared": false,
			"next_e": -1, "curve": {}, "turn_s": 0.0, "from_e": -1,
			"res_nodes": [], "pos": sp, "yaw": atan2(e["dir"].x, e["dir"].y),
			"dist": 0.0, "last_pos": sp, "steer": 0.0, "res_hold": 0.0,
			"wait_t": 0.0, "alt_tried": -1, "vanish": false,
		}
		_choose_next(c)
		if not allowed.has(int(c["next_e"])) or _edges[int(c["next_e"])]["to"] == _edges[e_id]["from"]:
			continue  # no legal forward continuation from this lane for this vehicle
		_cars.append(c)
		t["count"] = int(t["count"]) + 1
		return true
	return false


func _approach(v: float, vmax: float, free: float, delta: float) -> float:
	var target := vmax
	if free < 1e6:
		var reach: float = MIN_GAP + HEADWAY * vmax
		target = vmax * clampf((free - MIN_GAP) / (reach - MIN_GAP), 0.0, 1.0)
		var stop_v: float = sqrt(2.0 * BRAKE * maxf(free - MIN_GAP, 0.0))
		target = minf(target, stop_v)
	return move_toward(v, target, (ACCEL if target > v else BRAKE) * delta)


func _process(delta: float) -> void:
	if not _built or _types.is_empty():
		return
	if not _types[0].has("allowed"):
		_build()  # stale types from a previous script version after hot reload in the editor
		if not _built or _types.is_empty():
			return
	var cam := _camera()
	if cam == null:
		return
	var local_cam: Vector3 = global_transform.affine_inverse() * cam.global_position
	var f2 := Vector2(local_cam.x, local_cam.z)
	var drop_r := spawn_radius * DROP_FACTOR

	# ---- train occupancy along the rail path (closes the level crossings ahead of it) ----
	_train_lo = INF
	_train_hi = -INF
	var tr := get_node_or_null("../Train")
	if tr != null and bool(tr.get("_built")):
		var tlo := INF
		var thi := -INF
		for tc in tr.get("_cars"):
			tlo = minf(tlo, float(tc["s"]))
			thi = maxf(thi, float(tc["s"]))
		if tlo < INF:
			var sp: float = float(tr.get("_dir")) * float(tr.get("_speed"))
			if sp > 0.05:
				_train_lo = tlo - TRAIN_HALF - TRAIN_CLEAR
				_train_hi = thi + TRAIN_HALF + TRAIN_WARN
			elif sp < -0.05:
				_train_lo = tlo - TRAIN_HALF - TRAIN_WARN
				_train_hi = thi + TRAIN_HALF + TRAIN_CLEAR
			else:
				_train_lo = tlo - TRAIN_HALF - TRAIN_CLEAR
				_train_hi = thi + TRAIN_HALF + TRAIN_CLEAR

	# ---- ordering indices ----
	_by_edge.clear()
	_curves_from.clear()
	_curves_to.clear()
	for i in range(_cars.size()):
		var c: Dictionary = _cars[i]
		if c["mode"] == 0:
			var e_id: int = c["edge"]
			if not _by_edge.has(e_id):
				_by_edge[e_id] = []
			_by_edge[e_id].append(i)
		else:
			var f: int = c["from_e"]
			if not _curves_from.has(f):
				_curves_from[f] = []
			_curves_from[f].append(i)
			var n: int = c["next_e"]
			if not _curves_to.has(n):
				_curves_to[n] = []
			_curves_to[n].append(i)
	for k in _by_edge:
		_by_edge[k].sort_custom(func(a, b): return _cars[a]["s"] < _cars[b]["s"])
	for k in _curves_from:
		_curves_from[k].sort_custom(func(a, b): return _cars[a]["turn_s"] < _cars[b]["turn_s"])

	# ---- advance every car ----
	for i in range(_cars.size()):
		var c: Dictionary = _cars[i]
		var half: float = c["half"]
		var free := INF
		if c["mode"] == 0:
			var e_id: int = c["edge"]
			var e: Dictionary = _edges[e_id]
			var s: float = c["s"]
			var pl: float = e["path_len"]
			# 1. leader on the same lane edge
			var lst: Array = _by_edge[e_id]
			var k := lst.find(i)
			var lead_limit := INF
			if k >= 0 and k + 1 < lst.size():
				var l: Dictionary = _cars[lst[k + 1]]
				free = minf(free, l["s"] - s - half - l["half"])
				lead_limit = l["s"] - half - l["half"] - 0.05
			# 2. cars already in the turn out of this edge
			if _curves_from.has(e_id):
				for j in _curves_from[e_id]:
					var l: Dictionary = _cars[j]
					free = minf(free, (pl - s) + l["turn_s"] - half - l["half"])
			# 3. junction: wait behind the stop line until cleared, then check the target lane
			var cleared: bool = c["cleared"]
			var s_stop: float = maxf(pl - half - STOP_MARGIN, 0.0)
			# a crossing sitting right at the junction stop line: wait for it at the crossing stop point
			if _crossings.has(e_id):
				for cr in _crossings[e_id]:
					var csc: float = float(cr.x) - half - CROSS_GAP
					if csc >= 0.3 and absf(s_stop - float(cr.x)) < half + CROSS_GAP and float(cr.x) > s:
						s_stop = minf(s_stop, csc)
			if not cleared and s >= s_stop - 1.5:
				if _can_enter(c):
					_acquire(c)
					cleared = true
					c["wait_t"] = 0.0
				elif _train_blocks(c):
					c["wait_t"] = 0.0  # waiting for the train is not a deadlock
				else:
					c["wait_t"] = float(c["wait_t"]) + delta
					if float(c["wait_t"]) > REROUTE_AFTER and int(c["alt_tried"]) != int(c["next_e"]):
						c["alt_tried"] = int(c["next_e"])
						_reroute(c)
					elif float(c["wait_t"]) > VANISH_AFTER:
						c["vanish"] = true
			if not cleared:
				free = minf(free, s_stop - s - 0.15)
			else:
				var nxt: int = c["next_e"]
				var cl: float = c["curve"].get("len", 0.0)
				var first: Variant = _first_on_edge(nxt)
				if first != null:
					free = minf(free, (pl - s) + cl + first["s"] - half - first["half"])
				if _curves_to.has(nxt):
					for j in _curves_to[nxt]:
						if j == i:
							continue
						var l: Dictionary = _cars[j]
						free = minf(free, (pl - s) + cl + (l["curve"]["len"] - l["turn_s"]) - half - l["half"])
			# level crossings: wait before the rails while the train is passing (or coming within
			# TRAIN_WARN), and only start across when there is room to clear the track completely
			var cross_limit := INF
			if _crossings.has(e_id):
				for cr in _crossings[e_id]:
					var cr_s: float = cr.x
					var sc: float = cr_s - half - CROSS_GAP
					if s > sc + 0.05:
						continue
					var need_room: float = cr_s + half + CROSS_GAP - s
					if _crossing_closed(cr.y) or free < need_room + MIN_GAP:
						free = minf(free, sc - s - 0.15)
						cross_limit = minf(cross_limit, sc)
			# turns sweeping the rails (junction beside the track): hold at the stop line until clear,
			# even if the junction was already acquired while the crossing was still open
			var rt_key: int = e_id * 100000 + int(c["next_e"])
			if _rail_turn.has(rt_key) and s <= s_stop + 0.05:
				for rs in _rail_turn[rt_key]:
					if _crossing_closed(rs):
						free = minf(free, s_stop - s - 0.15)
						cross_limit = minf(cross_limit, s_stop)
						break
			# speed limit: edge speed, braking in time so the turn is entered at the curve speed
			var vt: float = float(c["curve"].get("vmax", 100.0))
			var v_now: float = minf(e["speed"], sqrt(vt * vt + 2.0 * BRAKE * maxf(s_stop - s, 0.0)))
			c["speed"] = _approach(c["speed"], v_now, free, delta)
			var limit: float = minf(minf(pl if cleared else s_stop, lead_limit), cross_limit)
			c["s"] = minf(s + c["speed"] * delta, limit)
			if not cleared and not c["res_nodes"].is_empty():
				c["res_hold"] = float(c["res_hold"]) + delta
				if c["s"] >= RES_CLEAR_DIST or float(c["res_hold"]) >= RES_HOLD_TIME:
					_release(c)
			if cleared and c["s"] >= pl - 0.001:
				c["mode"] = 1
				c["from_e"] = e_id
				c["turn_s"] = 0.0
		else:
			var curve: Dictionary = c["curve"]
			var cl: float = curve["len"]
			var ts: float = c["turn_s"]
			var nxt: int = c["next_e"]
			var rem: float = cl - ts
			var first: Variant = _first_on_edge(nxt)
			if first != null:
				free = minf(free, rem + first["s"] - half - first["half"])
			if _curves_to.has(nxt):
				for j in _curves_to[nxt]:
					if j == i:
						continue
					var l: Dictionary = _cars[j]
					free = minf(free, rem + (l["curve"]["len"] - l["turn_s"]) - half - l["half"])
			c["speed"] = _approach(c["speed"], minf(_edges[nxt]["speed"], float(curve.get("vmax", 100.0))), free, delta)
			var nts: float = minf(ts + c["speed"] * delta, cl)
			c["turn_s"] = nts
			if nts >= cl - 0.001:
				var gap := INF
				if first != null:
					gap = first["s"] - half - first["half"]
				if gap >= 0.3:
					c["mode"] = 0
					c["edge"] = nxt
					c["s"] = 0.0
					c["from_e"] = -1
					c["cleared"] = false
					c["res_hold"] = 0.0
					_choose_next(c)

	# ---- write MultiMesh transforms ----
	var cursors := PackedInt32Array()
	cursors.resize(_types.size())
	cursors.fill(0)
	for i in range(_cars.size()):
		var c: Dictionary = _cars[i]
		var pos2: Vector2
		var tan: Vector2
		if c["mode"] == 0:
			var e: Dictionary = _edges[c["edge"]]
			pos2 = e["start"] + e["dir"] * c["s"]
			tan = e["dir"]
		else:
			var sres: Array = _curve_sample(c["curve"], c["turn_s"])
			pos2 = sres[0]
			tan = sres[1]
		var yaw := atan2(tan.x, tan.y)
		var step := pos2.distance_to(c["last_pos"])
		var dyaw := angle_difference(float(c["yaw"]), yaw)
		c["dist"] = float(c["dist"]) + step
		c["last_pos"] = pos2
		c["pos"] = pos2
		c["yaw"] = yaw
		var ti: int = c["type"]
		var t: Dictionary = _types[ti]
		if bool(t["steer"]):
			# bicycle model: steer angle = atan(wheelbase * yaw_rate / speed), smoothed
			var target := 0.0
			if step > 0.001:
				target = clampf(atan(float(t["wheelbase"]) * dyaw / step), -MAX_STEER, MAX_STEER)
			elif float(c["speed"]) > 0.05:
				target = float(c["steer"])
			c["steer"] = lerpf(float(c["steer"]), target, clampf(delta * STEER_RATE, 0.0, 1.0))
		var cur: int = cursors[ti]
		var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos2.x, ROAD_Y, pos2.y))
		(t["mm"] as MultiMesh).set_instance_transform(cur, xf)
		var bs: Vector3 = t["blob_scale"]
		(t["blob"] as MultiMesh).set_instance_transform(cur, Transform3D(
			Basis(xf.basis.x * bs.x, Vector3.UP, xf.basis.z * bs.z), Vector3(pos2.x, ROAD_Y + 0.025, pos2.y)))
		for wd in t["wheels"]:
			var wslot: Dictionary = wd
			var ang: float = float(c["dist"]) / float(wslot["radius"])
			var rot := Transform3D(Basis(Vector3.RIGHT, ang), Vector3.ZERO)
			if bool(t["steer"]) and bool(wslot["front"]):
				rot = Transform3D(Basis(Vector3.UP, float(c["steer"])), Vector3.ZERO) * rot
			var wxf: Transform3D = xf * (wslot["xf"] as Transform3D) * rot
			(wslot["mm"] as MultiMesh).set_instance_transform(cur, wxf)
		cursors[ti] = cur + 1
	for ti in range(_types.size()):
		var t: Dictionary = _types[ti]
		(t["mm"] as MultiMesh).visible_instance_count = cursors[ti]
		(t["blob"] as MultiMesh).visible_instance_count = cursors[ti]
		for wd in t["wheels"]:
			(wd["mm"] as MultiMesh).visible_instance_count = cursors[ti]

	# ---- despawn far cars (only once out of view, or beyond the hard radius; never in front of the player) ----
	var i := _cars.size() - 1
	while i >= 0:
		var c: Dictionary = _cars[i]
		var gone: bool = bool(c["vanish"])
		if not gone:
			var cp: Vector2 = c["pos"]
			var dc: float = cp.distance_to(f2)
			if dc > drop_r:
				gone = dc > spawn_radius * HARD_DROP_FACTOR or not _in_view(cam, cp, ROAD_Y + 0.8)
		if gone:
			_release(c)  # always: a despawned car must never leave a junction node reserved
			_types[c["type"]]["count"] = int(_types[c["type"]]["count"]) - 1
			var last: Dictionary = _cars.pop_back()
			if i < _cars.size():
				_cars[i] = last
			i -= 1
			continue
		i -= 1

	# ---- spawn ----
	for ti in range(_types.size()):
		var deficit: int = int(_types[ti]["pool"]) - int(_types[ti]["count"])
		var tries: int = mini(deficit, 10)  # off-screen spawns reject more often than not
		while tries > 0:
			tries -= 1
			if not _spawn(ti, f2, cam):
				break
