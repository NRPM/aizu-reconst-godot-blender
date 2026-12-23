extends Node3D
## Vector ground shadows: builds one mesh per receiver plane from data/vector_shadows.json (2D union
## of the sun-projected building prisms + castle complex, triangulated) and multiplies them over the
## ground lightmap with a blend_mul shader. The polygons are unioned offline, so no double darkening.

const DATA := "res://data/vector_shadows.json"
const SHADER := preload("res://scripts/vector_shadow.gdshader")
const TINT := Vector3(0.26, 0.43, 0.59)       # display-space multiply (ambient/sun ratio, tuned)

var _tris := 0


func _ready() -> void:
	var d = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	if typeof(d) != TYPE_DICTIONARY:
		push_error("vector_shadows: bad data")
		return
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("tint", TINT)
	for plane in d["planes"]:
		var y := float(plane["y"])
		var tr: Array = plane["tris"]
		var verts := PackedVector3Array()
		verts.resize(tr.size() / 2)
		for i in range(0, tr.size(), 2):
			verts[i / 2] = Vector3(tr[i], y, tr[i + 1])
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		_tris += verts.size() / 3
	print("vector_shadows: %d planes, %d tris" % [d["planes"].size(), _tris])
