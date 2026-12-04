extends CharacterBody3D

# Placeholder for "The Lost" (design doc §7). Swap the capsule for a real
# model later; the state machine below is the real starting point for the
# full AI system (§7's Idle/Patrol/.../Berserk chain) — this is the
# Idle -> Chase -> Attack slice of it.

@export var move_speed: float = 3.0
@export var detection_range: float = 9.0
@export var attack_range: float = 1.5
@export var attack_damage: float = 8.0
@export var max_health: float = 40.0

enum State { IDLE, CHASE, ATTACK, DEAD }

var state: State = State.IDLE
var health: float
var _attack_cooldown: float = 0.0
var _player: Node3D = null


func _ready() -> void:
	health = max_health
	add_to_group("enemy")
	_build_visuals()


func _build_visuals() -> void:
	var collision := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.45
	capsule.height = 1.9
	collision.shape = capsule
	add_child(collision)

	var mesh := MeshInstance3D.new()
	var capsule_mesh := CapsuleMesh.new()
	capsule_mesh.radius = 0.45
	capsule_mesh.height = 1.9
	mesh.mesh = capsule_mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.35, 0.1, 0.12)
	mesh.material_override = mat
	add_child(mesh)


func _physics_process(delta: float) -> void:
	if state == State.DEAD:
		return

	_attack_cooldown = max(0.0, _attack_cooldown - delta)

	if _player == null:
		var players := get_tree().get_nodes_in_group("player")
		if players.size() > 0:
			_player = players[0]

	if _player:
		var dist: float = global_position.distance_to(_player.global_position)
		if dist <= attack_range:
			state = State.ATTACK
		elif dist <= detection_range:
			state = State.CHASE
		else:
			state = State.IDLE

	match state:
		State.CHASE:
			var dir: Vector3 = _player.global_position - global_position
			dir.y = 0
			dir = dir.normalized()
			velocity.x = dir.x * move_speed
			velocity.z = dir.z * move_speed
			look_at(Vector3(_player.global_position.x, global_position.y, _player.global_position.z), Vector3.UP)
		State.ATTACK:
			velocity.x = 0
			velocity.z = 0
			if _attack_cooldown <= 0.0 and _player.has_method("take_damage"):
				_attack_cooldown = 1.2
				_player.take_damage(attack_damage)
		_:
			velocity.x = move_toward(velocity.x, 0, move_speed * delta * 4)
			velocity.z = move_toward(velocity.z, 0, move_speed * delta * 4)

	if not is_on_floor():
		velocity.y -= 20.0 * delta
	else:
		velocity.y = 0.0

	move_and_slide()


func take_damage(amount: float) -> void:
	if state == State.DEAD:
		return
	health -= amount
	if health <= 0.0:
		state = State.DEAD
		queue_free()
