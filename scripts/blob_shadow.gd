extends RefCounted
## Soft blob shadows (radial-gradient texture on a 1 m quad lying on the ground) for the dynamic
## objects (cars, walkers, train), used because the static city's lighting & shadows are baked and
## the realtime sun shadow map is switched off.

const TEX_PX := 64


static func make_material(alpha := 0.42) -> StandardMaterial3D:
	var img := Image.create(TEX_PX, TEX_PX, false, Image.FORMAT_RGBA8)
	var c := (TEX_PX - 1) * 0.5
	for y in range(TEX_PX):
		for x in range(TEX_PX):
			var r := Vector2(x - c, y - c).length() / (TEX_PX * 0.5)
			img.set_pixel(x, y, Color(1, 1, 1, pow(clampf(1.0 - r, 0.0, 1.0), 1.4)))
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_texture = ImageTexture.create_from_image(img)
	m.albedo_color = Color(0.02, 0.025, 0.035, alpha)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.disable_receive_shadows = true
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	return m


static func make_quad(mat: Material = null) -> PlaneMesh:
	var pm := PlaneMesh.new()
	pm.size = Vector2(1, 1)
	pm.material = mat
	return pm
