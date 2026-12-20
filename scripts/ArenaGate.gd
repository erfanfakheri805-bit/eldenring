extends Node3D
## A boss arena: a ring of ruined wall, a fog gate where Kael enters and a second one opposite that stays shut.
## Using the entrance fog plays the boss intro (a short cutscene), then the fight starts and the doors stay closed
## until the boss is dead. If Kael dies, World.reset_camps() calls reset(): the doors close again and the boss is
## back at full strength. States: 0 waiting, 1 intro, 2 fight, 3 won.

const DATA = preload("res://scripts/Data.gd")
const MESHBUF = preload("res://scripts/MeshBuf.gd")

const SEGMENTS_PER_ARC: int = 13
const GATE_HALF: float = 3.6
const WALL_THICK: float = 2.4
const REACH: float = 4.4
const ENEMY_PATH: String = "res://scripts/Enemy.gd"
const INTRO_LINES: Dictionary = {
	"huntsman": ["Once he was the finest hunter of the Order.", "Now he hunts only what is left of the living."],
	"sovereign": ["At the top of the Spire the Blight wears a crown.", "It has waited a long time for a hunter. It has waited for you."],
}

## Set by World before the node enters the tree (see Data.ARENAS).
var arena_id: String = ""

var boss_kind: String = ""
var state: int = 0

var _data: Dictionary = {}
var _radius: float = 26.0
## Unit vector (x, z) from the middle of the arena to its entrance.
var _dir: Vector2 = Vector2(1.0, 0.0)
var _gate_angle: float = 0.0
var _boss = null
var _doors: Array = []
var _fogs: Array = []
var _flames: Array = []
var _t: float = 0.0
var _poll: float = 0.0
var _stone: Color = Color(0.34, 0.32, 0.31)
var _floor: Color = Color(0.2, 0.19, 0.18)
var _fire: Color = Color(1.0, 0.55, 0.2)
var _tint: Color = Color(0.9, 0.82, 0.68)
var _accent: Color = Color(1.0, 0.35, 0.1)


func _ready() -> void:
	for a in DATA.ARENAS:
		var d: Dictionary = a
		if str(d["id"]) == arena_id:
			_data = d
	if _data.is_empty():
		push_warning("ArenaGate: unknown id " + arena_id)
		return
	boss_kind = str(_data["boss"])
	_radius = float(_data["radius"])
	var cpos: Vector2 = _data["pos"]
	var gpos: Vector2 = _data["gate"]
	_dir = (gpos - cpos).normalized()
	_gate_angle = atan2(_dir.y, _dir.x)
	_pick_palette()
	add_to_group("interactable")
	add_to_group("arena")
	_build_wall()
	_build_floor()
	_build_gates()
	if Game.has_flag("boss_" + boss_kind + "_dead"):
		state = 3
		_set_doors(false)
	else:
		_spawn_boss()


# ---------------------------------------------------------------- interaction (called by Player)

func can_interact(pos: Vector3) -> bool:
	if state != 0 or _data.is_empty() or not visible:
		return false
	var gate: Vector3 = _gate_world()
	var dx: float = pos.x - gate.x
	var dz: float = pos.z - gate.z
	if dx * dx + dz * dz > REACH * REACH:
		return false
	# only from outside the ring
	var cx: float = pos.x - global_position.x
	var cz: float = pos.z - global_position.z
	return cx * cx + cz * cz > _radius * _radius


func prompt_text() -> String:
	return "ENTER THE FOG"


func interact(_player) -> void:
	if state != 0:
		return
	state = 1
	var full: bool = not Game.has_flag("intro_" + arena_id)
	Game.set_flag("intro_" + arena_id)
	Game.sfx("fog", -2.0)
	var cut = Game.cutscene
	if cut == null or not is_instance_valid(cut):
		_place_player()
		_begin_fight()
		return
	cut.connect("finished", _on_intro_finished, CONNECT_ONE_SHOT)
	cut.call("play", _intro_shots(full))


## World.reset_camps() calls this when Kael rests: an unbeaten boss comes back at full strength.
func reset() -> void:
	if state == 3 or _data.is_empty():
		return
	if state == 0 and _boss != null and is_instance_valid(_boss):
		if float(_boss.health) >= float(_boss.max_health) - 0.01:
			return
	if _boss != null and is_instance_valid(_boss):
		_boss.queue_free()
	_boss = null
	state = 0
	_set_doors(true)
	_spawn_boss()


# ---------------------------------------------------------------- the fight

func _on_intro_finished() -> void:
	if state != 1:
		return
	var p = Game.player
	if p != null and is_instance_valid(p):
		var d: Vector3 = p.global_position - _inside_pos()
		d.y = 0.0
		if d.length() > 3.0:
			_place_player()
	_begin_fight()


func _begin_fight() -> void:
	state = 2
	if _boss != null and is_instance_valid(_boss):
		_boss.call("engage")


func _on_boss_died(_enemy) -> void:
	state = 3
	_set_doors(false)
	Game.boss_defeated.emit(boss_kind)


func _roar_event() -> void:
	if _boss != null and is_instance_valid(_boss):
		_boss.call("intro_roar")


func _place_player() -> void:
	var p = Game.player
	if p != null and is_instance_valid(p):
		p.call("teleport_to", _inside_pos(), _inside_yaw())


func _spawn_boss() -> void:
	var scr = load(ENEMY_PATH)
	if scr == null:
		push_warning("ArenaGate: Enemy.gd could not be loaded")
		return
	var e = CharacterBody3D.new()
	e.set_script(scr)
	e.call("configure", boss_kind, -1)
	e.rotation.y = atan2(-_dir.x, -_dir.y)
	add_child(e)
	e.connect("died", _on_boss_died)
	_boss = e


func _process(delta: float) -> void:
	if _data.is_empty() or not is_visible_in_tree():
		return
	_t += delta
	for g in _fogs:
		var layers: Array = g
		for l in layers:
			var item: Array = l
			var mat: StandardMaterial3D = item[1]
			mat.uv1_offset = Vector3(_t * 0.04 * float(item[2]), 0.0, 0.0)
	for i in _flames.size():
		var fl: MeshInstance3D = _flames[i]
		var f: float = 1.0 + 0.12 * sin(_t * 8.0 + float(i) * 1.7) + 0.07 * sin(_t * 19.0 + float(i))
		fl.scale = Vector3(f, f, f)
	_poll -= delta
	if _poll <= 0.0:
		_poll = 0.5
		if state == 2 and (_boss == null or not is_instance_valid(_boss)):
			# the boss is gone without dying (should never happen): open up so Kael can never be stuck inside
			state = 3
			_set_doors(false)


func _set_doors(closed: bool) -> void:
	for d in _doors:
		var door: StaticBody3D = d
		door.collision_layer = 1 if closed else 0
	for g in _fogs:
		var layers: Array = g
		for l in layers:
			var item: Array = l
			var mi: MeshInstance3D = item[0]
			mi.visible = closed


# ---------------------------------------------------------------- the intro cutscene

func _intro_shots(full: bool) -> Array:
	var c: Vector3 = global_position
	var d: Vector3 = Vector3(_dir.x, 0.0, _dir.y)
	var rt: Vector3 = d.cross(Vector3.UP)
	var gate: Vector3 = _gate_world()
	var inside: Vector3 = _inside_pos()
	var yaw: float = _inside_yaw()
	var lines: Array = INTRO_LINES.get(boss_kind, ["", ""])
	var cfg: Dictionary = DATA.ENEMIES[boss_kind]
	var boss_h: float = 1.7 * float(cfg["scale"])
	var shots: Array = []
	if full:
		shots.append({
			"from": gate + d * 11.0 + rt * 3.5 + Vector3(0.0, 3.6, 0.0),
			"to": gate + d * 6.0 + rt * 1.6 + Vector3(0.0, 2.8, 0.0),
			"look": gate + Vector3(0.0, 3.4, 0.0),
			"time": 3.4,
			"fov": 58.0,
			"fade_in": 0.8,
			"fade_out": 0.5,
			"text": str(lines[0]),
		})
		shots.append({
			"teleport": inside,
			"yaw": yaw,
			"from": inside + d * 2.8 + rt * 1.1 + Vector3(0.0, 1.9, 0.0),
			"to": inside + d * 1.4 + rt * 0.5 + Vector3(0.0, 1.7, 0.0),
			"look": c + Vector3(0.0, boss_h, 0.0),
			"time": 3.6,
			"fov": 62.0,
			"fade_in": 0.5,
			"text": str(lines[1]),
		})
	var close: Dictionary = {
		"from": c + d * 9.0 + rt * 2.4 + Vector3(0.0, 1.5, 0.0),
		"to": c + d * 6.4 + rt * 1.2 + Vector3(0.0, 2.3, 0.0),
		"look": c + Vector3(0.0, boss_h * 1.05, 0.0),
		"time": 2.8,
		"fov": 46.0,
		"fov_to": 40.0,
		"banner": str(cfg["name"]),
		"banner_color": _accent,
		"shake": 0.2,
		"event": _roar_event,
	}
	if not full:
		close["teleport"] = inside
		close["yaw"] = yaw
		close["fade_in"] = 0.5
	shots.append(close)
	return shots


# ---------------------------------------------------------------- geometry

func _gate_world() -> Vector3:
	return global_position + Vector3(_dir.x, 0.0, _dir.y) * _radius


## Where Kael stands when the fight begins: just inside the entrance, facing the middle.
func _inside_pos() -> Vector3:
	return global_position + Vector3(_dir.x, 0.0, _dir.y) * (_radius - 5.0)


func _inside_yaw() -> float:
	return atan2(_dir.x, _dir.y)


func _jit(c: Color, rng: RandomNumberGenerator, amt: float) -> Color:
	var f: float = 1.0 + rng.randf_range(-amt, amt)
	return Color(clampf(c.r * f, 0.0, 1.0), clampf(c.g * f, 0.0, 1.0), clampf(c.b * f, 0.0, 1.0))


func _pick_palette() -> void:
	if boss_kind == "sovereign":
		_stone = Color(0.2, 0.16, 0.25)
		_floor = Color(0.12, 0.09, 0.16)
		_fire = Color(0.72, 0.34, 1.0)
		_tint = Color(0.62, 0.38, 1.0)
		_accent = Color(0.75, 0.3, 1.0)
	else:
		_stone = Color(0.34, 0.32, 0.31)
		_floor = Color(0.2, 0.19, 0.18)
		_fire = Color(1.0, 0.55, 0.2)
		_tint = Color(0.9, 0.82, 0.68)
		_accent = Color(1.0, 0.35, 0.1)


# ---------------------------------------------------------------- building

func _build_wall() -> void:
	var mb: MESHBUF = MESHBUF.new()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = arena_id.hash()
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)
	var omega: float = asin(minf(GATE_HALF / _radius, 0.9))
	var seg_a: float = (PI - 2.0 * omega) / float(SEGMENTS_PER_ARC)
	var seg_w: float = _radius * seg_a * 1.07
	for k in 2:
		var start: float = _gate_angle + omega + float(k) * PI
		for j in SEGMENTS_PER_ARC:
			var a: float = start + (float(j) + 0.5) * seg_a
			var edge: bool = j == 0 or j == SEGMENTS_PER_ARC - 1
			var h: float = 6.0 + rng.randf_range(0.0, 3.2)
			if not edge and rng.randf() < 0.22:
				h *= 0.55
			var pos: Vector3 = Vector3(cos(a) * _radius, 0.0, sin(a) * _radius)
			var yaw: float = atan2(-cos(a), -sin(a))
			var col: Color = _jit(_stone, rng, 0.12)
			mb.box(mb.make_xf(pos + Vector3(0.0, -0.5, 0.0), yaw), Vector3(seg_w, h + 0.5, WALL_THICK), col.darkened(0.35), col)
			var tangent: Vector3 = Vector3(-sin(a), 0.0, cos(a))
			for m in 3:
				if rng.randf() < 0.7:
					var off: float = (float(m) - 1.0) * seg_w * 0.32
					mb.box(mb.make_xf(pos + tangent * off + Vector3(0.0, h - 0.05, 0.0), yaw), Vector3(seg_w * 0.2, rng.randf_range(0.7, 1.4), WALL_THICK * 0.6), col, col.lightened(0.12))
			var cs: CollisionShape3D = CollisionShape3D.new()
			var box: BoxShape3D = BoxShape3D.new()
			box.size = Vector3(seg_w, 12.0, WALL_THICK)
			cs.shape = box
			cs.position = pos + Vector3(0.0, 5.5, 0.0)
			cs.rotation.y = yaw
			body.add_child(cs)
	# tall pillars with fire bowls on both sides of both gates
	for k in 2:
		for sgn in [-1.0, 1.0]:
			var a2: float = _gate_angle + float(k) * PI + float(sgn) * (omega + 1.7 / _radius)
			var pp: Vector3 = Vector3(cos(a2) * _radius, 0.0, sin(a2) * _radius)
			mb.frustum(mb.make_xf(pp + Vector3(0.0, -0.5, 0.0)), 1.5, 1.2, 12.0, 8, _stone.darkened(0.3), _stone, true)
			mb.box(mb.make_xf(pp + Vector3(0.0, 11.4, 0.0), a2), Vector3(3.4, 0.6, 3.4), _stone, _stone.lightened(0.15))
			mb.frustum(mb.make_xf(pp + Vector3(0.0, 12.0, 0.0)), 0.8, 1.1, 0.5, 8, Color(0.1, 0.09, 0.1), Color(0.18, 0.16, 0.17))
			var pc: CollisionShape3D = CollisionShape3D.new()
			var cyl: CylinderShape3D = CylinderShape3D.new()
			cyl.radius = 1.5
			cyl.height = 12.0
			pc.shape = cyl
			pc.position = pp + Vector3(0.0, 5.5, 0.0)
			body.add_child(pc)
			var fire: MeshInstance3D = Fx.make_glow(Color(_fire.r, _fire.g, _fire.b, 0.95), 4.2)
			fire.position = pp + Vector3(0.0, 13.0, 0.0)
			add_child(fire)
			_flames.append(fire)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mb.build()
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 1.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	add_child(mi)


func _build_floor() -> void:
	var disc: CylinderMesh = CylinderMesh.new()
	disc.top_radius = _radius - 0.6
	disc.bottom_radius = _radius - 0.6
	disc.height = 0.1
	disc.radial_segments = 40
	disc.rings = 1
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = _floor
	mat.roughness = 1.0
	disc.material = mat
	var floor_mi: MeshInstance3D = MeshInstance3D.new()
	floor_mi.mesh = disc
	floor_mi.position = Vector3(0.0, 0.1, 0.0)
	floor_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(floor_mi)
	# a thin glowing ring of runes on the floor
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = _radius - 4.2
	torus.outer_radius = _radius - 3.9
	torus.rings = 48
	torus.ring_segments = 6
	var rmat: StandardMaterial3D = StandardMaterial3D.new()
	rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rmat.albedo_color = Color(_accent.r, _accent.g, _accent.b, 1.0).darkened(0.15)
	torus.material = rmat
	var ring: MeshInstance3D = MeshInstance3D.new()
	ring.mesh = torus
	ring.scale = Vector3(1.0, 0.05, 1.0)
	ring.position = Vector3(0.0, 0.18, 0.0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ring)


func _build_gates() -> void:
	var tex: ImageTexture = _fog_texture()
	for k in 2:
		var ang: float = _gate_angle + float(k) * PI
		var radial: Vector3 = Vector3(cos(ang), 0.0, sin(ang))
		var pos: Vector3 = radial * _radius
		var yaw: float = atan2(cos(ang), sin(ang))
		var layers: Array = []
		for layer in 2:
			var quad: QuadMesh = QuadMesh.new()
			quad.size = Vector2(GATE_HALF * 2.0, 7.5)
			var mat: StandardMaterial3D = StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			mat.albedo_texture = tex
			mat.albedo_color = Color(_tint.r, _tint.g, _tint.b, 0.55 - 0.15 * float(layer))
			mat.uv1_scale = Vector3(2.0 + float(layer), 1.0, 1.0)
			mat.disable_receive_shadows = true
			quad.material = mat
			var mi: MeshInstance3D = MeshInstance3D.new()
			mi.mesh = quad
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.position = pos + radial * (0.12 * float(layer)) + Vector3(0.0, 3.75, 0.0)
			mi.rotation.y = yaw
			add_child(mi)
			layers.append([mi, mat, 1.0 - 2.0 * float(layer)])
		_fogs.append(layers)
		var door: StaticBody3D = StaticBody3D.new()
		door.collision_layer = 1
		door.collision_mask = 0
		var cs: CollisionShape3D = CollisionShape3D.new()
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(GATE_HALF * 2.0 + 0.4, 9.0, 1.2)
		cs.shape = box
		cs.position = Vector3(0.0, 4.5, 0.0)
		door.add_child(cs)
		door.position = pos
		door.rotation.y = yaw
		add_child(door)
		_doors.append(door)


## Swirling mist: white with a soft noisy alpha that fades out at the top and the bottom; tiles sideways.
func _fog_texture() -> ImageTexture:
	var size: int = 64
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 4242
	var data: PackedByteArray = PackedByteArray()
	data.resize(size * size * 4)
	var idx: int = 0
	for y in size:
		var v: float = float(y) / float(size - 1)
		var edge: float = smoothstep(0.0, 0.22, v) * smoothstep(1.0, 0.55, v)
		var fy: float = v * TAU
		for x in size:
			var fx: float = float(x) / float(size) * TAU
			var w: float = sin(fx * 2.0 + sin(fy) * 2.0) * 0.5 + sin(fx * 3.0 - fy * 2.0) * 0.3 + sin(fx * 5.0 + fy * 3.0) * 0.2
			var a: float = clampf(w * 0.5 + 0.55 + rng.randf_range(-0.08, 0.08), 0.0, 1.0) * edge
			data[idx] = 255
			data[idx + 1] = 255
			data[idx + 2] = 255
			data[idx + 3] = int(a * 255.0)
			idx += 4
	var img: Image = Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, data)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
