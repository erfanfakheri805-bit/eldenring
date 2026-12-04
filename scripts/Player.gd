extends CharacterBody3D

# Placeholder for Kael. Replace the capsule mesh with a real rig later —
# everything else (movement, camera, attack) is wired to work the same way.

@export var move_speed: float = 5.0
@export var sprint_speed: float = 8.0
@export var dodge_speed: float = 12.0
@export var dodge_duration: float = 0.25
@export var attack_damage: float = 20.0
@export var attack_range: float = 1.6
@export var max_health: float = 100.0

var health: float
var _dodge_timer: float = 0.0
var _attack_cooldown: float = 0.0

signal died


func _ready() -> void:
	health = max_health
	add_to_group("player")
	_build_visuals()
	_build_camera()
	MobileInput.bind_to(self)


func _build_visuals() -> void:
	var collision := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	collision.shape = capsule
	add_child(collision)

	var mesh := MeshInstance3D.new()
	var capsule_mesh := CapsuleMesh.new()
	capsule_mesh.radius = 0.4
	capsule_mesh.height = 1.8
	mesh.mesh = capsule_mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.75, 0.75, 0.8)
	mesh.material_override = mat
	add_child(mesh)


func _build_camera() -> void:
	var camera_pivot := Node3D.new()
	camera_pivot.position = Vector3(0, 1.6, 0)
	add_child(camera_pivot)

	var camera := Camera3D.new()
	camera.position = Vector3(0, 1.2, 4.5)
	camera_pivot.add_child(camera)
	camera.look_at(camera_pivot.global_position, Vector3.UP)
	camera.current = true


func _physics_process(delta: float) -> void:
	_attack_cooldown = max(0.0, _attack_cooldown - delta)

	if _dodge_timer > 0.0:
		_dodge_timer -= delta
	else:
		var input_dir: Vector2 = MobileInput.move_vector
		var direction := Vector3(input_dir.x, 0, input_dir.y)
		if direction.length() > 0.05:
			direction = direction.normalized()
			var speed: float = sprint_speed if MobileInput.sprint_held else move_speed
			velocity.x = direction.x * speed
			velocity.z = direction.z * speed
			look_at(global_position + direction, Vector3.UP)
		else:
			velocity.x = move_toward(velocity.x, 0, move_speed * delta * 6)
			velocity.z = move_toward(velocity.z, 0, move_speed * delta * 6)

	if not is_on_floor():
		velocity.y -= 20.0 * delta
	else:
		velocity.y = 0.0

	move_and_slide()


func try_dodge() -> void:
	if _dodge_timer > 0.0:
		return
	_dodge_timer = dodge_duration
	var dir: Vector3 = -transform.basis.z
	velocity.x = dir.x * dodge_speed
	velocity.z = dir.z * dodge_speed


func try_attack() -> void:
	if _attack_cooldown > 0.0:
		return
	_attack_cooldown = 0.5
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if global_position.distance_to(enemy.global_position) <= attack_range:
			enemy.take_damage(attack_damage)


func take_damage(amount: float) -> void:
	health = max(0.0, health - amount)
	if health <= 0.0:
		died.emit()
