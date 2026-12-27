extends Control
## HUD drawn entirely in code (no textures): health / stamina / Corruption bars, flasks, level, Ash counter, compass with
## the objective, boss bar, toasts, banners, tutorial hints, region titles, floating enemy bars, lock-on marker and the
## death screen. Main puts it on a CanvasLayer and calls bind() once. It hides itself while a menu or a cutscene is open.

signal respawn_requested

const UI = preload("res://scripts/Ui.gd")
const DATA = preload("res://scripts/Data.gd")
const LOC = preload("res://scripts/Loc.gd")

const TOAST_LIFE: float = 3.6
const MAX_TOASTS: int = 4
const BANNER_LIFE: float = 3.2
const REGION_LIFE: float = 4.6

var _player = null
var _dn = null
var _hp_ratio: float = 1.0
var _hp_trail: float = 1.0
var _hp_hold: float = 0.0
var _stam_ratio: float = 1.0
var _flash: float = 0.0
var _clock: float = 0.0
var _vignette: TextureRect = null

var _toasts: Array = []
var _banner: String = ""
var _banner_color: Color = Color(0.9, 0.78, 0.4)
var _banner_t: float = 0.0
var _hint: String = ""
var _hint_a: float = 0.0
var _ash_prev: int = 0
var _ash_gain: int = 0
var _ash_gain_t: float = 0.0
var _region: String = "?"
var _region_t: float = 0.0
var _region_poll: float = 0.0
var _obj_text: String = ""
var _obj_has_pos: bool = false
var _obj_pos: Vector3 = Vector3.ZERO
var _obj_poll: float = 0.0
var _boss_ref = null
var _boss_trail: float = 1.0
var _death_t: float = -1.0
var _respawn_sent: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_vignette()


## `dn` is the DayNight node (for the clock), may be null.
func bind(p, dn = null) -> void:
	_player = p
	_dn = dn
	p.health_changed.connect(_on_health_changed)
	p.hurt.connect(_on_hurt)
	p.died.connect(_on_died)
	Game.toast_requested.connect(_on_toast)
	Game.banner_requested.connect(show_message)
	Game.hint_requested.connect(_on_hint)
	Game.ash_changed.connect(_on_ash_changed)
	_hp_ratio = clampf(float(p.health) / maxf(float(p.max_health), 1.0), 0.0, 1.0)
	_hp_trail = _hp_ratio
	_ash_prev = Game.ash
	_region = "?"
	_obj_poll = 0.0
	_region_poll = 0.0


## Big letter-spaced text in the upper screen ("ENEMY FELLED", "LANTERN LIT" ...).
func show_message(text: String, color: Color) -> void:
	_banner = text
	_banner_color = color
	_banner_t = BANNER_LIFE


func is_death_shown() -> bool:
	return _death_t >= 1.5


## Called by Main once Kael is back on his feet.
func reset_death() -> void:
	_death_t = -1.0
	_respawn_sent = false
	_hp_trail = _hp_ratio


## Forgets the temporary texts (new game / loading a save).
func clear_texts() -> void:
	_toasts.clear()
	_banner_t = 0.0
	_hint = ""
	_hint_a = 0.0
	_region = "?"
	_region_t = 0.0
	_ash_prev = Game.ash
	_ash_gain = 0
	_ash_gain_t = 0.0


func _build_vignette() -> void:
	var grad: Gradient = Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	grad.colors = PackedColorArray([Color(1.0, 1.0, 1.0, 0.0), Color(1.0, 1.0, 1.0, 0.0), Color(1.0, 1.0, 1.0, 1.0)])
	var tex: GradientTexture2D = GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 128
	tex.height = 128
	_vignette = TextureRect.new()
	_vignette.texture = tex
	_vignette.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_vignette.stretch_mode = TextureRect.STRETCH_SCALE
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette.modulate = Color(0.0, 0.0, 0.0, 0.5)
	_vignette.show_behind_parent = true
	add_child(_vignette)
	_vignette.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


# ---------------------------------------------------------------- events

func _on_health_changed(current: float, maximum: float) -> void:
	var ratio: float = clampf(current / maxf(maximum, 1.0), 0.0, 1.0)
	if ratio < _hp_ratio:
		_hp_hold = 0.55
	_hp_ratio = ratio


func _on_hurt(amount: float) -> void:
	_flash = clampf(_flash + 0.55 + amount * 0.01, 0.0, 1.0)


func _on_died() -> void:
	_death_t = 0.0
	_respawn_sent = false


func _on_toast(text: String, color: Color) -> void:
	_toasts.push_front({"text": text, "color": color, "t": 0.0})
	while _toasts.size() > MAX_TOASTS:
		_toasts.pop_back()


func _on_hint(text: String) -> void:
	_hint = text


func _on_ash_changed() -> void:
	var diff: int = Game.ash - _ash_prev
	_ash_prev = Game.ash
	if diff > 0:
		if _ash_gain_t > 0.0:
			_ash_gain += diff
		else:
			_ash_gain = diff
		_ash_gain_t = 2.4


func _input(event: InputEvent) -> void:
	if _death_t < 2.2 or _respawn_sent:
		return
	var pressed: bool = false
	if event is InputEventScreenTouch:
		pressed = (event as InputEventScreenTouch).pressed
	elif event is InputEventKey:
		pressed = (event as InputEventKey).pressed
	if pressed:
		_respawn_sent = true
		respawn_requested.emit()


# ---------------------------------------------------------------- update

func _process(delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	_clock += delta
	_hp_ratio = clampf(float(_player.health) / maxf(float(_player.max_health), 1.0), 0.0, 1.0)
	_stam_ratio = clampf(float(_player.stamina) / maxf(float(_player.max_stamina), 1.0), 0.0, 1.0)
	if _hp_hold > 0.0:
		_hp_hold -= delta
	elif _hp_trail > _hp_ratio:
		_hp_trail = maxf(_hp_ratio, _hp_trail - delta * 0.3)
	if _hp_trail < _hp_ratio:
		_hp_trail = _hp_ratio
	_flash = maxf(0.0, _flash - delta * 1.8)
	_banner_t = maxf(0.0, _banner_t - delta)
	_region_t = maxf(0.0, _region_t - delta)
	_ash_gain_t = maxf(0.0, _ash_gain_t - delta)
	_hint_a = move_toward(_hint_a, 1.0 if _hint != "" else 0.0, delta * 2.5)
	for i in range(_toasts.size() - 1, -1, -1):
		var t: Dictionary = _toasts[i]
		t["t"] = float(t["t"]) + delta
		if float(t["t"]) >= TOAST_LIFE:
			_toasts.remove_at(i)
	if _death_t >= 0.0:
		_death_t += delta
	_poll_region(delta)
	_poll_objective(delta)
	if _vignette != null:
		var f: float = clampf(_flash, 0.0, 1.0)
		if _hp_ratio < 0.3 and _death_t < 0.0:
			f = maxf(f, (0.5 + 0.5 * sin(_clock * 4.0)) * (0.3 - _hp_ratio) / 0.3 * 0.4)
		_vignette.modulate = Color(0.55 * f, 0.0, 0.0, 0.5 + 0.45 * f)
		_vignette.visible = not Game.ui_open and not Game.cutscene_active
	queue_redraw()


func _poll_region(delta: float) -> void:
	_region_poll -= delta
	if _region_poll > 0.0:
		return
	_region_poll = 0.5
	var world = Game.world
	if world == null or not is_instance_valid(world):
		return
	var pos: Vector3 = _player.global_position
	var name_now: String = str(world.call("region_name_at", pos.x, pos.z))
	if name_now != _region:
		_region = name_now
		if name_now != "":
			_region_t = REGION_LIFE


func _poll_objective(delta: float) -> void:
	_obj_poll -= delta
	if _obj_poll > 0.0:
		return
	_obj_poll = 0.5
	var story = Game.story
	if story == null or not is_instance_valid(story):
		_obj_text = ""
		_obj_has_pos = false
		return
	var o: Dictionary = story.call("objective")
	_obj_text = str(o.get("text", ""))
	_obj_has_pos = bool(o.get("has_pos", false))
	if _obj_has_pos:
		_obj_pos = o["pos"]


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var font: Font = ThemeDB.fallback_font
	if font == null:
		return
	if not Game.ui_open and not Game.cutscene_active:
		_draw_bars(font)
		_draw_enemy_bars(font)
		_draw_lock_marker()
		_draw_top_right(font)
		_draw_toasts(font)
		_draw_compass(font)
		_draw_boss_bar(font)
		_draw_prompt(font)
		_draw_region(font)
		_draw_banner(font)
		_draw_hint(font)
	_draw_death(font)


func _draw_bars(font: Font) -> void:
	var w: float = clampf(float(_player.max_health) * 2.8, 240.0, 560.0)
	var x: float = 28.0
	var y: float = 22.0
	var surging: bool = bool(_player.call("surge_active"))
	UI.bar(self, Rect2(x, y, w, 16.0), _hp_ratio, Color(0.72, 0.09, 0.12), _hp_trail)
	draw_rect(Rect2(x, y, w * _hp_ratio, 5.0), Color(0.95, 0.35, 0.35, 0.45))
	if surging:
		var pulse: float = 0.6 + 0.4 * sin(_clock * 8.0)
		draw_rect(Rect2(x - 3.0, y - 3.0, w + 6.0, 22.0), Color(0.75, 0.35, 1.0, 0.8 * pulse), false, 2.0)
	var sw: float = w * 0.78
	var sy: float = y + 26.0
	var stam_color: Color = Color(0.3, 0.75, 0.38)
	if float(_player.stamina) <= 0.5:
		stam_color = Color(0.75, 0.3, 0.2)
	var spent: bool = bool(_player.call("is_exhausted"))
	if spent:
		stam_color = Color(0.85, 0.45, 0.22)
	UI.bar(self, Rect2(x, sy, sw, 10.0), _stam_ratio, stam_color)
	if spent:
		# out of breath: the bar pulses until Kael can run again
		draw_rect(Rect2(x - 2.0, sy - 2.0, sw + 4.0, 14.0), Color(1.0, 0.45, 0.25, 0.45 + 0.35 * sin(_clock * 9.0)), false, 2.0)
	# Corruption: a thin purple bar with ticks at the tier borders
	var cy: float = sy + 20.0
	var cw: float = w * 0.6
	var cr: float = clampf(Game.corruption / 100.0, 0.0, 1.0)
	UI.bar(self, Rect2(x, cy, cw, 6.0), cr, Color(0.62, 0.28, 0.9))
	for k in 3:
		var tx: float = x + cw * (0.25 * float(k + 1))
		draw_line(Vector2(tx, cy - 1.0), Vector2(tx, cy + 7.0), Color(0.0, 0.0, 0.0, 0.8), 1.5)
	if Game.corruption >= 1.0:
		UI.shadow(self, font, Vector2(x + cw + 10.0, cy + 7.0), "BLIGHT %d" % int(Game.corruption), 12, Color(0.78, 0.55, 1.0, 0.85))
	# flasks
	var fy: float = cy + 16.0
	for i in Game.flasks_max:
		_draw_flask(Vector2(x + 9.0 + float(i) * 22.0, fy), i < Game.flasks)
	# level
	var lv_text: String = "LV %d" % Game.level
	UI.shadow(self, font, Vector2(x + w + 12.0, y + 14.0), lv_text, 17, UI.INK)
	if Game.ash >= Game.level_cost():
		var a: float = 0.55 + 0.45 * sin(_clock * 4.0)
		var ax: float = x + w + 12.0 + UI.text_width(font, lv_text, 17) + 10.0
		draw_colored_polygon(PackedVector2Array([Vector2(ax, y + 13.0), Vector2(ax + 6.0, y + 3.0), Vector2(ax + 12.0, y + 13.0)]), Color(UI.GOLD.r, UI.GOLD.g, UI.GOLD.b, a))
	# objective
	if _obj_text != "":
		var oy: float = fy + 38.0
		draw_colored_polygon(PackedVector2Array([Vector2(x + 5.0, oy - 5.0), Vector2(x + 11.0, oy - 11.0), Vector2(x + 17.0, oy - 5.0), Vector2(x + 11.0, oy + 1.0)]), UI.GOLD)
		UI.shadow(self, font, Vector2(x + 26.0, oy), _obj_text, 16, Color(0.95, 0.9, 0.78, 0.92))


func _draw_flask(c: Vector2, full: bool) -> void:
	var neck: PackedVector2Array = PackedVector2Array([c + Vector2(-3.0, -11.0), c + Vector2(3.0, -11.0), c + Vector2(3.0, -5.0), c + Vector2(-3.0, -5.0)])
	var body: PackedVector2Array = PackedVector2Array([c + Vector2(-3.0, -5.0), c + Vector2(3.0, -5.0), c + Vector2(8.0, 3.0), c + Vector2(8.0, 9.0), c + Vector2(-8.0, 9.0), c + Vector2(-8.0, 3.0)])
	draw_colored_polygon(body, Color(0.0, 0.0, 0.0, 0.65))
	draw_colored_polygon(neck, Color(0.0, 0.0, 0.0, 0.65))
	if full:
		var liquid: PackedVector2Array = PackedVector2Array([c + Vector2(-6.5, 1.0), c + Vector2(6.5, 1.0), c + Vector2(7.0, 7.5), c + Vector2(-7.0, 7.5)])
		draw_colored_polygon(liquid, Color(0.95, 0.62, 0.18))
	draw_polyline(PackedVector2Array([c + Vector2(-3.0, -11.0), c + Vector2(-3.0, -5.0), c + Vector2(-8.0, 3.0), c + Vector2(-8.0, 9.0), c + Vector2(8.0, 9.0), c + Vector2(8.0, 3.0), c + Vector2(3.0, -5.0), c + Vector2(3.0, -11.0)]), Color(0.86, 0.72, 0.38, 0.9) if full else Color(0.5, 0.45, 0.35, 0.7), 1.5)


func _draw_top_right(font: Font) -> void:
	var rx: float = size.x - 22.0
	# Ash
	var ash_text: String = UI.thousands(Game.ash)
	var fs: int = 26
	UI.right(self, font, ash_text, rx, 36.0, fs, Color(0.97, 0.88, 0.6))
	var iw: float = UI.text_width(font, ash_text, fs)
	var ic: Vector2 = Vector2(rx - iw - 16.0, 27.0)
	draw_circle(ic, 7.0, Color(0.0, 0.0, 0.0, 0.6))
	draw_circle(ic, 5.0, Color(0.95, 0.7, 0.25))
	draw_circle(ic + Vector2(-1.0, -1.5), 2.0, Color(1.0, 0.95, 0.75))
	var y: float = 56.0
	if _ash_gain_t > 0.0:
		var a: float = clampf(_ash_gain_t / 0.8, 0.0, 1.0)
		UI.right(self, font, "+" + UI.thousands(_ash_gain), rx, y, 17, Color(0.7, 0.95, 0.55, a))
	y += 22.0
	if Game.lost_ash > 0:
		UI.right(self, font, "LOST: " + UI.thousands(Game.lost_ash), rx, y, 14, Color(0.9, 0.45, 0.4, 0.8))
		y += 18.0
	if _dn != null and is_instance_valid(_dn):
		var clock_text: String = "%s  %s" % [LOC.t(str(_dn.call("phase_name"))), str(_dn.call("clock_text"))]
		UI.right(self, font, clock_text, rx, y, 14, Color(1.0, 1.0, 1.0, 0.55))
		y += 18.0
	if bool(Game.settings.get("fps", true)):
		var text: String = "%d FPS  %dp" % [int(Quality.fps()), Quality.render_height()]
		UI.right(self, font, text, rx, y, 13, Color(1.0, 1.0, 1.0, 0.38))


func _draw_toasts(font: Font) -> void:
	var rx: float = size.x - 22.0
	var y: float = 150.0
	for i in _toasts.size():
		var t: Dictionary = _toasts[i]
		var age: float = float(t["t"])
		var a: float = clampf((TOAST_LIFE - age) / 0.7, 0.0, 1.0) * clampf(age / 0.15, 0.0, 1.0)
		var slide: float = (1.0 - clampf(age / 0.25, 0.0, 1.0)) * 36.0
		var c: Color = t["color"]
		UI.right(self, font, str(t["text"]), rx + slide, y, 16, Color(c.r, c.g, c.b, a))
		y += 22.0


func _bearing(a: Vector3, b: Vector3) -> float:
	return atan2(b.x - a.x, -(b.z - a.z))


func _draw_compass(font: Font) -> void:
	var cam: Camera3D = _player.get_camera()
	if cam == null:
		return
	var f: Vector3 = -cam.global_transform.basis.z
	var heading: float = atan2(f.x, -f.z)
	var w: float = minf(size.x * 0.2, 330.0)
	var cx: float = size.x * 0.5
	var y: float = 24.0
	var span: float = PI * 0.5
	draw_line(Vector2(cx - w, y + 14.0), Vector2(cx + w, y + 14.0), Color(1.0, 1.0, 1.0, 0.22), 1.5)
	for deg in range(0, 360, 15):
		var rel: float = wrapf(deg_to_rad(float(deg)) - heading, -PI, PI)
		if absf(rel) > span:
			continue
		var x: float = cx + rel / span * w
		var a: float = 1.0 - pow(absf(rel) / span, 2.0)
		if deg % 90 == 0:
			var letter: String = "N"
			if deg == 90:
				letter = "E"
			elif deg == 180:
				letter = "S"
			elif deg == 270:
				letter = "W"
			var lw: float = UI.text_width(font, letter, 18)
			var col: Color = Color(1.0, 0.85, 0.5, a) if deg == 0 else Color(1.0, 1.0, 1.0, a * 0.85)
			UI.shadow(self, font, Vector2(x - lw * 0.5, y + 10.0), letter, 18, col)
		else:
			draw_line(Vector2(x, y + 10.0), Vector2(x, y + 18.0), Color(1.0, 1.0, 1.0, a * 0.4), 1.5)
	draw_colored_polygon(PackedVector2Array([Vector2(cx - 5.0, y + 30.0), Vector2(cx + 5.0, y + 30.0), Vector2(cx, y + 22.0)]), Color(UI.GOLD.r, UI.GOLD.g, UI.GOLD.b, 0.9))
	var pp: Vector3 = _player.global_position
	for l in DATA.LANTERNS:
		var ld: Dictionary = l
		if not bool(Game.discovered.get(str(ld["id"]), false)):
			continue
		var lp: Vector2 = ld["pos"]
		var target: Vector3 = Vector3(lp.x, 0.0, lp.y)
		if pp.distance_to(target) > 420.0:
			continue
		var rel2: float = wrapf(_bearing(pp, target) - heading, -PI, PI)
		if absf(rel2) > span:
			continue
		var lx: float = cx + rel2 / span * w
		draw_colored_polygon(PackedVector2Array([Vector2(lx, y + 4.0), Vector2(lx + 4.0, y + 9.0), Vector2(lx, y + 14.0), Vector2(lx - 4.0, y + 9.0)]), Color(1.0, 0.8, 0.4, 0.85))
	if _obj_has_pos:
		var rel3: float = wrapf(_bearing(pp, _obj_pos) - heading, -PI, PI)
		var edge: bool = absf(rel3) > span
		var ox: float = cx + clampf(rel3 / span, -1.0, 1.0) * w
		var oc: Color = Color(1.0, 0.45, 0.2, 0.95)
		var s: float = 7.0
		draw_colored_polygon(PackedVector2Array([Vector2(ox, y + 2.0), Vector2(ox + s, y + 2.0 + s), Vector2(ox, y + 2.0 + 2.0 * s), Vector2(ox - s, y + 2.0 + s)]), oc)
		if edge:
			var dir: float = 1.0 if rel3 > 0.0 else -1.0
			draw_colored_polygon(PackedVector2Array([Vector2(ox + dir * 14.0, y + 9.0), Vector2(ox + dir * 6.0, y + 3.0), Vector2(ox + dir * 6.0, y + 15.0)]), oc)
		var dist: int = int(Vector2(pp.x - _obj_pos.x, pp.z - _obj_pos.z).length())
		UI.centered(self, font, "%d m" % dist, ox, y + 44.0, 13, Color(1.0, 0.8, 0.6, 0.9))


func _draw_boss_bar(font: Font) -> void:
	var boss = Game.boss
	if boss == null or not is_instance_valid(boss) or not bool(boss.call("is_alive")) or bool(boss.get("passive")):
		_boss_ref = null
		return
	var ratio: float = clampf(float(boss.get("health")) / maxf(float(boss.get("max_health")), 1.0), 0.0, 1.0)
	if boss != _boss_ref:
		_boss_ref = boss
		_boss_trail = ratio
	elif _boss_trail > ratio:
		_boss_trail = maxf(ratio, _boss_trail - get_process_delta_time() * 0.25)
	else:
		_boss_trail = ratio
	var w: float = minf(size.x * 0.46, 620.0)
	var x: float = size.x * 0.5 - w * 0.5
	var y: float = size.y - 64.0
	UI.centered(self, font, LOC.up(str(boss.get("display_name"))), size.x * 0.5, y - 10.0, 19, Color(0.95, 0.9, 0.8))
	UI.bar(self, Rect2(x, y, w, 14.0), ratio, Color(0.72, 0.09, 0.12), _boss_trail)
	draw_rect(Rect2(x, y, w * ratio, 4.0), Color(0.95, 0.35, 0.35, 0.4))
	draw_rect(Rect2(x - 3.0, y - 3.0, w + 6.0, 20.0), Color(UI.GOLD_DIM.r, UI.GOLD_DIM.g, UI.GOLD_DIM.b, 0.8), false, 1.5)


func _draw_prompt(font: Font) -> void:
	var t = _player.interact_target
	if t == null or not is_instance_valid(t) or bool(_player.get("frozen")):
		return
	var label: String = str(t.call("prompt_text"))
	if label == "":
		return
	var pulse: float = 0.75 + 0.25 * sin(_clock * 5.0)
	var tw: float = UI.text_width(font, label, 22)
	var rect: Rect2 = Rect2(size.x * 0.5 - tw * 0.5 - 22.0, size.y * 0.62 - 20.0, tw + 44.0, 34.0)
	draw_rect(rect, Color(0.0, 0.0, 0.0, 0.5))
	draw_rect(rect, Color(UI.GOLD.r, UI.GOLD.g, UI.GOLD.b, 0.7 * pulse), false, 1.5)
	UI.centered(self, font, label, size.x * 0.5, rect.position.y + 24.0, 22, Color(1.0, 0.92, 0.7, pulse))


func _draw_region(font: Font) -> void:
	if _region_t <= 0.0 or _region == "" or _region == "?":
		return
	var a: float = clampf((REGION_LIFE - _region_t) / 0.9, 0.0, 1.0) * clampf(_region_t / 1.2, 0.0, 1.0)
	var c: Vector2 = Vector2(size.x * 0.5, size.y * 0.37)
	UI.spaced(self, font, LOC.up(_region), c, 32, Color(0.95, 0.9, 0.78, a), 8.0)
	var w: float = UI.spaced_width(font, LOC.up(_region), 32, 8.0)
	draw_line(Vector2(c.x - w * 0.4, c.y + 14.0), Vector2(c.x + w * 0.4, c.y + 14.0), Color(UI.GOLD.r, UI.GOLD.g, UI.GOLD.b, a * 0.6), 2.0)


func _draw_banner(font: Font) -> void:
	if _banner_t <= 0.0:
		return
	var a: float = clampf(_banner_t / 0.7, 0.0, 1.0) * clampf((BANNER_LIFE - _banner_t) / 0.25, 0.0, 1.0)
	var center: Vector2 = Vector2(size.x * 0.5, size.y * 0.26)
	UI.spaced(self, font, _banner, center, 36, Color(_banner_color.r, _banner_color.g, _banner_color.b, a), 9.0)


func _draw_hint(font: Font) -> void:
	if _hint_a <= 0.01 or _hint == "":
		return
	var fs: int = 17
	var lines: Array = UI.wrap(font, _hint, fs, size.x * 0.62)
	var lh: float = 24.0
	var h: float = lh * float(lines.size()) + 14.0
	var y0: float = size.y - 18.0 - lh * float(lines.size()) + 4.0
	if Game.boss != null:
		y0 -= 60.0
	var maxw: float = 0.0
	for l in lines:
		maxw = maxf(maxw, UI.text_width(font, str(l), fs))
	var rect: Rect2 = Rect2(size.x * 0.5 - maxw * 0.5 - 16.0, y0 - 22.0, maxw + 32.0, h)
	draw_rect(rect, Color(0.0, 0.0, 0.0, 0.45 * _hint_a))
	for i in lines.size():
		UI.centered(self, font, str(lines[i]), size.x * 0.5, y0 + lh * float(i), fs, Color(1.0, 0.95, 0.82, _hint_a))


func _draw_enemy_bars(font: Font) -> void:
	var cam: Camera3D = _player.get_camera()
	if cam == null:
		return
	var locked = _player.lock_target
	var has_lock: bool = locked != null and is_instance_valid(locked)
	for n in get_tree().get_nodes_in_group("enemy"):
		var e: Node3D = n as Node3D
		if e == null or not e.has_method("head_position"):
			continue
		if bool(e.get("is_boss")):
			continue
		var is_lock: bool = has_lock and locked == e
		if not is_lock and float(e.get("bar_time")) <= 0.0:
			continue
		var wp: Vector3 = e.call("head_position")
		if cam.is_position_behind(wp):
			continue
		var sp: Vector2 = Quality.to_screen(cam.unproject_position(wp))
		var ratio: float = clampf(float(e.get("health")) / maxf(float(e.get("max_health")), 1.0), 0.0, 1.0)
		var bw: float = 104.0
		var bx: float = sp.x - bw * 0.5
		var by: float = sp.y - 12.0
		draw_rect(Rect2(bx - 1.5, by - 1.5, bw + 3.0, 9.0), Color(0.0, 0.0, 0.0, 0.7))
		draw_rect(Rect2(bx, by, bw * ratio, 6.0), Color(0.72, 0.09, 0.12))
		UI.centered(self, font, str(e.get("display_name")), sp.x, by - 6.0, 14, Color(0.95, 0.92, 0.85, 0.9))


func _draw_lock_marker() -> void:
	var t = _player.lock_target
	if t == null or not is_instance_valid(t) or not t.has_method("head_position"):
		return
	var cam: Camera3D = _player.get_camera()
	if cam == null:
		return
	var wp: Vector3 = t.call("head_position")
	if cam.is_position_behind(wp):
		return
	var sp: Vector2 = Quality.to_screen(cam.unproject_position(wp)) + Vector2(0.0, -42.0)
	var s: float = 9.0 + 1.5 * sin(float(Time.get_ticks_msec()) * 0.008)
	var pts: PackedVector2Array = PackedVector2Array([sp + Vector2(0.0, s * 1.3), sp + Vector2(-s, -s * 0.5), sp + Vector2(s, -s * 0.5)])
	draw_colored_polygon(pts, Color(0.92, 0.14, 0.14, 0.95))


func _draw_death(font: Font) -> void:
	if _death_t < 0.0:
		return
	var a: float = clampf(_death_t / 1.4, 0.0, 1.0)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.0, 0.0, 0.0, 0.72 * a))
	var ta: float = clampf((_death_t - 0.5) / 1.0, 0.0, 1.0)
	draw_rect(Rect2(0.0, size.y * 0.5 - 70.0, size.x, 140.0), Color(0.0, 0.0, 0.0, 0.5 * ta))
	UI.spaced(self, font, "YOU DIED", Vector2(size.x * 0.5, size.y * 0.5 + 24.0), 76, Color(0.62, 0.06, 0.06, ta), 14.0)
	if Game.lost_ash > 0 and ta > 0.5:
		UI.centered(self, font, "%s ASH DROPPED WHERE YOU FELL" % UI.thousands(Game.lost_ash), size.x * 0.5, size.y * 0.5 + 62.0, 17, Color(0.95, 0.78, 0.4, ta))
	if _death_t > 2.2:
		var blink: float = 0.55 + 0.35 * sin(_death_t * 3.0)
		UI.spaced(self, font, "TAP TO CONTINUE", Vector2(size.x * 0.5, size.y * 0.5 + 108.0), 22, Color(1.0, 1.0, 1.0, blink), 5.0)
