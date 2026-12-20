extends Node
## Automatic quality governor (autoload name: Quality).
##
## The 3D world is drawn into a SubViewport at a reduced height (the "tier") and stretched over the screen,
## while the HUD and the touch controls stay sharp. When the frame rate drops the tier is lowered; when the
## phone has plenty of headroom it is raised again (never above a tier that already failed).
## Directional shadows are only switched on from tier 2 up. This is what keeps the game smooth on weak phones.

signal tier_changed(new_tier: int)

const RENDER_HEIGHTS: Array = [432, 540, 648, 810]
const SHADOW_TIER: int = 2
const FPS_LOW: float = 44.0
const FPS_HIGH: float = 57.5
const LOW_SECONDS: float = 2.5
const HIGH_SECONDS: float = 14.0
const WARMUP_SECONDS: float = 4.0
const WEAK_GPU: Array = ["mali-4", "mali-t", "mali-g31", "mali-g51", "mali-g52", "adreno (tm) 3", "adreno (tm) 4", "adreno (tm) 5", "powervr", "vivante", "swiftshader", "llvmpipe"]
const STRONG_GPU: Array = ["adreno (tm) 7", "adreno (tm) 8", "immortalis", "mali-g710", "mali-g715", "mali-g720", "mali-g78", "mali-g77", "mali-g76", "apple"]

var tier: int = 1
var auto_enabled: bool = true
var shadows_enabled: bool = false

var _ceiling: int = 3
var _viewport: SubViewport = null
var _sun: DirectionalLight3D = null
var _low_time: float = 0.0
var _high_time: float = 0.0
var _age: float = 0.0
var _last_up_age: float = -100.0
var _last_us: int = 0
var _avg_dt: float = 0.0167


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if DisplayServer.get_name() != "headless":
		Engine.max_fps = 60
	tier = _guess_start_tier()
	_last_us = Time.get_ticks_usec()
	get_tree().root.size_changed.connect(_on_window_resized)


## Called by Main once the render target and the sun exist.
func attach(viewport: SubViewport, sun: DirectionalLight3D) -> void:
	_viewport = viewport
	_sun = sun
	_age = 0.0
	_low_time = 0.0
	_high_time = 0.0
	_apply()


func char_shadows_on() -> bool:
	return shadows_enabled


func render_height() -> int:
	if _viewport != null and is_instance_valid(_viewport):
		return _viewport.size.y
	return int(RENDER_HEIGHTS[tier])


func fps() -> float:
	return 1.0 / maxf(_avg_dt, 0.0001)


## Converts a point in the 3D render target (for example from Camera3D.unproject_position) to HUD coordinates.
func to_screen(p: Vector2) -> Vector2:
	if _viewport == null or not is_instance_valid(_viewport):
		return p
	var sv: Vector2 = Vector2(_viewport.size)
	var vis: Vector2 = get_viewport().get_visible_rect().size
	if sv.x < 1.0 or sv.y < 1.0:
		return p
	return Vector2(p.x * vis.x / sv.x, p.y * vis.y / sv.y)


func _process(_delta: float) -> void:
	var now: int = Time.get_ticks_usec()
	var dt: float = float(now - _last_us) / 1000000.0
	_last_us = now
	if dt <= 0.0 or dt > 0.5:
		return  # a load hitch or the app coming back from the background: not a real frame time
	_avg_dt = lerpf(_avg_dt, dt, 0.08)
	if not auto_enabled or _viewport == null:
		return
	_age += dt
	if _age < WARMUP_SECONDS:
		return
	var current_fps: float = 1.0 / maxf(_avg_dt, 0.0001)
	if current_fps < FPS_LOW:
		_high_time = 0.0
		_low_time += dt
		if _low_time >= LOW_SECONDS and tier > 0:
			var lower: int = tier - 1
			if _age - _last_up_age < 45.0:
				_ceiling = lower  # we just went up and it did not hold: do not try that tier again
			_set_tier(lower)
	elif current_fps >= FPS_HIGH:
		_low_time = 0.0
		_high_time += dt
		if _high_time >= HIGH_SECONDS and tier < _ceiling and _can_go_higher():
			_set_tier(tier + 1)
	else:
		_low_time = maxf(0.0, _low_time - dt)
		_high_time = maxf(0.0, _high_time - dt)


## Settings menu: choice 0 = automatic, 1..4 = a fixed quality level.
func apply_choice(choice: int) -> void:
	if choice <= 0:
		auto_enabled = true
		_ceiling = RENDER_HEIGHTS.size() - 1
		_low_time = 0.0
		_high_time = 0.0
	else:
		auto_enabled = false
		_set_tier(choice - 1)


func _can_go_higher() -> bool:
	return int(RENDER_HEIGHTS[tier]) < _window_size().y


func _set_tier(t: int) -> void:
	var clamped: int = clampi(t, 0, RENDER_HEIGHTS.size() - 1)
	if clamped == tier:
		return
	if clamped > tier:
		_last_up_age = _age
	tier = clamped
	_low_time = 0.0
	_high_time = 0.0
	_apply()


func _apply() -> void:
	shadows_enabled = tier >= SHADOW_TIER
	if _sun != null and is_instance_valid(_sun):
		_sun.shadow_enabled = shadows_enabled
	if _viewport != null and is_instance_valid(_viewport):
		_viewport.size = _target_size()
	get_tree().call_group("humanoid", "set_shadows", shadows_enabled)
	tier_changed.emit(tier)


func _target_size() -> Vector2i:
	var win: Vector2i = _window_size()
	var h: int = mini(int(RENDER_HEIGHTS[tier]), win.y)
	var w: int = int(round(float(h) * float(win.x) / float(win.y)))
	return Vector2i(maxi(w, 16), maxi(h, 16))


func _window_size() -> Vector2i:
	var win: Vector2i = DisplayServer.window_get_size()
	if win.x < 16 or win.y < 16:
		return Vector2i(1280, 720)
	return win


func _on_window_resized() -> void:
	if _viewport != null:
		_apply()


func _guess_start_tier() -> int:
	var cores: int = OS.get_processor_count()
	var gpu: String = RenderingServer.get_video_adapter_name().to_lower()
	var t: int = 1
	if cores <= 4:
		t = 0
	for key in WEAK_GPU:
		if gpu.contains(str(key)):
			t = 0
	if t > 0 and cores >= 8:
		for key in STRONG_GPU:
			if gpu.contains(str(key)):
				t = 2
	return t
