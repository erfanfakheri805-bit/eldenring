extends CharacterBody3D
## "The Lost" (placeholder capsule).
## States: IDLE -> CHASE -> WINDUP (telegraph: the capsule turns orange) ->
## RECOVER, plus STUNNED (when hit) and DEAD.
## The wind-up is the dodge window: Kael is invulnerable while dodging, so a
## well-timed dodge makes the strike miss.

enum State { IDLE, CHASE, WINDUP, RECOVER, STUNNED, DEAD }

const GRAVITY: float = 20.0
const BASE_COLOR: Color = Color(0.35, 0.1, 0.12)
const WINDUP_COLOR: Color = Color(1.0, 0.5, 0.1)
const HIT_COLOR: Color = Color(1.0, 1.0, 1.0)

@export var move_speed: float = 3.2
@export var detection_range: float = 10.0
@export var attack_range: float = 1.7
@export var attack_damage: float = 12.0
@export var windup_time: float = 0.5
@export var recover_time: float = 0.9
@export var max_health: float = 40.0

var state: State = State.IDLE
var health: float = 40.0

var _state_timer: float = 0.0
var _knock_velocity: Vector3 = Vector3.ZERO
var _player = null
var _mat: StandardMaterial3D
var _body: MeshInstance3D
var _collision: CollisionShape3D
var _color_tween: Tween


func _ready() -> void:
	health = max_health
	add_to_group("enemy")
	_build_body()


func _build_body() -> void:
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = 0.45
	shape.height = 1.9
	_collision = CollisionShape3D.new()
	_collision.shape = shape
	add_child(_collision)

	_mat = StandardMaterial3D.new()
	_mat.albedo_color = BASE_COLOR

	var body_mesh: CapsuleMesh = CapsuleMesh.new()
	body_mesh.radius = 0.45
	body_mesh.height = 1.9
	_body = MeshInstance3D.new()
	_body.mesh = body_mesh
	_body.material_override = _mat
	add_child(_body)

	# a little "nose" so you can see which way it is facing
	var nose_mesh: BoxMesh = BoxMesh.new()
	nose_mesh.size = Vector3(0.2, 0.2, 0.5)
	var nose: MeshInstance3D = MeshInstance3D.new()
	nose.mesh = nose_mesh
	nose.position = Vector3(0.0, 0.5, -0.5)
	_body.add_child(nose)


func _physics_process(delta: float) -> void:
	if state == State.DEAD:
		return

	_state_timer -= delta
	_find_player()

	var alive: bool = _player_valid() and not _player.is_dead
	var to_player: Vector3 = Vector3.ZERO
	var dist: float = INF
	if _player_valid():
		to_player = _player.global_position - global_position
		to_player.y = 0.0
		dist = to_player.length()

	match state:
		State.IDLE:
			_move(Vector3.ZERO, delta)
			if alive and dist <= detection_range:
				_set_state(State.CHASE)
		State.CHASE:
			if not alive or dist > detection_range * 1.6:
				_set_state(State.IDLE)
			elif dist <= attack_range:
				_set_state(State.WINDUP)
			else:
				_face(to_player, delta)
				_move(to_player.normalized() * move_speed, delta)
		State.WINDUP:
			_move(Vector3.ZERO, delta)
			_face(to_player, delta)
			if _state_timer <= 0.0:
				_strike(dist)
				_set_state(State.RECOVER)
		State.RECOVER:
			_move(Vector3.ZERO, delta)
			if _state_timer <= 0.0:
				_set_state(State.CHASE)
		State.STUNNED:
			_move(_knock_velocity, delta)
			_knock_velocity = _knock_velocity.move_toward(Vector3.ZERO, 25.0 * delta)
			if _state_timer <= 0.0:
				_set_state(State.CHASE)


func take_damage(amount: float, from_dir: Vector3 = Vector3.ZERO) -> void:
	if state == State.DEAD:
		return
	health -= amount
	_flash(HIT_COLOR)
	if health <= 0.0:
		_die()
		return
	_knock_velocity = from_dir * 6.0
	_set_state(State.STUNNED)


func _die() -> void:
	state = State.DEAD
	remove_from_group("enemy")
	velocity = Vector3.ZERO
	_collision.set_deferred("disabled", true)
	var tween: Tween = create_tween()
	tween.tween_property(_body, "scale", Vector3(1.0, 0.05, 1.0), 0.35)
	tween.tween_callback(queue_free)


func _set_state(new_state: State) -> void:
	state = new_state
	match new_state:
		State.WINDUP:
			_state_timer = windup_time
			_set_color(WINDUP_COLOR)
		State.RECOVER:
			_state_timer = recover_time
			_set_color(BASE_COLOR)
		State.STUNNED:
			_state_timer = 0.3
		_:
			_state_timer = 0.0


func _strike(dist: float) -> void:
	# the hit lands at the end of the wind-up; it misses if Kael moved away (or dodged)
	if _player_valid() and dist <= attack_range * 1.35 and _player.has_method("take_damage"):
		_player.take_damage(attack_damage)


func _move(horizontal: Vector3, delta: float) -> void:
	velocity.x = horizontal.x
	velocity.z = horizontal.z
	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()


func _face(dir: Vector3, delta: float) -> void:
	if dir.length() < 0.01:
		return
	rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.z), minf(8.0 * delta, 1.0))


func _find_player() -> void:
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")


func _player_valid() -> bool:
	return _player != null and is_instance_valid(_player)


func _set_color(color: Color) -> void:
	if _color_tween != null:
		_color_tween.kill()
	_mat.albedo_color = color


func _flash(color: Color) -> void:
	if _color_tween != null:
		_color_tween.kill()
	_mat.albedo_color = color
	_color_tween = create_tween()
	_color_tween.tween_property(_mat, "albedo_color", BASE_COLOR, 0.15)
