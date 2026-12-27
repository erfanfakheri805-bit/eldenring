extends CharacterBody3D
## Every hostile creature: the Lost, Lost Knights, Blight Acolytes, Blight Brutes and the two bosses.
## One script, driven by Data.ENEMIES (call configure(kind, camp) before adding the node to the scene).
## IDLE -> CHASE (approach, circle, pick an attack) -> ATTACK -> CHASE ..., plus STAGGER (poise broken),
## ROAR (a boss changing phase) and DEAD. Attack timings come from Anims.ENEMY_ATTACKS; the body is
## Humanoid.gd. Every attack is telegraphed (orange wash, long wind-up, a warning disc on the ground for
## area attacks), so a well-timed roll makes it miss: Kael is invulnerable for part of the roll.
##
## Physics layers: 1 = world, 2 = player, 4 = enemies. The ground is analytic (Game.ground_height).

signal died(enemy)

const ANIMS = preload("res://scripts/Anims.gd")
const DATA = preload("res://scripts/Data.gd")
const LOC = preload("res://scripts/Loc.gd")

enum State { IDLE, CHASE, ATTACK, STAGGER, DEAD, ROAR }

const LAYER_ENEMY: int = 4
const MASK_ENEMY: int = 7
const PLAYER_RADIUS: float = 0.34
const LUNGE_LEAD: float = 0.28
const MELEE_MAX_START: float = 2.8
const LUNGE_MAX_START: float = 5.4
const MAX_ATTACKERS: int = 2
const HIDE_DISTANCE: float = 64.0
const SLEEP_DISTANCE: float = 85.0
const SLOPE_MAX: float = 1.35
const BOLT_SPEED: float = 11.0
const TELEGRAPH: Color = Color(1.0, 0.5, 0.12)

var kind: String = "lost"
var camp: int = -1
var is_boss: bool = false
var ash_value: int = 24
var max_health: float = 110.0
var max_poise: float = 60.0
var damage_mult: float = 1.0
var body_scale: float = 1.0
var move_speed: float = 3.5
var detect_range: float = 13.0
var display_name: String = "THE LOST"
## A passive enemy never wakes up (the smoke test uses this; bosses are passive until engage()).
var passive: bool = false
var ranged: bool = false
var keep_dist: float = 0.0
var anim_base: float = 1.0
var attacks: Array = ["e_slash"]
var phases: Array = []

var health: float = 110.0
var poise: float = 60.0
var state: int = State.IDLE
## Seconds the floating health bar stays visible after a hit.
var bar_time: float = 0.0
var home: Vector3 = Vector3.ZERO

var _cfg: Dictionary = {}
var _vis = null
var _player = null
var _t: float = 0.0
var _think: float = 0.8
var _notice: float = 0.0
var _circle_dir: float = 1.0
var _circle_t: float = 1.5
var _atk_name: String = ""
var _last_attack: String = ""
var _atk_t: float = 0.0
var _atk_done: bool = false
var _tele_done: bool = false
var _roar_fired: bool = false
var _aoe_points: Array = []
var _leap_to: Vector3 = Vector3.ZERO
var _knock: Vector3 = Vector3.ZERO
var _poise_delay: float = 0.0
var _dead_t: float = 0.0
var _phase: int = 0
var _phase_speed: float = 1.0
var _home_yaw: float = 0.0


## Reads the kind from Data.ENEMIES. Call it before the node enters the scene tree.
func configure(kind_id: String, camp_index: int) -> void:
	kind = kind_id
	if not DATA.ENEMIES.has(kind):
		kind = "lost"
	camp = camp_index
	_cfg = DATA.ENEMIES[kind]
	display_name = str(_cfg["name"])
	max_health = float(_cfg["hp"])
	max_poise = float(_cfg["poise"])
	damage_mult = float(_cfg["dmg"])
	body_scale = float(_cfg["scale"])
	ash_value = int(_cfg["ash"])
	move_speed = float(_cfg["speed"])
	detect_range = float(_cfg["detect"])
	anim_base = float(_cfg["anim"])
	ranged = bool(_cfg["ranged"])
	keep_dist = float(_cfg["keep"])
	is_boss = bool(_cfg.get("boss", false))
	if _cfg.has("phases"):
		phases = _cfg["phases"]
		_apply_phase(0)
	else:
		attacks = _cfg["attacks"]


func _ready() -> void:
	if _cfg.is_empty():
		configure("lost", -1)
	health = max_health
	poise = max_poise
	add_to_group("enemy")
	collision_layer = LAYER_ENEMY
	collision_mask = MASK_ENEMY
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	home = global_position
	_home_yaw = rotation.y
	_circle_dir = 1.0 if randf() < 0.5 else -1.0
	if is_boss:
		passive = true
	_build_collision()
	_build_visual()


func _exit_tree() -> void:
	if is_boss and Game.boss == self:
		Game.boss = null


# ---------------------------------------------------------------- public API

func is_alive() -> bool:
	return state != State.DEAD


func is_attacking() -> bool:
	return state == State.ATTACK


func get_state_name() -> String:
	return str(State.keys()[state])


## World position for the floating health bar / lock-on marker.
func head_position() -> Vector3:
	return global_position + Vector3(0.0, 2.1 * body_scale, 0.0)


## Wakes the enemy up (another enemy noticed Kael).
func alert() -> void:
	if state == State.IDLE and not passive:
		_aggro()


## A boss starts the fight (called by the arena gate after the intro).
func engage() -> void:
	passive = false
	Game.boss = self
	if state == State.IDLE:
		_aggro()


## The boss bellows during its intro cutscene (only the animation and a little shake, no attack).
func intro_roar() -> void:
	_vis_play("b_roar", 1.0)
	Fx.add_shake(0.3)
	Game.sfx("roar", -1.0)


## Returns true when the blow landed.
func take_hit(dmg: float, poise_dmg: float, from_pos: Vector3, heavy: bool = false) -> bool:
	if state == State.DEAD:
		return false
	health -= dmg
	bar_time = 4.5
	if state == State.ROAR:
		poise = max_poise
	else:
		poise -= poise_dmg
	_poise_delay = 2.5
	if _vis != null:
		_vis.flash(Color(1.0, 1.0, 1.0), 0.09)
	var away: Vector3 = global_position - from_pos
	away.y = 0.0
	if away.length() > 0.01:
		away = away.normalized()
	if health <= 0.0:
		health = 0.0
		_die(away)
		return true
	if state == State.IDLE and not passive:
		_aggro()
	if is_boss and _phase_due():
		_start_roar()
		return true
	if poise <= 0.0 and state != State.ROAR:
		_enter_stagger(away)
	elif state != State.ROAR:
		velocity.x += away.x * (3.2 if heavy else 1.6) / maxf(body_scale, 1.0)
		velocity.z += away.z * (3.2 if heavy else 1.6) / maxf(body_scale, 1.0)
		if state == State.CHASE:
			_vis_play("hit", 1.4)
	return true


# ---------------------------------------------------------------- building

func _build_collision() -> void:
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = 0.4 * body_scale
	shape.height = 1.85 * body_scale
	var collision: CollisionShape3D = CollisionShape3D.new()
	collision.shape = shape
	collision.position = Vector3(0.0, 0.925 * body_scale, 0.0)
	add_child(collision)


func _build_visual() -> void:
	var script: Script = load("res://scripts/Humanoid.gd")
	if script == null:
		push_error("Enemy: Humanoid.gd failed to load, using a plain capsule instead")
		var mesh: CapsuleMesh = CapsuleMesh.new()
		mesh.radius = 0.4 * body_scale
		mesh.height = 1.85 * body_scale
		var instance: MeshInstance3D = MeshInstance3D.new()
		instance.mesh = mesh
		instance.position = Vector3(0.0, 0.925 * body_scale, 0.0)
		add_child(instance)
		return
	var node: Node3D = Node3D.new()
	node.set_script(script)
	add_child(node)
	_vis = node
	_vis.build({
		"stance": "lost",
		"skin": _cfg["skin"],
		"cloth": _cfg["cloth"],
		"armor": _cfg["armor"],
		"accent": _cfg["accent"],
		"eyes": _cfg["eyes"],
		"blade": _cfg["blade"],
		"hood": bool(_cfg["hood"]),
		"cape": bool(_cfg["cape"]),
		"trail": false,
		"scale": body_scale,
	})
	if _cfg.has("glow"):
		_vis.set_blade_glow(_cfg["glow"], 1.3)


# ---------------------------------------------------------------- state machine

func _physics_process(delta: float) -> void:
	if state == State.DEAD:
		_dead_t += delta
		velocity.x = move_toward(velocity.x, 0.0, 12.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 12.0 * delta)
		_move_body(delta)
		if _dead_t > 0.9:
			set_physics_process(false)  # the body has come to rest
		return
	_find_player()
	var alive: bool = _player_ok() and not bool(_player.is_dead)
	var to_p: Vector3 = Vector3.ZERO
	var dist: float = 999.0
	if _player_ok():
		to_p = _player.global_position - global_position
		to_p.y = 0.0
		dist = to_p.length()
	if _vis != null:
		var near: bool = dist < HIDE_DISTANCE * (2.0 if is_boss else 1.0)
		if _vis.visible != near:
			_vis.visible = near
	if state == State.IDLE and dist > SLEEP_DISTANCE and not is_boss:
		return  # asleep far away: costs nothing
	bar_time = maxf(0.0, bar_time - delta)
	_tick_poise(delta)
	match state:
		State.IDLE:
			_state_idle(delta, alive, dist)
		State.CHASE:
			_state_chase(delta, alive, to_p, dist)
		State.ATTACK:
			_state_attack(delta, to_p)
		State.STAGGER:
			_state_stagger(delta)
		State.ROAR:
			_state_roar(delta, to_p)
	_move_body(delta)


## Physics for slides along trees and rocks, then snap to the analytic ground.
func _move_body(delta: float) -> void:
	velocity.y = 0.0
	var before: Vector3 = global_position
	move_and_slide()
	velocity.y = 0.0
	var pos: Vector3 = global_position
	var gy: float = Game.ground_height(pos.x, pos.z)
	var dx: float = pos.x - before.x
	var dz: float = pos.z - before.z
	var step: float = sqrt(dx * dx + dz * dz)
	if step > 0.0001 and gy - before.y > SLOPE_MAX * step + 0.04:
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


func _set_velocity_xz(target: Vector3, accel: float, delta: float) -> void:
	var hv: Vector3 = Vector3(velocity.x, 0.0, velocity.z).move_toward(target, accel * delta)
	velocity.x = hv.x
	velocity.z = hv.z


func _face(dir: Vector3, speed: float, delta: float) -> void:
	if dir.length() < 0.01:
		return
	rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.z), minf(speed * delta, 1.0))


func _loco() -> void:
	if _vis == null:
		return
	var hv: Vector3 = Vector3(velocity.x, 0.0, velocity.z)
	var speed: float = hv.length()
	var dir: float = 1.0
	if speed > 0.2:
		var fwd: Vector3 = -global_transform.basis.z
		dir = fwd.dot(hv / speed)
	_vis.set_locomotion(minf(speed / 5.4, 1.1), dir)


func _anim_speed() -> float:
	return anim_base * _phase_speed


func _reach_scale() -> float:
	return 1.0 + (body_scale - 1.0) * 0.6


func _state_idle(delta: float, alive: bool, dist: float) -> void:
	var away_home: Vector3 = home - global_position
	away_home.y = 0.0
	if away_home.length() > 2.5 and _notice <= 0.0:
		# walk back to the camp after losing Kael
		_face(away_home, 4.0, delta)
		_set_velocity_xz(away_home.normalized() * move_speed * 0.7, 14.0, delta)
	else:
		_set_velocity_xz(Vector3.ZERO, 20.0, delta)
		if away_home.length() <= 2.5:
			rotation.y = lerp_angle(rotation.y, _home_yaw, minf(1.5 * delta, 1.0))
	_loco()
	if passive or not alive:
		_notice = 0.0
		return
	if dist <= detect_range:
		_notice += delta
		if _notice >= (0.2 if is_boss else 0.45):
			_aggro()
	else:
		_notice = maxf(0.0, _notice - delta)


func _aggro() -> void:
	if state != State.IDLE:
		return
	state = State.CHASE
	_think = randf_range(0.6, 1.2)
	for n in get_tree().get_nodes_in_group("enemy"):
		var e: Node3D = n as Node3D
		if e == null or e == self:
			continue
		if global_position.distance_to(e.global_position) < 9.0 and e.has_method("alert"):
			e.call("alert")


func _state_chase(delta: float, alive: bool, to_p: Vector3, dist: float) -> void:
	if not alive or passive or dist > detect_range * 2.4:
		state = State.IDLE
		_notice = 0.0
		return
	_face(to_p, 6.0, delta)
	_think -= delta
	_circle_t -= delta
	if _circle_t <= 0.0:
		_circle_t = randf_range(1.2, 2.6)
		if randf() < 0.5:
			_circle_dir = -_circle_dir
	var dir: Vector3 = to_p / maxf(dist, 0.001)
	var side: Vector3 = Vector3(-dir.z, 0.0, dir.x) * _circle_dir
	var spd: float = move_speed * _phase_speed
	var rs: float = _reach_scale()
	var target: Vector3 = Vector3.ZERO
	if ranged:
		if dist < keep_dist - 2.0:
			target = -dir * (spd * 0.8) + side * (spd * 0.3)
		elif dist > keep_dist + 3.0:
			target = dir * spd
		else:
			target = side * (spd * 0.55)
	elif dist > LUNGE_MAX_START * rs:
		target = dir * spd
	elif dist > 3.0 * rs:
		# in lunge range: close in slowly while circling
		target = dir * (spd * 0.45) + side * (spd * 0.5)
	else:
		var closeness: float = 0.0
		if dist < 1.7 * rs:
			closeness = -0.6
		elif dist > 2.4 * rs:
			closeness = 0.5
		target = dir * (spd * closeness) + side * (spd * 0.4)
	_set_velocity_xz(target, 18.0, delta)
	_loco()
	if _think <= 0.0:
		_try_attack(dist)


func _try_attack(dist: float) -> void:
	# at most MAX_ATTACKERS enemies strike at the same time (a boss ignores the limit), the others keep circling
	if not is_boss:
		var busy: int = 0
		for n in get_tree().get_nodes_in_group("enemy"):
			if n != self and n.has_method("is_attacking") and bool(n.call("is_attacking")):
				busy += 1
		if busy >= MAX_ATTACKERS:
			_think = randf_range(0.4, 0.9)
			return
	var rs: float = _reach_scale()
	var names: Array = []
	var weights: Array = []
	var total: float = 0.0
	for key in attacks:
		var d: Dictionary = ANIMS.ENEMY_ATTACKS[str(key)]
		var lo: float = float(d["min_dist"])
		var hi: float = float(d["max_dist"])
		var melee: bool = float(d["reach"]) > 0.0 and int(d.get("proj", 0)) == 0 and int(d.get("leap", 0)) == 0
		if melee:
			if float(d["lunge"]) < 5.0:
				hi = minf(hi, MELEE_MAX_START)
			else:
				hi = minf(hi, LUNGE_MAX_START)
			lo *= rs
			hi *= rs
		if dist >= lo and dist <= hi:
			var w: float = float(d["weight"])
			if str(key) == _last_attack:
				w *= 0.35
			names.append(str(key))
			weights.append(w)
			total += w
	if names.is_empty():
		_think = randf_range(0.15, 0.35)
		return
	var pick: float = randf() * total
	var chosen: String = str(names[0])
	for i in names.size():
		pick -= float(weights[i])
		if pick <= 0.0:
			chosen = str(names[i])
			break
	_start_attack(chosen)


func _start_attack(attack_name: String) -> void:
	state = State.ATTACK
	_atk_name = attack_name
	_last_attack = attack_name
	_atk_t = 0.0
	_atk_done = false
	_tele_done = false
	_aoe_points = []
	_vis_play(attack_name, _anim_speed())
	Game.sfx_at("swing_heavy" if (is_boss or body_scale >= 1.3) else "swing", global_position, -4.0)
	if _vis != null:
		_vis.set_locomotion(0.0, 1.0)
		_vis.set_tint(TELEGRAPH, 0.18)


func _state_attack(delta: float, to_p: Vector3) -> void:
	var d: Dictionary = ANIMS.ENEMY_ATTACKS[_atk_name]
	var spd: float = _anim_speed()
	_atk_t += delta * spd
	var h0: float = float(d["hit_start"])
	var h1: float = float(d["hit_end"])
	var aoe: float = float(d.get("aoe", 0.0))
	var leap: int = int(d.get("leap", 0))
	var reach: float = float(d["reach"])
	# keep turning toward Kael until just before the strike: that is what makes a sideways dodge work
	var lock_t: float = h0 - 0.22
	if leap > 0:
		lock_t = h0 - 0.62
	elif aoe > 0.0 and reach > 0.0:
		lock_t = h0 - 0.8
	if _atk_t < lock_t:
		_face(to_p, 5.0 * spd, delta)
	_tick_telegraph(h0, aoe, leap, reach, spd)
	var fwd: Vector3 = -global_transform.basis.z
	if leap > 0:
		_tick_leap(h0, spd, delta)
	else:
		var speed: float = 0.0
		if _atk_t >= h0 - LUNGE_LEAD and _atk_t <= h1:
			speed = float(d["lunge"]) * spd
		_set_velocity_xz(fwd * speed, 50.0, delta)
	if _vis != null:
		if _atk_t < h0 - 0.05:
			_vis.set_tint(TELEGRAPH, 0.18 + 0.25 * smoothstep(0.0, h0, _atk_t))
		else:
			_vis.set_tint(TELEGRAPH, 0.0)
	if _atk_t >= h0 and _atk_t <= h1 and not _atk_done:
		_resolve_hit(d)
	if _atk_t >= float(d["length"]):
		state = State.CHASE
		_think = randf_range(0.5, 1.3) / maxf(_phase_speed, 1.0)
		_circle_t = randf_range(0.8, 1.6)


## Warning discs for the area attacks (slam, leap, rain) appear a moment before the strike.
func _tick_telegraph(h0: float, aoe: float, leap: int, reach: float, spd: float) -> void:
	if aoe <= 0.0 or _tele_done:
		return
	var warn: float = (h0 - _atk_t) / spd
	if _atk_name == "b_rain":
		if _atk_t >= 0.3:
			_tele_done = true
			_mark_rain(aoe, warn)
	elif leap > 0:
		if _atk_t >= h0 - 0.6:
			_tele_done = true
			_mark_leap(aoe, warn)
	elif reach > 0.0:
		if _atk_t >= h0 - 0.8:
			_tele_done = true
			var impact: Vector3 = global_position + (-global_transform.basis.z) * reach * (1.0 + (body_scale - 1.0) * 0.8)
			impact.y = Game.ground_height(impact.x, impact.z)
			_aoe_points = [impact]
			Fx.disc(impact, aoe, warn, Color(1.0, 0.3, 0.1, 0.5))


func _mark_rain(aoe: float, warn: float) -> void:
	_aoe_points = []
	if not _player_ok():
		return
	var base: Vector3 = _player.global_position
	_aoe_points.append(Vector3(base.x, Game.ground_height(base.x, base.z), base.z))
	for _i in 2:
		var ang: float = randf() * TAU
		var r: float = randf_range(3.0, 6.0)
		var px: float = base.x + cos(ang) * r
		var pz: float = base.z + sin(ang) * r
		_aoe_points.append(Vector3(px, Game.ground_height(px, pz), pz))
	for p in _aoe_points:
		var q: Vector3 = p
		Fx.disc(q, aoe, warn, Color(0.7, 0.25, 1.0, 0.55))


func _mark_leap(aoe: float, warn: float) -> void:
	if not _player_ok():
		return
	var to: Vector3 = _player.global_position - global_position
	to.y = 0.0
	var dist: float = minf(to.length(), 14.0)
	var dir: Vector3 = -global_transform.basis.z
	if to.length() > 0.01:
		dir = to.normalized()
	var target: Vector3 = global_position + dir * dist
	target.y = Game.ground_height(target.x, target.z)
	_leap_to = target
	_aoe_points = [target]
	rotation.y = atan2(-dir.x, -dir.z)
	Fx.disc(target, aoe, warn, Color(1.0, 0.3, 0.1, 0.55))


## The jump: crouch, then fly to the marked spot so that the landing coincides with the hit frame.
func _tick_leap(h0: float, spd: float, delta: float) -> void:
	var takeoff: float = h0 - 0.45
	if _tele_done and _atk_t >= takeoff and _atk_t < h0:
		var remain: float = maxf((h0 - _atk_t) / spd, 0.03)
		var flat: Vector3 = _leap_to - global_position
		flat.y = 0.0
		var v: Vector3 = flat / remain
		if v.length() > 22.0:
			v = v.normalized() * 22.0
		velocity.x = v.x
		velocity.z = v.z
	else:
		_set_velocity_xz(Vector3.ZERO, 40.0, delta)


func _resolve_hit(d: Dictionary) -> void:
	if not _player_ok():
		_atk_done = true
		return
	var proj: int = int(d.get("proj", 0))
	if proj > 0:
		_atk_done = true
		_fire_bolt(d)
		return
	var aoe: float = float(d.get("aoe", 0.0))
	if aoe > 0.0:
		_atk_done = true
		_resolve_aoe(d, aoe)
		return
	var to: Vector3 = _player.global_position - global_position
	to.y = 0.0
	var dist: float = to.length()
	var reach: float = float(d["reach"]) * (1.0 + (body_scale - 1.0) * 0.8)
	if dist > reach + PLAYER_RADIUS + 0.1:
		return  # keep checking until the window closes: a lunge may still be closing the distance
	var fwd: Vector3 = -global_transform.basis.z
	var half_arc: float = deg_to_rad(float(d["arc"]) * 0.5)
	if dist > 0.4 and fwd.angle_to(to / dist) > half_arc:
		return
	_atk_done = true
	_player.take_hit(float(d["dmg"]) * damage_mult, float(d["poise"]), global_position)


func _resolve_aoe(d: Dictionary, aoe: float) -> void:
	var points: Array = _aoe_points
	if points.is_empty():
		points = [global_position]
	var dmg: float = float(d["dmg"]) * damage_mult
	var poise_d: float = float(d["poise"])
	var purple: bool = _atk_name == "b_rain"
	var ring_col: Color = Color(0.72, 0.32, 1.0, 0.85) if purple else Color(1.0, 0.6, 0.3, 0.8)
	var hurt_done: bool = false
	for p in points:
		var pt: Vector3 = p
		Fx.ring(pt, aoe, ring_col, 0.5)
		Fx.burst("blight" if purple else "dust", pt + Vector3(0.0, 0.3, 0.0), Vector3.UP)
		Fx.add_shake(minf(0.25 + aoe * 0.1, 0.7))
		if hurt_done or not _player_ok():
			continue
		var to: Vector3 = _player.global_position - pt
		to.y = 0.0
		if to.length() <= aoe + PLAYER_RADIUS:
			if bool(_player.take_hit(dmg, poise_d, pt)):
				hurt_done = true


func _fire_bolt(d: Dictionary) -> void:
	var script: Script = load("res://scripts/Projectile.gd")
	if script == null:
		return
	var origin: Vector3 = global_position + Vector3(0.0, 1.5 * body_scale, 0.0) + (-global_transform.basis.z) * 0.6
	var target: Vector3 = _player.global_position + Vector3(0.0, 1.0, 0.0)
	var pv: Vector3 = Vector3(_player.velocity.x, 0.0, _player.velocity.z)
	target += pv * (origin.distance_to(target) / BOLT_SPEED) * 0.5
	var bolt = Node3D.new()
	bolt.set_script(script)
	bolt.velocity = (target - origin).normalized() * BOLT_SPEED
	bolt.damage = float(d["dmg"]) * damage_mult
	bolt.poise = float(d["poise"])
	var col: Color = Color(0.72, 0.32, 1.0)
	if _cfg.has("glow"):
		col = _cfg["glow"]
	bolt.color = col
	var holder: Node = get_parent()
	if holder == null:
		bolt.queue_free()
		return
	holder.add_child(bolt)
	bolt.global_position = origin
	Fx.burst("blight", origin, Vector3.UP)


func _enter_stagger(away: Vector3) -> void:
	state = State.STAGGER
	_t = 0.7 if is_boss else 1.0
	_atk_done = true
	_knock = away * (4.0 / maxf(body_scale, 1.0))
	if _vis != null:
		_vis.set_tint(Color(1.0, 1.0, 1.0), 0.0)
		_vis.set_trail(false)
	_vis_play("stagger", 1.0)
	Fx.hitstop(0.12)
	Fx.add_shake(0.4)
	Fx.burst("spark", global_position + Vector3(0.0, 1.5 * body_scale, 0.0), Vector3.UP)


func _state_stagger(delta: float) -> void:
	_t -= delta
	velocity.x = _knock.x
	velocity.z = _knock.z
	_knock = _knock.move_toward(Vector3.ZERO, 14.0 * delta)
	_loco()
	if _t <= 0.0:
		state = State.CHASE
		poise = max_poise
		_think = randf_range(0.3, 0.8)


# ---------------------------------------------------------------- boss phases

func _apply_phase(index: int) -> void:
	if index < 0 or index >= phases.size():
		return
	var ph: Dictionary = phases[index]
	attacks = ph["attacks"]
	_phase_speed = float(ph["speed"])
	_phase = index


## True when the health ratio has dropped below the threshold of the next phase.
func _phase_due() -> bool:
	if _phase + 1 >= phases.size():
		return false
	var nxt: Dictionary = phases[_phase + 1]
	return health / max_health <= float(nxt["at"])


func _start_roar() -> void:
	_apply_phase(_phase + 1)
	state = State.ROAR
	_atk_t = 0.0
	_roar_fired = false
	_atk_done = true
	if _vis != null:
		_vis.set_tint(TELEGRAPH, 0.0)
		_vis.set_trail(false)
		_vis.set_locomotion(0.0, 1.0)
		if _cfg.has("glow"):
			_vis.set_blade_glow(_cfg["glow"], 1.3 + 0.7 * float(_phase))
	_vis_play("b_roar", 1.0)
	Fx.add_shake(0.5)
	Game.toast(LOC.f("{0} is enraged!", [display_name]), Color(1.0, 0.45, 0.3))


func _state_roar(delta: float, to_p: Vector3) -> void:
	_atk_t += delta
	_set_velocity_xz(Vector3.ZERO, 30.0, delta)
	_face(to_p, 3.0, delta)
	if not _roar_fired and _atk_t >= 0.95:
		_roar_fired = true
		Game.sfx_at("roar", global_position, -1.0)
		Fx.ring(global_position, 7.0, Color(1.0, 0.5, 0.3, 0.8), 0.6)
		Fx.add_shake(0.8)
		Fx.burst("dust", global_position + Vector3(0.0, 0.2, 0.0), Vector3.UP)
		if _player_ok() and to_p.length() < 7.0:
			_player.take_hit(14.0 * damage_mult, 60.0, global_position)
	if _atk_t >= 2.0:
		state = State.CHASE
		poise = max_poise
		_think = 0.5


# ---------------------------------------------------------------- death

func _die(away: Vector3) -> void:
	state = State.DEAD
	remove_from_group("enemy")
	bar_time = 0.0
	collision_layer = 0
	collision_mask = 1
	velocity.x = away.x * 4.0 / maxf(body_scale, 1.0)
	velocity.z = away.z * 4.0 / maxf(body_scale, 1.0)
	if _vis != null:
		_vis.set_tint(Color(1.0, 1.0, 1.0), 0.0)
		_vis.set_trail(false)
		_vis.set_locomotion(0.0, 1.0)
	_vis_play("death", 1.0)
	var chest: Vector3 = global_position + Vector3(0.0, 1.1 * body_scale, 0.0)
	Fx.burst("ichor", chest, Vector3.UP)
	Fx.burst("ichor", chest, away + Vector3.UP * 0.4)
	Fx.burst("ash", chest, Vector3.UP)
	Fx.hitstop(0.5 if is_boss else 0.12, 0.12 if is_boss else 0.04)
	Fx.add_shake(0.6 if is_boss else 0.3)
	Game.add_ash(ash_value)
	Game.add_kill(kind)
	if is_boss:
		Game.set_flag("boss_" + kind + "_dead")
		Game.banner("ENEMY FELLED", Color(1.0, 0.82, 0.45))
		if Game.boss == self:
			Game.boss = null
	var audio = get_node_or_null("/root/Audio")
	if audio != null:
		audio.call("play", "boss_die" if is_boss else "enemy_die", -1.0)
	died.emit(self)
	# lie there for a while, sink into the ground and disappear
	var tween: Tween = create_tween()
	tween.tween_interval(8.0 if is_boss else 4.0)
	tween.tween_property(self, "position:y", position.y - 0.8, 1.5)
	tween.tween_callback(queue_free)


func _tick_poise(delta: float) -> void:
	if _poise_delay > 0.0:
		_poise_delay -= delta
	elif poise < max_poise and state != State.STAGGER:
		poise = minf(max_poise, poise + 24.0 * delta * maxf(body_scale, 1.0))


func _find_player() -> void:
	if _player == null or not is_instance_valid(_player):
		_player = Game.player


func _player_ok() -> bool:
	return _player != null and is_instance_valid(_player)


func _vis_play(anim_name: String, speed: float) -> void:
	if _vis != null:
		_vis.play(anim_name, speed)
