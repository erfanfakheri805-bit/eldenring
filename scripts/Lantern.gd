extends Node3D
## A lantern: the checkpoint of the game. Kael lights it, then rests there (heal, refill flasks, level up,
## upgrade the sword, fast travel). Built from a few low-poly parts plus cheap glow sprites and a tall beam of
## light, so it can be seen from far away at night. The glow is faked: real point lights would be too slow on phones.

const MESHBUF = preload("res://scripts/MeshBuf.gd")

const REACH: float = 3.6
const LAMP_Y: float = 2.8

## Set by World before the node enters the tree.
var lantern_id: String = ""
## A lantern that only appears once this boss is dead (the Huntsman's courtyard).
var after_boss: String = ""

var _body: Node3D = null
var _solid: StaticBody3D = null
var _core_mat: StandardMaterial3D = null
var _flame: MeshInstance3D = null
var _halo: MeshInstance3D = null
var _ground: MeshInstance3D = null
var _beam: MeshInstance3D = null
var _lit: bool = false
var _hidden: bool = false
var _poll: float = 0.0
var _t: float = 0.0
var _ember_t: float = 1.0
var _night: float = -1.0


func _ready() -> void:
	add_to_group("interactable")
	add_to_group("lantern")
	_body = Node3D.new()
	add_child(_body)
	_build_structure()
	_build_glow()
	_build_collision()
	_t = float(absi(lantern_id.hash()) % 1000) * 0.01
	_sync(true)


# ---------------------------------------------------------------- interaction (called by Player)

func can_interact(pos: Vector3) -> bool:
	if _hidden or not visible:
		return false
	var dx: float = pos.x - global_position.x
	var dz: float = pos.z - global_position.z
	if dx * dx + dz * dz > REACH * REACH:
		return false
	return absf(pos.y - global_position.y) < 3.0


func prompt_text() -> String:
	return "REST" if _lit else "LIGHT"


func interact(_player) -> void:
	if _hidden:
		return
	if not _lit:
		Game.discover_lantern(lantern_id)
		Game.banner("LANTERN LIT", Color(1.0, 0.85, 0.5))
		_set_lit(true)
		Fx.burst("ember", global_position + Vector3(0.0, LAMP_Y, 0.0), Vector3.UP)
		Fx.burst("spark", global_position + Vector3(0.0, LAMP_Y, 0.0), Vector3.UP)
	Game.begin_rest(lantern_id, global_position)


# ---------------------------------------------------------------- per frame

func _process(delta: float) -> void:
	if _body == null or not is_visible_in_tree():
		return
	_t += delta
	_poll -= delta
	if _poll <= 0.0:
		_poll = 0.5
		_sync(false)
	if _lit and not _hidden:
		var f: float = 1.0 + 0.1 * sin(_t * 9.0) + 0.06 * sin(_t * 23.0 + 1.3)
		_flame.scale = Vector3(f, f, f)
		var g: float = 1.0 + 0.05 * sin(_t * 2.7)
		_halo.scale = Vector3(g, g, g)
		_ember_t -= delta
		if _ember_t <= 0.0:
			_ember_t = randf_range(1.6, 3.4)
			Fx.burst("ember", global_position + Vector3(randf_range(-0.2, 0.2), LAMP_Y - 0.2, randf_range(-0.2, 0.2)), Vector3.UP)


## Keeps the look in step with the game state: lit or not, hidden until a boss is dead, brighter at night.
func _sync(force: bool) -> void:
	var hide_now: bool = false
	if after_boss != "" and not Game.has_flag("boss_" + after_boss + "_dead"):
		hide_now = true
	if force or hide_now != _hidden:
		_hidden = hide_now
		_body.visible = not _hidden
		_solid.collision_layer = 0 if _hidden else 1
	var lit_now: bool = bool(Game.discovered.get(lantern_id, false))
	if force or lit_now != _lit:
		_set_lit(lit_now)
	var night: float = 1.0 - Game.daylight()
	if force or absf(night - _night) > 0.02:
		_night = night
		var k: float = 0.5 + 0.5 * night
		_halo.transparency = 1.0 - k
		_ground.transparency = 1.0 - k
		_beam.transparency = 1.0 - (0.35 + 0.65 * night)


func _set_lit(on: bool) -> void:
	_lit = on
	_flame.visible = on
	_halo.visible = on
	_ground.visible = on
	_beam.visible = on
	if on:
		_core_mat.albedo_color = Color(1.0, 0.78, 0.4)
	else:
		_core_mat.albedo_color = Color(0.2, 0.17, 0.15)


# ---------------------------------------------------------------- building

func _build_structure() -> void:
	var mb: MESHBUF = MESHBUF.new()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = lantern_id.hash()
	var stone: Color = Color(0.3, 0.29, 0.28)
	var iron: Color = Color(0.14, 0.13, 0.14)
	mb.box(mb.make_xf(Vector3(0.0, -0.15, 0.0), rng.randf() * TAU), Vector3(1.9, 0.55, 1.9), stone.darkened(0.3), stone)
	mb.box(mb.make_xf(Vector3(0.0, 0.38, 0.0), rng.randf() * TAU), Vector3(1.25, 0.32, 1.25), stone.darkened(0.15), stone.lightened(0.1))
	mb.frustum(mb.make_xf(Vector3(0.0, 0.68, 0.0)), 0.14, 0.09, 1.78, 6, iron.darkened(0.2), iron)
	# the lamp cage: a floor plate, four thin bars and a roof
	mb.box(mb.make_xf(Vector3(0.0, 2.42, 0.0)), Vector3(0.74, 0.07, 0.74), iron, iron.lightened(0.1))
	for k in 4:
		var a: float = TAU * float(k) / 4.0 + PI * 0.25
		mb.frustum(mb.make_xf(Vector3(cos(a) * 0.3, 2.45, sin(a) * 0.3)), 0.04, 0.035, 0.7, 4, iron, iron.lightened(0.1))
	mb.frustum(mb.make_xf(Vector3(0.0, 3.15, 0.0)), 0.46, 0.0, 0.34, 6, iron.darkened(0.1), iron.lightened(0.15))
	for k in 6:
		var ra: float = rng.randf() * TAU
		var rr: float = rng.randf_range(1.45, 2.0)
		mb.rock(Vector3(cos(ra) * rr, 0.0, sin(ra) * rr), rng.randf_range(0.25, 0.5), stone, rng)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mb.build()
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 1.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	_body.add_child(mi)


func _build_glow() -> void:
	var sph: SphereMesh = SphereMesh.new()
	sph.radius = 0.16
	sph.height = 0.32
	sph.radial_segments = 8
	sph.rings = 4
	_core_mat = StandardMaterial3D.new()
	_core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_core_mat.albedo_color = Color(0.2, 0.17, 0.15)
	sph.material = _core_mat
	var core: MeshInstance3D = MeshInstance3D.new()
	core.mesh = sph
	core.position = Vector3(0.0, LAMP_Y, 0.0)
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_body.add_child(core)
	_flame = Fx.make_glow(Color(1.0, 0.62, 0.25, 0.95), 1.5)
	_flame.position = Vector3(0.0, LAMP_Y, 0.0)
	_body.add_child(_flame)
	_halo = Fx.make_glow(Color(1.0, 0.55, 0.2, 0.3), 7.0)
	_halo.position = Vector3(0.0, LAMP_Y, 0.0)
	_body.add_child(_halo)
	_ground = Fx.make_ground_glow(Color(1.0, 0.62, 0.28, 0.34), 9.0)
	_ground.position = Vector3(0.0, 0.08, 0.0)
	_body.add_child(_ground)
	_beam = Fx.make_beam(Color(1.0, 0.8, 0.45, 0.3), 52.0, 0.5, 0.16)
	_beam.position = Vector3(0.0, 0.4, 0.0)
	_body.add_child(_beam)


func _build_collision() -> void:
	_solid = StaticBody3D.new()
	_solid.collision_layer = 1
	_solid.collision_mask = 0
	var cs: CollisionShape3D = CollisionShape3D.new()
	var cyl: CylinderShape3D = CylinderShape3D.new()
	cyl.radius = 0.85
	cyl.height = 3.2
	cs.shape = cyl
	cs.position = Vector3(0.0, 1.6, 0.0)
	_solid.add_child(cs)
	add_child(_solid)
