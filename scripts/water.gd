extends Node3D
## Flat blue water surface replacing the model's water meshes (terrain_water excluded from the baked
## city). Builds one unlit mesh from data/water.json (triangles projected to a single water level).

const DATA := "res://data/water.json"
const SHADER := preload("res://scripts/water.gdshader")
const WATER_COLOR := Color(0.11, 0.42, 0.76)   # linear albedo of the blue plane (lighter blue)

var _tris := 0


func _ready() -> void:
	var d = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	if typeof(d) != TYPE_DICTIONARY:
		push_error("water: bad data")
		return
	var y := float(d["y"])
	var tr: Array = d["tris"]
	# weld shared vertices (rounded to cm) so the vertex wave displacement moves the surface as one
	# sheet instead of splitting the non-indexed triangle soup apart
	var index := {}
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	idx.resize(tr.size() / 2)
	for i in range(0, tr.size(), 2):
		var key := Vector2i(roundi(tr[i] * 100.0), roundi(tr[i + 1] * 100.0))
		var vi: int = index.get(key, -1)
		if vi < 0:
			vi = verts.size()
			index[key] = vi
			verts.append(Vector3(tr[i], y, tr[i + 1]))
		idx[i / 2] = vi
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("base_color", Vector3(WATER_COLOR.r, WATER_COLOR.g, WATER_COLOR.b))
	var mi := MeshInstance3D.new()
	mi.name = "WaterSurface"
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_tris = idx.size() / 3
	print("water: plane y=%.2f, %d verts, %d tris (shader)" % [y, verts.size(), _tris])
