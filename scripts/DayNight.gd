extends Node
## Day and night. One day lasts 16 real minutes (Game.time_of_day: 0 = midnight, 0.25 = sunrise, 0.5 = noon,
## 0.75 = sunset). Drives the sky colours, the fog (tinted by the region Kael is in), the ambient light and the one
## and only directional light, which is the sun by day and the moon by night (a second light would cost too much on
## phones). Nights are bright and blue (v0.5.0): clearly moonlit, never black. Stars and a soft moon appear after dark. The water takes the colour of the sky.

const DAY_SECONDS: float = 960.0
const SUN_TILT: float = 0.35
const BASE_FOG: float = 0.0155
const STAR_COUNT: int = 280

const NIGHT_TOP: Color = Color(0.04, 0.07, 0.17)
const NIGHT_HOR: Color = Color(0.1, 0.15, 0.3)
const DAY_TOP: Color = Color(0.22, 0.34, 0.54)
const DAY_HOR: Color = Color(0.58, 0.63, 0.68)
const TWI_TOP: Color = Color(0.16, 0.17, 0.32)
const TWI_HOR: Color = Color(0.95, 0.52, 0.3)

var sun: DirectionalLight3D = null
var environment: Environment = null
## Set to false to freeze the clock (cutscenes of the story, tests).
var advance: bool = true

var _world: Node3D = null
var _sky_mat: ProceduralSkyMaterial = null
var _stars: MeshInstance3D = null
var _star_mat: StandardMaterial3D = null
var _moon: MeshInstance3D = null
var _sky_t: float = 0.0
var _region_fog: Color = Color(0.5, 0.5, 0.5)
var _region_mul: float = 1.0


## Creates the environment, the light, the stars and the moon inside the 3D world (the SubViewport).
func build(world: Node3D) -> void:
	_world = world
	_sky_mat = ProceduralSkyMaterial.new()
	_sky_mat.sun_angle_max = 22.0
	_sky_mat.sun_curve = 0.18
	var sky: Sky = Sky.new()
	sky.sky_material = _sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_32
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.tonemap_exposure = 1.0
	environment.fog_enabled = true
	environment.fog_sky_affect = 0.0
	environment.fog_density = BASE_FOG
	environment.adjustment_enabled = true
	environment.adjustment_saturation = 1.08
	environment.adjustment_contrast = 1.06
	var world_env: WorldEnvironment = WorldEnvironment.new()
	world_env.environment = environment
	world.add_child(world_env)
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = false  # Quality switches this on for phones that can afford it
	sun.shadow_bias = 0.06
	sun.shadow_normal_bias = 1.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 32.0
	world.add_child(sun)
	_build_stars()
	_build_moon()
	apply_now()


func set_time(t: float) -> void:
	Game.time_of_day = fposmod(t, 1.0)
	apply_now()


func apply_now() -> void:
	if sun == null:
		return
	_update_region()
	_update_light()
	_update_sky()


## "Dawn", "Day", "Dusk" or "Night" (for the HUD clock and the rest menu).
func phase_name() -> String:
	var t: float = Game.time_of_day
	if t >= 0.2 and t < 0.3:
		return "Dawn"
	if t >= 0.3 and t < 0.7:
		return "Day"
	if t >= 0.7 and t < 0.8:
		return "Dusk"
	return "Night"


func clock_text() -> String:
	var minutes: int = int(Game.time_of_day * 1440.0) % 1440
	var hours: int = floori(float(minutes) / 60.0)
	return "%02d:%02d" % [hours, minutes - hours * 60]


# ---------------------------------------------------------------- per frame

func _process(delta: float) -> void:
	if sun == null:
		return
	if advance:
		Game.time_of_day = fposmod(Game.time_of_day + delta / DAY_SECONDS, 1.0)
	_update_light()
	_sky_t -= delta
	if _sky_t <= 0.0:
		_sky_t = 0.25
		_update_region()
		_update_sky()
	_follow_camera()


## The sun / moon: the direction and strength of the one directional light.
func _update_light() -> void:
	var t: float = Game.time_of_day
	var theta: float = (t - 0.25) * TAU
	# a path from east over the south to west, tilted a little
	var p: Vector3 = Vector3(cos(theta), sin(theta) * cos(SUN_TILT), sin(theta) * sin(SUN_TILT))
	var elev: float = -cos(t * TAU)
	var up: Vector3 = Vector3.UP
	if elev >= 0.0:
		sun.basis = Basis.looking_at(-p, up)
		sun.light_color = Color(1.0, 0.5, 0.26).lerp(Color(1.0, 0.92, 0.8), smoothstep(0.0, 0.5, elev))
		sun.light_energy = 1.35 * smoothstep(0.02, 0.3, elev)
	else:
		sun.basis = Basis.looking_at(p, up)
		sun.light_color = Color(0.62, 0.72, 1.0)
		sun.light_energy = 0.72 * smoothstep(0.02, 0.3, -elev)
	if _moon != null:
		var moon_dir: Vector3 = -p
		_moon.visible = moon_dir.y > 0.04 and elev < 0.1
		_moon.set_meta("dir", moon_dir)


func _update_region() -> void:
	var world = Game.world
	if world == null or not is_instance_valid(world):
		return
	var fp: Vector3 = world.call("focus_pos")
	var terrain = world.get("terrain")
	if terrain == null:
		return
	_region_fog = terrain.fog_color_at(fp.x, fp.z)
	_region_mul = terrain.fog_mul_at(fp.x, fp.z)


## Sky colours, fog, ambient light, water tint, stars. (A few times a second is plenty.)
func _update_sky() -> void:
	var day: float = Game.daylight()
	var elev: float = -cos(Game.time_of_day * TAU)
	var twi: float = clampf(1.0 - absf(elev) / 0.32, 0.0, 1.0)
	var top: Color = NIGHT_TOP.lerp(DAY_TOP, day).lerp(TWI_TOP, twi * 0.75)
	var hor: Color = NIGHT_HOR.lerp(DAY_HOR, day).lerp(TWI_HOR, twi * 0.85)
	_sky_mat.sky_top_color = top
	_sky_mat.sky_horizon_color = hor
	_sky_mat.ground_horizon_color = hor.darkened(0.15)
	_sky_mat.ground_bottom_color = top.darkened(0.5)
	# fog: the horizon colour, pulled toward the colour of the land Kael stands in
	var land_k: float = 0.45 + 0.55 * day
	var land: Color = Color(_region_fog.r * land_k, _region_fog.g * land_k, _region_fog.b * land_k)
	var fog: Color = hor.lerp(land, 0.5)
	environment.fog_light_color = fog
	environment.fog_density = BASE_FOG * _region_mul * (1.0 + 0.12 * (1.0 - day))
	var amb: Color = Color(0.22, 0.3, 0.5).lerp(Color(0.5, 0.55, 0.68), day).lerp(Color(0.55, 0.42, 0.45), twi * 0.5)
	environment.ambient_light_color = amb
	environment.ambient_light_energy = lerpf(0.9, 0.85, day)
	var world = Game.world
	if world != null and is_instance_valid(world):
		world.call("set_water_tint", hor.lerp(Color(0.1, 0.18, 0.2), 0.6))
	var night: float = 1.0 - day
	var a: float = clampf((night - 0.35) / 0.65, 0.0, 1.0)
	if _stars != null:
		_stars.visible = a > 0.02
		_star_mat.albedo_color = Color(1.0, 1.0, 1.0, a)
		_stars.rotation = Vector3(0.0, 0.0, Game.time_of_day * TAU)
	if _moon != null:
		var mat: StandardMaterial3D = _moon.get_active_material(0) as StandardMaterial3D
		if mat != null:
			mat.albedo_color = Color(0.85, 0.9, 1.0, clampf(a * 1.2, 0.0, 0.95))


## The stars and the moon sit on a big dome that always stays centred on the camera.
func _follow_camera() -> void:
	if _world == null:
		return
	var cam: Camera3D = _world.get_viewport().get_camera_3d()
	if cam == null:
		return
	var c: Vector3 = cam.global_position
	if _stars != null and _stars.visible:
		_stars.global_position = c
	if _moon != null and _moon.visible:
		var dir: Vector3 = _moon.get_meta("dir", Vector3.UP)
		_moon.global_position = c + dir * 135.0


# ---------------------------------------------------------------- building

func _build_stars() -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 91
	var verts: PackedVector3Array = PackedVector3Array()
	var cols: PackedColorArray = PackedColorArray()
	for i in STAR_COUNT:
		var u: float = rng.randf_range(-0.2, 1.0)
		var a: float = rng.randf() * TAU
		var r: float = sqrt(1.0 - u * u)
		verts.append(Vector3(r * cos(a), u, r * sin(a)) * 118.0)
		var b: float = rng.randf_range(0.45, 1.0)
		cols.append(Color(b, b, minf(b * 1.08, 1.0), 1.0))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS, arrays)
	_star_mat = StandardMaterial3D.new()
	_star_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_star_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_star_mat.vertex_color_use_as_albedo = true
	_star_mat.use_point_size = true
	_star_mat.point_size = 2.4
	_star_mat.disable_fog = true
	_star_mat.albedo_color = Color(1.0, 1.0, 1.0, 0.0)
	mesh.surface_set_material(0, _star_mat)
	_stars = MeshInstance3D.new()
	_stars.mesh = mesh
	_stars.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_stars.visible = false
	_stars.extra_cull_margin = 16384.0
	_world.add_child(_stars)


func _build_moon() -> void:
	_moon = Fx.make_glow(Color(0.85, 0.9, 1.0, 0.9), 15.0)
	var mat: StandardMaterial3D = _moon.get_active_material(0) as StandardMaterial3D
	if mat != null:
		mat.disable_fog = true
	_moon.visible = false
	_world.add_child(_moon)
