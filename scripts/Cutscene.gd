extends Node
## Cinematic sequencer: plays a list of camera shots with letterbox bars, subtitles, a title banner and fades.
## Boss arenas, the story and the endings call play(shots); the game goes on when the signal "finished" fires.
## It also owns the full-screen fade (fade_to) used by the title screen, fast travel and respawns, and a slowly
## circling camera for the title screen (start_orbit / stop_orbit).
##
## A shot is a Dictionary (every key is optional except "time"):
##   from, to           Vector3  camera position at the start / end of the shot (it glides between them)
##   look, look_to      Vector3  point the camera looks at (look_to = where it looks at the end)
##   time               float    seconds
##   fov, fov_to        float    field of view at the start / end
##   text, speaker      String   subtitle in the lower bar (speaker = gold name above it)
##   banner             String   big letter-spaced title ("THE HOLLOW HUNTSMAN"), banner_color = its colour
##   fade_in, fade_out  float    seconds of black at the start / end of the shot (the very first shot fades in 0.5 s)
##   dark               float    0..1 black behind the text; 1 makes the text a centred card over black
##   teleport, yaw      Vector3, float  moves Kael there when the shot begins
##   shake              float    camera shake added when the shot begins
##   event              Callable called when the shot begins (a roar, a flash, a quest flag ...)

signal finished

const UI = preload("res://scripts/Ui.gd")
const LOC = preload("res://scripts/Loc.gd")

const PH_IDLE: int = 0
const PH_PRE: int = 1
const PH_SHOT: int = 2
const PH_POST: int = 3

const UI_LAYER: int = 8
const PRE_LEN: float = 0.35
const POST_OUT: float = 0.25
const POST_IN: float = 0.4
const BAR_FRAC: float = 0.115
const BAR_SPEED: float = 2.6
const SKIP_GUARD: float = 0.7
const SKIP_ARM_TIME: float = 2.2

var _world: Node3D = null
var _camera: Camera3D = null
var _layer: CanvasLayer = null
var _ui: Control = null

var _phase: int = PH_IDLE
var _shots: Array = []
var _idx: int = 0
var _t: float = 0.0
var _pre_t: float = 0.0
var _post_t: float = 0.0
var _post_fast: bool = false
var _post_fade0: float = 0.0
var _inherit_fade: float = 0.0
var _total_t: float = 0.0
var _restored: bool = false
var _was_frozen: bool = false
var _skip_teleport: Dictionary = {}
var _skip_armed: float = 0.0
var _last_hit_ms: int = -100000

var _bars: float = 0.0
var _bars_target: float = 0.0
var _shot_fade: float = 0.0
var _user_fade: float = 0.0
var _user_fade_to: float = 0.0
var _user_fade_speed: float = 0.0
var _dark: float = 0.0
var _text: String = ""
var _speaker: String = ""
var _text_a: float = 0.0
var _banner: String = ""
var _banner_color: Color = Color(1.0, 0.85, 0.5)
var _banner_a: float = 0.0
var _drawn_something: bool = false

var _orbit: bool = false
var _orbit_c: Vector3 = Vector3.ZERO
var _orbit_r: float = 14.0
var _orbit_h: float = 5.0
var _orbit_speed: float = 0.12
var _orbit_a: float = 0.6
var _orbit_look: float = 2.4


## Creates the cutscene camera (inside the 3D world) and the overlay (a CanvasLayer on `ui_parent`).
func build(world: Node3D, ui_parent: Node) -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_world = world
	_camera = Camera3D.new()
	_camera.name = "CutsceneCamera"
	_camera.fov = 60.0
	_camera.near = 0.12
	_camera.far = 150.0
	world.add_child(_camera)
	_layer = CanvasLayer.new()
	_layer.layer = UI_LAYER
	ui_parent.add_child(_layer)
	_ui = Control.new()
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(_ui)
	_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ui.draw.connect(_on_ui_draw)
	Game.cutscene = self


# ---------------------------------------------------------------- public API

func is_playing() -> bool:
	return _phase != PH_IDLE


## True while a sequence still owns the camera (the closing fade-in after "finished" does not count,
## so a handler of "finished" may start the next sequence).
func _is_running() -> bool:
	if _phase == PH_PRE or _phase == PH_SHOT:
		return true
	return _phase == PH_POST and not _restored


## Black overlay strength right now (0 = clear, 1 = black).
func fade_alpha() -> float:
	return maxf(_user_fade, _shot_fade)


func is_fading() -> bool:
	return absf(_user_fade - _user_fade_to) > 0.001


## Fades the whole screen to black (target 1) or back to clear (target 0).
func fade_to(target: float, seconds: float) -> void:
	_user_fade_to = clampf(target, 0.0, 1.0)
	if seconds <= 0.0:
		_user_fade = _user_fade_to
		_user_fade_speed = 0.0
	else:
		_user_fade_speed = absf(_user_fade_to - _user_fade) / seconds
	_request_redraw()


## Starts a sequence. Kael is frozen and the camera belongs to the cutscene until "finished" is emitted.
func play(shots: Array) -> void:
	if _camera == null or _ui == null or shots.is_empty() or _is_running():
		if _is_running():
			push_warning("Cutscene: already playing, the new request was ignored")
		call_deferred("_emit_finished")
		return
	_shots = shots
	_idx = 0
	_t = 0.0
	_pre_t = 0.0
	_total_t = 0.0
	_restored = false
	_skip_armed = 0.0
	_skip_teleport = {}
	_text = ""
	_speaker = ""
	_banner = ""
	_text_a = 0.0
	_banner_a = 0.0
	_dark = 0.0
	# a screen that is already black stays black into the first shot
	_inherit_fade = maxf(_user_fade, _shot_fade)
	_user_fade = 0.0
	_user_fade_to = 0.0
	_shot_fade = _inherit_fade
	Game.cutscene_active = true
	MobileInput.set_enabled(false)
	var p = Game.player
	_was_frozen = false
	if p != null and is_instance_valid(p):
		_was_frozen = bool(p.get("frozen"))
		p.call("set_frozen", true)
		p.call("set_cinematic", true)
	_bars_target = 1.0
	_phase = PH_PRE


## Ends the sequence early (teleports of the unseen shots still happen).
func skip() -> void:
	if _phase == PH_IDLE or _phase == PH_POST:
		return
	var first: int = _idx + 1 if _phase == PH_SHOT else 0
	_skip_teleport = {}
	for i in range(first, _shots.size()):
		var s: Dictionary = _shots[i]
		if s.has("teleport"):
			_skip_teleport = s
	_post_fade0 = _shot_fade
	_start_post(true)


## A slowly circling camera (title screen). Kael should be frozen while it runs.
func start_orbit(center: Vector3, radius: float, height: float, speed: float, look_height: float = 2.4) -> void:
	if _camera == null:
		return
	_orbit = true
	_orbit_c = center
	_orbit_r = radius
	_orbit_h = height
	_orbit_speed = speed
	_orbit_look = look_height
	_tick_orbit(0.0)
	_camera.make_current()


## Stops the title camera and gives the view back to Kael.
func stop_orbit() -> void:
	_orbit = false
	if _phase != PH_IDLE:
		return
	var p = Game.player
	if p != null and is_instance_valid(p):
		p.call("restore_camera")


# ---------------------------------------------------------------- input (skip)

func _input(event: InputEvent) -> void:
	if _phase != PH_PRE and _phase != PH_SHOT:
		return
	if _total_t < SKIP_GUARD:
		return
	var hit: bool = false
	if event is InputEventScreenTouch:
		hit = (event as InputEventScreenTouch).pressed
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		hit = mb.pressed and mb.device != -1  # Android's mouse copy of a touch (device -1) is not a second tap
	elif event is InputEventKey:
		var k: InputEventKey = event as InputEventKey
		hit = k.pressed and not k.echo
	if not hit:
		return
	var now: int = Time.get_ticks_msec()
	if now - _last_hit_ms < 100:
		return  # the same tap reported twice (touch + mouse copy arrive within one frame)
	_last_hit_ms = now
	get_viewport().set_input_as_handled()
	if _skip_armed > 0.0:
		skip()
	else:
		_skip_armed = SKIP_ARM_TIME


# ---------------------------------------------------------------- timeline

func _process(delta: float) -> void:
	if _ui == null:
		return
	var dt: float = minf(delta, 0.1)
	if absf(_user_fade - _user_fade_to) > 0.0001:
		_user_fade = move_toward(_user_fade, _user_fade_to, _user_fade_speed * dt)
		if _user_fade_speed <= 0.0:
			_user_fade = _user_fade_to
	_bars = move_toward(_bars, _bars_target, BAR_SPEED * dt)
	_skip_armed = maxf(0.0, _skip_armed - dt)
	match _phase:
		PH_PRE:
			_tick_pre(dt)
		PH_SHOT:
			_tick_shot(dt)
		PH_POST:
			_tick_post(dt)
	if _orbit and _phase != PH_SHOT and _phase != PH_POST:
		_tick_orbit(dt)
	var busy: bool = _phase != PH_IDLE or _bars > 0.001 or fade_alpha() > 0.001 or _drawn_something
	if busy:
		_ui.queue_redraw()
		_drawn_something = _phase != PH_IDLE or _bars > 0.001 or fade_alpha() > 0.001


func _tick_pre(dt: float) -> void:
	_total_t += dt
	_pre_t += dt
	_shot_fade = maxf(_inherit_fade, clampf(_pre_t / PRE_LEN, 0.0, 1.0))
	if _pre_t >= PRE_LEN:
		_begin_shot(0)


func _tick_shot(dt: float) -> void:
	_total_t += dt
	_t += dt
	var s: Dictionary = _shots[_idx]
	var dur: float = maxf(float(s.get("time", 3.0)), 0.2)
	_apply_camera(clampf(_t / dur, 0.0, 1.0))
	var fi: float = float(s.get("fade_in", 0.5 if _idx == 0 else 0.0))
	var fo: float = float(s.get("fade_out", 0.0))
	var f: float = 0.0
	if fi > 0.0:
		f = maxf(f, 1.0 - clampf(_t / fi, 0.0, 1.0))
	if fo > 0.0:
		f = maxf(f, clampf((_t - (dur - fo)) / fo, 0.0, 1.0))
	_shot_fade = f
	_dark = float(s.get("dark", 0.0))
	_text_a = clampf(_t / 0.4, 0.0, 1.0) * clampf((dur - _t) / 0.35, 0.0, 1.0)
	_banner_a = clampf((_t - 0.25) / 0.7, 0.0, 1.0) * clampf((dur - _t) / 0.5, 0.0, 1.0)
	if _t >= dur:
		if _idx + 1 < _shots.size():
			_begin_shot(_idx + 1)
		else:
			_post_fade0 = _shot_fade
			_start_post(false)


func _tick_post(dt: float) -> void:
	_post_t += dt
	_text_a = maxf(0.0, _text_a - dt * 4.0)
	_banner_a = maxf(0.0, _banner_a - dt * 4.0)
	var out_len: float = POST_OUT * (0.5 if _post_fast else 1.0)
	if _post_t < out_len:
		_shot_fade = lerpf(_post_fade0, 1.0, clampf(_post_t / out_len, 0.0, 1.0))
		return
	if not _restored:
		_restore()
	_shot_fade = 1.0 - clampf((_post_t - out_len) / POST_IN, 0.0, 1.0)
	if _post_t >= out_len + POST_IN:
		_shot_fade = 0.0
		_phase = PH_IDLE


func _start_post(fast: bool) -> void:
	_phase = PH_POST
	_post_t = 0.0
	_post_fast = fast


func _begin_shot(i: int) -> void:
	_idx = i
	_t = 0.0
	_phase = PH_SHOT
	_orbit = false
	var s: Dictionary = _shots[i]
	if s.has("teleport"):
		var p = Game.player
		if p != null and is_instance_valid(p):
			p.call("teleport_to", s["teleport"], float(s.get("yaw", 0.0)))
	# the teleport hands the view back to Kael's own camera: take it again
	_camera.make_current()
	var sh: float = float(s.get("shake", 0.0))
	if sh > 0.0:
		Fx.add_shake(sh)
	var ev = s.get("event", null)
	if typeof(ev) == TYPE_CALLABLE:
		var cb: Callable = ev
		if cb.is_valid():
			cb.call()
	_text = str(s.get("text", ""))
	_speaker = str(s.get("speaker", ""))
	_banner = str(s.get("banner", ""))
	if s.has("banner_color"):
		_banner_color = s["banner_color"]
	else:
		_banner_color = Color(1.0, 0.85, 0.5)
	_text_a = 0.0
	_banner_a = 0.0
	_apply_camera(0.0)


func _restore() -> void:
	_restored = true
	_bars_target = 0.0
	_dark = 0.0
	_text = ""
	_banner = ""
	Game.cutscene_active = false
	var p = Game.player
	if p != null and is_instance_valid(p):
		if not _skip_teleport.is_empty():
			p.call("teleport_to", _skip_teleport["teleport"], float(_skip_teleport.get("yaw", 0.0)))
		p.call("set_cinematic", false)
		p.call("set_frozen", _was_frozen)
	elif _camera != null:
		_camera.clear_current()
	if not Game.ui_open:
		MobileInput.set_enabled(true)
	_skip_teleport = {}
	finished.emit()


func _emit_finished() -> void:
	finished.emit()


# ---------------------------------------------------------------- camera

func _apply_camera(u: float) -> void:
	var s: Dictionary = _shots[_idx]
	var e: float = u * u * (3.0 - 2.0 * u)
	e = lerpf(u, e, 0.65)
	var p0: Vector3 = s.get("from", _camera.global_position)
	var p1: Vector3 = s.get("to", p0)
	var pos: Vector3 = p0.lerp(p1, e)
	var l0: Vector3 = s.get("look", pos + Vector3(0.0, 0.0, -5.0))
	var l1: Vector3 = s.get("look_to", l0)
	var look: Vector3 = l0.lerp(l1, e)
	# a little hand-held drift keeps long shots alive
	pos += Vector3(sin(_t * 0.9) * 0.04, sin(_t * 0.63 + 1.3) * 0.03, cos(_t * 0.7) * 0.04)
	pos += Fx.shake_offset()
	var gy: float = Game.ground_height(pos.x, pos.z)
	pos.y = maxf(pos.y, gy + 0.55)
	_point_camera(pos, look)
	var f0: float = float(s.get("fov", 60.0))
	var f1: float = float(s.get("fov_to", f0))
	_camera.fov = lerpf(f0, f1, e)


func _point_camera(pos: Vector3, look: Vector3) -> void:
	var dir: Vector3 = look - pos
	if dir.length() < 0.02:
		_camera.global_position = pos
		return
	dir = dir.normalized()
	var up: Vector3 = Vector3.UP
	if absf(dir.y) > 0.98:
		up = Vector3.FORWARD
	_camera.global_transform = Transform3D(Basis.looking_at(dir, up), pos)


func _tick_orbit(dt: float) -> void:
	_orbit_a += _orbit_speed * dt
	var pos: Vector3 = _orbit_c + Vector3(cos(_orbit_a) * _orbit_r, _orbit_h, sin(_orbit_a) * _orbit_r)
	var gy: float = Game.ground_height(pos.x, pos.z)
	pos.y = maxf(pos.y, gy + 1.8)
	_camera.fov = 52.0
	_point_camera(pos, _orbit_c + Vector3(0.0, _orbit_look, 0.0))


# ---------------------------------------------------------------- overlay

func _request_redraw() -> void:
	_drawn_something = true
	if _ui != null:
		_ui.queue_redraw()


func _on_ui_draw() -> void:
	var sz: Vector2 = _ui.size
	var font: Font = ThemeDB.fallback_font
	var fade: float = fade_alpha()
	if _dark > 0.001:
		_ui.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.0, 0.0, 0.0, _dark))
	var bar_e: float = _bars * _bars * (3.0 - 2.0 * _bars)
	var bar_h: float = sz.y * BAR_FRAC * bar_e
	if bar_h > 0.5:
		_ui.draw_rect(Rect2(0.0, 0.0, sz.x, bar_h), Color.BLACK)
		_ui.draw_rect(Rect2(0.0, sz.y - bar_h, sz.x, bar_h), Color.BLACK)
	if font != null:
		_draw_banner(font, sz)
		_draw_subtitle(font, sz, bar_h)
		_draw_skip_hint(font, sz, bar_h)
	if fade > 0.001:
		_ui.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.0, 0.0, 0.0, fade))


func _draw_banner(font: Font, sz: Vector2) -> void:
	if _banner == "" or _banner_a <= 0.01:
		return
	var fs: int = clampi(int(sz.y * 0.085), 28, 96)
	var spacing: float = float(fs) * 0.22
	var y: float = sz.y * 0.5 + float(fs) * 0.35 if _dark >= 0.99 else sz.y * 0.72
	var col: Color = Color(_banner_color.r, _banner_color.g, _banner_color.b, _banner_a)
	UI.spaced(_ui, font, _banner, Vector2(sz.x * 0.5, y), fs, col, spacing)
	var w: float = UI.spaced_width(font, _banner, fs, spacing)
	var ly: float = y + float(fs) * 0.3
	_ui.draw_line(Vector2(sz.x * 0.5 - w * 0.35, ly), Vector2(sz.x * 0.5 + w * 0.35, ly), Color(col.r, col.g, col.b, col.a * 0.55), 2.0)


func _draw_subtitle(font: Font, sz: Vector2, bar_h: float) -> void:
	if _text == "" or _text_a <= 0.01:
		return
	var card: bool = _dark >= 0.99
	var fs: int = clampi(int(sz.y * 0.042), 16, 40)
	if card:
		fs = clampi(int(sz.y * 0.05), 18, 48)
	var lines: Array = UI.wrap(font, _text, fs, sz.x * 0.8)
	var lh: float = float(fs) * 1.3
	var total_h: float = lh * float(lines.size())
	var y0: float = 0.0
	if card:
		y0 = sz.y * 0.5 - total_h * 0.5 + float(fs)
		if _banner != "":
			y0 += sz.y * 0.16
	else:
		y0 = sz.y - bar_h * 0.5 - total_h * 0.5 + float(fs) * 0.9
	if _speaker != "":
		var sp: Color = Color(UI.GOLD.r, UI.GOLD.g, UI.GOLD.b, _text_a)
		UI.centered(_ui, font, LOC.up(_speaker), sz.x * 0.5, y0 - lh * 0.9, int(float(fs) * 0.72), sp)
	var ink: Color = Color(UI.INK.r, UI.INK.g, UI.INK.b, _text_a)
	for i in lines.size():
		UI.centered(_ui, font, str(lines[i]), sz.x * 0.5, y0 + lh * float(i), fs, ink)


func _draw_skip_hint(font: Font, sz: Vector2, bar_h: float) -> void:
	if _phase != PH_SHOT or _total_t < SKIP_GUARD or bar_h < 8.0:
		return
	var fs: int = clampi(int(sz.y * 0.024), 12, 22)
	var text: String = "TAP AGAIN TO SKIP" if _skip_armed > 0.0 else "TAP TWICE TO SKIP"
	var a: float = 0.85 if _skip_armed > 0.0 else 0.38
	UI.right(_ui, font, text, sz.x - 22.0, bar_h * 0.5 + float(fs) * 0.35, fs, Color(1.0, 1.0, 1.0, a))
