extends Node3D
## Builds the whole test arena in code (no hand-authored scene tree to go stale).
## Replace this with real level scenes once there is art to place.
##
## Run with the user argument "--smoke" (godot ... -- --smoke) to play a short
## scripted sequence and quit. The GitHub workflow uses this to catch script
## errors before an APK is built.

var _player = null
var _health_bar: ProgressBar
var _info_label: Label
var _error_label: Label
var _death_overlay: Control
var _dead: bool = false
var _death_time: float = 0.0


func _ready() -> void:
	_build_environment()
	_build_ground()
	_build_hud()
	_spawn_player()
	_spawn_enemies()
	if OS.get_cmdline_user_args().has("--smoke"):
		_run_smoke_test()


func _process(delta: float) -> void:
	var enemies: int = get_tree().get_nodes_in_group("enemy").size()
	var text: String = "FPS %d    Enemies %d" % [int(Engine.get_frames_per_second()), enemies]
	if enemies == 0 and _player != null:
		text += "    AREA CLEAR"
	_info_label.text = text
	if _dead:
		_death_time += delta


func _input(event: InputEvent) -> void:
	if not _dead or _death_time < 1.0:
		return
	var pressed: bool = false
	if event is InputEventScreenTouch:
		pressed = (event as InputEventScreenTouch).pressed
	elif event is InputEventKey:
		pressed = (event as InputEventKey).pressed
	if pressed:
		get_tree().reload_current_scene()


func _build_environment() -> void:
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.04, 0.05, 0.08)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.45, 0.5, 0.62)
	env.ambient_light_energy = 0.7
	var world_env: WorldEnvironment = WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	sun.light_color = Color(0.75, 0.8, 1.0)
	sun.light_energy = 0.9
	add_child(sun)


func _build_ground() -> void:
	var ground: StaticBody3D = StaticBody3D.new()
	add_child(ground)

	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(80.0, 1.0, 80.0)
	var collision: CollisionShape3D = CollisionShape3D.new()
	collision.shape = shape
	collision.position = Vector3(0.0, -0.5, 0.0)
	ground.add_child(collision)

	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = Vector3(80.0, 1.0, 80.0)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.17, 0.2, 0.15)
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = mat
	instance.position = Vector3(0.0, -0.5, 0.0)
	ground.add_child(instance)

	# dead-tree stand-ins, so movement and the camera have something to read against
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 7
	for _i in 22:
		var angle: float = rng.randf_range(0.0, TAU)
		var radius: float = rng.randf_range(9.0, 34.0)
		var height: float = rng.randf_range(2.5, 6.0)
		var thickness: float = rng.randf_range(0.35, 0.8)
		_add_pillar(Vector3(cos(angle) * radius, 0.0, sin(angle) * radius), height, thickness)


func _add_pillar(pos: Vector3, height: float, radius: float) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.position = pos + Vector3(0.0, height * 0.5, 0.0)
	add_child(body)

	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = radius
	shape.height = height
	var collision: CollisionShape3D = CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)

	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.top_radius = radius * 0.7
	mesh.bottom_radius = radius
	mesh.height = height
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.22, 0.17, 0.13)
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = mat
	body.add_child(instance)


func _build_hud() -> void:
	var layer: CanvasLayer = CanvasLayer.new()
	add_child(layer)

	_health_bar = ProgressBar.new()
	_health_bar.position = Vector2(24.0, 20.0)
	_health_bar.custom_minimum_size = Vector2(320.0, 22.0)
	_health_bar.max_value = 100.0
	_health_bar.value = 100.0
	_health_bar.show_percentage = false
	var fill: StyleBoxFlat = StyleBoxFlat.new()
	fill.bg_color = Color(0.75, 0.12, 0.15)
	var back: StyleBoxFlat = StyleBoxFlat.new()
	back.bg_color = Color(0.0, 0.0, 0.0, 0.55)
	_health_bar.add_theme_stylebox_override("fill", fill)
	_health_bar.add_theme_stylebox_override("background", back)
	layer.add_child(_health_bar)

	_info_label = Label.new()
	_info_label.position = Vector2(24.0, 50.0)
	_info_label.add_theme_font_size_override("font_size", 18)
	layer.add_child(_info_label)

	_error_label = Label.new()
	_error_label.position = Vector2(24.0, 90.0)
	_error_label.add_theme_font_size_override("font_size", 20)
	_error_label.add_theme_color_override("font_color", Color(1.0, 0.4, 0.4))
	_error_label.visible = false
	layer.add_child(_error_label)

	var overlay: ColorRect = ColorRect.new()
	overlay.color = Color(0.2, 0.0, 0.0, 0.65)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.visible = false
	layer.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var title: Label = Label.new()
	title.text = "YOU DIED\n\nTap to try again"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.add_theme_font_size_override("font_size", 56)
	overlay.add_child(title)
	title.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_death_overlay = overlay


func _spawn_player() -> void:
	var script: Script = load("res://scripts/Player.gd")
	if script == null:
		_show_error("Player.gd failed to load (script error)")
		return
	var node: CharacterBody3D = CharacterBody3D.new()
	node.set_script(script)
	node.name = "Kael"
	node.position = Vector3(0.0, 1.0, 0.0)
	add_child(node)
	_player = node
	_player.health_changed.connect(_on_health_changed)
	_player.died.connect(_on_player_died)


func _spawn_enemies() -> void:
	var script: Script = load("res://scripts/Enemy.gd")
	if script == null:
		_show_error("Enemy.gd failed to load (script error)")
		return
	var spots: Array[Vector3] = [Vector3(7.0, 1.0, -5.0), Vector3(-6.0, 1.0, 6.0), Vector3(5.0, 1.0, 8.0)]
	for spot in spots:
		var node: CharacterBody3D = CharacterBody3D.new()
		node.set_script(script)
		node.name = "TheLost"
		node.position = spot
		add_child(node)


func _on_health_changed(current: float, maximum: float) -> void:
	_health_bar.max_value = maximum
	_health_bar.value = current


func _on_player_died() -> void:
	_dead = true
	_death_time = 0.0
	_death_overlay.visible = true


func _show_error(message: String) -> void:
	push_error(message)
	_error_label.text += message + "\n"
	_error_label.visible = true


func _run_smoke_test() -> void:
	print("SMOKE: start")
	if _player == null:
		print("SMOKE: FAIL player was not created")
		get_tree().quit(1)
		return

	await get_tree().create_timer(0.5).timeout
	MobileInput.test_move = Vector2(0.0, -1.0)  # walk "forward"
	await get_tree().create_timer(1.0).timeout
	MobileInput.test_move = Vector2(1.0, 0.0)  # walk right, dodge
	_player.try_dodge()
	await get_tree().create_timer(0.8).timeout
	MobileInput.test_move = Vector2.ZERO
	for _i in 6:
		_player.try_attack()
		await get_tree().create_timer(0.5).timeout
	# stand still and let the enemies attack (damage / death paths)
	await get_tree().create_timer(12.0).timeout

	var enemies_left: int = get_tree().get_nodes_in_group("enemy").size()
	print("SMOKE: player_dead=%s health=%s enemies_left=%d" % [str(_player.is_dead), str(_player.health), enemies_left])
	print("SMOKE: DONE")
	get_tree().quit()
