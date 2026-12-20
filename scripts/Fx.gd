extends Node
## Small effect helpers (autoload name: Fx): hit-stop / slow motion, camera shake and pooled particle bursts.
## The particle emitters are created once in setup() and re-used, so nothing is allocated during a fight.

var hitstop_enabled: bool = true

var _hitstop_end_us: int = 0
var _in_hitstop: bool = false
var _trauma: float = 0.0
var _last_us: int = 0
var _pools: Dictionary = {}
var _cursor: Dictionary = {}
var _rings: Array = []
var _ring_i: int = 0
var _discs: Array = []
var _disc_i: int = 0
var _glow_tex: Texture2D = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_last_us = Time.get_ticks_usec()


func _process(_delta: float) -> void:
	var now: int = Time.get_ticks_usec()
	var real_dt: float = clampf(float(now - _last_us) / 1000000.0, 0.0, 0.1)
	_last_us = now
	if _in_hitstop and now >= _hitstop_end_us:
		_in_hitstop = false
		Engine.time_scale = 1.0
	if _trauma > 0.0:
		_trauma = maxf(0.0, _trauma - real_dt * 1.6)


## Called by Main after the 3D world exists (and again after every scene reload).
func setup(world: Node3D) -> void:
	_pools.clear()
	_cursor.clear()
	_in_hitstop = false
	_trauma = 0.0
	Engine.time_scale = 1.0
	# kind, count, particles per burst, colour, size, lifetime, speed min / max, spread, gravity
	_make_pool(world, "spark", 8, 9, Color(1.0, 0.82, 0.45), 0.07, 0.32, 3.0, 7.0, 65.0, 14.0)
	_make_pool(world, "ichor", 6, 12, Color(0.6, 0.05, 0.12), 0.1, 0.5, 1.5, 4.5, 70.0, 9.0)
	_make_pool(world, "dust", 4, 8, Color(0.6, 0.55, 0.46), 0.24, 0.6, 0.6, 1.8, 80.0, -0.8)
	_make_pool(world, "blight", 6, 12, Color(0.72, 0.32, 1.0), 0.12, 0.75, 1.0, 3.6, 90.0, -1.4)
	_make_pool(world, "splash", 4, 10, Color(0.82, 0.92, 1.0), 0.1, 0.5, 1.6, 3.6, 45.0, 10.0)
	_make_pool(world, "ember", 5, 8, Color(1.0, 0.72, 0.28), 0.08, 1.1, 0.6, 1.8, 40.0, -1.2)
	_make_pool(world, "ash", 4, 14, Color(0.86, 0.82, 0.72), 0.09, 0.9, 0.5, 2.2, 90.0, -0.6)
	_make_rings(world)


## Freezes the game for a moment (hit-stop). With a larger duration and scale around 0.3 it is a slow-motion beat.
func hitstop(seconds: float, time_scale: float = 0.04) -> void:
	if not hitstop_enabled:
		return
	var end_us: int = Time.get_ticks_usec() + int(seconds * 1000000.0)
	if end_us > _hitstop_end_us:
		_hitstop_end_us = end_us
	_in_hitstop = true
	Engine.time_scale = time_scale


func add_shake(amount: float) -> void:
	_trauma = minf(1.0, _trauma + amount)


## Offset for the camera this frame (metres).
func shake_offset() -> Vector3:
	if _trauma <= 0.0:
		return Vector3.ZERO
	var s: float = _trauma * _trauma
	return Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), 0.0) * (0.16 * s)


## kind: "spark", "ichor" or "dust".
func burst(kind: String, pos: Vector3, dir: Vector3 = Vector3.UP) -> void:
	if not _pools.has(kind):
		return
	var pool: Array = _pools[kind]
	if pool.is_empty():
		return
	var i: int = int(_cursor[kind])
	_cursor[kind] = (i + 1) % pool.size()
	var p = pool[i]
	if p == null or not is_instance_valid(p):
		return
	if not p.is_inside_tree():
		return
	p.global_position = pos
	if dir.length() > 0.01:
		p.direction = dir.normalized()
	p.restart()
	p.emitting = true


## Expanding shockwave ring on the ground. The alpha of `color` is the starting opacity.
func ring(pos: Vector3, radius: float, color: Color, seconds: float = 0.45) -> void:
	if _rings.is_empty():
		return
	var inst = _rings[_ring_i]
	_ring_i = (_ring_i + 1) % _rings.size()
	if inst == null or not is_instance_valid(inst) or not inst.is_inside_tree():
		return
	var old = inst.get_meta("tw", null)
	if old != null and old.is_valid():
		old.kill()
	var mat: StandardMaterial3D = inst.material_override
	mat.albedo_color = color
	inst.global_position = pos + Vector3(0.0, 0.1, 0.0)
	inst.scale = Vector3(0.4, 0.12, 0.4)
	inst.visible = true
	var tw: Tween = create_tween()
	tw.set_parallel(true)
	tw.tween_property(inst, "scale", Vector3(radius, 0.12, radius), seconds).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tw.tween_property(mat, "albedo_color:a", 0.0, seconds)
	tw.chain().tween_callback(inst.hide)
	inst.set_meta("tw", tw)


## Warning disc on the ground that fills in over `seconds`: the telegraph of an area attack.
func disc(pos: Vector3, radius: float, seconds: float, color: Color = Color(1.0, 0.3, 0.1, 0.5)) -> void:
	if _discs.is_empty():
		return
	var inst = _discs[_disc_i]
	_disc_i = (_disc_i + 1) % _discs.size()
	if inst == null or not is_instance_valid(inst) or not inst.is_inside_tree():
		return
	var old = inst.get_meta("tw", null)
	if old != null and old.is_valid():
		old.kill()
	var mat: StandardMaterial3D = inst.material_override
	mat.albedo_color = Color(color.r, color.g, color.b, 0.0)
	inst.global_position = pos + Vector3(0.0, 0.06, 0.0)
	inst.scale = Vector3(radius, 1.0, radius)
	inst.visible = true
	var tw: Tween = create_tween()
	tw.tween_property(mat, "albedo_color:a", color.a, maxf(seconds, 0.05))
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.18)
	tw.tween_callback(inst.hide)
	inst.set_meta("tw", tw)


## Soft round light texture (white centre, transparent edge) used by every glow in the game.
func glow_texture() -> Texture2D:
	if _glow_tex == null:
		var grad: Gradient = Gradient.new()
		grad.offsets = PackedFloat32Array([0.0, 0.3, 1.0])
		grad.colors = PackedColorArray([Color(1.0, 1.0, 1.0, 1.0), Color(1.0, 1.0, 1.0, 0.32), Color(1.0, 1.0, 1.0, 0.0)])
		var tex: GradientTexture2D = GradientTexture2D.new()
		tex.gradient = grad
		tex.fill = GradientTexture2D.FILL_RADIAL
		tex.fill_from = Vector2(0.5, 0.5)
		tex.fill_to = Vector2(1.0, 0.5)
		tex.width = 64
		tex.height = 64
		_glow_tex = tex
	return _glow_tex


## A camera-facing additive glow sprite (lantern flames, orbs, bolts). The caller adds it to the scene.
func make_glow(color: Color, size: float) -> MeshInstance3D:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(size, size)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_texture = glow_texture()
	mat.albedo_color = color
	mat.disable_receive_shadows = true
	quad.material = mat
	var inst: MeshInstance3D = MeshInstance3D.new()
	inst.mesh = quad
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return inst


## A flat soft glow lying on the ground (the lit patch around a lantern). The caller adds it to the scene.
func make_ground_glow(color: Color, size: float) -> MeshInstance3D:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(size, size)
	quad.orientation = PlaneMesh.FACE_Y
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_texture = glow_texture()
	mat.albedo_color = color
	mat.disable_receive_shadows = true
	quad.material = mat
	var inst: MeshInstance3D = MeshInstance3D.new()
	inst.mesh = quad
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return inst


## A tall, faint column of light (lanterns, the lost-Ash marker): strongest at the foot, fading out at the top.
func make_beam(color: Color, height: float, r0: float, r1: float) -> MeshInstance3D:
	var sides: int = 8
	var verts: PackedVector3Array = PackedVector3Array()
	var cols: PackedColorArray = PackedColorArray()
	var top: Color = Color(color.r, color.g, color.b, 0.0)
	for k in sides:
		var a0: float = TAU * float(k) / float(sides)
		var a1: float = TAU * float(k + 1) / float(sides)
		var b0: Vector3 = Vector3(cos(a0) * r0, 0.0, sin(a0) * r0)
		var b1: Vector3 = Vector3(cos(a1) * r0, 0.0, sin(a1) * r0)
		var t0: Vector3 = Vector3(cos(a0) * r1, height, sin(a0) * r1)
		var t1: Vector3 = Vector3(cos(a1) * r1, height, sin(a1) * r1)
		verts.append(b0)
		verts.append(t0)
		verts.append(b1)
		cols.append(color)
		cols.append(top)
		cols.append(color)
		verts.append(b1)
		verts.append(t0)
		verts.append(t1)
		cols.append(color)
		cols.append(top)
		cols.append(top)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.vertex_color_use_as_albedo = true
	mat.disable_receive_shadows = true
	mesh.surface_set_material(0, mat)
	var inst: MeshInstance3D = MeshInstance3D.new()
	inst.mesh = mesh
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return inst


func _make_rings(world: Node3D) -> void:
	_rings.clear()
	_discs.clear()
	_ring_i = 0
	_disc_i = 0
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = 0.9
	torus.outer_radius = 1.0
	torus.rings = 28
	torus.ring_segments = 4
	var plate: CylinderMesh = CylinderMesh.new()
	plate.top_radius = 1.0
	plate.bottom_radius = 1.0
	plate.height = 0.04
	plate.radial_segments = 28
	plate.rings = 1
	for _i in 6:
		_rings.append(_make_flat(world, torus))
	for _i in 6:
		_discs.append(_make_flat(world, plate))


func _make_flat(world: Node3D, mesh: Mesh) -> MeshInstance3D:
	var inst: MeshInstance3D = MeshInstance3D.new()
	inst.mesh = mesh
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mat.albedo_color = Color(1.0, 0.4, 0.1, 0.0)
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.visible = false
	world.add_child(inst)
	return inst


func _make_pool(world: Node3D, kind: String, count: int, amount: int, color: Color, size: float, life: float, vmin: float, vmax: float, spread: float, grav: float) -> void:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(size, size)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	quad.material = mat

	var ramp: Gradient = Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.6, 1.0])
	ramp.colors = PackedColorArray([color, color, Color(color.r, color.g, color.b, 0.0)])

	var pool: Array = []
	for _i in count:
		var p: CPUParticles3D = CPUParticles3D.new()
		p.emitting = false
		p.one_shot = true
		p.explosiveness = 1.0
		p.amount = amount
		p.lifetime = life
		p.mesh = quad
		p.direction = Vector3.UP
		p.spread = spread
		p.initial_velocity_min = vmin
		p.initial_velocity_max = vmax
		p.gravity = Vector3(0.0, -grav, 0.0)
		p.scale_amount_min = 0.6
		p.scale_amount_max = 1.3
		p.color_ramp = ramp
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		world.add_child(p)
		pool.append(p)
	_pools[kind] = pool
	_cursor[kind] = 0
