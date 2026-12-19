@tool
class_name OpenGrass3D
extends Node3D
## Grass that follows the camera: square tiles snapped to the world, thinned with distance.

const MAX_BODIES := 16
## Heights of each ring of vertices per LOD (the tip is added); the upper ones carry the arch and the seed plume.
const PROFILES: Array[PackedFloat32Array] = [[0.0, 0.38, 0.7, 0.86], [0.0, 0.7, 0.86], [0.0, 0.8], [0.0]]
const LOD_FRACTIONS: Array[float] = [1.0, 0.5, 0.2, 0.08]
const SHADER := preload("grass.gdshader")

## Applies a whole grass type (overwrites the Field and Look values below).
@export_enum("custom", "steppe", "feather_grass", "prairie", "meadow", "wildflowers", "lawn", "fescue_tussock", "rye", "reeds", "winter_stubble")
var preset := "custom": set = _set_preset
## Applies a cost level (radius, near distance, density scale).
@export_enum("custom", "low", "medium", "high", "ultra") var quality := "custom": set = _set_quality

@export_group("Field")
@export_range(10.0, 300.0) var radius := 90.0: set = _set_radius
## Blades per square metre next to the camera.
@export_range(1.0, 400.0) var density := 120.0: set = _set_density
## Multiplies density: the main quality knob.
@export_range(0.05, 2.0) var density_scale := 1.0: set = _set_density_scale
@export_range(4.0, 32.0) var tile_size := 8.0: set = _set_tile_size
## Distance up to which every blade is drawn.
@export_range(2.0, 100.0) var full_density_distance := 12.0: set = _set_full_density_distance
## Simpler blade meshes: 0 best, 2 cheapest.
@export_range(0, 2) var lod_bias := 0: set = _set_lod_bias

@export_group("Look")
@export_range(0.05, 3.0) var blade_height := 0.55: set = _set_blade_height
@export_range(0.005, 0.2) var blade_width := 0.022: set = _set_blade_width
@export var root_color := Color(0.09, 0.13, 0.05): set = _set_root_color
@export var tip_color := Color(0.50, 0.56, 0.27): set = _set_tip_color
@export var dry_color := Color(0.72, 0.62, 0.34): set = _set_dry_color
@export_range(0.0, 1.0) var dryness := 0.3: set = _set_dryness
## 0: even lawn. 1: tight tussocks.
@export_range(0.0, 1.0) var clumping := 0.4: set = _set_clumping
## Share of blades that are stalks with a head.
@export_range(0.0, 0.6) var seed_heads := 0.1: set = _set_seed_heads
@export_enum("plume", "feather", "ear", "flower", "cattail") var head_shape := 0: set = _set_head_shape
@export var head_color := Color(0.88, 0.80, 0.55): set = _set_head_color
@export var head_color_2 := Color(0.80, 0.66, 0.40): set = _set_head_color_2
## How much the sun shines through blades seen against it.
@export_range(0.0, 2.0) var backlight := 1.0: set = _set_backlight
## How far long blades droop back down.
@export_range(0.0, 1.0) var arch := 0.4: set = _set_arch
## How much this grass gives to the wind.
@export_range(0.0, 1.5) var flexibility := 1.0: set = _set_flexibility

@export_group("Wind")
@export var wind_direction := Vector2(1.0, 0.35): set = _set_wind_direction
@export_range(0.0, 1.0) var wind_strength := 0.45: set = _set_wind_strength

@export_group("Mask")
## Red channel = how much grass grows: 0 none (roads, floors), 1 full. Update the texture at run time and the grass follows.
@export var mask: Texture2D: set = _set_mask
## World rectangle (x, z) the mask covers; outside it the grass is full.
@export var mask_rect := Rect2(-128, -128, 256, 256): set = _set_mask_rect

@export_group("Trails")
@export var trails := true: set = _set_trails
## Seconds for flattened grass to stand up again. 0: never.
@export_range(0.0, 600.0) var trail_recovery := 40.0: set = _set_trail_recovery
## Metres across the remembered window round the camera. Larger remembers further but coarser.
@export_range(32.0, 512.0) var trail_size := 128.0: set = _set_trail_size

@export_group("Terrain")
## Red channel = height. Empty: flat ground at this node's height.
@export var heightmap: Texture2D: set = _set_heightmap
## World rectangle (x, z) the heightmap covers.
@export var terrain_rect := Rect2(-128, -128, 256, 256): set = _set_terrain_rect
@export var height_scale := 1.0: set = _set_height_scale
## Does not draw the tiles hidden behind hills and ridges of the heightmap. Gains nothing on flat ground.
@export var horizon_culling := true: set = _set_horizon_culling
## Experimental, off: also collapses single blades behind hills in the shader. It saves no vertex work, and measured slower (see docs/HORIZON.md).
@export var blade_horizon_culling := false

var _material: ShaderMaterial
var _trails := OpenGrassTrails.new()
var _height_image: Image
var _upload_wait := 0.0
var _meshes: Array[MultiMesh] = []
var _tiles: Array[MultiMeshInstance3D] = []
var _cells: Array[Vector2i] = []
var _center := Vector2i(1 << 30, 0)
var _dirty := true
var _look_dirty := true
var _horizon := OpenGrassHorizon.new()
var _ground_data := PackedFloat32Array() # the heightmap's red channel
var _ground_size := Vector2i.ZERO
var _tile_tops := {} # world tile (Vector2i) -> highest a blade can reach there
var _tops_pending := true
var _cull_dirty := true
var _cull_trusted := false
var _culled := 0
var _horizon_texture: ImageTexture

func _set_radius(v: Variant) -> void: radius = v; _dirty = true
func _set_density(v: Variant) -> void: density = v; _dirty = true
func _set_density_scale(v: Variant) -> void: density_scale = v; _dirty = true
func _set_tile_size(v: Variant) -> void: tile_size = v; _dirty = true
func _set_full_density_distance(v: Variant) -> void: full_density_distance = v; _dirty = true
func _set_lod_bias(v: Variant) -> void: lod_bias = v; _dirty = true
func _set_blade_height(v: Variant) -> void: blade_height = v; _look_dirty = true
func _set_blade_width(v: Variant) -> void: blade_width = v; _look_dirty = true
func _set_root_color(v: Variant) -> void: root_color = v; _look_dirty = true
func _set_tip_color(v: Variant) -> void: tip_color = v; _look_dirty = true
func _set_dry_color(v: Variant) -> void: dry_color = v; _look_dirty = true
func _set_dryness(v: Variant) -> void: dryness = v; _look_dirty = true
func _set_clumping(v: Variant) -> void: clumping = v; _look_dirty = true
func _set_seed_heads(v: Variant) -> void: seed_heads = v; _look_dirty = true
func _set_head_shape(v: Variant) -> void: head_shape = v; _look_dirty = true
func _set_head_color(v: Variant) -> void: head_color = v; _look_dirty = true
func _set_head_color_2(v: Variant) -> void: head_color_2 = v; _look_dirty = true
func _set_backlight(v: Variant) -> void: backlight = v; _look_dirty = true
func _set_arch(v: Variant) -> void: arch = v; _look_dirty = true
func _set_flexibility(v: Variant) -> void: flexibility = v; _look_dirty = true
func _set_wind_direction(v: Variant) -> void: wind_direction = v; _look_dirty = true
func _set_wind_strength(v: Variant) -> void: wind_strength = v; _look_dirty = true
func _set_heightmap(v: Variant) -> void:
	heightmap = v
	_height_image = null
	_ground_data = PackedFloat32Array()
	_dirty = true
func _set_horizon_culling(v: bool) -> void: horizon_culling = v; _cull_dirty = true
func _set_terrain_rect(v: Variant) -> void: terrain_rect = v; _dirty = true
func _set_height_scale(v: Variant) -> void: height_scale = v; _dirty = true

func _set_mask(v: Texture2D) -> void: mask = v; _look_dirty = true
func _set_mask_rect(v: Rect2) -> void: mask_rect = v; _look_dirty = true
func _set_trails(v: bool) -> void: trails = v; _look_dirty = true
func _set_trail_recovery(v: float) -> void:
	trail_recovery = v
	_trails.recovery = v
func _set_trail_size(v: float) -> void:
	trail_size = v
	_trails.size = v
	_trails.clear()
	_look_dirty = true

## Presses the grass flat in a disc, laid outwards: explosions, landings, a dropped crate.
func flatten_at(position_: Vector3, radius_: float, strength := 1.0) -> void:
	_trails.stamp(Vector2(position_.x, position_.z), radius_, Vector2.ZERO, strength)

## How flat the grass is at a place, 0 to 1 (for sounds, tracking, AI).
func flattened_at(position_: Vector3) -> float:
	return _trails.amount_at(Vector2(position_.x, position_.z))

func clear_trails() -> void:
	_trails.clear()

## Ground height the grass stands on.
func height_at(x: float, z: float) -> float:
	var y := global_position.y if is_inside_tree() else position.y
	if heightmap == null:
		return y
	if _height_image == null:
		_height_image = heightmap.get_image()
		if _height_image.is_compressed():
			_height_image.decompress()
	var last := Vector2(_height_image.get_size() - Vector2i.ONE)
	var uv := ((Vector2(x, z) - terrain_rect.position) / terrain_rect.size).clamp(Vector2.ZERO, Vector2.ONE) * last
	var i := Vector2i(uv.floor())
	var j := (i + Vector2i.ONE).min(Vector2i(last))
	var f := uv - Vector2(i)
	var top := lerpf(_height_image.get_pixel(i.x, i.y).r, _height_image.get_pixel(j.x, i.y).r, f.x)
	var bottom := lerpf(_height_image.get_pixel(i.x, j.y).r, _height_image.get_pixel(j.x, j.y).r, f.x)
	return y + lerpf(top, bottom, f.y) * height_scale

func _set_preset(v: String) -> void:
	preset = v
	if is_node_ready(): # not while a scene loads: its stored values win
		apply_preset(v)

func _set_quality(v: String) -> void:
	quality = v
	if is_node_ready():
		apply_quality(v)

## "steppe", "meadow", ... see OpenGrassPresets.GRASSES.
func apply_preset(grass: String) -> void:
	if not OpenGrassPresets.GRASSES.has(grass):
		return
	var values: Array = OpenGrassPresets.GRASSES[grass]
	for i in values.size():
		if get(OpenGrassPresets.KEYS[i]) != values[i]:
			set(OpenGrassPresets.KEYS[i], values[i])

## "low", "medium", "high", "ultra".
func apply_quality(level: String) -> void:
	if not OpenGrassPresets.QUALITY.has(level):
		return
	var q: Array = OpenGrassPresets.QUALITY[level]
	density_scale = q[0]
	radius = q[1]
	full_density_distance = q[2]
	lod_bias = q[3]

## Number of tiles the horizon hides right now.
func culled_tile_count() -> int:
	return _culled

## Number of blades in the tiles around the camera that the horizon does not hide (before frustum culling).
func blade_count() -> int:
	var n := 0
	for t in _tiles:
		if t.visible:
			n += t.multimesh.instance_count
	return n

func _process(delta: float) -> void:
	var cam := _camera()
	if cam == null:
		return
	if _dirty:
		_rebuild()
	if _look_dirty:
		_push_look()
	var p := cam.global_position
	var c := Vector2i(floori(p.x / tile_size), floori(p.z / tile_size))
	if c != _center:
		_center = c
		_place(c)
	_update_horizon(p)
	_material.set_shader_parameter(&"focus", p)
	_push_bodies(p)
	_update_trails(p, delta)

func _update_trails(focus: Vector3, delta: float) -> void:
	if not trails:
		return
	_trails.now += delta
	_trails.follow(Vector2(focus.x, focus.z))
	for node in get_tree().get_nodes_in_group(&"open_grass_body"):
		var body := node as OpenGrassBody3D
		if not body.leaves_trail:
			continue
		var at := body.global_position
		var moved := at - body._stamped
		if Vector2(moved.x, moved.z).length() < _trails.cell() * 0.8:
			continue
		var jumped := not body._stamped.is_finite() or moved.length() > body.radius * 3.0
		body._stamped = at
		if at.y - height_at(at.x, at.z) > body.radius + blade_height:
			continue # flying over
		var travel := Vector2.ZERO if jumped else Vector2(moved.x, moved.z).normalized()
		_trails.stamp(Vector2(at.x, at.z), body.radius * 0.75, travel)
	# the texture goes to the GPU at most 30 times a second
	_upload_wait -= delta
	if _upload_wait <= 0.0 and _trails.changed:
		_upload_wait = 1.0 / 30.0
		_trails.upload()
	_material.set_shader_parameter(&"trail_now", _trails.now)
	_material.set_shader_parameter(&"trail_center", _trails.center())
	_material.set_shader_parameter(&"trail_recovery", trail_recovery)

func _camera() -> Camera3D:
	if Engine.is_editor_hint():
		return Engine.get_singleton(&"EditorInterface").get_editor_viewport_3d(0).get_camera_3d()
	return get_viewport().get_camera_3d()

func _keep(d: float) -> float:
	return 1.0 if d <= full_density_distance else pow(full_density_distance / d, 1.5)

func _rebuild() -> void:
	_dirty = false
	_look_dirty = true
	_center = Vector2i(1 << 30, 0)
	for t in _tiles:
		t.queue_free()
	_tiles.clear()
	_cells.clear()
	_meshes.clear()
	_horizon.invalidate()
	_tile_tops.clear()
	_tops_pending = true
	_cull_dirty = true

	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = SHADER
	var full := maxi(1, int(density * density_scale * tile_size * tile_size))
	# one random order shared by every LOD: a smaller bucket is a prefix of the full one, so nothing jumps
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var points := PackedVector2Array()
	for i in full:
		points.append(Vector2(rng.randf(), rng.randf()) * tile_size)
	for l in LOD_FRACTIONS.size():
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = _blade_mesh(PROFILES[mini(l + lod_bias, PROFILES.size() - 1)])
		mm.instance_count = maxi(1, int(full * LOD_FRACTIONS[l]))
		for i in mm.instance_count:
			mm.set_instance_transform(i, Transform3D(Basis(), Vector3(points[i].x, 0, points[i].y)))
			mm.set_instance_custom_data(i, Color((i + 0.5) / full, 0, 0, 0))
		_meshes.append(mm)

	var span := ceili(radius / tile_size)
	for z in range(-span, span + 1):
		for x in range(-span, span + 1):
			if Vector2(x, z).length() * tile_size > radius + tile_size:
				continue
			var t := MultiMeshInstance3D.new()
			t.top_level = true
			t.material_override = _material
			t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(t, false, Node.INTERNAL_MODE_BACK)
			_tiles.append(t)
			_cells.append(Vector2i(x, z))

func _push_look() -> void:
	_look_dirty = false
	# fewer blades than designed: widen them a little to keep the ground covered
	var width := blade_width * clampf(1.0 / sqrt(density_scale), 0.85, 1.8)
	for kv: Array in [[&"blade_height", blade_height], [&"blade_width", width], [&"root_color", root_color],
			[&"tip_color", tip_color], [&"dry_color", dry_color], [&"dryness", dryness], [&"clumping", clumping],
			[&"seed_heads", seed_heads], [&"head_shape", head_shape], [&"head_color", head_color], [&"head_color_2", head_color_2],
			[&"backlight", backlight], [&"arch", arch], [&"flexibility", flexibility],
			[&"wind_dir", wind_direction.normalized()], [&"wind_strength", wind_strength],
			[&"radius", radius], [&"near_distance", full_density_distance],
			[&"heightmap", heightmap], [&"use_heightmap", heightmap != null],
			[&"terrain_rect", Vector4(terrain_rect.position.x, terrain_rect.position.y, terrain_rect.size.x, terrain_rect.size.y)],
			[&"height_scale", height_scale], [&"base_height", global_position.y],
			[&"density_mask", mask], [&"use_mask", mask != null],
			[&"mask_rect", Vector4(mask_rect.position.x, mask_rect.position.y, mask_rect.size.x, mask_rect.size.y)],
			[&"trail_map", _trails.texture], [&"trail_any", _trails.texture], [&"use_trails", trails], [&"trail_size", trail_size]]:
		_material.set_shader_parameter(kv[0], kv[1])
	if _center.x != 1 << 30:
		_place(_center) # the tiles' bounds follow the blade height

func _place(center: Vector2i) -> void:
	var low := global_position.y - 2.0
	var high := global_position.y + blade_height * 2.0 + 2.0
	if heightmap != null:
		low += minf(0.0, height_scale)
		high += maxf(0.0, height_scale)
	for i in _tiles.size():
		var t := _tiles[i]
		var c := center + _cells[i]
		t.global_position = Vector3(c.x * tile_size, 0, c.y * tile_size)
		# closest the camera can get to this tile while it stays in the centre tile
		var gap := Vector2(maxi(absi(_cells[i].x) - 1, 0), maxi(absi(_cells[i].y) - 1, 0)).length() * tile_size
		var need := _keep(gap)
		var lod := 0
		while lod + 1 < LOD_FRACTIONS.size() and LOD_FRACTIONS[lod + 1] >= need:
			lod += 1
		t.multimesh = _meshes[lod]
		t.custom_aabb = AABB(Vector3(-2, low, -2), Vector3(tile_size + 4, high - low, tile_size + 4))
	_tops_pending = true
	_cull_dirty = true

func _update_horizon(p: Vector3) -> void:
	if not horizon_culling or not _load_ground():
		_material.set_shader_parameter(&"use_horizon", false)
		if _culled > 0 or _cull_dirty:
			_show_all()
		return
	if _horizon.wants_update(p):
		_horizon.begin(p, radius + tile_size * 2.0)
	if _horizon.building() and _horizon.build(_ground, 16):
		_cull_dirty = true
		var table := _horizon.image()
		if _horizon_texture == null:
			_horizon_texture = ImageTexture.create_from_image(table)
		else:
			_horizon_texture.update(table)
		for kv: Array in [[&"horizon", _horizon_texture], [&"horizon_origin", _horizon.origin], [&"horizon_step", _horizon.step],
				[&"horizon_slack", OpenGrassHorizon.RESERVE], [&"horizon_margin", OpenGrassHorizon.MARGIN]]:
			_material.set_shader_parameter(kv[0], kv[1])
	if _tops_pending:
		var budget := 4
		_tops_pending = false
		for i in _tiles.size():
			var c := _center + _cells[i]
			if _tile_tops.has(c):
				continue
			if budget == 0:
				_tops_pending = true
				break
			_tile_tops[c] = _compute_top(c)
			budget -= 1
			_cull_dirty = true
	var trusted := _horizon.trusts(p)
	_material.set_shader_parameter(&"use_horizon", trusted and blade_horizon_culling)
	if trusted != _cull_trusted:
		_cull_trusted = trusted
		_cull_dirty = true
	if _cull_dirty:
		_cull(trusted)

func _show_all() -> void:
	_cull_dirty = false
	_culled = 0
	for t in _tiles:
		t.visible = true

func _cull(trusted: bool) -> void:
	_cull_dirty = false
	_culled = 0
	if _tile_tops.size() > _tiles.size() * 4:
		_tile_tops.clear() # the camera has gone far: forget the places it left
		_tops_pending = true
	for i in _tiles.size():
		var c := _center + _cells[i]
		var hidden := trusted and _tile_tops.has(c) \
				and _horizon.hides(Rect2(c.x * tile_size, c.y * tile_size, tile_size, tile_size), _tile_tops[c])
		_tiles[i].visible = not hidden
		_culled += 1 if hidden else 0

# the heightmap as floats, to sample without asking the image for every pixel
func _load_ground() -> bool:
	if heightmap == null:
		return false
	if not _ground_data.is_empty():
		return true
	var image := heightmap.get_image()
	if image == null or image.is_empty():
		return false
	if image.is_compressed():
		image.decompress()
	image.convert(Image.FORMAT_RF)
	_ground_size = image.get_size()
	_ground_data = image.get_data().to_float32_array()
	return _ground_size.x >= 2 and _ground_size.y >= 2

func _base_y() -> float:
	return global_position.y if is_inside_tree() else position.y

# world height of the ground, as the shader's bilinear lookup gives it
func _ground(x: float, z: float) -> float:
	var w := _ground_size.x
	var h := _ground_size.y
	var u := clampf((x - terrain_rect.position.x) / terrain_rect.size.x * w - 0.5, 0.0, w - 1.0)
	var v := clampf((z - terrain_rect.position.y) / terrain_rect.size.y * h - 0.5, 0.0, h - 1.0)
	var i := mini(int(u), w - 2)
	var j := mini(int(v), h - 2)
	var fx := u - i
	var fy := v - j
	var at := j * w + i
	var top := lerpf(_ground_data[at], _ground_data[at + 1], fx)
	var bottom := lerpf(_ground_data[at + w], _ground_data[at + w + 1], fx)
	return _base_y() + lerpf(top, bottom, fy) * height_scale

# the highest a blade of this world tile can reach: the highest heightmap pixel under it and a margin, plus the tallest blade
func _compute_top(c: Vector2i) -> float:
	var w := _ground_size.x
	var h := _ground_size.y
	var x0 := c.x * tile_size - 1.5
	var z0 := c.y * tile_size - 1.5
	var u0 := clampi(floori((x0 - terrain_rect.position.x) / terrain_rect.size.x * w - 0.5), 0, w - 1)
	var u1 := clampi(floori((x0 + tile_size + 3.0 - terrain_rect.position.x) / terrain_rect.size.x * w - 0.5) + 1, 0, w - 1)
	var v0 := clampi(floori((z0 - terrain_rect.position.y) / terrain_rect.size.y * h - 0.5), 0, h - 1)
	var v1 := clampi(floori((z0 + tile_size + 3.0 - terrain_rect.position.y) / terrain_rect.size.y * h - 0.5) + 1, 0, h - 1)
	var low := INF
	var high := -INF
	for v in range(v0, v1 + 1):
		for u in range(u0, u1 + 1):
			var r := _ground_data[v * w + u]
			low = minf(low, r)
			high = maxf(high, r)
	return _base_y() + maxf(low * height_scale, high * height_scale) + blade_height * 3.0 + 0.5

# a strip ending in a point; the shader builds the shape from UV (side, height)
func _blade_mesh(rings: PackedFloat32Array) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals := PackedVector3Array()
	var index := PackedInt32Array()
	var segments := rings.size()
	for t in rings:
		for side in 2:
			uvs.append(Vector2(side, t))
	uvs.append(Vector2(0.5, 1.0))
	for uv in uvs:
		verts.append(Vector3(uv.x - 0.5, uv.y, 0))
		normals.append(Vector3.BACK)
	for s in segments - 1:
		var a := s * 2
		index.append_array([a, a + 2, a + 1, a + 1, a + 2, a + 3])
	var last := (segments - 1) * 2
	index.append_array([last, last + 2, last + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _push_bodies(focus: Vector3) -> void:
	var bodies := get_tree().get_nodes_in_group(&"open_grass_body")
	if bodies.size() > MAX_BODIES:
		bodies.sort_custom(func(a: Node3D, b: Node3D) -> bool:
			return a.global_position.distance_squared_to(focus) < b.global_position.distance_squared_to(focus))
	var data := PackedVector4Array()
	data.resize(MAX_BODIES)
	var n := mini(bodies.size(), MAX_BODIES)
	for i in n:
		var b := bodies[i] as OpenGrassBody3D
		var p := b.global_position
		data[i] = Vector4(p.x, p.y, p.z, b.radius)
	_material.set_shader_parameter(&"bodies", data)
	_material.set_shader_parameter(&"body_count", n)
