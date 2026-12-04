extends Node

# Registered as an autoload (see project.godot [autoload]) so Player.gd can
# read touch input without needing a direct node reference. Left half of the
# screen is a drag-joystick; right side has Attack/Dodge buttons.

var move_vector: Vector2 = Vector2.ZERO
var sprint_held: bool = false

var _joystick_touch_index: int = -1
var _joystick_origin: Vector2 = Vector2.ZERO
var _joystick_radius: float = 80.0

var _player: Node = null
var _canvas: CanvasLayer = null


func bind_to(player: Node) -> void:
	_player = player
	if _canvas == null:
		_build_ui()


func _build_ui() -> void:
	_canvas = CanvasLayer.new()
	get_tree().root.add_child(_canvas)

	var attack_btn := Button.new()
	attack_btn.text = "ATTACK"
	attack_btn.custom_minimum_size = Vector2(120, 120)
	attack_btn.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	attack_btn.offset_left = -160
	attack_btn.offset_top = -180
	attack_btn.offset_right = -40
	attack_btn.offset_bottom = -60
	attack_btn.pressed.connect(func():
		if _player and _player.has_method("try_attack"):
			_player.try_attack()
	)
	_canvas.add_child(attack_btn)

	var dodge_btn := Button.new()
	dodge_btn.text = "DODGE"
	dodge_btn.custom_minimum_size = Vector2(100, 100)
	dodge_btn.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	dodge_btn.offset_left = -300
	dodge_btn.offset_top = -140
	dodge_btn.offset_right = -200
	dodge_btn.offset_bottom = -60
	dodge_btn.pressed.connect(func():
		if _player and _player.has_method("try_dodge"):
			_player.try_dodge()
	)
	_canvas.add_child(dodge_btn)


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var screen_width: float = get_viewport().get_visible_rect().size.x
		if event.pressed and event.position.x < screen_width * 0.5:
			if _joystick_touch_index == -1:
				_joystick_touch_index = event.index
				_joystick_origin = event.position
		elif not event.pressed and event.index == _joystick_touch_index:
			_joystick_touch_index = -1
			move_vector = Vector2.ZERO
	elif event is InputEventScreenDrag:
		if event.index == _joystick_touch_index:
			var offset: Vector2 = (event.position - _joystick_origin).limit_length(_joystick_radius)
			move_vector = offset / _joystick_radius
