extends Node
## Touch + keyboard input for the whole game (autoload name: MobileInput).
##
## Touch (landscape):
##   left half of the screen -> floating joystick (move)
##   right half, empty area  -> drag to turn the camera
##   ATTACK / DODGE circles  -> bottom right (work at the same time as the joystick)
## Desktop testing: WASD / arrows move, Q / E turn the camera,
##   J or Space = attack, K or Shift = dodge.
##
## Touches are tracked by finger index and hit-tested by hand, so several
## fingers work together (a Button node only reacts to the first finger).

signal attack_pressed
signal dodge_pressed

const JOY_RADIUS: float = 90.0
const JOY_DEADZONE: float = 0.12
const ATTACK_RADIUS: float = 75.0
const DODGE_RADIUS: float = 55.0

## Radians of camera turn per pixel of finger drag.
var look_sensitivity: float = 0.006

## Final movement vector the player reads (x = right, y = down on screen).
var move_vector: Vector2 = Vector2.ZERO
## Only used by the automated smoke test.
var test_move: Vector2 = Vector2.ZERO

var _touch_move: Vector2 = Vector2.ZERO
var _look_delta: Vector2 = Vector2.ZERO
var _joy_index: int = -1
var _joy_origin: Vector2 = Vector2.ZERO
var _joy_pos: Vector2 = Vector2.ZERO
var _look_index: int = -1
var _attack_index: int = -1
var _dodge_index: int = -1
var _ui: Control


func _ready() -> void:
	var layer: CanvasLayer = CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	_ui = Control.new()
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_ui)
	_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ui.draw.connect(_on_ui_draw)


## Camera drag collected since the last call (pixels). Called by the player.
func consume_look() -> Vector2:
	var result: Vector2 = _look_delta
	_look_delta = Vector2.ZERO
	return result


func _process(delta: float) -> void:
	var key_move: Vector2 = Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		key_move.x += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		key_move.x -= 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		key_move.y += 1.0
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		key_move.y -= 1.0
	key_move = key_move.limit_length(1.0)

	if Input.is_physical_key_pressed(KEY_Q):
		_look_delta.x -= 300.0 * delta
	if Input.is_physical_key_pressed(KEY_E):
		_look_delta.x += 300.0 * delta

	if _touch_move != Vector2.ZERO:
		move_vector = _touch_move
	elif key_move != Vector2.ZERO:
		move_vector = key_move
	else:
		move_vector = test_move

	if _ui != null:
		_ui.queue_redraw()


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch: InputEventScreenTouch = event as InputEventScreenTouch
		if touch.pressed:
			_on_touch_down(touch.index, touch.position)
		else:
			_on_touch_up(touch.index)
	elif event is InputEventScreenDrag:
		var drag: InputEventScreenDrag = event as InputEventScreenDrag
		_on_touch_drag(drag.index, drag.position, drag.relative)


func _unhandled_key_input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var code: int = key.physical_keycode
	if code == KEY_J or code == KEY_SPACE:
		attack_pressed.emit()
	elif code == KEY_K or code == KEY_SHIFT:
		dodge_pressed.emit()


func _on_touch_down(index: int, pos: Vector2) -> void:
	if _in_circle(pos, _attack_center(), ATTACK_RADIUS):
		_attack_index = index
		attack_pressed.emit()
	elif _in_circle(pos, _dodge_center(), DODGE_RADIUS):
		_dodge_index = index
		dodge_pressed.emit()
	elif pos.x < _viewport_size().x * 0.5:
		if _joy_index == -1:
			_joy_index = index
			_joy_origin = pos
			_joy_pos = pos
	elif _look_index == -1:
		_look_index = index


func _on_touch_up(index: int) -> void:
	if index == _joy_index:
		_joy_index = -1
		_touch_move = Vector2.ZERO
	if index == _look_index:
		_look_index = -1
	if index == _attack_index:
		_attack_index = -1
	if index == _dodge_index:
		_dodge_index = -1


func _on_touch_drag(index: int, pos: Vector2, relative: Vector2) -> void:
	if index == _joy_index:
		var offset: Vector2 = (pos - _joy_origin).limit_length(JOY_RADIUS)
		_joy_pos = _joy_origin + offset
		_touch_move = offset / JOY_RADIUS
		if _touch_move.length() < JOY_DEADZONE:
			_touch_move = Vector2.ZERO
	elif index == _look_index:
		_look_delta += relative


func _viewport_size() -> Vector2:
	return get_viewport().get_visible_rect().size


func _attack_center() -> Vector2:
	var vp: Vector2 = _viewport_size()
	return Vector2(vp.x - 130.0, vp.y - 140.0)


func _dodge_center() -> Vector2:
	var vp: Vector2 = _viewport_size()
	return Vector2(vp.x - 290.0, vp.y - 95.0)


func _in_circle(point: Vector2, center: Vector2, radius: float) -> bool:
	# a little larger than the drawn circle so thumbs do not miss
	return point.distance_to(center) <= radius * 1.2


func _on_ui_draw() -> void:
	var vp: Vector2 = _viewport_size()
	var joy_active: bool = _joy_index != -1
	var base: Vector2 = _joy_origin if joy_active else Vector2(vp.x * 0.16, vp.y * 0.74)
	var knob: Vector2 = _joy_pos if joy_active else base
	var knob_alpha: float = 0.35 if joy_active else 0.18

	_ui.draw_circle(base, JOY_RADIUS, Color(1.0, 1.0, 1.0, 0.08))
	_ui.draw_arc(base, JOY_RADIUS, 0.0, TAU, 48, Color(1.0, 1.0, 1.0, 0.35), 3.0)
	_ui.draw_circle(knob, 38.0, Color(1.0, 1.0, 1.0, knob_alpha))

	_draw_button(_attack_center(), ATTACK_RADIUS, "ATTACK", _attack_index != -1)
	_draw_button(_dodge_center(), DODGE_RADIUS, "DODGE", _dodge_index != -1)


func _draw_button(center: Vector2, radius: float, label: String, pressed: bool) -> void:
	var fill_alpha: float = 0.30 if pressed else 0.12
	_ui.draw_circle(center, radius, Color(1.0, 1.0, 1.0, fill_alpha))
	_ui.draw_arc(center, radius, 0.0, TAU, 48, Color(1.0, 1.0, 1.0, 0.45), 3.0)
	var font: Font = ThemeDB.fallback_font
	if font == null:
		return
	var font_size: int = 22
	var text_size: Vector2 = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size)
	var text_pos: Vector2 = center + Vector2(-text_size.x * 0.5, text_size.y * 0.3)
	_ui.draw_string(font, text_pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, Color(1.0, 1.0, 1.0, 0.85))
