extends Node
## Touch + keyboard input for the whole game (autoload name: MobileInput).
##
## Touch (landscape):
##   left half of the screen -> floating joystick (move)
##   right half, empty area  -> drag to turn the camera (a quick flick switches the lock-on target)
##   ATTACK / HEAVY / DODGE / LOCK / FLASK / BLIGHT / SPRINT circles -> right side (work together with the joystick)
##   SPRINT switches running on and off; it also stops by itself when the joystick is let go
##   USE appears next to them when there is something to interact with (lantern, person, pickup, gate)
##   MENU (top right) opens the pause menu
## Desktop testing: WASD / arrows move, Q / E turn the camera, J or Space = attack, H = heavy,
##   K = dodge roll, hold Shift = sprint, F or Tab = lock on, R = flask, B = Blight Surge, G = use, Esc or P = menu.
##
## Touches are tracked by finger index and hit-tested by hand, so several fingers
## work together (a Button node only reacts to the first finger).

const LOC = preload("res://scripts/Loc.gd")

signal attack_pressed
signal heavy_pressed
signal dodge_pressed
signal lock_pressed
signal flask_pressed
signal blight_pressed
signal interact_pressed
signal menu_pressed

const JOY_RADIUS: float = 90.0
const JOY_DEADZONE: float = 0.12
const BTN_ATTACK: int = 0
const BTN_HEAVY: int = 1
const BTN_DODGE: int = 2
const BTN_LOCK: int = 3
const BTN_FLASK: int = 4
const BTN_BLIGHT: int = 5
const BTN_INTERACT: int = 6
const BTN_MENU: int = 7
const BTN_SPRINT: int = 8
## [distance from the right edge, distance from the bottom edge (the top edge for MENU), radius, label]
const BUTTONS: Array = [
	[118.0, 132.0, 72.0, "ATTACK"],
	[128.0, 292.0, 52.0, "HEAVY"],
	[282.0, 92.0, 58.0, "DODGE"],
	[128.0, 420.0, 40.0, "LOCK"],
	[448.0, 80.0, 40.0, "FLASK"],
	[420.0, 190.0, 40.0, "BLIGHT"],
	[440.0, 304.0, 50.0, "USE"],
	[46.0, 46.0, 28.0, "MENU"],
	[292.0, 232.0, 46.0, "SPRINT"],
]

## Radians of camera turn per pixel of finger drag.
var look_sensitivity: float = 0.006

## Final movement vector the player reads (x = right, y = down on screen).
var move_vector: Vector2 = Vector2.ZERO
## Only used by the automated smoke test.
var test_move: Vector2 = Vector2.ZERO

## False while a menu, a dialogue or a cutscene owns the screen: the controls stop reacting.
var enabled: bool = true
## False while the touch buttons are hidden (title screen, menus, cutscenes).
var shown: bool = true
## Filled in by Main every frame so the buttons can show the game state.
var flask_count: int = 0
var flask_max: int = 0
var blight_charge: float = 1.0
var blight_on: bool = false
var interact_label: String = ""
var sprint_tired: bool = false
## The SPRINT button is switched on.
var sprint_on: bool = false

var _touch_move: Vector2 = Vector2.ZERO
var _look_delta: Vector2 = Vector2.ZERO
var _joy_index: int = -1
var _joy_origin: Vector2 = Vector2.ZERO
var _joy_pos: Vector2 = Vector2.ZERO
var _look_index: int = -1
var _btn_finger: Array = [-1, -1, -1, -1, -1, -1, -1, -1, -1]
var _ui: Control
var _pulse: float = 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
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


func set_enabled(on: bool) -> void:
	enabled = on
	if not on:
		_joy_index = -1
		_look_index = -1
		_touch_move = Vector2.ZERO
		_look_delta = Vector2.ZERO
		move_vector = Vector2.ZERO
		sprint_on = false
		for i in _btn_finger.size():
			_btn_finger[i] = -1


## True while Kael should run: the SPRINT button is on, or Shift is held on a keyboard.
func sprint_wanted() -> bool:
	return enabled and (sprint_on or Input.is_physical_key_pressed(KEY_SHIFT))


func cancel_sprint() -> void:
	sprint_on = false


func set_buttons_visible(on: bool) -> void:
	shown = on
	if _ui != null:
		_ui.visible = on


func _process(delta: float) -> void:
	_pulse += delta
	if not enabled:
		move_vector = Vector2.ZERO
		if _ui != null:
			_ui.queue_redraw()
		return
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
	if not enabled:
		return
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
	if code == KEY_ESCAPE or code == KEY_P:
		menu_pressed.emit()
		return
	if not enabled:
		return
	if code == KEY_J or code == KEY_SPACE:
		attack_pressed.emit()
	elif code == KEY_H:
		heavy_pressed.emit()
	elif code == KEY_K:
		dodge_pressed.emit()
	elif code == KEY_F or code == KEY_TAB:
		lock_pressed.emit()
	elif code == KEY_R:
		flask_pressed.emit()
	elif code == KEY_B:
		blight_pressed.emit()
	elif code == KEY_G:
		interact_pressed.emit()


func _on_touch_down(index: int, pos: Vector2) -> void:
	for i in BUTTONS.size():
		if i == BTN_INTERACT and interact_label == "":
			continue
		var b: Array = BUTTONS[i]
		if _in_circle(pos, _button_center(i), float(b[2])):
			_btn_finger[i] = index
			_emit_button(i)
			return
	if pos.x < _viewport_size().x * 0.5:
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
	for i in BUTTONS.size():
		if _btn_finger[i] == index:
			_btn_finger[i] = -1


func _on_touch_drag(index: int, pos: Vector2, relative: Vector2) -> void:
	if index == _joy_index:
		var offset: Vector2 = (pos - _joy_origin).limit_length(JOY_RADIUS)
		_joy_pos = _joy_origin + offset
		_touch_move = offset / JOY_RADIUS
		if _touch_move.length() < JOY_DEADZONE:
			_touch_move = Vector2.ZERO
	elif index == _look_index:
		_look_delta += relative


func _emit_button(i: int) -> void:
	if i == BTN_ATTACK:
		attack_pressed.emit()
	elif i == BTN_HEAVY:
		heavy_pressed.emit()
	elif i == BTN_DODGE:
		dodge_pressed.emit()
	elif i == BTN_LOCK:
		lock_pressed.emit()
	elif i == BTN_FLASK:
		flask_pressed.emit()
	elif i == BTN_BLIGHT:
		blight_pressed.emit()
	elif i == BTN_INTERACT:
		interact_pressed.emit()
	elif i == BTN_MENU:
		menu_pressed.emit()
	elif i == BTN_SPRINT:
		if not sprint_tired:
			sprint_on = not sprint_on


func _viewport_size() -> Vector2:
	return get_viewport().get_visible_rect().size


func _button_center(i: int) -> Vector2:
	var vp: Vector2 = _viewport_size()
	var b: Array = BUTTONS[i]
	var y: float = float(b[1]) if i == BTN_MENU else vp.y - float(b[1])
	return Vector2(vp.x - float(b[0]), y)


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

	for i in BUTTONS.size():
		if i == BTN_INTERACT and interact_label == "":
			continue
		_draw_button(i)


func _draw_button(i: int) -> void:
	var b: Array = BUTTONS[i]
	var center: Vector2 = _button_center(i)
	var radius: float = float(b[2])
	var pressed: bool = _btn_finger[i] != -1
	var fill_alpha: float = 0.32 if pressed else 0.12
	var ring: Color = Color(1.0, 1.0, 1.0, 0.45)
	var ink: Color = Color(1.0, 1.0, 1.0, 0.8)
	var label: String = str(b[3])

	if i == BTN_FLASK:
		if flask_count <= 0:
			ink = Color(1.0, 1.0, 1.0, 0.3)
			ring = Color(1.0, 1.0, 1.0, 0.2)
		else:
			ring = Color(1.0, 0.8, 0.45, 0.6)
	elif i == BTN_BLIGHT:
		if blight_on:
			fill_alpha = 0.4
			ring = Color(0.8, 0.45, 1.0, 0.9)
			ink = Color(0.85, 0.6, 1.0, 0.95)
		elif blight_charge >= 1.0:
			ring = Color(0.75, 0.4, 1.0, 0.55 + 0.25 * sin(_pulse * 4.0))
			ink = Color(0.8, 0.55, 1.0, 0.9)
		else:
			ink = Color(1.0, 1.0, 1.0, 0.35)
	elif i == BTN_SPRINT:
		if sprint_tired:
			ring = Color(0.9, 0.35, 0.25, 0.35 + 0.25 * sin(_pulse * 7.0))
			ink = Color(1.0, 0.6, 0.5, 0.45)
		elif sprint_on:
			fill_alpha = 0.34
			ring = Color(1.0, 0.82, 0.45, 0.95)
			ink = Color(1.0, 0.9, 0.65, 1.0)
	elif i == BTN_INTERACT:
		fill_alpha = 0.3 + 0.12 * sin(_pulse * 5.0)
		ring = Color(1.0, 0.86, 0.5, 0.9)
		ink = Color(1.0, 0.92, 0.7, 1.0)
		label = interact_label

	_ui.draw_circle(center, radius, Color(0.0, 0.0, 0.0, 0.18) if i != BTN_INTERACT else Color(0.25, 0.16, 0.05, 0.45))
	_ui.draw_circle(center, radius, Color(1.0, 1.0, 1.0, fill_alpha))
	_ui.draw_arc(center, radius, 0.0, TAU, 48, ring, 3.0)
	if i == BTN_BLIGHT and not blight_on and blight_charge < 1.0:
		_ui.draw_arc(center, radius - 5.0, -PI * 0.5, -PI * 0.5 + TAU * blight_charge, 40, Color(0.7, 0.4, 1.0, 0.85), 4.0)

	var icon_center: Vector2 = center + Vector2(0.0, -radius * 0.16)
	if i == BTN_ATTACK:
		_icon_sword(icon_center, radius, ink, 4.0)
	elif i == BTN_HEAVY:
		_icon_sword(icon_center, radius, ink, 7.0)
		_ui.draw_arc(icon_center + Vector2(0.0, radius * 0.1), radius * 0.5, deg_to_rad(200.0), deg_to_rad(340.0), 12, ink, 3.0)
	elif i == BTN_DODGE:
		_icon_roll(icon_center, radius, ink)
	elif i == BTN_LOCK:
		_icon_lock(icon_center, radius, ink)
	elif i == BTN_FLASK:
		_icon_flask(icon_center, radius, ink)
	elif i == BTN_BLIGHT:
		_icon_blight(icon_center, radius, ink)
	elif i == BTN_MENU:
		_icon_menu(center, radius, ink)
	elif i == BTN_SPRINT:
		_icon_sprint(icon_center, radius, ink)

	var font: Font = LOC.pick(ThemeDB.fallback_font)
	if font == null:
		return
	if i == BTN_FLASK:
		var count_text: String = LOC.n(flask_count)
		var cs: Vector2 = font.get_string_size(count_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 22)
		_ui.draw_string(font, center + Vector2(-cs.x * 0.5, radius * 0.18), count_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 22, ink)
	if i == BTN_MENU:
		return
	var font_size: int = LOC.fs(15 if radius >= 48.0 else 13)
	if i == BTN_INTERACT:
		font_size = LOC.fs(18)
	label = LOC.t(label)
	var text_size: Vector2 = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size)
	var text_y: float = radius * 0.66
	if i == BTN_INTERACT:
		text_y = 6.0
	var text_pos: Vector2 = center + Vector2(-text_size.x * 0.5, text_y)
	_ui.draw_string(font, text_pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, Color(ink.r, ink.g, ink.b, 0.85))


func _icon_sword(c: Vector2, r: float, ink: Color, width: float) -> void:
	var tip: Vector2 = c + Vector2(0.4, -0.42) * r
	var hilt: Vector2 = c + Vector2(-0.3, 0.3) * r
	_ui.draw_line(hilt, tip, ink, width)
	var dir: Vector2 = (tip - hilt).normalized()
	var perp: Vector2 = Vector2(-dir.y, dir.x)
	var crossbar: Vector2 = hilt + dir * (0.16 * r)
	_ui.draw_line(crossbar - perp * 0.2 * r, crossbar + perp * 0.2 * r, ink, width)


func _icon_sprint(c: Vector2, r: float, ink: Color) -> void:
	# two chevrons pointing forward
	for k in 2:
		var x: float = c.x + (float(k) - 0.75) * r * 0.34
		_ui.draw_polyline(PackedVector2Array([Vector2(x, c.y - r * 0.3), Vector2(x + r * 0.3, c.y), Vector2(x, c.y + r * 0.3)]), ink, 4.5)


func _icon_roll(c: Vector2, r: float, ink: Color) -> void:
	var rad: float = r * 0.38
	var start_angle: float = deg_to_rad(200.0)
	var end_angle: float = deg_to_rad(470.0)
	_ui.draw_arc(c, rad, start_angle, end_angle, 20, ink, 4.0)
	var normal: Vector2 = Vector2(cos(end_angle), sin(end_angle))
	var tangent: Vector2 = Vector2(-sin(end_angle), cos(end_angle))
	var p: Vector2 = c + normal * rad
	var head: PackedVector2Array = PackedVector2Array([p + tangent * (0.2 * r), p + normal * (0.14 * r), p - normal * (0.14 * r)])
	_ui.draw_colored_polygon(head, ink)


func _icon_lock(c: Vector2, r: float, ink: Color) -> void:
	var rad: float = r * 0.3
	_ui.draw_arc(c, rad, 0.0, TAU, 20, ink, 3.0)
	_ui.draw_circle(c, 3.0, ink)
	for k in 4:
		var a: float = float(k) * PI * 0.5
		var d: Vector2 = Vector2(cos(a), sin(a))
		_ui.draw_line(c + d * (rad + 2.0), c + d * (rad + 0.2 * r), ink, 3.0)


func _icon_flask(c: Vector2, r: float, ink: Color) -> void:
	# a small round bottle with a neck
	var body: Vector2 = c + Vector2(0.0, r * 0.2)
	_ui.draw_arc(body, r * 0.26, 0.0, TAU, 20, ink, 3.0)
	_ui.draw_line(body + Vector2(-r * 0.08, -r * 0.24), body + Vector2(-r * 0.08, -r * 0.42), ink, 3.0)
	_ui.draw_line(body + Vector2(r * 0.08, -r * 0.24), body + Vector2(r * 0.08, -r * 0.42), ink, 3.0)
	_ui.draw_line(body + Vector2(-r * 0.14, -r * 0.44), body + Vector2(r * 0.14, -r * 0.44), ink, 3.0)


func _icon_blight(c: Vector2, r: float, ink: Color) -> void:
	# a flame / drop shape
	var pts: PackedVector2Array = PackedVector2Array([
		c + Vector2(0.0, -r * 0.46),
		c + Vector2(r * 0.26, -r * 0.06),
		c + Vector2(r * 0.18, r * 0.24),
		c + Vector2(0.0, r * 0.34),
		c + Vector2(-r * 0.18, r * 0.24),
		c + Vector2(-r * 0.26, -r * 0.06),
	])
	_ui.draw_colored_polygon(pts, Color(ink.r, ink.g, ink.b, 0.55))
	_ui.draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[4], pts[5], pts[0]]), ink, 2.5)


func _icon_menu(c: Vector2, r: float, ink: Color) -> void:
	for k in 3:
		var y: float = c.y + (float(k) - 1.0) * r * 0.42
		_ui.draw_line(Vector2(c.x - r * 0.45, y), Vector2(c.x + r * 0.45, y), ink, 3.0)
