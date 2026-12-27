extends CharacterBody3D
## Kael, the hunter. Souls-like third-person combat: four-hit light combo, heavy attack, sprint / roll / backstep
## attacks, sprint, dodge roll with invulnerability frames, stamina, lock-on, healing flask, Blight Surge and an
## orbit camera with collision.
## The body is Humanoid.gd (code-built, animated from the poses in Anims.gd), so no art files are needed.
##
## Physics layers: 1 = world, 2 = player, 4 = enemies. There is no physics floor: the ground is analytic
## (Game.ground_height), the body is snapped to it after every move and refuses slopes that are too steep.

signal health_changed(current: float, maximum: float)
signal hurt(amount: float)
signal died

const ANIMS = preload("res://scripts/Anims.gd")
const DATA = preload("res://scripts/Data.gd")

enum State { FREE, ATTACK, ROLL, STAGGER, DEAD, DRINK, BLIGHT, REST }

const LAYER_PLAYER: int = 2
const MASK_NORMAL: int = 5
const MASK_ROLL: int = 1
const RUN_SPEED: float = 5.4
const LOCK_SPEED: float = 4.2
const EXPLORE_BOOST: float = 1.3
const SPRINT_SPEED: float = 9.0
const SPRINT_DRAIN: float = 13.0         # stamina per second while sprinting
const SPRINT_RECOVER: float = 22.0       # stamina needed to sprint again after running out
const CAM_FOV: float = 62.0
const CAM_FOV_SPRINT: float = 71.0
const ACCEL: float = 40.0
const TURN_SPEED: float = 13.0
const ROLL_COST: float = 16.0
const ROLL_SPEED_START: float = 11.5
const ROLL_SPEED_END: float = 3.0
const BUFFER_WINDOW: float = 0.4
const COMBO_GRACE: float = 0.3
const ENEMY_RADIUS: float = 0.45
const LOCK_RANGE: float = 18.0
const LOCK_BREAK_RANGE: float = 30.0
const FLICK_PIXELS: float = 38.0
const CAM_HEIGHT: float = 1.55
const CAM_DIST_FREE: float = 6.0
const CAM_DIST_LOCK: float = 5.4
const SLOPE_MAX: float = 1.35
const DRINK_LEN: float = 1.0
const DRINK_HEAL_AT: float = 0.55
const BLIGHT_LEN: float = 0.95
const BLIGHT_FIRE_AT: float = 0.45
const SURGE_TIME: float = 20.0
const SURGE_COOLDOWN: float = 22.0
const SURGE_CORRUPTION: float = 6.0
const REST_RISE_LEN: float = 0.9
const BLADE_COLOR: Color = Color(0.82, 0.86, 0.95)

var max_health: float = 100.0
var max_stamina: float = 100.0

var health: float = 100.0
var stamina: float = 100.0
var state: int = State.FREE
var is_dead: bool = false
## The enemy Kael is locked on to (null when free-looking). Untyped on purpose: it can be freed at any time.
var lock_target = null
## The lantern, NPC, pickup or gate Kael could use right now (null when nothing is in reach).
var interact_target = null
## Seconds left of Blight Surge (0 = not surging).
var surge_t: float = 0.0
## True while a cutscene, a dialogue or the title screen holds Kael still.
var frozen: bool = false
## True while somebody else (a cutscene) owns the camera.
var cinematic: bool = false

var _vis = null
var _cam_rig: Node3D
var _cam_pitch: Node3D
var _camera: Camera3D
var _yaw: float = 0.0
var _pitch: float = deg_to_rad(-18.0)
var _cam_dist_cur: float = CAM_DIST_FREE
var _recenter_t: float = 0.0
var _lock_switch_cd: float = 0.0

var _buffer: String = ""
var _buffer_t: float = 0.0
var _stam_delay: float = 0.0
var _hurt_iframes: float = 0.0
var _combo_step: int = 0
var _combo_grace: float = 0.0

var _atk_name: String = "light1"
var _atk_t: float = 0.0
var _atk_hit: Array = []

var _roll_t: float = 0.0
var _roll_len: float = 0.55
var _roll_dir: Vector3 = Vector3.ZERO
var _roll_back: bool = false

var _stagger_t: float = 0.0
var _stagger_len: float = 0.4

var _drink_t: float = 0.0
var _drink_done: bool = false
var _blight_t: float = 0.0
var _blight_fired: bool = false
var _surge_cd: float = 0.0
var _rest_t: float = 0.0
var _rest_rising: bool = false

var _in_water: bool = false
var _calm: bool = true
var _calm_cd: float = 0.0
var _interact_cd: float = 0.0
var _step_dist: float = 0.0
var _sprinting: bool = false
var _exhausted: bool = false
var _sprint_idle: float = 0.0
var _sprint_ran: bool = false


func _ready() -> void:
	add_to_group("player")
	collision_layer = LAYER_PLAYER
	collision_mask = MASK_NORMAL
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	_build_collision()
	_build_visual()
	_build_camera()
	Game.player = self
	apply_stats()
	health = max_health
	stamina = max_stamina
	MobileInput.attack_pressed.connect(try_attack)
	MobileInput.heavy_pressed.connect(try_heavy)
	MobileInput.dodge_pressed.connect(try_dodge)
	MobileInput.lock_pressed.connect(toggle_lock)
	MobileInput.flask_pressed.connect(try_flask)
	MobileInput.blight_pressed.connect(try_blight)
	MobileInput.interact_pressed.connect(try_interact)
	Game.stats_changed.connect(apply_stats)
	Game.corruption_changed.connect(_on_corruption_changed)
	_on_corruption_changed()
	health_changed.emit(health, max_health)


func _exit_tree() -> void:
	if Game.player == self:
		Game.player = null


# ---------------------------------------------------------------- public API

func get_camera() -> Camera3D:
	return _camera


func is_alive() -> bool:
	return state != State.DEAD


func get_state_name() -> String:
	return str(State.keys()[state])


func current_attack() -> String:
	if state == State.ATTACK:
		return _atk_name
	return ""


func is_sprinting() -> bool:
	return _sprinting


## Ran out of stamina while sprinting: no sprinting until it recovers a little.
func is_exhausted() -> bool:
	return _exhausted


func try_attack() -> void:
	_request("light")


func try_heavy() -> void:
	_request("heavy")


func try_dodge() -> void:
	_request("roll")


func try_flask() -> void:
	if Game.flasks <= 0:
		Game.toast("No flasks left", Color(1.0, 0.6, 0.4))
		return
	if health >= max_health - 0.5:
		return
	_request("flask")


func try_blight() -> void:
	if not blight_ready():
		return
	_request("blight")


func try_interact() -> void:
	if frozen or state != State.FREE:
		return
	if interact_target == null or not is_instance_valid(interact_target):
		return
	interact_target.call("interact", self)


func blight_ready() -> bool:
	return surge_t <= 0.0 and _surge_cd <= 0.0


## 1.0 = the Blight button is ready (or the surge is running), below 1.0 = the cooldown is filling.
func blight_charge() -> float:
	if surge_t > 0.0:
		return 1.0
	if _surge_cd > 0.0:
		return 1.0 - _surge_cd / SURGE_COOLDOWN
	return 1.0


func surge_active() -> bool:
	return surge_t > 0.0


## Toggles the lock-on. With nothing to lock on to, the camera swings back behind Kael.
func toggle_lock() -> void:
	if state == State.DEAD or frozen:
		return
	if _lock_valid():
		lock_target = null
		return
	lock_target = _find_lock_target(LOCK_RANGE)
	if lock_target == null:
		_recenter_t = 0.45


## Recomputes health and stamina limits from the level-up stats (and the Corruption tier).
func apply_stats() -> void:
	var old_max: float = max_health
	max_health = Game.max_health()
	max_stamina = Game.max_stamina()
	if max_health > old_max and not is_dead:
		health = minf(max_health, health + (max_health - old_max))
	health = minf(health, max_health)
	stamina = minf(stamina, max_stamina)
	health_changed.emit(health, max_health)


func heal(amount: float) -> void:
	if is_dead:
		return
	health = minf(max_health, health + amount)
	health_changed.emit(health, max_health)
	Fx.burst("ember", global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)


func full_restore() -> void:
	health = max_health
	stamina = max_stamina
	health_changed.emit(health, max_health)


## Holds Kael still (cutscenes, dialogue, title screen) and makes him untouchable meanwhile.
func set_frozen(on: bool) -> void:
	frozen = on
	if on:
		_stop_sprint()
		_buffer = ""
		lock_target = null
		if state != State.DEAD and state != State.REST:
			state = State.FREE
			collision_mask = MASK_NORMAL
			if _vis != null:
				_vis.stop_action()
				_vis.set_trail(false)


## A cutscene camera takes over (true) or hands the camera back (false).
func set_cinematic(on: bool) -> void:
	cinematic = on
	if not on:
		restore_camera()


func restore_camera() -> void:
	if _camera == null:
		return
	_camera.make_current()
	_camera.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, CAM_DIST_FREE))
	_cam_rig.global_position = global_position + Vector3(0.0, CAM_HEIGHT, 0.0)
	_cam_dist_cur = CAM_DIST_FREE
	_apply_camera_angles()


## Kneel at a lantern (the rest menu opens while Kael kneels).
func begin_rest(face_pos: Vector3) -> void:
	if is_dead:
		return
	_stop_sprint()
	state = State.REST
	_rest_rising = false
	_rest_t = 0.0
	velocity = Vector3.ZERO
	lock_target = null
	interact_target = null
	_buffer = ""
	var d: Vector3 = face_pos - global_position
	d.y = 0.0
	if d.length() > 0.05:
		rotation.y = atan2(-d.x, -d.z)
	if _vis != null:
		_vis.set_trail(false)
		_vis.set_locomotion(0.0, 1.0)
	_vis_play("kneel")


func end_rest() -> void:
	if state != State.REST:
		return
	_rest_rising = true
	_rest_t = 0.0
	_vis_play("rise")


## Back on his feet at a lantern after dying (or loading a save): full health, no buffs, camera behind him.
func respawn(pos: Vector3, yaw: float) -> void:
	state = State.FREE
	is_dead = false
	frozen = false
	cinematic = false
	lock_target = null
	interact_target = null
	_buffer = ""
	surge_t = 0.0
	_surge_cd = 0.0
	collision_mask = MASK_NORMAL
	velocity = Vector3.ZERO
	global_position = Vector3(pos.x, Game.ground_height(pos.x, pos.z), pos.z)
	rotation.y = yaw
	_yaw = yaw
	apply_stats()
	health = max_health
	stamina = max_stamina
	_hurt_iframes = 1.5
	_exhausted = false
	_stop_sprint()
	if _vis != null:
		_vis.stop_action()
		_vis.set_trail(false)
		_vis.set_locomotion(0.0, 1.0)
	_apply_surge_look(false)
	restore_camera()
	health_changed.emit(health, max_health)


## Moves Kael somewhere else without touching his health (fast travel).
func teleport_to(pos: Vector3, yaw: float) -> void:
	velocity = Vector3.ZERO
	lock_target = null
	global_position = Vector3(pos.x, Game.ground_height(pos.x, pos.z), pos.z)
	rotation.y = yaw
	_yaw = yaw
	restore_camera()


## Returns true if the blow landed (false when Kael rolled through it, or is already dead).
func take_hit(dmg: float, poise_dmg: float, from_pos: Vector3) -> bool:
	if state == State.DEAD or _is_invulnerable():
		return false
	var real: float = dmg * Game.damage_taken_scale()
	health = maxf(0.0, health - real)
	health_changed.emit(health, max_health)
	hurt.emit(real)
	Game.sfx("hurt", -3.0)
	_hurt_iframes = 0.35
	Fx.add_shake(0.45)
	Fx.hitstop(0.07)
	Fx.burst("ichor", global_position + Vector3(0.0, 1.2, 0.0), Vector3.UP)
	if _vis != null:
		_vis.flash(Color(1.0, 0.25, 0.2), 0.12)
	if health <= 0.0:
		_die(from_pos)
		return true
	var eff_poise: float = poise_dmg - Game.poise_bonus()
	var armored: bool = surge_t > 0.0 and eff_poise < 45.0
	if not armored:
		_enter_stagger(eff_poise >= 35.0 or real >= 26.0, from_pos)
	return true


# ---------------------------------------------------------------- building

func _build_collision() -> void:
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = 0.34
	shape.height = 1.78
	var collision: CollisionShape3D = CollisionShape3D.new()
	collision.shape = shape
	collision.position = Vector3(0.0, 0.89, 0.0)
	add_child(collision)


func _build_visual() -> void:
	var script: Script = load("res://scripts/Humanoid.gd")
	if script == null:
		push_error("Player: Humanoid.gd failed to load, using a plain capsule instead")
		_build_fallback_visual()
		return
	var node: Node3D = Node3D.new()
	node.set_script(script)
	add_child(node)
	_vis = node
	_vis.build({
		"stance": "kael",
		"skin": Color(0.74, 0.58, 0.48),
		"cloth": Color(0.1, 0.1, 0.13),
		"armor": Color(0.28, 0.3, 0.36),
		"accent": Color(0.5, 0.07, 0.09),
		"eyes": Color(0.8, 0.9, 1.0),
		"blade": BLADE_COLOR,
		"hood": true,
		"cape": true,
		"trail": true,
	})


func _build_fallback_visual() -> void:
	var mesh: CapsuleMesh = CapsuleMesh.new()
	mesh.radius = 0.34
	mesh.height = 1.78
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = Vector3(0.0, 0.89, 0.0)
	add_child(instance)


func _build_camera() -> void:
	_cam_rig = Node3D.new()
	_cam_rig.top_level = true
	add_child(_cam_rig)

	_cam_pitch = Node3D.new()
	_cam_rig.add_child(_cam_pitch)

	_camera = Camera3D.new()
	_camera.fov = CAM_FOV
	_camera.near = 0.12
	_camera.far = 150.0
	_camera.position = Vector3(0.0, 0.0, CAM_DIST_FREE)
	_cam_pitch.add_child(_camera)
	_camera.make_current()

	_cam_rig.global_position = global_position + Vector3(0.0, CAM_HEIGHT, 0.0)
	_apply_camera_angles()


func _on_corruption_changed() -> void:
	if _vis != null:
		_vis.set_corruption(clampf(Game.corruption / 80.0, 0.0, 1.0))


func _apply_surge_look(on: bool) -> void:
	if _vis == null:
		return
	if on:
		_vis.set_blade_glow(Color(0.75, 0.35, 1.0), 2.2)
	else:
		_vis.set_blade_glow(BLADE_COLOR, 0.0)


# ---------------------------------------------------------------- camera

func _apply_camera_angles() -> void:
	_cam_rig.rotation.y = _yaw
	_cam_pitch.rotation.x = _pitch


func _process(delta: float) -> void:
	_update_camera(delta)


func _update_camera(delta: float) -> void:
	var look: Vector2 = MobileInput.consume_look()
	if cinematic or frozen and Game.cutscene_active:
		return
	var locked: bool = _lock_valid()
	if locked:
		_lock_switch_cd = maxf(0.0, _lock_switch_cd - delta)
		if _lock_switch_cd <= 0.0 and absf(look.x) > FLICK_PIXELS:
			_switch_lock(look.x > 0.0)
			_lock_switch_cd = 0.5
		var to_target: Vector3 = lock_target.global_position - global_position
		to_target.y = 0.0
		if to_target.length() > 0.5:
			_yaw = lerp_angle(_yaw, atan2(-to_target.x, -to_target.z), 1.0 - exp(-5.5 * delta))
		_pitch = lerpf(_pitch, deg_to_rad(-14.0), 1.0 - exp(-3.0 * delta))
	else:
		if look != Vector2.ZERO:
			_yaw -= look.x * MobileInput.look_sensitivity
			_pitch = clampf(_pitch - look.y * MobileInput.look_sensitivity, deg_to_rad(-60.0), deg_to_rad(-4.0))
		if _recenter_t > 0.0:
			_recenter_t -= delta
			_yaw = lerp_angle(_yaw, rotation.y, 1.0 - exp(-9.0 * delta))

	var focus: Vector3 = global_position + Vector3(0.0, CAM_HEIGHT, 0.0)
	_cam_rig.global_position = _cam_rig.global_position.lerp(focus, 1.0 - exp(-18.0 * delta))
	_apply_camera_angles()

	# keep the camera out of walls and out of the hillside: shorten the arm when something is in the way
	var want_dist: float = CAM_DIST_LOCK if locked else CAM_DIST_FREE
	var origin: Vector3 = _cam_rig.global_position
	var backwards: Vector3 = _cam_pitch.global_transform.basis.z
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(origin, origin + backwards * (want_dist + 0.3), 1)
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var hit_pos: Vector3 = hit["position"]
		want_dist = clampf(origin.distance_to(hit_pos) - 0.3, 0.8, want_dist)
	want_dist = _clip_arm_to_ground(origin, backwards, want_dist)
	if want_dist < _cam_dist_cur:
		_cam_dist_cur = want_dist
	else:
		_cam_dist_cur = lerpf(_cam_dist_cur, want_dist, 1.0 - exp(-4.0 * delta))
	_camera.position = Vector3(0.0, 0.0, _cam_dist_cur) + Fx.shake_offset()


## The camera must not dip below the terrain behind Kael on a hillside: sample the arm and cut it short.
func _clip_arm_to_ground(origin: Vector3, backwards: Vector3, want: float) -> float:
	for k in range(1, 5):
		var t: float = want * float(k) / 4.0
		var p: Vector3 = origin + backwards * t
		if p.y < Game.ground_height(p.x, p.z) + 0.55:
			return maxf(0.8, t - want * 0.25)
	return want


# ---------------------------------------------------------------- lock-on

func _lock_valid() -> bool:
	if lock_target == null:
		return false
	if not is_instance_valid(lock_target):
		lock_target = null
		return false
	return true


## Drops the lock when the target dies or gets too far away, and then picks the nearest enemy that is close.
func _tick_lock() -> void:
	if lock_target == null:
		return
	var keep: bool = is_instance_valid(lock_target)
	if keep:
		keep = lock_target.is_alive() and global_position.distance_to(lock_target.global_position) <= LOCK_BREAK_RANGE
	if not keep:
		lock_target = _find_lock_target(9.0)


func _find_lock_target(max_dist: float):
	var best = null
	var best_score: float = 1.0e9
	var cam_fwd: Vector3 = Vector3(-sin(_yaw), 0.0, -cos(_yaw))
	for n in get_tree().get_nodes_in_group("enemy"):
		var e: Node3D = n as Node3D
		if e == null or not e.has_method("is_alive"):
			continue
		if not e.call("is_alive"):
			continue
		var to: Vector3 = e.global_position - global_position
		to.y = 0.0
		var dist: float = to.length()
		if dist > max_dist or dist < 0.01:
			continue
		var ang: float = rad_to_deg(cam_fwd.angle_to(to / dist))
		if ang > 85.0:
			continue
		var score: float = dist + ang * 0.1
		if score < best_score:
			best_score = score
			best = e
	return best


## Signed angle (radians) from the camera direction to a point; positive = to the left.
func _bearing(p: Vector3) -> float:
	var d: Vector3 = p - global_position
	return angle_difference(_yaw, atan2(-d.x, -d.z))


func _switch_lock(to_right: bool) -> void:
	if not _lock_valid():
		return
	var current_bearing: float = _bearing(lock_target.global_position)
	var best = null
	var best_gap: float = 1.0e9
	for n in get_tree().get_nodes_in_group("enemy"):
		var e: Node3D = n as Node3D
		if e == null or e == lock_target or not e.has_method("is_alive"):
			continue
		if not e.call("is_alive"):
			continue
		if global_position.distance_to(e.global_position) > LOCK_RANGE:
			continue
		var b: float = _bearing(e.global_position)
		var gap: float = (current_bearing - b) if to_right else (b - current_bearing)
		if gap > 0.02 and gap < best_gap:
			best_gap = gap
			best = e
	if best != null:
		lock_target = best


# ---------------------------------------------------------------- state machine

func _physics_process(delta: float) -> void:
	_hurt_iframes = maxf(0.0, _hurt_iframes - delta)
	_combo_grace = maxf(0.0, _combo_grace - delta)
	_tick_surge(delta)
	if state == State.DEAD:
		velocity.x = move_toward(velocity.x, 0.0, 20.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 20.0 * delta)
		_move_body(delta)
		return
	if frozen or state == State.REST:
		velocity.x = move_toward(velocity.x, 0.0, 30.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 30.0 * delta)
		interact_target = null
		if state == State.REST:
			_state_rest(delta)
		elif _vis != null:
			_vis.set_locomotion(0.0, 1.0)
		_move_body(delta)
		return
	_tick_stamina(delta)
	_tick_lock()
	_tick_buffer(delta)
	_tick_interact(delta)
	_tick_calm(delta)
	if state != State.FREE:
		_sprinting = false
	match state:
		State.FREE:
			_state_free(delta)
		State.ATTACK:
			_state_attack(delta)
		State.ROLL:
			_state_roll(delta)
		State.STAGGER:
			_state_stagger(delta)
		State.DRINK:
			_state_drink(delta)
		State.BLIGHT:
			_state_blight(delta)
	_tick_body_language(delta)
	_move_body(delta)


## Moves with the physics engine (trees, rocks, ruins, enemies) and then snaps to the analytic ground.
func _move_body(delta: float) -> void:
	velocity.y = 0.0
	var before: Vector3 = global_position
	move_and_slide()
	velocity.y = 0.0
	var pos: Vector3 = global_position
	var half: float = DATA.PLAY_HALF
	pos.x = clampf(pos.x, -half, half)
	pos.z = clampf(pos.z, -half, half)
	var gy: float = Game.ground_height(pos.x, pos.z)
	var dx: float = pos.x - before.x
	var dz: float = pos.z - before.z
	var step: float = sqrt(dx * dx + dz * dz)
	if step > 0.0001 and gy - before.y > SLOPE_MAX * step + 0.04:
		# too steep to climb: slide along whichever axis is still walkable, otherwise stop
		var gx: float = Game.ground_height(pos.x, before.z)
		var gz: float = Game.ground_height(before.x, pos.z)
		if absf(dx) > 0.0001 and gx - before.y <= SLOPE_MAX * absf(dx) + 0.04:
			pos.z = before.z
			gy = gx
			velocity.z = 0.0
		elif absf(dz) > 0.0001 and gz - before.y <= SLOPE_MAX * absf(dz) + 0.04:
			pos.x = before.x
			gy = gz
			velocity.x = 0.0
		else:
			pos.x = before.x
			pos.z = before.z
			gy = before.y
			velocity.x = 0.0
			velocity.z = 0.0
	var y: float = before.y
	if gy >= y:
		y = gy
	else:
		y = maxf(gy, y - 28.0 * delta)
	global_position = Vector3(pos.x, y, pos.z)
	_in_water = gy < DATA.WATER_Y - 0.1


func _input_world() -> Vector3:
	var iv: Vector2 = MobileInput.move_vector
	var v: Vector3 = Vector3(iv.x, 0.0, iv.y).rotated(Vector3.UP, _yaw)
	if v.length() > 1.0:
		v = v.normalized()
	return v


func _face_point(p: Vector3, speed: float, delta: float) -> void:
	var d: Vector3 = p - global_position
	d.y = 0.0
	if d.length() < 0.05:
		return
	rotation.y = lerp_angle(rotation.y, atan2(-d.x, -d.z), minf(speed * delta, 1.0))


func _state_free(delta: float) -> void:
	var want: Vector3 = _input_world()
	var locked: bool = _lock_valid()
	_tick_sprint(want, delta)
	var top_speed: float = LOCK_SPEED if locked else RUN_SPEED
	if _calm and not locked:
		top_speed *= EXPLORE_BOOST
	if _sprinting:
		top_speed = SPRINT_SPEED
	if _in_water:
		top_speed *= 0.7
	if surge_t > 0.0:
		top_speed *= 1.08
	var hv: Vector3 = Vector3(velocity.x, 0.0, velocity.z)
	hv = hv.move_toward(want * top_speed, ACCEL * delta)
	velocity.x = hv.x
	velocity.z = hv.z
	if locked and not _sprinting:
		_face_point(lock_target.global_position, TURN_SPEED, delta)
	elif want.length() > 0.1:
		var target_yaw: float = atan2(-want.x, -want.z)
		rotation.y = lerp_angle(rotation.y, target_yaw, minf(TURN_SPEED * delta, 1.0))
	var speed: float = hv.length()
	if _vis != null:
		var dir: float = 1.0
		var side: float = 0.0
		if speed > 0.2:
			var fwd: Vector3 = -global_transform.basis.z
			var right: Vector3 = global_transform.basis.x
			dir = fwd.dot(hv / speed)
			side = right.dot(hv / speed)
		_vis.set_locomotion(speed / RUN_SPEED, dir, side)
	_step_dist += speed * delta
	if _step_dist > (2.4 if _sprinting else 1.9):
		_step_dist = 0.0
		_footstep()
		if _sprinting and not _in_water:
			Fx.burst("dust", global_position + Vector3(0.0, 0.1, 0.0), Vector3.UP)


## The run button: drains stamina while Kael runs; running out stops it until stamina recovers. Letting go of the
## stick ends the run (a tap while standing still waits a moment for the stick).
func _tick_sprint(want: Vector3, delta: float) -> void:
	if _exhausted and stamina >= SPRINT_RECOVER:
		_exhausted = false
	var wanted: bool = MobileInput.sprint_wanted()
	var moving: bool = want.length() > 0.35
	if wanted and not moving:
		_sprint_idle += delta
		if _sprint_idle > (0.25 if _sprint_ran else 1.5):
			MobileInput.cancel_sprint()
	else:
		_sprint_idle = 0.0
	if not wanted:
		_sprint_ran = false
	_sprinting = wanted and moving and not _exhausted and stamina > 0.0
	if _sprinting:
		_sprint_ran = true
		stamina = maxf(0.0, stamina - SPRINT_DRAIN * delta)
		_stam_delay = maxf(_stam_delay, 0.4)
		if stamina <= 0.0:
			_exhausted = true
			_sprinting = false
			_stam_delay = 1.3
			MobileInput.cancel_sprint()


func _stop_sprint() -> void:
	_sprinting = false
	_sprint_ran = false
	_sprint_idle = 0.0
	MobileInput.cancel_sprint()


## Carry pose out of combat, heavy breathing when low on stamina, wider view while sprinting.
func _tick_body_language(delta: float) -> void:
	if _vis != null:
		var calm_pose: bool = _calm and not _lock_valid() and surge_t <= 0.0 and state == State.FREE
		_vis.set_carry(1.0 if calm_pose else 0.0)
		var spent: float = clampf(1.0 - stamina / maxf(max_stamina * 0.5, 1.0), 0.0, 1.0)
		_vis.set_exertion(1.0 if _exhausted else spent)
	if _camera != null and not cinematic:
		_camera.fov = lerpf(_camera.fov, CAM_FOV_SPRINT if _sprinting else CAM_FOV, minf(delta * 5.0, 1.0))


func _footstep() -> void:
	if _in_water:
		Fx.burst("splash", global_position + Vector3(0.0, 0.1, 0.0), Vector3.UP)
	var audio = get_node_or_null("/root/Audio")
	if audio != null:
		audio.call("play", "step_water" if _in_water else "step", -1.0)


# ---- stamina, input buffer, combo

func _spend_stamina(amount: float) -> void:
	stamina = maxf(0.0, stamina - amount)
	_stam_delay = 1.3 if stamina <= 0.0 else 0.65


func _tick_stamina(delta: float) -> void:
	if _stam_delay > 0.0:
		_stam_delay -= delta
	elif stamina < max_stamina and (state == State.FREE or state == State.STAGGER or state == State.DRINK):
		stamina = minf(max_stamina, stamina + 34.0 * delta)


func _request(kind: String) -> void:
	if state == State.DEAD or frozen:
		return
	_buffer = kind
	_buffer_t = BUFFER_WINDOW
	_tick_buffer(0.0)


func _tick_buffer(delta: float) -> void:
	if _buffer == "":
		return
	_buffer_t -= delta
	if _buffer_t <= 0.0:
		_buffer = ""
		return
	if _can_act(_buffer):
		var kind: String = _buffer
		_buffer = ""
		_do_action(kind)


func _can_act(kind: String) -> bool:
	if kind == "flask" or kind == "blight":
		return state == State.FREE
	if stamina <= 0.0:
		return false
	if state == State.FREE:
		return true
	if state == State.ATTACK:
		var d: Dictionary = ANIMS.PLAYER_ATTACKS[_atk_name]
		if kind == "roll":
			return _atk_t >= float(d["hit_end"])
		return _atk_t >= float(d["chain"])
	if state == State.ROLL:
		return _roll_t >= _roll_len * 0.82
	if state == State.DRINK and kind == "roll":
		return _drink_t >= 0.7
	return false


func _do_action(kind: String) -> void:
	if kind == "roll":
		_start_roll()
	elif kind == "heavy":
		_start_attack("heavy")
	elif kind == "flask":
		_start_drink()
	elif kind == "blight":
		_start_blight()
	else:
		_start_attack(_pick_light())


## Light button: after a roll / backstep or out of a sprint it gives the matching special attack.
func _pick_light() -> String:
	if state == State.ROLL:
		_combo_step = 1              # the follow-up continues with the second cut
		return "backatk" if _roll_back else "rollatk"
	if state == State.FREE and _sprinting:
		_combo_step = 1
		return "sprint"
	return _next_light()


func _next_light() -> String:
	var step: int = 0
	if state == State.ATTACK or _combo_grace > 0.0:
		step = _combo_step
	_combo_step = (step + 1) % 4
	return "light" + str(step + 1)


func _damage_mult() -> float:
	var m: float = Game.damage_scale()
	if surge_t > 0.0:
		m *= 1.35
	return m


# ---- interaction and surroundings

func _tick_interact(delta: float) -> void:
	_interact_cd -= delta
	if _interact_cd > 0.0:
		return
	_interact_cd = 0.12
	var best = null
	if state == State.FREE:
		var best_d: float = 1.0e9
		for n in get_tree().get_nodes_in_group("interactable"):
			var node: Node3D = n as Node3D
			if node == null or not node.has_method("can_interact"):
				continue
			if not bool(node.call("can_interact", global_position)):
				continue
			var d: float = node.global_position.distance_to(global_position)
			if d < best_d:
				best_d = d
				best = node
	interact_target = best


## "Calm" = no enemy within 30 m: Kael jogs a little faster while exploring.
func _tick_calm(delta: float) -> void:
	_calm_cd -= delta
	if _calm_cd > 0.0:
		return
	_calm_cd = 0.4
	var calm: bool = true
	for n in get_tree().get_nodes_in_group("enemy"):
		var e: Node3D = n as Node3D
		if e != null and e.global_position.distance_squared_to(global_position) < 900.0:
			calm = false
			break
	_calm = calm


# ---- attack

func _pick_attack_yaw() -> float:
	if _lock_valid():
		var d: Vector3 = lock_target.global_position - global_position
		d.y = 0.0
		if d.length() > 0.05:
			return atan2(-d.x, -d.z)
	var want: Vector3 = _input_world()
	if want.length() > 0.3:
		return atan2(-want.x, -want.z)
	# aim assist: turn toward an enemy that is close and roughly in front of Kael
	var best_yaw: float = rotation.y
	var best_dist: float = 3.6
	var fwd: Vector3 = -global_transform.basis.z
	for n in get_tree().get_nodes_in_group("enemy"):
		var e: Node3D = n as Node3D
		if e == null:
			continue
		var to: Vector3 = e.global_position - global_position
		to.y = 0.0
		var dist: float = to.length()
		if dist > 0.05 and dist < best_dist and fwd.dot(to / dist) > 0.35:
			best_dist = dist
			best_yaw = atan2(-to.x, -to.z)
	return best_yaw


func _start_attack(kind: String) -> void:
	var d: Dictionary = ANIMS.PLAYER_ATTACKS[kind]
	_stop_sprint()
	_spend_stamina(float(d["stam"]))
	collision_mask = MASK_NORMAL
	state = State.ATTACK
	_atk_name = kind
	_atk_t = 0.0
	_atk_hit.clear()
	if kind == "heavy":
		_combo_step = 0
	rotation.y = _pick_attack_yaw()
	_vis_play(str(d["anim"]))
	Game.sfx("swing_heavy" if _is_big_attack(kind) else "swing", -5.0)
	if _vis != null:
		_vis.set_locomotion(0.0, 1.0)


func _is_big_attack(kind: String) -> bool:
	return kind == "heavy" or kind == "light4" or kind == "sprint"


## Forward speed of the body at time t of an attack: the steps inside the animation ([[time, m/s], ...]).
func _root_speed(rm: Array, t: float) -> float:
	var n: int = rm.size()
	if n == 0:
		return 0.0
	var first: Array = rm[0]
	var t0: float = float(first[0])
	if t <= t0:
		if t0 > 0.0:
			return float(first[1]) * maxf(t, 0.0) / t0
		return float(first[1])
	for i in range(1, n):
		var b: Array = rm[i]
		if t <= float(b[0]):
			var a: Array = rm[i - 1]
			return lerpf(float(a[1]), float(b[1]), (t - float(a[0])) / maxf(float(b[0]) - float(a[0]), 0.000001))
	var last: Array = rm[n - 1]
	return float(last[1])


func _state_attack(delta: float) -> void:
	var d: Dictionary = ANIMS.PLAYER_ATTACKS[_atk_name]
	_atk_t += delta
	var h0: float = float(d["hit_start"])
	var h1: float = float(d["hit_end"])
	var fwd: Vector3 = -global_transform.basis.z
	var speed: float = _root_speed(d["rm"], _atk_t)
	var hv: Vector3 = Vector3(velocity.x, 0.0, velocity.z).move_toward(fwd * speed, 80.0 * delta)
	velocity.x = hv.x
	velocity.z = hv.z
	if _vis != null:
		_vis.set_trail(_atk_t >= h0 - 0.12 and _atk_t <= h1 + 0.08)
	if _atk_t >= h0 and _atk_t <= h1:
		_check_hits(d)
	if _atk_t >= float(d["length"]):
		state = State.FREE
		_combo_grace = COMBO_GRACE
		if _vis != null:
			_vis.set_trail(false)


func _check_hits(d: Dictionary) -> void:
	var reach: float = float(d["reach"])
	var half_arc: float = deg_to_rad(float(d["arc"]) * 0.5)
	var fwd: Vector3 = -global_transform.basis.z
	var heavy: bool = _is_big_attack(_atk_name)
	var hit_any: bool = false
	var dmg_mult: float = _damage_mult()
	for n in get_tree().get_nodes_in_group("enemy"):
		var e: Node3D = n as Node3D
		if e == null or _atk_hit.has(e) or not e.has_method("take_hit"):
			continue
		var to: Vector3 = e.global_position - global_position
		to.y = 0.0
		var dist: float = to.length()
		var body_r: float = ENEMY_RADIUS * float(e.get("body_scale"))
		if dist > reach + body_r:
			continue
		if dist > 0.4 and fwd.angle_to(to / dist) > half_arc:
			continue
		_atk_hit.append(e)
		var landed: bool = bool(e.call("take_hit", float(d["dmg"]) * dmg_mult, float(d["poise"]), global_position, heavy))
		if landed:
			hit_any = true
			var chest: Vector3 = e.global_position + Vector3(0.0, 1.2, 0.0) - fwd * 0.25
			Fx.burst("spark", chest, Vector3.UP * 0.4 - fwd)
			Fx.burst("ichor", chest, Vector3.UP * 0.5 + fwd * 0.6)
			if surge_t > 0.0:
				Fx.burst("blight", chest, Vector3.UP)
	if hit_any:
		Fx.hitstop(0.09 if heavy else 0.055)
		Fx.add_shake(0.38 if heavy else 0.2)
		if surge_t > 0.0:
			heal(max_health * 0.015)
		var audio = get_node_or_null("/root/Audio")
		if audio != null:
			audio.call("play", "hit_heavy" if heavy else "hit", -1.0)


# ---- roll

func _start_roll() -> void:
	var want: Vector3 = _input_world()
	_spend_stamina(ROLL_COST)
	state = State.ROLL
	_roll_t = 0.0
	_combo_step = 0
	_combo_grace = 0.0
	if _vis != null:
		_vis.set_trail(false)
		_vis.set_locomotion(0.0, 1.0)
	if want.length() > 0.25:
		_roll_dir = want.normalized()
		_roll_back = false
		rotation.y = atan2(-_roll_dir.x, -_roll_dir.z)
	else:
		# no stick input: hop backwards
		_roll_dir = global_transform.basis.z
		_roll_dir.y = 0.0
		_roll_dir = _roll_dir.normalized()
		_roll_back = true
	_roll_len = 0.42 if _roll_back else 0.55
	_vis_play("backstep" if _roll_back else "roll")
	collision_mask = MASK_ROLL
	Fx.burst("dust", global_position + Vector3(0.0, 0.1, 0.0), Vector3.UP)
	var audio = get_node_or_null("/root/Audio")
	if audio != null:
		audio.call("play", "roll", -1.0)


func _state_roll(delta: float) -> void:
	_roll_t += delta
	var u: float = clampf(_roll_t / _roll_len, 0.0, 1.0)
	var s: float = smoothstep(0.0, 1.0, u)
	var speed: float = lerpf(8.0, 2.0, s) if _roll_back else lerpf(ROLL_SPEED_START, ROLL_SPEED_END, s)
	velocity.x = _roll_dir.x * speed
	velocity.z = _roll_dir.z * speed
	if _roll_t >= _roll_len:
		state = State.FREE
		collision_mask = MASK_NORMAL


func _is_invulnerable() -> bool:
	if frozen or state == State.REST:
		return true
	if state == State.BLIGHT:
		return _blight_t >= 0.15 and _blight_t <= 0.8
	if state == State.ROLL:
		if _roll_back:
			return _roll_t < 0.2
		return _roll_t >= 0.04 and _roll_t <= 0.4
	return _hurt_iframes > 0.0


# ---- flask

func _start_drink() -> void:
	if Game.flasks <= 0:
		return
	_stop_sprint()
	state = State.DRINK
	_drink_t = 0.0
	_drink_done = false
	_combo_step = 0
	_combo_grace = 0.0
	if _vis != null:
		_vis.set_trail(false)
		_vis.set_locomotion(0.0, 1.0)
	_vis_play("drink")


func _state_drink(delta: float) -> void:
	_drink_t += delta
	var hv: Vector3 = Vector3(velocity.x, 0.0, velocity.z).move_toward(Vector3.ZERO, 30.0 * delta)
	velocity.x = hv.x
	velocity.z = hv.z
	if not _drink_done and _drink_t >= DRINK_HEAL_AT:
		_drink_done = true
		if Game.consume_flask():
			heal(Game.flask_heal())
			var audio = get_node_or_null("/root/Audio")
			if audio != null:
				audio.call("play", "drink", -1.0)
	if _drink_t >= DRINK_LEN:
		state = State.FREE


# ---- Blight Surge

func _start_blight() -> void:
	_stop_sprint()
	state = State.BLIGHT
	_blight_t = 0.0
	_blight_fired = false
	_combo_step = 0
	_combo_grace = 0.0
	collision_mask = MASK_NORMAL
	if _vis != null:
		_vis.set_trail(false)
		_vis.set_locomotion(0.0, 1.0)
	_vis_play("blight")


func _state_blight(delta: float) -> void:
	_blight_t += delta
	var hv: Vector3 = Vector3(velocity.x, 0.0, velocity.z).move_toward(Vector3.ZERO, 30.0 * delta)
	velocity.x = hv.x
	velocity.z = hv.z
	if not _blight_fired and _blight_t >= BLIGHT_FIRE_AT:
		_fire_surge()
	if _blight_t >= BLIGHT_LEN:
		state = State.FREE


func _fire_surge() -> void:
	_blight_fired = true
	surge_t = SURGE_TIME
	Game.add_corruption(SURGE_CORRUPTION)
	Fx.add_shake(0.7)
	Fx.ring(global_position, 6.0, Color(0.72, 0.32, 1.0, 0.85), 0.55)
	Fx.burst("blight", global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
	_apply_surge_look(true)
	# the blast shoves nearby enemies back
	for n in get_tree().get_nodes_in_group("enemy"):
		var e: Node3D = n as Node3D
		if e == null or not e.has_method("take_hit"):
			continue
		if global_position.distance_to(e.global_position) <= 5.0:
			e.call("take_hit", 12.0 * Game.damage_scale(), 80.0, global_position, true)
	Game.toast("BLIGHT SURGE", Color(0.78, 0.45, 1.0))
	var audio = get_node_or_null("/root/Audio")
	if audio != null:
		audio.call("play", "blight", -1.0)


func _tick_surge(delta: float) -> void:
	if surge_t > 0.0:
		surge_t -= delta
		if surge_t <= 0.0:
			surge_t = 0.0
			_surge_cd = SURGE_COOLDOWN
			_apply_surge_look(false)
	elif _surge_cd > 0.0:
		_surge_cd = maxf(0.0, _surge_cd - delta)


# ---- resting at a lantern

func _state_rest(delta: float) -> void:
	if _rest_rising:
		_rest_t += delta
		if _rest_t >= REST_RISE_LEN:
			_rest_rising = false
			state = State.FREE


# ---- being hit

func _enter_stagger(big: bool, from_pos: Vector3) -> void:
	state = State.STAGGER
	collision_mask = MASK_NORMAL
	_stagger_t = 0.0
	_stagger_len = 0.95 if big else 0.4
	_stop_sprint()
	_buffer = ""
	_combo_step = 0
	_combo_grace = 0.0
	if _vis != null:
		_vis.set_trail(false)
		_vis.set_locomotion(0.0, 1.0)
	var away: Vector3 = global_position - from_pos
	away.y = 0.0
	var has_dir: bool = away.length() > 0.05
	if has_dir:
		away = away.normalized()
		var push: float = 5.5 if big else 3.0
		velocity.x = away.x * push
		velocity.z = away.z * push
	if big:
		if has_dir:
			rotation.y = atan2(away.x, away.z)  # turn to face the attacker
		_vis_play("stagger")
	else:
		_vis_play(_flinch_name(-away) if has_dir else "hit_f")


## Which flinch to play for a blow coming from direction "to" (unit vector toward the attacker).
func _flinch_name(to: Vector3) -> String:
	var ahead: float = (-global_transform.basis.z).dot(to)
	var right: float = global_transform.basis.x.dot(to)
	if ahead < -0.7:
		return "hit_b"
	if right > 0.7:
		return "hit_r"
	if right < -0.7:
		return "hit_l"
	return "hit_f"


func _state_stagger(delta: float) -> void:
	_stagger_t += delta
	var hv: Vector3 = Vector3(velocity.x, 0.0, velocity.z).move_toward(Vector3.ZERO, 14.0 * delta)
	velocity.x = hv.x
	velocity.z = hv.z
	if _stagger_t >= _stagger_len:
		state = State.FREE


func _die(from_pos: Vector3) -> void:
	_stop_sprint()
	state = State.DEAD
	is_dead = true
	lock_target = null
	interact_target = null
	_buffer = ""
	surge_t = 0.0
	_surge_cd = 0.0
	_apply_surge_look(false)
	collision_mask = MASK_ROLL
	var away: Vector3 = global_position - from_pos
	away.y = 0.0
	if away.length() > 0.05:
		away = away.normalized()
		velocity.x = away.x * 3.5
		velocity.z = away.z * 3.5
		rotation.y = atan2(away.x, away.z)
	if _vis != null:
		_vis.set_trail(false)
		_vis.set_locomotion(0.0, 1.0)
	_vis_play("death")
	Game.drop_ash_on_death(global_position)
	Fx.hitstop(0.9, 0.25)
	var audio = get_node_or_null("/root/Audio")
	if audio != null:
		audio.call("play", "death", -1.0)
	died.emit()


func _vis_play(anim_name: String) -> void:
	if _vis != null:
		_vis.play(anim_name, 1.0)
