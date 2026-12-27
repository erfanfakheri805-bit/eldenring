extends Node3D
## Code-built humanoid made of low-poly primitives, driven by pose animations (no art files needed).
##
## Joint rotations are Euler degrees (YXZ order, same as Node3D.rotation_degrees).
## Limbs hang down along -Y from their joint; +X swings a limb forward (-Z); +Z moves a tip toward +X.
## Pose data and timings live in Anims.gd. An action animation is layered over a procedural idle / walk pose.
##
## Usage: var h = Node3D.new(); h.set_script(load("res://scripts/Humanoid.gd")); add_child(h); h.build({...})

const ANIMS = preload("res://scripts/Anims.gd")
const GAIT = preload("res://scripts/Gait.gd")

const HIPS: int = 0
const TORSO: int = 1
const HEAD: int = 2
const SH_L: int = 3
const EL_L: int = 4
const SH_R: int = 5
const EL_R: int = 6
const WR_R: int = 7
const TH_L: int = 8
const KN_L: int = 9
const TH_R: int = 10
const KN_R: int = 11
const WR_L: int = 12
const AN_L: int = 13
const AN_R: int = 14
const JOINT_COUNT: int = 15
const JOINT_NAMES: Array = ["hips", "torso", "head", "sh_l", "el_l", "sh_r", "el_r", "wr_r", "th_l", "kn_l", "th_r", "kn_r", "wr_l", "an_l", "an_r"]

const HIPS_REST: Vector3 = Vector3(0.0, 0.92, 0.0)
const BLEND_TIME: float = 0.1        # cross-fade from the pose on screen into a new animation
const FADE_OUT: float = 0.14
const RUN_UNIT: float = 5.4          # metres per second at speed ratio 1.0 (Player.RUN_SPEED)
const TRAIL_POINTS: int = 9

var _rig: Node3D = null
var _nodes: Array = []
var _base: Array = []
var _pose: Array = []
var _tracks: Array = []
var _base_pos: Vector3 = Vector3.ZERO
var _track_pos = null
var _track_sw = null
var _meshes: Array = []
var _weapon: Node3D = null
var _blade_base: Node3D = null
var _blade_tip: Node3D = null
var _cape: Node3D = null
var _blade_mat: StandardMaterial3D = null
var _eye_mat: StandardMaterial3D = null
var _skin_mat: StandardMaterial3D = null
var _accent_mat: StandardMaterial3D = null
var _skin_base: Color = Color(0.78, 0.62, 0.52)
var _accent_base: Color = Color(0.55, 0.08, 0.1)
var _eye_base: Color = Color(0.9, 0.95, 1.0)

var _anim_name: String = ""
var _anim_time: float = 0.0
var _anim_speed: float = 1.0
var _anim_len: float = 1.0
var _anim_loop: bool = false
var _anim_hold: bool = false

var _speed_target: float = 0.0
var _speed_ratio: float = 0.0
var _move_dir_target: float = 1.0
var _move_dir: float = 1.0
var _phase: float = 0.0
var _time: float = 0.0

# walking layer (Gait.gd)
var _stance_name: String = "kael"
var _lift: float = 0.0
var _base_flat: Array = []
var _gait_out: Array = []
var _gait_state: Array = []
var _arms: Dictionary = {}
var _side_target: float = 0.0
var _side: float = 0.0
var _carry_target: float = 0.0
var _carry: float = 0.0
var _tired_target: float = 0.0
var _tired: float = 0.0
var _accel: float = 0.0
var _turn: float = 0.0
var _prev_speed: float = 0.0
var _prev_yaw: float = 0.0

# cross-fade
var _last_pose: Array = []
var _last_pos: Vector3 = Vector3.ZERO
var _snap: Array = []
var _snap_pos: Vector3 = Vector3.ZERO
var _snap_t: float = 0.0

var _overlay: StandardMaterial3D = null
var _tint_color: Color = Color(1.0, 0.45, 0.1)
var _tint_alpha: float = 0.0
var _flash_time: float = 0.0

var _trail_on: bool = false
var _trail_drawn: bool = false
var _trail_pts: Array = []
var _trail_mesh: ImmediateMesh = null
var _trail_node: MeshInstance3D = null
var _trail_mat: StandardMaterial3D = null


## Builds the body. config keys (all optional): stance ("kael" | "lost"), skin, cloth, armor, accent, eyes,
## blade (Colors), hood (bool), cape (bool), trail (bool), weapon (bool, default true), scale (float).
func build(config: Dictionary) -> void:
	var stance: String = str(config.get("stance", "kael"))
	var skin: Color = config.get("skin", Color(0.78, 0.62, 0.52))
	var cloth: Color = config.get("cloth", Color(0.12, 0.12, 0.15))
	var armor: Color = config.get("armor", Color(0.3, 0.32, 0.38))
	var accent: Color = config.get("accent", Color(0.55, 0.08, 0.1))
	var eyes: Color = config.get("eyes", Color(0.9, 0.95, 1.0))
	var blade: Color = config.get("blade", Color(0.78, 0.82, 0.9))
	var has_hood: bool = bool(config.get("hood", true))
	var has_cape: bool = bool(config.get("cape", true))
	var use_trail: bool = bool(config.get("trail", false))
	var body_scale: float = float(config.get("scale", 1.0))
	var has_weapon: bool = bool(config.get("weapon", true))

	add_to_group("humanoid")
	scale = Vector3(body_scale, body_scale, body_scale)

	_nodes.resize(JOINT_COUNT)
	_base.resize(JOINT_COUNT)
	_pose.resize(JOINT_COUNT)
	_tracks.resize(JOINT_COUNT)
	var base_data: Dictionary = ANIMS.BASE[stance]
	_stance_name = stance
	_base_flat.resize(45)
	for i in JOINT_COUNT:
		_base[i] = _vec(base_data[JOINT_NAMES[i]])
		_pose[i] = _base[i]
		_tracks[i] = null
		var bv: Vector3 = _base[i]
		_base_flat[i * 3] = bv.x
		_base_flat[i * 3 + 1] = bv.y
		_base_flat[i * 3 + 2] = bv.z
	_base_pos = _vec(base_data["pos"])
	_lift = float(ANIMS.STAND_LIFT[stance])
	_gait_out.resize(GAIT.OUT_SIZE)
	_gait_state.resize(GAIT.S_SIZE)
	_arms = {}
	if ANIMS.GAIT_ARMS.has(stance):
		_arms = ANIMS.GAIT_ARMS[stance]
	_last_pose = _pose.duplicate()
	_last_pos = _base_pos

	_rig = Node3D.new()
	_rig.position = Vector3(0.0, _lift, 0.0)
	add_child(_rig)

	var m_skin: StandardMaterial3D = _material(skin, 0.0, 0.85)
	var m_cloth: StandardMaterial3D = _material(cloth, 0.0, 0.9)
	var m_armor: StandardMaterial3D = _material(armor, 0.3, 0.5)
	var m_accent: StandardMaterial3D = _material(accent, 0.0, 0.8)
	var m_blade: StandardMaterial3D = _material(blade, 0.5, 0.35)
	var m_eye: StandardMaterial3D = _material(eyes, 0.0, 1.0)
	m_eye.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_blade_mat = m_blade
	_eye_mat = m_eye
	_skin_mat = m_skin
	_accent_mat = m_accent
	_skin_base = skin
	_accent_base = accent
	_eye_base = eyes

	# skeleton
	var hips: Node3D = _joint(HIPS, _rig, HIPS_REST)
	var torso: Node3D = _joint(TORSO, hips, Vector3(0.0, 0.08, 0.0))
	var head: Node3D = _joint(HEAD, torso, Vector3(0.0, 0.62, 0.0))
	var sh_l: Node3D = _joint(SH_L, torso, Vector3(-0.27, 0.5, 0.0))
	var el_l: Node3D = _joint(EL_L, sh_l, Vector3(0.0, -0.3, 0.0))
	var sh_r: Node3D = _joint(SH_R, torso, Vector3(0.27, 0.5, 0.0))
	var el_r: Node3D = _joint(EL_R, sh_r, Vector3(0.0, -0.3, 0.0))
	var wr_r: Node3D = _joint(WR_R, el_r, Vector3(0.0, -0.28, 0.0))
	var th_l: Node3D = _joint(TH_L, hips, Vector3(-0.12, -0.02, 0.0))
	var kn_l: Node3D = _joint(KN_L, th_l, Vector3(0.0, -0.44, 0.0))
	var th_r: Node3D = _joint(TH_R, hips, Vector3(0.12, -0.02, 0.0))
	var kn_r: Node3D = _joint(KN_R, th_r, Vector3(0.0, -0.44, 0.0))
	var wr_l: Node3D = _joint(WR_L, el_l, Vector3(0.0, -0.28, 0.0))
	wr_l.name = "wr_l"
	var an_l: Node3D = _joint(AN_L, kn_l, Vector3(0.0, -0.44, 0.0))
	var an_r: Node3D = _joint(AN_R, kn_r, Vector3(0.0, -0.44, 0.0))

	# body
	_part(hips, _sphere(0.17), m_cloth, Vector3(0.0, -0.02, 0.0), Vector3(1.12, 0.85, 0.86))
	_part(torso, _capsule(0.19, 0.64), m_armor, Vector3(0.0, 0.27, 0.0), Vector3(1.16, 1.0, 0.78))
	_part(head, _sphere(0.115), m_skin, Vector3(0.0, 0.15, 0.0))
	if has_hood:
		_part(head, _sphere(0.138), m_cloth, Vector3(0.0, 0.165, 0.032), Vector3(1.0, 1.04, 1.06))
	_part(head, _box(0.17, 0.03, 0.02), m_eye, Vector3(0.0, 0.155, -0.118))

	# arms
	var upper_arm: CapsuleMesh = _capsule(0.055, 0.36)
	var forearm: CapsuleMesh = _capsule(0.05, 0.34)
	var pauldron: SphereMesh = _sphere(0.1)
	_part(sh_l, pauldron, m_armor, Vector3.ZERO, Vector3(1.0, 0.8, 1.0))
	_part(sh_r, pauldron, m_armor, Vector3.ZERO, Vector3(1.0, 0.8, 1.0))
	_part(sh_l, upper_arm, m_cloth, Vector3(0.0, -0.15, 0.0))
	_part(el_l, forearm, m_armor, Vector3(0.0, -0.14, 0.0))
	_part(sh_r, upper_arm, m_cloth, Vector3(0.0, -0.15, 0.0))
	_part(el_r, forearm, m_armor, Vector3(0.0, -0.14, 0.0))

	# legs
	var thigh: CapsuleMesh = _capsule(0.08, 0.48)
	var shin: CapsuleMesh = _capsule(0.065, 0.48)
	var foot: BoxMesh = _box(0.11, 0.08, 0.27)
	_part(th_l, thigh, m_cloth, Vector3(0.0, -0.21, 0.0))
	_part(kn_l, shin, m_armor, Vector3(0.0, -0.22, 0.0))
	_part(an_l, foot, m_cloth, Vector3(0.0, -0.03, -0.06))
	_part(th_r, thigh, m_cloth, Vector3(0.0, -0.21, 0.0))
	_part(kn_r, shin, m_armor, Vector3(0.0, -0.22, 0.0))
	_part(an_r, foot, m_cloth, Vector3(0.0, -0.03, -0.06))

	# sword: blade along the weapon's +Y; the -90 degree turn makes it point forward when the wrist angle is 0
	_weapon = Node3D.new()
	_weapon.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	wr_r.add_child(_weapon)
	_weapon.visible = has_weapon
	_part(_weapon, _box(0.055, 0.82, 0.014), m_blade, Vector3(0.0, 0.54, 0.0))
	_part(_weapon, _box(0.25, 0.035, 0.05), m_armor, Vector3(0.0, 0.12, 0.0))
	_part(_weapon, _cyl(0.022, 0.22), m_cloth, Vector3(0.0, 0.0, 0.0))
	_blade_base = Node3D.new()
	_blade_base.position = Vector3(0.0, 0.14, 0.0)
	_weapon.add_child(_blade_base)
	_blade_tip = Node3D.new()
	_blade_tip.position = Vector3(0.0, 0.95, 0.0)
	_weapon.add_child(_blade_tip)

	if has_cape:
		_cape = Node3D.new()
		_cape.position = Vector3(0.0, 0.52, 0.17)
		torso.add_child(_cape)
		_part(_cape, _box(0.44, 0.8, 0.03), m_accent, Vector3(0.0, -0.4, 0.0))

	# flash / telegraph overlay
	_overlay = StandardMaterial3D.new()
	_overlay.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_overlay.albedo_color = Color(1.0, 1.0, 1.0, 0.0)

	if use_trail:
		_trail_mat = StandardMaterial3D.new()
		_trail_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_trail_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_trail_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_trail_mat.vertex_color_use_as_albedo = true
		_trail_mesh = ImmediateMesh.new()
		_trail_node = MeshInstance3D.new()
		_trail_node.mesh = _trail_mesh
		_trail_node.top_level = true
		_trail_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_trail_node)

	_apply_shadows(Quality.char_shadows_on())
	_apply_pose_now()


## Starts an action animation (name from Anims.LIB). speed 1.0 = normal.
func play(anim_name: String, speed: float = 1.0) -> void:
	if _rig == null:
		return
	if not ANIMS.LIB.has(anim_name):
		push_warning("Humanoid: unknown animation " + anim_name)
		return
	var data: Dictionary = ANIMS.LIB[anim_name]
	_snapshot()
	_anim_name = anim_name
	_anim_time = 0.0
	_anim_speed = speed
	_anim_len = float(data["length"])
	_anim_loop = bool(data["loop"])
	_anim_hold = bool(data["hold"])
	var tracks: Dictionary = data["tracks"]
	for i in JOINT_COUNT:
		var jn: String = JOINT_NAMES[i]
		if tracks.has(jn):
			_tracks[i] = tracks[jn]
		else:
			_tracks[i] = null
	_track_pos = tracks["pos"] if tracks.has("pos") else null
	_track_sw = tracks["sw"] if tracks.has("sw") else null


func stop_action() -> void:
	if _anim_name != "":
		_snapshot()
	_anim_name = ""


## Remembers the pose on screen so that the next pose can cross-fade from it (no popping between clips).
func _snapshot() -> void:
	_snap = _last_pose.duplicate()
	_snap_pos = _last_pos
	_snap_t = BLEND_TIME


func is_playing(anim_name: String = "") -> bool:
	if _anim_name == "":
		return false
	return anim_name == "" or anim_name == _anim_name


## speed_ratio: 0 = standing, 1 = full run (up to 1.9 = sprint). move_dir: +1 moving the way the body faces,
## -1 backwards. move_side: +1 moving to the body's right, -1 to the left.
func set_locomotion(speed_ratio: float, move_dir: float, move_side: float = 0.0) -> void:
	_speed_target = clampf(speed_ratio, 0.0, 1.9)
	_move_dir_target = clampf(move_dir, -1.0, 1.0)
	_side_target = clampf(move_side, -1.0, 1.0)


## 1 = relaxed travel pose (sword lowered), used out of combat.
func set_carry(k: float) -> void:
	_carry_target = clampf(k, 0.0, 1.0)


## 1 = out of breath: heavier breathing and a slight slump.
func set_exertion(k: float) -> void:
	_tired_target = clampf(k, 0.0, 1.0)


func set_trail(on: bool) -> void:
	_trail_on = on


func set_shadows(on: bool) -> void:
	_apply_shadows(on)


## Short white-ish flash (hit feedback).
func flash(color: Color, duration: float = 0.09) -> void:
	if _overlay == null:
		return
	_flash_time = duration
	_set_overlay(color, 0.7)


## Steady colour wash (enemy attack telegraph). alpha 0 turns it off.
func set_tint(color: Color, alpha: float) -> void:
	_tint_color = color
	_tint_alpha = alpha
	if _flash_time <= 0.0:
		_set_overlay(color, alpha)


## Glowing blade (Blight surge, bosses). energy 0 turns the glow off.
func set_blade_glow(color: Color, energy: float) -> void:
	if _blade_mat == null:
		return
	if energy <= 0.01:
		_blade_mat.emission_enabled = false
		return
	_blade_mat.emission_enabled = true
	_blade_mat.emission = color
	_blade_mat.emission_energy_multiplier = energy


func set_eye_color(color: Color) -> void:
	if _eye_mat != null:
		_eye_mat.albedo_color = color


## Corruption look: 0 = normal, 1 = pale violet skin, dark violet cloth, glowing violet eyes.
func set_corruption(level: float) -> void:
	var k: float = clampf(level, 0.0, 1.0)
	if _skin_mat != null:
		_skin_mat.albedo_color = _skin_base.lerp(Color(0.52, 0.42, 0.62), k * 0.75)
	if _accent_mat != null:
		_accent_mat.albedo_color = _accent_base.lerp(Color(0.3, 0.04, 0.42), k)
	if _eye_mat != null:
		_eye_mat.albedo_color = _eye_base.lerp(Color(0.75, 0.35, 1.0), clampf(k * 1.6, 0.0, 1.0))


## Returns [blade base, blade tip] in world space.
func sword_points() -> Array:
	if _blade_base == null or _blade_tip == null:
		return [global_position, global_position]
	return [_blade_base.global_position, _blade_tip.global_position]


func _process(delta: float) -> void:
	if _rig == null:
		return
	if not is_visible_in_tree():
		return
	_time += delta
	_speed_ratio = move_toward(_speed_ratio, _speed_target, delta * 6.0)
	_move_dir = lerpf(_move_dir, _move_dir_target, minf(delta * 10.0, 1.0))
	_side = lerpf(_side, _side_target, minf(delta * 10.0, 1.0))
	_carry = move_toward(_carry, _carry_target, delta * 2.5)
	_tired = move_toward(_tired, _tired_target, delta * 0.8)
	var speed: float = _speed_ratio * RUN_UNIT
	if delta > 0.0001:
		var k: float = minf(delta * 8.0, 1.0)
		var ahead: Vector3 = -global_transform.basis.z
		var yaw: float = atan2(-ahead.x, -ahead.z)
		_accel = lerpf(_accel, clampf((speed - _prev_speed) / delta, -14.0, 14.0), k)
		_turn = lerpf(_turn, clampf(wrapf(yaw - _prev_yaw, -PI, PI) / delta, -8.0, 8.0), k)
		_prev_yaw = yaw
	_prev_speed = speed
	if speed > 0.08:
		var cad_mul: float = float(GAIT.style(_stance_name)[5])
		_phase = fposmod(_phase + delta * float(GAIT.cadence(speed, _side)) * cad_mul, 1.0)
	else:
		_phase = 0.04       # standing: the next step starts with the left foot landing
	_update_pose(delta)
	if _flash_time > 0.0:
		_flash_time -= delta
		if _flash_time <= 0.0:
			_set_overlay(_tint_color, _tint_alpha)
	if _cape != null:
		_cape.rotation_degrees = Vector3(-6.0 - minf(_speed_ratio, 1.6) * 24.0 + sin(_time * (2.3 + _speed_ratio * 3.0)) * (2.5 + _speed_ratio * 2.0), 0.0, 0.0)
	_update_trail()


func _update_pose(delta: float) -> void:
	var st: Array = _gait_state
	st[GAIT.S_PHASE] = _phase
	st[GAIT.S_SPEED] = _speed_ratio * RUN_UNIT
	st[GAIT.S_FWD] = _move_dir
	st[GAIT.S_SIDE] = _side
	st[GAIT.S_ACCEL] = _accel
	st[GAIT.S_TURN] = _turn
	st[GAIT.S_TIRED] = _tired
	st[GAIT.S_CARRY] = _carry
	st[GAIT.S_TIME] = _time
	var o: Array = _gait_out
	var move: float = GAIT.pose(o, _base_flat, _arms, _stance_name, st)
	for i in JOINT_COUNT:
		_pose[i] = Vector3(o[i * 3], o[i * 3 + 1], o[i * 3 + 2])
	var pos: Vector3 = Vector3(_base_pos.x + float(o[45]), lerpf(_base_pos.y, float(o[46]) - HIPS_REST.y - _lift, move), _base_pos.z + float(o[47]))

	var sword_scale: float = 1.0
	if _anim_name != "":
		_anim_time += delta * _anim_speed
		if _anim_time >= _anim_len:
			if _anim_loop:
				_anim_time = fposmod(_anim_time, _anim_len)
			elif not _anim_hold:
				_anim_name = ""
		if _anim_name != "":
			var t: float = minf(_anim_time, _anim_len)
			var w: float = _weight(t)
			for i in JOINT_COUNT:
				var trk = _tracks[i]
				if trk != null:
					var target: Vector3 = _sample(trk, t)
					var cur: Vector3 = _pose[i]
					if i == HIPS:
						# multi-turn spins / somersaults: blend along the shortest way so fades never unwind the body
						target = Vector3(cur.x + wrapf(target.x - cur.x, -180.0, 180.0), cur.y + wrapf(target.y - cur.y, -180.0, 180.0), cur.z + wrapf(target.z - cur.z, -180.0, 180.0))
					_pose[i] = cur.lerp(target, w)
			if _track_pos != null:
				pos = pos.lerp(_sample(_track_pos, t), w)
			if _track_sw != null:
				sword_scale = lerpf(1.0, _sample(_track_sw, t).x, w)
			# animations without ankle keys keep the feet flat on the ground
			for n in 2:
				var th: int = TH_L if n == 0 else TH_R
				var kn: int = KN_L if n == 0 else KN_R
				var an: int = AN_L if n == 0 else AN_R
				if _tracks[an] == null and (_tracks[th] != null or _tracks[kn] != null):
					var thv: Vector3 = _pose[th]
					var knv: Vector3 = _pose[kn]
					var anv: Vector3 = _pose[an]
					_pose[an] = Vector3(lerpf(anv.x, -(thv.x + knv.x), w), anv.y, anv.z)

	if _snap_t > 0.0:
		_snap_t -= delta
		var k: float = clampf(_snap_t / BLEND_TIME, 0.0, 1.0)
		k = k * k * (3.0 - 2.0 * k)
		for i in JOINT_COUNT:
			var cur: Vector3 = _pose[i]
			var old: Vector3 = _snap[i]
			_pose[i] = Vector3(cur.x + wrapf(old.x - cur.x, -180.0, 180.0) * k, cur.y + wrapf(old.y - cur.y, -180.0, 180.0) * k, cur.z + wrapf(old.z - cur.z, -180.0, 180.0) * k)
		pos = pos.lerp(_snap_pos, k)
	for i in JOINT_COUNT:
		_last_pose[i] = _pose[i]
	_last_pos = pos

	_apply_pose(pos, sword_scale)


func _apply_pose_now() -> void:
	for i in JOINT_COUNT:
		_pose[i] = _base[i]
	_apply_pose(_base_pos, 1.0)


func _apply_pose(pos: Vector3, sword_scale: float) -> void:
	for i in JOINT_COUNT:
		var v: Vector3 = _pose[i]
		if i == HIPS:
			# a full somersault ends at -360 degrees: wrap so that blending back to the base pose does not spin the body
			v = Vector3(wrapf(v.x, -180.0, 180.0), wrapf(v.y, -180.0, 180.0), wrapf(v.z, -180.0, 180.0))
		var n: Node3D = _nodes[i]
		n.rotation_degrees = v
	var hips_node: Node3D = _nodes[HIPS]
	hips_node.position = HIPS_REST + pos
	if _weapon != null:
		var s2: float = maxf(sword_scale, 0.001)
		_weapon.scale = Vector3(s2, s2, s2)


func _weight(t: float) -> float:
	var w: float = 1.0          # the fade in is done by the cross-fade from the previous pose
	if (not _anim_loop) and (not _anim_hold) and t > _anim_len - FADE_OUT:
		w = (_anim_len - t) / FADE_OUT
	w = clampf(w, 0.0, 1.0)
	return w * w * (3.0 - 2.0 * w)


func _sample(track: Array, t: float) -> Vector3:
	var n: int = track.size()
	var first: Array = track[0]
	if t <= float(first[0]):
		return _vec(first[1])
	var last: Array = track[n - 1]
	if t >= float(last[0]):
		return _vec(last[1])
	for i in range(1, n):
		var kb: Array = track[i]
		var tb: float = float(kb[0])
		if t <= tb:
			var ka: Array = track[i - 1]
			var ta: float = float(ka[0])
			var u: float = _ease((t - ta) / maxf(tb - ta, 0.0001), int(kb[2]))
			return _vec(ka[1]).lerp(_vec(kb[1]), u)
	return _vec(last[1])


func _ease(u: float, kind: int) -> float:
	if kind == 1:
		return 1.0 - (1.0 - u) * (1.0 - u)
	if kind == 2:
		return u * u
	if kind == 3:
		return u
	return u * u * (3.0 - 2.0 * u)


func _vec(a: Array) -> Vector3:
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


func _update_trail() -> void:
	if _trail_node == null:
		return
	if _trail_on:
		_trail_pts.append([_blade_base.global_position, _blade_tip.global_position])
		if _trail_pts.size() > TRAIL_POINTS:
			_trail_pts.remove_at(0)
	elif _trail_pts.size() > 0:
		_trail_pts.remove_at(0)
		if _trail_pts.size() > 0:
			_trail_pts.remove_at(0)
	var n: int = _trail_pts.size()
	if n < 2:
		if _trail_drawn:
			_trail_mesh.clear_surfaces()
			_trail_drawn = false
		return
	_trail_mesh.clear_surfaces()
	_trail_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, _trail_mat)
	for i in n:
		var f: float = float(i) / float(n - 1)
		var col: Color = Color(1.0, 0.95, 0.85, f * 0.55)
		var pair: Array = _trail_pts[i]
		_trail_mesh.surface_set_color(col)
		_trail_mesh.surface_add_vertex(pair[0])
		_trail_mesh.surface_set_color(col)
		_trail_mesh.surface_add_vertex(pair[1])
	_trail_mesh.surface_end()
	_trail_drawn = true


func _set_overlay(color: Color, alpha: float) -> void:
	if _overlay == null:
		return
	_overlay.albedo_color = Color(color.r, color.g, color.b, alpha)
	for mi in _meshes:
		var m: MeshInstance3D = mi
		if alpha > 0.01:
			m.material_overlay = _overlay
		else:
			m.material_overlay = null


func _apply_shadows(on: bool) -> void:
	for mi in _meshes:
		var m: MeshInstance3D = mi
		if on:
			m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		else:
			m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _joint(index: int, parent: Node3D, pos: Vector3) -> Node3D:
	var j: Node3D = Node3D.new()
	j.name = str(JOINT_NAMES[index])
	j.position = pos
	parent.add_child(j)
	_nodes[index] = j
	return j


func _part(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.scale = scl
	parent.add_child(mi)
	_meshes.append(mi)
	return mi


func _material(color: Color, metallic: float, rough: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = rough
	return m


func _sphere(radius: float) -> SphereMesh:
	var m: SphereMesh = SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = 10
	m.rings = 5
	return m


func _capsule(radius: float, height: float) -> CapsuleMesh:
	var m: CapsuleMesh = CapsuleMesh.new()
	m.radius = radius
	m.height = height
	m.radial_segments = 8
	m.rings = 2
	return m


func _box(sx: float, sy: float, sz: float) -> BoxMesh:
	var m: BoxMesh = BoxMesh.new()
	m.size = Vector3(sx, sy, sz)
	return m


func _cyl(radius: float, height: float) -> CylinderMesh:
	var m: CylinderMesh = CylinderMesh.new()
	m.top_radius = radius
	m.bottom_radius = radius
	m.height = height
	m.radial_segments = 8
	m.rings = 1
	return m
