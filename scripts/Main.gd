extends Node3D

# Builds a minimal test arena entirely in code, so there are no hand-authored
# .tscn scene trees to go stale. Swap this out for real level geometry
# (see the design doc, Greywood, section 6) once you have art to place.


func _ready() -> void:
	_setup_environment()
	_setup_player()
	_setup_enemies()


func _setup_environment() -> void:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, -30, 0)
	light.light_energy = 1.1
	add_child(light)

	var ground := StaticBody3D.new()
	ground.name = "Ground"

	var ground_shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(60, 1, 60)
	ground_shape.shape = box_shape
	ground_shape.position = Vector3(0, -0.5, 0)
	ground.add_child(ground_shape)

	var ground_mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(60, 1, 60)
	ground_mesh.mesh = box_mesh
	ground_mesh.position = Vector3(0, -0.5, 0)
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.16, 0.2, 0.14)
	ground_mesh.material_override = ground_mat
	ground.add_child(ground_mesh)

	add_child(ground)


func _setup_player() -> void:
	var player := CharacterBody3D.new()
	player.name = "Kael"
	player.set_script(load("res://scripts/Player.gd"))
	player.position = Vector3(0, 1, 0)
	add_child(player)


func _setup_enemies() -> void:
	var spawn_points := [Vector3(6, 1, -4), Vector3(-5, 1, 5), Vector3(4, 1, 6)]
	for p in spawn_points:
		var enemy := CharacterBody3D.new()
		enemy.name = "TheLost"
		enemy.set_script(load("res://scripts/Enemy.gd"))
		enemy.position = p
		add_child(enemy)
