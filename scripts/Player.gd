extends CharacterBody3D
## Kael (placeholder capsule).
## Movement is camera-relative. The camera is an independent orbit rig: it
## follows the player but does not turn with him, so "stick up" always means
## "away from the camera".

signal health_changed(current: float, maximum: float)
signal died

const GRAVITY: float = 20.0
const BASE_COLOR: Color = Color(0.72, 0.74, 0.8)

@export var move_speed: float = 5.5
@export var turn_speed: float = 12.0
@export var dodge_speed: float = 13.0
@export var dodge_duration: float = 0.28
@export var dodge_cooldown: float = 0.7
@export var attack_damage: float = 20.0
@export var attack_range: float = 2.2
@export var attack_cooldown: float = 0.45
@export var max_health: float = 100.0
@export var camera_distance: float = 6.0
@export var camera_height: float = 1.5

var health: float = 100.0
var is_dead: bool = false

var _yaw: float = 0.0
var _pitch: float = deg_to_rad(-22.0)
var _dodge_timer: float = 0.0
var _dodge_cooldown_timer: float = 0.0
var _dodge_dir: Vector3 = Vector3.ZERO
var _attack_timer: float = 0.0
var _cam_rig: Node3D
var _cam_pitch_node: Node3D
var _camera: Camera3D
var _mat: StandardMaterial3D
var _flash_tween: Tween


func _ready() -> void:
	health = max_health
	add_to_group("player")
	_build_body()
	_build_camera()
	MobileInput.attack_pressed.connect(try_attack)
	MobileInput.dodge_pressed.connect(try_dodge)
	health_changed.emit(health, max_health)


func _build_body() -> void:
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = 0.4
	shape.height = 1.8
	var collision: CollisionShape3D = CollisionShape3D.new()
	collision.shape = shape
	add_child(collision)

	_mat = StandardMaterial3D.new()
	_mat.albedo_color = BASE_COLOR

	var body_mesh: CapsuleMesh = CapsuleMesh.new()
	body_mesh.radius = 0.4
	body_mesh.height = 1.8
	var body: MeshInstance3D = MeshInstance3D.new()
	body.mesh = body_mesh
	body.material_override = _mat
	add_child(body)

	# a little "nose" so you can see which way Kael is facing
	var nose_mesh: BoxMesh = BoxMesh.new()
	nose_mesh.size = Vector3(0.2, 0.2, 0.5)
	var nose: MeshInstance3D = MeshInstance3D.new()
	nose.mesh = nose_mesh
	nose.position = Vector3(0.0, 0.45, -0.45)
	add_child(nose)


func _build_camera() -> void:
	_cam_rig = Node3D.new()
	_cam_rig.top_level = true
	add_child(_cam_rig)

	_cam_pitch_node = Node3D.new()
	_cam_rig.add_child(_cam_pitch_node)

	_camera = Camera3D.new()
	_camera.position = Vector3(0.0, 0.0, camera_distance)
	_cam_pitch_node.add_child(_camera)
	_camera.make_current()

	_cam_rig.global_position = global_position + Vector3(0.0, camera_height, 0.0)
	_apply_camera_angles()


func _apply_camera_angles() -> void:
	_cam_rig.rotation.y = _yaw
	_cam_pitch_node.rotation.x = _pitch


func _process(delta: float) -> void:
	var look: Vector2 = MobileInput.consume_look()
	if look != Vector2.ZERO:
		_yaw -= look.x * MobileInput.look_sensitivity
		_pitch = clampf(_pitch - look.y * MobileInput.look_sensitivity, deg_to_rad(-65.0), deg_to_rad(-8.0))
		_apply_camera_angles()

	var target: Vector3 = global_position + Vector3(0.0, camera_height, 0.0)
	_cam_rig.global_position = _cam_rig.global_position.lerp(target, 1.0 - exp(-14.0 * delta))


func _physics_process(delta: float) -> void:
	if is_dead:
		return

	_attack_timer = maxf(0.0, _attack_timer - delta)
	_dodge_cooldown_timer = maxf(0.0, _dodge_cooldown_timer - delta)

	# stick -> world direction, relative to where the camera looks
	var input_vec: Vector2 = MobileInput.move_vector
	var move_dir: Vector3 = Vector3(input_vec.x, 0.0, input_vec.y).rotated(Vector3.UP, _yaw)

	if _dodge_timer > 0.0:
		_dodge_timer -= delta
		velocity.x = _dodge_dir.x * dodge_speed
		velocity.z = _dodge_dir.z * dodge_speed
	elif move_dir.length() > 0.01:
		var strength: float = minf(move_dir.length(), 1.0)
		var dir: Vector3 = move_dir.normalized()
		velocity.x = dir.x * move_speed * strength
		velocity.z = dir.z * move_speed * strength
		rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.z), minf(turn_speed * delta, 1.0))
	else:
		velocity.x = move_toward(velocity.x, 0.0, move_speed * 8.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, move_speed * 8.0 * delta)

	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()


## Dash with invulnerability frames. Backstep when the stick is not touched.
func try_dodge() -> void:
	if is_dead or _dodge_timer > 0.0 or _dodge_cooldown_timer > 0.0:
		return
	var input_vec: Vector2 = MobileInput.move_vector
	var dir: Vector3 = Vector3(input_vec.x, 0.0, input_vec.y).rotated(Vector3.UP, _yaw)
	if dir.length() < 0.1:
		dir = global_transform.basis.z
	dir.y = 0.0
	_dodge_dir = dir.normalized()
	_dodge_timer = dodge_duration
	_dodge_cooldown_timer = dodge_cooldown


func try_attack() -> void:
	if is_dead or _attack_timer > 0.0 or _dodge_timer > 0.0:
		return
	_attack_timer = attack_cooldown
	_flash(Color(1.0, 0.95, 0.6))

	# aim assist: turn toward the nearest enemy in reach (there is no lock-on button yet)
	var target: Node3D = _nearest_enemy(attack_range * 1.5)
	if target != null:
		var to_target: Vector3 = target.global_position - global_position
		to_target.y = 0.0
		if to_target.length() > 0.05:
			rotation.y = atan2(-to_target.x, -to_target.z)

	var forward: Vector3 = -global_transform.basis.z
	for node in get_tree().get_nodes_in_group("enemy"):
		var enemy: Node3D = node as Node3D
		if enemy == null or not enemy.has_method("take_damage"):
			continue
		var to_enemy: Vector3 = enemy.global_position - global_position
		to_enemy.y = 0.0
		var dist: float = to_enemy.length()
		if dist > attack_range:
			continue
		if dist > 0.6 and forward.dot(to_enemy / dist) < 0.25:
			continue  # not in front of Kael
		enemy.call("take_damage", attack_damage, to_enemy.normalized())


func take_damage(amount: float, _from_dir: Vector3 = Vector3.ZERO) -> void:
	if is_dead or _dodge_timer > 0.0:
		return  # dead, or invulnerable while dodging
	health = maxf(0.0, health - amount)
	health_changed.emit(health, max_health)
	_flash(Color(1.0, 0.25, 0.25))
	if health <= 0.0:
		is_dead = true
		velocity = Vector3.ZERO
		died.emit()


func _nearest_enemy(max_dist: float) -> Node3D:
	var best: Node3D = null
	var best_dist: float = max_dist
	for node in get_tree().get_nodes_in_group("enemy"):
		var enemy: Node3D = node as Node3D
		if enemy == null:
			continue
		var d: float = global_position.distance_to(enemy.global_position)
		if d < best_dist:
			best_dist = d
			best = enemy
	return best


func _flash(color: Color) -> void:
	if _mat == null:
		return
	if _flash_tween != null:
		_flash_tween.kill()
	_mat.albedo_color = color
	_flash_tween = create_tween()
	_flash_tween.tween_property(_mat, "albedo_color", BASE_COLOR, 0.2)
