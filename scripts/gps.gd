extends Node
## GPS service: waypoint + route on the routing graph (data/routing.json = traffic lanes ∪ pedestrian paths).
## Used by the minimap overlay and the fullscreen map screen.

signal changed

const ARRIVE_R := 10.0         # waypoint counts as reached within this distance (m)
const RECOMPUTE_STEP := 12.0   # re-route once the player has moved this far from the last route start (m)
const RECOMPUTE_DEV := 28.0    # ... or strayed this far from the drawn route (m)

var waypoint = null            # Vector2 (city x, z) or null
var route := PackedVector2Array()
var remaining := 0.0           # metres left along the route from the player's current position
var _route_from := Vector2.ZERO
var _rcum := PackedFloat32Array()
var _player: Node3D

# routing graph (loaded from res://data/routing.json)
var _nodes := PackedVector2Array()
var _ep := PackedVector2Array()      # all edge polyline points, concatenated (city x, z)
var _eo := PackedInt32Array()        # per edge: start index in _ep
var _en := PackedInt32Array()        # per edge: point count
var _ea := PackedInt32Array()
var _eb := PackedInt32Array()
var _elen := PackedFloat32Array()
var _ecomp := PackedInt32Array()
var _adj: Array = []                 # node -> PackedInt32Array of edge ids
var _loaded := false


func _ready() -> void:
	_player = get_node_or_null(^"../AizuCity/Player")
	_load_graph()


func _load_graph() -> void:
	var txt := FileAccess.get_file_as_string("res://data/routing.json")
	var data = JSON.parse_string(txt)
	if data == null or not data.has("edges"):
		return
	for pt in data["nodes"]:
		_nodes.append(Vector2(pt[0], pt[1]))
	var comp_nodes: Array = data["comp"]
	var ne: int = data["edges"].size()
	_eo.resize(ne)
	_en.resize(ne)
	_ea.resize(ne)
	_eb.resize(ne)
	_elen.resize(ne)
	_ecomp.resize(ne)
	_adj.resize(_nodes.size())
	for i in range(_adj.size()):
		_adj[i] = PackedInt32Array()
	for e in range(ne):
		var ed: Array = data["edges"][e]
		var a: int = int(ed[0])
		var b: int = int(ed[1])
		var pts: Array = ed[2]
		_ea[e] = a
		_eb[e] = b
		_eo[e] = _ep.size()
		_en[e] = pts.size() / 2
		for k in range(0, pts.size(), 2):
			_ep.append(Vector2(pts[k], pts[k + 1]))
		_elen[e] = float(ed[3])
		_ecomp[e] = int(comp_nodes[a])
		_adj[a].append(e)
		if b != a:
			_adj[b].append(e)
	_loaded = true


func has_waypoint() -> bool:
	return waypoint != null


func set_waypoint(p: Vector2) -> void:
	waypoint = p
	_recompute()
	changed.emit()


func clear_waypoint() -> void:
	if waypoint == null:
		return
	waypoint = null
	route = PackedVector2Array()
	_rcum = PackedFloat32Array()
	remaining = 0.0
	changed.emit()


func _player_xz() -> Vector2:
	if _player == null:
		return Vector2.ZERO
	var p: Vector3 = _player.global_position
	return Vector2(p.x, p.z)


func _process(_delta: float) -> void:
	if waypoint == null or _player == null:
		return
	var p := _player_xz()
	if p.distance_to(waypoint) <= ARRIVE_R:
		clear_waypoint()
		return
	if route.size() >= 2:
		var res := _project_route(p)
		remaining = res[0]
		if p.distance_to(_route_from) > RECOMPUTE_STEP or float(res[1]) > RECOMPUTE_DEV:
			_recompute()
	else:
		remaining = p.distance_to(waypoint)


func _recompute() -> void:
	if not _loaded or waypoint == null or _player == null:
		return
	var p := _player_xz()
	_route_from = p
	route = _route_between(p, waypoint)
	_rcum.resize(route.size())
	var acc := 0.0
	for i in range(route.size()):
		if i > 0:
			acc += route[i - 1].distance_to(route[i])
		_rcum[i] = acc


func _project_route(p: Vector2) -> Vector2:
	## [remaining arclength to the end, distance from p to the route]
	var best := 1e20
	var best_s := 0.0
	for i in range(route.size() - 1):
		var a := route[i]
		var b := route[i + 1]
		var d := b - a
		var l2 := d.length_squared()
		var t := 0.0 if l2 < 1e-12 else clampf((p - a).dot(d) / l2, 0.0, 1.0)
		var q := a + d * t
		var dd := p.distance_squared_to(q)
		if dd < best:
			best = dd
			best_s = _rcum[i] + sqrt(l2) * t
	return Vector2(maxf(_rcum[route.size() - 1] - best_s, 0.0), sqrt(best))


# ------------------------------------------------------------------ graph queries
func _edge_dist2(e: int, p: Vector2) -> float:
	var o := _eo[e]
	var n := _en[e]
	var best := 1e20
	for k in range(n - 1):
		var a := _ep[o + k]
		var b := _ep[o + k + 1]
		var d := b - a
		var l2 := d.length_squared()
		var t := 0.0 if l2 < 1e-12 else clampf((p - a).dot(d) / l2, 0.0, 1.0)
		var dd := p.distance_squared_to(a + d * t)
		if dd < best:
			best = dd
	return best


func _edge_project(e: int, p: Vector2) -> Vector3:
	## Returns Vector3(s, dist, unused) — s = arclength from the edge start to the closest point.
	var o := _eo[e]
	var n := _en[e]
	var best := 1e20
	var best_s := 0.0
	var acc := 0.0
	for k in range(n - 1):
		var a := _ep[o + k]
		var b := _ep[o + k + 1]
		var d := b - a
		var l := sqrt(d.length_squared())
		var t := 0.0 if l < 1e-9 else clampf((p - a).dot(d) / (l * l), 0.0, 1.0)
		var dd := p.distance_squared_to(a + d * t)
		if dd < best:
			best = dd
			best_s = acc + l * t
		acc += l
	return Vector3(best_s, sqrt(best), 0.0)


func _snap_by_comp(p: Vector2) -> Dictionary:
	## Nearest point on the graph for each connected component: comp -> {edge, s, dist}.
	var best := {}
	var cand := {}
	for e in range(_ea.size()):
		var c := _ecomp[e]
		var bd: float = cand.get(c, 1e20)
		var d2 := _edge_dist2(e, p)
		if d2 < bd:
			cand[c] = d2
			best[c] = e
	var out := {}
	for c in best:
		var e: int = best[c]
		var pr := _edge_project(e, p)
		out[c] = {"edge": e, "s": pr.x, "dist": pr.y}
	return out


func _hpush(h: Array, cost: float, node: int) -> void:
	h.append(Vector2(cost, float(node)))
	var i := h.size() - 1
	while i > 0:
		var p := (i - 1) >> 1
		if h[p].x <= h[i].x:
			break
		var t = h[p]
		h[p] = h[i]
		h[i] = t
		i = p


func _hpop(h: Array) -> Vector2:
	var top: Vector2 = h[0]
	var last: Vector2 = h.pop_back()
	if h.size() > 0:
		h[0] = last
		var i := 0
		var n := h.size()
		while true:
			var l := 2 * i + 1
			var r := l + 1
			var m := i
			if l < n and h[l].x < h[m].x:
				m = l
			if r < n and h[r].x < h[m].x:
				m = r
			if m == i:
				break
			var t = h[m]
			h[m] = h[i]
			h[i] = t
			i = m
	return top


func _append_edge(pts: PackedVector2Array, e: int, s_from: float, s_to: float) -> void:
	## Append the polyline of edge e from arclength s_from to s_to (either direction), interpolating ends.
	var o := _eo[e]
	var n := _en[e]
	var acc := 0.0
	var pts_t := PackedVector2Array()
	var s_t := PackedFloat32Array()
	for k in range(n):
		if k > 0:
			acc += _ep[o + k - 1].distance_to(_ep[o + k])
		pts_t.append(_ep[o + k])
		s_t.append(acc)
	var lo := minf(s_from, s_to)
	var hi := maxf(s_from, s_to)
	var seg := PackedVector2Array()
	seg.append(_interp(pts_t, s_t, lo))
	if s_from <= s_to:
		for k in range(n):
			if s_t[k] > lo + 1e-4 and s_t[k] < hi - 1e-4:
				seg.append(pts_t[k])
	else:
		for k in range(n - 1, -1, -1):
			if s_t[k] > lo + 1e-4 and s_t[k] < hi - 1e-4:
				seg.append(pts_t[k])
	seg.append(_interp(pts_t, s_t, hi))
	if s_from > s_to:
		seg.reverse()
	for q in seg:
		if pts.size() == 0 or pts[pts.size() - 1].distance_to(q) > 0.01:
			pts.append(q)


func _interp(pts: PackedVector2Array, s_arr: PackedFloat32Array, s: float) -> Vector2:
	if s <= 0.0:
		return pts[0]
	for k in range(1, pts.size()):
		if s_arr[k] >= s:
			var l: float = s_arr[k] - s_arr[k - 1]
			var t := 0.0 if l < 1e-9 else (s - s_arr[k - 1]) / l
			return pts[k - 1].lerp(pts[k], t)
	return pts[pts.size() - 1]


func _route_between(ps: Vector2, pg: Vector2) -> PackedVector2Array:
	var straight := PackedVector2Array([ps, pg])
	if not _loaded:
		return straight
	if ps.distance_to(pg) < 1.0:
		return straight
	var sc := _snap_by_comp(ps)
	var gc := _snap_by_comp(pg)
	# shared component with the smallest total snap distance
	var best_c := -1
	var best_sum := 1e20
	for c in sc:
		if gc.has(c):
			var sum: float = float(sc[c]["dist"]) + float(gc[c]["dist"])
			if sum < best_sum:
				best_sum = sum
				best_c = c
	if best_c < 0:
		return straight
	var es: int = sc[best_c]["edge"]
	var eg: int = gc[best_c]["edge"]
	var s_s: float = sc[best_c]["s"]
	var s_g: float = gc[best_c]["s"]
	if es == eg:
		var r0 := PackedVector2Array([ps])
		_append_edge(r0, es, s_s, s_g)
		if r0[r0.size() - 1].distance_to(pg) > 0.01:
			r0.append(pg)
		return r0

	# Dijkstra from the two ends of the start edge to the two ends of the goal edge
	var n := _nodes.size()
	var dist := PackedFloat32Array()
	dist.resize(n)
	dist.fill(1e9)
	var prev_edge := PackedInt32Array()
	prev_edge.resize(n)
	prev_edge.fill(-1)
	var prev_node := PackedInt32Array()
	prev_node.resize(n)
	prev_node.fill(-1)
	var heap: Array = []
	var a_s := _ea[es]
	var b_s := _eb[es]
	var len_s := _elen[es]
	if a_s == b_s:
		var c0 := minf(s_s, len_s - s_s)
		dist[a_s] = c0
		_hpush(heap, c0, a_s)
	else:
		dist[a_s] = s_s
		dist[b_s] = len_s - s_s
		_hpush(heap, dist[a_s], a_s)
		_hpush(heap, dist[b_s], b_s)
	while heap.size() > 0:
		var top := _hpop(heap)
		var u := int(top.y)
		if top.x > dist[u] + 1e-4:
			continue
		for e in _adj[u]:
			var v: int = _eb[e] if _ea[e] == u else _ea[e]
			if v == u:
				continue
			var nd: float = dist[u] + _elen[e]
			if nd < dist[v] - 1e-4:
				dist[v] = nd
				prev_edge[v] = e
				prev_node[v] = u
				_hpush(heap, nd, v)

	var a_g := _ea[eg]
	var b_g := _eb[eg]
	var len_g := _elen[eg]
	var goal_node := -1
	var goal_from_s := 0.0   # arclength on the goal edge at the node we arrive from (0 or len_g)
	var goal_cost := 1e9
	var opts := [[a_g, 0.0, s_g], [b_g, len_g, len_g - s_g]]
	if a_g == b_g:
		opts = [[a_g, 0.0 if s_g < len_g - s_g else len_g, minf(s_g, len_g - s_g)]]
	for o in opts:
		var nd: float = dist[o[0]] + float(o[2])
		if nd < goal_cost:
			goal_cost = nd
			goal_node = o[0]
			goal_from_s = o[1]
	if goal_node < 0 or goal_cost >= 1e8:
		return straight

	# start node = tail of the prev chain
	var start_node := goal_node
	var chain: Array = []   # [edge, from_node] in goal -> start order
	while prev_edge[start_node] >= 0:
		chain.append([prev_edge[start_node], prev_node[start_node]])
		start_node = prev_node[start_node]
	var s_start_s := 0.0 if (a_s == b_s or start_node == a_s) else len_s

	var out := PackedVector2Array([ps])
	_append_edge(out, es, s_s, s_start_s)
	for i in range(chain.size() - 1, -1, -1):
		var e: int = chain[i][0]
		var u: int = chain[i][1]
		if _ea[e] == u:
			_append_edge(out, e, 0.0, _elen[e])
		else:
			_append_edge(out, e, _elen[e], 0.0)
	_append_edge(out, eg, goal_from_s, s_g)
	if out[out.size() - 1].distance_to(pg) > 0.01:
		out.append(pg)
	return out
