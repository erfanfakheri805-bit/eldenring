extends Node3D
## Things lying in the world: glowing orbs (Ash, Ember Phials, Purifying Salt) that Kael can take once, and the
## marker of the Ash he dropped when he died (walk into it to get everything back).

const DATA = preload("res://scripts/Data.gd")
const MESHBUF = preload("res://scripts/MeshBuf.gd")

const REACH: float = 2.6
const LOST_REACH: float = 2.4
const GOLD: Color = Color(1.0, 0.78, 0.35)
const TEAL: Color = Color(0.45, 1.0, 0.9)
const PALE: Color = Color(0.86, 0.92, 1.0)

## Set by World before the node enters the tree. An orb has a pickup_id (see Data.ORBS); the marker has lost = true.
var pickup_id: String = ""
var lost: bool = false
var amount: int = 0

var _item: String = ""
var _body: Node3D = null
var _core: MeshInstance3D = null
var _glow: MeshInstance3D = null
var _base_y: float = 1.0
var _taken: bool = false
var _t: float = 0.0
var _poll: float = 0.0
var _ember_t: float = 1.0
var _color: Color = GOLD


func _ready() -> void:
	_body = Node3D.new()
	add_child(_body)
	_t = float(absi(pickup_id.hash()) % 1000) * 0.01
	if lost:
		add_to_group("lost_marker")
		_base_y = 1.15
		_color = GOLD
		_build_lost()
		return
	var data: Dictionary = {}
	for o in DATA.ORBS:
		var d: Dictionary = o
		if str(d["id"]) == pickup_id:
			data = d
	if data.is_empty():
		push_warning("Pickup: unknown id " + pickup_id)
		return
	_item = str(data["item"])
	amount = int(data["amount"])
	if _item == "phial":
		_color = TEAL
	elif _item == "salt":
		_color = PALE
	else:
		_color = GOLD
	add_to_group("interactable")
	_build_orb()
	if Game.has_flag(pickup_id):
		_set_taken()


# ---------------------------------------------------------------- interaction (called by Player)

func can_interact(pos: Vector3) -> bool:
	if lost or _taken or _item == "" or not visible:
		return false
	var dx: float = pos.x - global_position.x
	var dz: float = pos.z - global_position.z
	if dx * dx + dz * dz > REACH * REACH:
		return false
	return absf(pos.y - global_position.y) < 2.5


func prompt_text() -> String:
	if _item == "phial":
		return "TAKE PHIAL"
	if _item == "salt":
		return "TAKE SALT"
	return "TAKE ASH"


func interact(_player) -> void:
	if lost or _taken:
		return
	if _item == "ash":
		Game.add_ash(amount)
		Game.toast("+" + str(amount) + " ASH", GOLD)
	elif _item == "phial":
		Game.add_flask_capacity()
		Game.toast("EMBER PHIAL: you can carry one more flask", TEAL)
	elif _item == "salt":
		Game.add_corruption(-20.0)
		Game.toast("PURIFYING SALT: the Blight in you ebbs", PALE)
	Game.set_flag(pickup_id)
	Fx.burst("spark", global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
	Fx.burst("ember", global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
	_play_sound("pickup")
	_set_taken()


# ---------------------------------------------------------------- per frame

func _process(delta: float) -> void:
	if _body == null or _taken or not is_visible_in_tree():
		return
	_t += delta
	if _core != null:
		_core.position.y = _base_y + sin(_t * 2.2) * 0.1
		_glow.position.y = _core.position.y
		var f: float = 1.0 + 0.08 * sin(_t * 3.4)
		_glow.scale = Vector3(f, f, f)
	_ember_t -= delta
	if _ember_t <= 0.0:
		_ember_t = randf_range(1.2, 2.6)
		Fx.burst("ember", global_position + Vector3(0.0, _base_y, 0.0), Vector3.UP)
	if lost:
		_poll -= delta
		if _poll <= 0.0:
			_poll = 0.1
			_check_lost()


func _check_lost() -> void:
	var p = Game.player
	if p == null or not is_instance_valid(p):
		return
	if not bool(p.call("is_alive")):
		return
	var dx: float = p.global_position.x - global_position.x
	var dz: float = p.global_position.z - global_position.z
	if dx * dx + dz * dz > LOST_REACH * LOST_REACH:
		return
	if absf(p.global_position.y - global_position.y) > 3.0:
		return
	var got: int = Game.recover_lost_ash()
	if got > 0:
		Game.toast("ASH RECOVERED  +" + str(got), GOLD)
		Game.banner("ASH RECOVERED", GOLD)
		Fx.burst("spark", global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
		Fx.burst("ash", global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
		_play_sound("pickup")
	_taken = true
	queue_free()


func _set_taken() -> void:
	_taken = true
	_body.visible = false
	remove_from_group("interactable")


func _play_sound(sound: String) -> void:
	var audio = get_node_or_null("/root/Audio")
	if audio != null:
		audio.call("play", sound, -2.0)


# ---------------------------------------------------------------- building

func _build_orb() -> void:
	var mb: MESHBUF = MESHBUF.new()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = pickup_id.hash()
	var stone: Color = Color(0.3, 0.29, 0.28)
	for k in 5:
		var a: float = rng.randf() * TAU
		var r: float = rng.randf_range(0.35, 0.8)
		mb.rock(Vector3(cos(a) * r, 0.0, sin(a) * r), rng.randf_range(0.22, 0.42), stone, rng)
	mb.frustum(mb.make_xf(Vector3(0.0, -0.1, 0.0)), 0.4, 0.3, 0.45, 6, stone.darkened(0.3), stone, true)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mb.build()
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 1.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	_body.add_child(mi)
	_base_y = 1.0
	_make_core(0.19, 1.7, 4.2)
	_add_beam(0.22, 16.0, 0.28, 0.1)


func _build_lost() -> void:
	_make_core(0.26, 2.4, 5.5)
	var ring: MeshInstance3D = Fx.make_ground_glow(Color(0.9, 0.3, 0.15, 0.38), 4.2)
	ring.position = Vector3(0.0, 0.08, 0.0)
	_body.add_child(ring)
	_add_beam(0.3, 22.0, 0.4, 0.13)


func _make_core(radius: float, glow_size: float, halo_size: float) -> void:
	var sph: SphereMesh = SphereMesh.new()
	sph.radius = radius
	sph.height = radius * 2.0
	sph.radial_segments = 8
	sph.rings = 4
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = _color.lightened(0.35)
	sph.material = mat
	_core = MeshInstance3D.new()
	_core.mesh = sph
	_core.position = Vector3(0.0, _base_y, 0.0)
	_core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_body.add_child(_core)
	_glow = Fx.make_glow(Color(_color.r, _color.g, _color.b, 0.9), glow_size)
	_glow.position = Vector3(0.0, _base_y, 0.0)
	_body.add_child(_glow)
	var halo: MeshInstance3D = Fx.make_glow(Color(_color.r, _color.g, _color.b, 0.22), halo_size)
	halo.position = Vector3(0.0, _base_y, 0.0)
	_body.add_child(halo)


func _add_beam(alpha: float, height: float, r0: float, r1: float) -> void:
	var beam: MeshInstance3D = Fx.make_beam(Color(_color.r, _color.g, _color.b, alpha), height, r0, r1)
	beam.position = Vector3(0.0, 0.3, 0.0)
	_body.add_child(beam)
