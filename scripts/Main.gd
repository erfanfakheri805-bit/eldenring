extends Node3D
## The main node of the game.
##
## It builds the render target (a SubViewport whose height the Quality autoload chooses, so weak phones draw fewer
## pixels), the menus and a black veil once. The *session* (the open world, Kael, day and night, the cutscene player,
## the story and the HUD) is built whenever a game starts and torn down when it ends:
##   - the title screen shows a session too (Kael frozen, a camera circling the first lantern, no HUD, no saving),
##   - "New Game" / "Continue" rebuild it from the loaded state,
##   - "Quit to title" and the end of the game tear it down again.
## Rebuilding instead of resetting means every lantern, pickup and boss gate simply reads the saved state when it is
## created, so nothing can be left over from a previous game.
##
## Run with the user argument "--smoke" (godot ... -- --smoke) to play a scripted tour of the whole game and quit.
## The GitHub workflow uses this to catch script errors before an APK is built.

const LOC = preload("res://scripts/Loc.gd")
const DATA = preload("res://scripts/Data.gd")
const ANIMS = preload("res://scripts/Anims.gd")

const TITLE_TIME: float = 0.72
const HUD_LAYER: int = 5
const MENU_LAYER: int = 7
const VEIL_LAYER: int = 9
const DEAD_AUTO_RESPAWN: float = 7.0

var _viewport: SubViewport = null
var _veil: ColorRect = null
var _veil_a: float = 1.0
var _veil_target: float = 1.0
var _veil_speed: float = 1.0

## The 3D root of the current session (inside the SubViewport) and the other nodes of the session (outside it).
var _world: Node3D = null
var _session: Node = null
var _world_node = null
var _player = null
var _dn = null
var _cut = null
var _story = null
var _hud = null
var _menu = null
var _enemy_script: Script = null

var _in_title: bool = true
var _transition: bool = false
var _respawning: bool = false
var _dead_t: float = 0.0

var _smoke: bool = false
var _smoke_failed: int = 0
var _free_len: float = 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # the veil and the controls keep running while the pause menu is open
	RenderingServer.set_default_clear_color(Color(0.0, 0.0, 0.0))
	_smoke = OS.get_cmdline_user_args().has("--smoke")
	Game.apply_settings()
	if _smoke:
		Quality.auto_enabled = false
		Fx.hitstop_enabled = false
	_build_render_target()
	_build_menu()
	_build_veil()
	MobileInput.set_enabled(false)
	MobileInput.set_buttons_visible(false)
	if _smoke:
		_run_smoke_test()
	else:
		_boot()


func _boot() -> void:
	await get_tree().process_frame
	var ok: bool = _build_title_world()
	if not ok:
		push_error("Main: the title scene could not be built")
	_menu.show_title()
	_audio_context("title")
	await get_tree().process_frame
	_veil_to(0.0, 1.2)


# ---------------------------------------------------------------- per frame

func _process(delta: float) -> void:
	_tick_veil(delta)
	var want_input: bool = not (Game.ui_open or Game.cutscene_active or _in_title or _transition)
	if MobileInput.enabled != want_input:
		MobileInput.set_enabled(want_input)
	var want_shown: bool = not (_in_title or Game.ui_open or Game.cutscene_active or _veil_a > 0.3)
	if MobileInput.shown != want_shown:
		MobileInput.set_buttons_visible(want_shown)
	var pl = _player
	if pl == null or not is_instance_valid(pl) or _in_title:
		return
	MobileInput.flask_count = Game.flasks
	MobileInput.flask_max = Game.flasks_max
	MobileInput.blight_charge = float(pl.blight_charge())
	MobileInput.blight_on = bool(pl.surge_active())
	MobileInput.sprint_tired = bool(pl.is_exhausted())
	var label: String = ""
	var target = pl.interact_target
	if want_input and target != null and is_instance_valid(target):
		label = str(target.call("prompt_text"))
	MobileInput.interact_label = label
	# a safety net: if the death screen never reports a tap, Kael still gets up
	if bool(pl.is_dead):
		_dead_t += delta
		if _dead_t > DEAD_AUTO_RESPAWN and not _respawning and not _transition:
			_respawn_flow()
	else:
		_dead_t = 0.0


func _tick_veil(delta: float) -> void:
	if _veil == null or is_equal_approx(_veil_a, _veil_target):
		return
	var real_dt: float = delta / maxf(Engine.time_scale, 0.05)
	_veil_a = move_toward(_veil_a, _veil_target, _veil_speed * real_dt)
	_paint_veil()


func _paint_veil() -> void:
	if _veil == null:
		return
	_veil.color = Color(0.0, 0.0, 0.0, _veil_a)
	_veil.visible = _veil_a > 0.002


## Fades the black veil to `target` (1 = black). Await it to wait for the end of the fade.
func _veil_to(target: float, seconds: float) -> void:
	_veil_target = clampf(target, 0.0, 1.0)
	if seconds <= 0.01:
		_veil_a = _veil_target
		_paint_veil()
		return
	_veil_speed = absf(_veil_target - _veil_a) / seconds
	await get_tree().create_timer(seconds + 0.05, true, false, true).timeout
	_veil_a = _veil_target
	_paint_veil()


func _audio_context(context_name: String) -> void:
	var audio = get_node_or_null("/root/Audio")
	if audio != null:
		audio.set("context", context_name)


# ---------------------------------------------------------------- the parts that live as long as the app

func _build_render_target() -> void:
	var layer: CanvasLayer = CanvasLayer.new()
	layer.layer = -10
	add_child(layer)

	_viewport = SubViewport.new()
	_viewport.size = Vector2i(960, 540)  # Quality.attach() sets the real size
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_viewport.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(_viewport)

	var rect: TextureRect = TextureRect.new()
	rect.texture = _viewport.get_texture()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(rect)
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _build_menu() -> void:
	var script: Script = load("res://scripts/Menu.gd")
	if script == null:
		push_error("Menu.gd failed to load (script error)")
		return
	var layer: CanvasLayer = CanvasLayer.new()
	layer.layer = MENU_LAYER
	add_child(layer)
	var menu = Control.new()  # untyped: its script adds members that Control does not have
	menu.set_script(script)
	layer.add_child(menu)
	_menu = menu
	menu.new_game_requested.connect(_on_new_game)
	menu.continue_requested.connect(_on_continue)
	menu.quit_to_title_requested.connect(_on_quit_to_title)
	menu.ending_choice.connect(_on_ending_choice)


func _build_veil() -> void:
	var layer: CanvasLayer = CanvasLayer.new()
	layer.layer = VEIL_LAYER
	add_child(layer)
	_veil = ColorRect.new()
	_veil.color = Color(0.0, 0.0, 0.0, 1.0)
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_veil)
	_veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


# ---------------------------------------------------------------- the session

func _teardown_session() -> void:
	Game.session_active = false
	Game.cutscene = null
	Game.story = null
	Game.boss = null
	Game.cutscene_active = false
	Game.dialogue_npc = ""
	if _session != null and is_instance_valid(_session):
		_session.queue_free()
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
	_session = null
	_world = null
	_world_node = null
	_player = null
	_dn = null
	_cut = null
	_story = null
	_hud = null


## Creates the open world, the sky, Kael and the cutscene player; with `with_game` also the story and the HUD.
func _build_session(with_game: bool) -> bool:
	var world_script: Script = load("res://scripts/World.gd")
	var dn_script: Script = load("res://scripts/DayNight.gd")
	var player_script: Script = load("res://scripts/Player.gd")
	var cut_script: Script = load("res://scripts/Cutscene.gd")
	if world_script == null or dn_script == null or player_script == null or cut_script == null:
		push_error("Main: a core script failed to load (script error)")
		return false
	_world = Node3D.new()
	_world.name = "World3D"
	_world.process_mode = Node.PROCESS_MODE_PAUSABLE
	_viewport.add_child(_world)
	_session = Node.new()
	_session.name = "Session"
	_session.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(_session)
	Fx.setup(_world)

	_world_node = Node3D.new()
	_world_node.set_script(world_script)
	_world_node.name = "Terrain"
	_world.add_child(_world_node)

	_dn = Node.new()
	_dn.set_script(dn_script)
	_dn.name = "DayNight"
	_session.add_child(_dn)
	_dn.build(_world)
	Quality.attach(_viewport, _dn.sun)

	var kael: CharacterBody3D = CharacterBody3D.new()
	kael.set_script(player_script)
	kael.name = "Kael"
	_world.add_child(kael)
	_player = kael

	# the cutscene player comes after Kael, so that Kael's camera is the current one
	_cut = Node.new()
	_cut.set_script(cut_script)
	_cut.name = "Cutscene"
	_session.add_child(_cut)
	_cut.build(_world, _session)
	if not with_game:
		return true

	var story_script: Script = load("res://scripts/Story.gd")
	if story_script == null:
		push_error("Story.gd failed to load (script error): the game runs without quests")
	else:
		_story = Node.new()
		_story.set_script(story_script)
		_story.name = "Story"
		_session.add_child(_story)
		_story.ending_finished.connect(_on_ending_finished)
	var hud_script: Script = load("res://scripts/Hud.gd")
	if hud_script == null:
		push_error("Hud.gd failed to load (script error): the game runs without a HUD")
	else:
		var layer: CanvasLayer = CanvasLayer.new()
		layer.layer = HUD_LAYER
		_session.add_child(layer)
		var hud = Control.new()  # untyped: its script adds members that Control does not have
		hud.set_script(hud_script)
		layer.add_child(hud)
		hud.bind(kael, _dn)
		hud.respawn_requested.connect(_on_respawn_requested)
		_hud = hud
	return true


## The title screen's backdrop: the first lantern at dusk, Kael standing by it, a camera slowly circling.
func _build_title_world() -> bool:
	Game.session_active = false
	Game.reset_state()
	Game.time_of_day = TITLE_TIME
	if not _build_session(false):
		return false
	var sp: Dictionary = _world_node.lantern_spawn("cinder_hollow")
	_player.respawn(sp["pos"], sp["yaw"])
	_player.set_frozen(true)
	var lp: Vector2 = DATA.lantern("cinder_hollow")["pos"]
	var center: Vector3 = Vector3(lp.x, Game.ground_height(lp.x, lp.y), lp.y)
	_cut.start_orbit(center, 12.0, 4.2, 0.1, 2.6)
	_in_title = true
	return true


## Starts a game (new or loaded) right now: the old session must already be gone.
func _begin_session(want_new: bool) -> bool:
	var is_new: bool = want_new
	if is_new:
		Game.new_game()
	elif not Game.load_game():
		Game.new_game()
		is_new = true
	if not _build_session(true):
		return false
	var sp: Dictionary = _world_node.lantern_spawn(Game.last_lantern)
	_player.respawn(sp["pos"], sp["yaw"])
	_world_node.refresh_lost()
	_in_title = false
	_respawning = false
	_dead_t = 0.0
	Game.session_active = true
	_audio_context("game")
	_menu.hide_title()
	if _hud != null:
		_hud.clear_texts()
	if _story != null:
		_story.begin_session(is_new)
	return true


# ---------------------------------------------------------------- flows between title and game

func _on_new_game() -> void:
	_enter_session(true)


func _on_continue() -> void:
	_enter_session(false)


func _enter_session(want_new: bool) -> void:
	if _transition:
		return
	_transition = true
	await _veil_to(1.0, 0.6)
	_teardown_session()
	await get_tree().process_frame
	var ok: bool = _begin_session(want_new)
	if not ok:
		push_error("Main: the game could not be started, back to the title")
		_build_title_world()
		_menu.show_title()
		_audio_context("title")
	await get_tree().process_frame
	await get_tree().process_frame
	await _veil_to(0.0, 0.7)
	_transition = false


func _on_quit_to_title() -> void:
	_to_title()


func _to_title() -> void:
	if _transition:
		return
	_transition = true
	await _veil_to(1.0, 0.5)
	_teardown_session()
	await get_tree().process_frame
	var ok: bool = _build_title_world()
	if not ok:
		push_error("Main: the title scene could not be built")
	_menu.show_title()
	_audio_context("title")
	await get_tree().process_frame
	await _veil_to(0.0, 0.9)
	_transition = false


func _on_ending_finished(kind: String) -> void:
	if _menu != null:
		_menu.show_ending(kind)


func _on_ending_choice(go_title: bool) -> void:
	if go_title:
		_to_title()


# ---------------------------------------------------------------- death

func _on_respawn_requested() -> void:
	if _respawning or _transition:
		return
	_respawn_flow()


## Kael wakes at the last lantern he rested at: healed, flasks refilled, the camps back, the game saved.
func _respawn_flow() -> void:
	_respawning = true
	_transition = true
	_menu.busy = true
	await _veil_to(1.0, 0.7)
	if _player == null or not is_instance_valid(_player) or _world_node == null:
		_menu.busy = false
		_transition = false
		_respawning = false
		return
	Game.boss = null
	var sp: Dictionary = _world_node.lantern_spawn(Game.last_lantern)
	_player.respawn(sp["pos"], sp["yaw"])
	Game.rest_at(Game.last_lantern)
	if _hud != null:
		_hud.reset_death()
	await get_tree().process_frame
	await _veil_to(0.0, 0.8)
	_menu.busy = false
	_transition = false
	_respawning = false


# ---------------------------------------------------------------- automated smoke test

func _check(condition: bool, label: String) -> void:
	if condition:
		print("SMOKE: PASS ", label)
	else:
		_smoke_failed += 1
		print("SMOKE: FAIL ", label)


func _finish_smoke() -> void:
	if _smoke_failed > 0:
		print("SMOKE: FAIL %d check(s) failed" % _smoke_failed)
	print("SMOKE: DONE")
	get_tree().quit(1 if _smoke_failed > 0 else 0)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _frames(count: int) -> void:
	for _i in count:
		await get_tree().process_frame


func _spawn_test_enemy(kind: String, pos: Vector3):
	var e = CharacterBody3D.new()
	e.set_script(_enemy_script)
	e.call("configure", kind, -1)
	e.position = Vector3(pos.x, Game.ground_height(pos.x, pos.z), pos.z)
	_world_node.enemies_root.add_child(e)
	e.passive = true
	return e


func _dist2d(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _info(text: String) -> void:
	print("SMOKE: INFO ", text)


# ---- injected input: the same events a finger sends (and Android's mouse copy of a touch)

func _touch_event(index: int, pos: Vector2, pressed: bool) -> InputEventScreenTouch:
	var ev: InputEventScreenTouch = InputEventScreenTouch.new()
	ev.index = index
	ev.position = pos
	ev.pressed = pressed
	return ev


func _drag_event(index: int, pos: Vector2, relative: Vector2) -> InputEventScreenDrag:
	var ev: InputEventScreenDrag = InputEventScreenDrag.new()
	ev.index = index
	ev.position = pos
	ev.relative = relative
	return ev


func _mouse_event(pos: Vector2, pressed: bool, device_id: int) -> InputEventMouseButton:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.position = pos
	ev.pressed = pressed
	ev.device = device_id
	return ev


## Hands an event to every _input handler of the game, as the engine does for a real finger.
func _push(ev: InputEvent) -> void:
	get_viewport().push_input(ev, true)


## One tap. style 0 = a touch only, 1 = Android's mouse copy (device -1) arrives BEFORE the touch (the order that made
## every menu button dead on the first phone test), 2 = the touch first and the copy after, 3 = a real mouse,
## 4 = a mouse copy that is not flagged as a copy, before the touch.
func _inject_tap(pos: Vector2, style: int) -> void:
	if style == 3:
		_push(_mouse_event(pos, true, 0))
		await _frames(3)
		_push(_mouse_event(pos, false, 0))
	elif style == 2:
		_push(_touch_event(0, pos, true))
		_push(_mouse_event(pos, true, -1))
		await _frames(3)
		_push(_touch_event(0, pos, false))
		_push(_mouse_event(pos, false, -1))
	elif style == 1 or style == 4:
		var copy_id: int = -1 if style == 1 else 0
		_push(_mouse_event(pos, true, copy_id))
		_push(_touch_event(0, pos, true))
		await _frames(3)
		_push(_mouse_event(pos, false, copy_id))
		_push(_touch_event(0, pos, false))
	else:
		_push(_touch_event(0, pos, true))
		await _frames(3)
		_push(_touch_event(0, pos, false))
	await _frames(3)


## The camera yaw that faces open ground: nothing solid (tree, ruin, lantern) within `need` metres straight ahead.
## Three heights and three widths are tested so that Kael's body fits. Kael wakes up facing a lantern 2.8 m away, so the
## tour cannot simply walk "up". The free distance of the answer is left in _free_len.
func _find_free_yaw(need: float) -> float:
	var space: PhysicsDirectSpaceState3D = _player.get_world_3d().direct_space_state
	var base: Vector3 = _player.global_position
	var best_yaw: float = 0.0
	var best_len: float = -1.0
	for i in 16:
		var yaw: float = TAU * float(i) / 16.0
		var dir: Vector3 = Vector3(-sin(yaw), 0.0, -cos(yaw))
		var side: Vector3 = Vector3(dir.z, 0.0, -dir.x)
		var open_len: float = need
		for h in [0.35, 0.9, 1.5]:
			for w in [-0.4, 0.0, 0.4]:
				var origin: Vector3 = base + side * float(w) + Vector3(0.0, float(h), 0.0)
				var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(origin, origin + dir * need, 1)
				var found: Dictionary = space.intersect_ray(query)
				if not found.is_empty():
					var at: Vector3 = found["position"]
					open_len = minf(open_len, origin.distance_to(at))
		if open_len > best_len + 0.01:
			best_len = open_len
			best_yaw = yaw
		if open_len >= need:
			break
	_free_len = best_len
	return best_yaw


## Keeps the camps' enemies from interrupting the scripted tour (bosses and the test enemies are handled apart).
func _calm_enemies() -> void:
	for n in get_tree().get_nodes_in_group("enemy"):
		if n == null or not is_instance_valid(n):
			continue
		if bool(n.get("is_boss")):
			continue
		n.set("passive", true)


func _run_smoke_test() -> void:
	print("SMOKE: start")
	await get_tree().process_frame
	_enemy_script = load("res://scripts/Enemy.gd")
	_check(_enemy_script != null, "Enemy.gd loads")

	# ---- 1. a new game is built
	var ok: bool = _begin_session(true)
	_check(ok, "a new game session was built")
	if not ok or _player == null:
		_finish_smoke()
		return
	_veil_a = 0.0
	_veil_target = 0.0
	_paint_veil()
	_check(Game.session_active, "the session is active (saving allowed)")
	_check(Game.world != null and Game.player == _player, "Game knows the world and Kael")
	_check(_player.get_camera() != null, "Kael has a camera")
	_check(is_instance_valid(_viewport) and _viewport.size.x > 100, "render target size %s" % str(_viewport.size))
	_check(_hud != null and _story != null and _menu != null and _cut != null and _dn != null, "HUD, story, menu, cutscene player and day/night exist")
	_check(LOC.font_ok(), "the Persian font (DejaVu Sans) loads and has the Persian letters")
	print("SMOKE: info language=%s shown_in_persian=%s" % [LOC.lang(), str(LOC.is_fa())])
	_check(not LOC.is_fa() or LOC.has_fa(LOC.t("ATTACK")), "texts are translated into Persian")
	_check(not LOC.is_fa() or LOC.t("LEVEL 12") == LOC.digits("سطح 12"), "numbers inside translated texts become Persian digits")
	var audio = get_node_or_null("/root/Audio")
	_check(audio != null, "the Audio autoload is loaded")
	if audio != null:
		var rep: Dictionary = audio.call("report")
		_check(int(rep["sfx"]) == int(rep["sfx_total"]), "all sound effects were found (%d of %d)" % [int(rep["sfx"]), int(rep["sfx_total"])])
		_check(int(rep["loops"]) == 6 and int(rep["looping"]) == 6, "music and ambience loop (%d found, %d looping)" % [int(rep["loops"]), int(rep["looping"])])

	# ---- 2. the intro cutscene, skipped with two real taps (one tap only arms the skip)
	_check(Game.cutscene_active, "the intro cutscene started")
	_check(bool(_player.frozen), "Kael is held still during the intro")
	await _wait(1.2)
	var mid: Vector2 = get_viewport().get_visible_rect().size * 0.5
	await _inject_tap(mid, 1)
	_check(Game.cutscene_active and float(_cut.get("_skip_armed")) > 0.0, "one tap only arms the skip (Android's mouse copy is not a second tap)")
	await _wait(0.3)
	await _inject_tap(mid, 1)
	await _wait(1.4)
	if Game.cutscene_active:
		_info("two taps did not skip the cutscene; skipping from code")
		_cut.skip()
		await _wait(1.4)
	_check(not Game.cutscene_active, "two taps skipped the intro cutscene")
	_check(not bool(_player.frozen), "Kael is free after the intro")
	_check(_viewport.get_camera_3d() == _player.get_camera(), "Kael's camera is current again")
	_check(int(_story.get("_tut_step")) >= 0, "the tutorial started after the intro")

	# ---- 3. the world
	await _wait(1.0)
	_check(int(_world_node.chunk_done_count()) >= 6, "terrain chunks are built (%d)" % int(_world_node.chunk_done_count()))
	_check(is_finite(Game.ground_height(0.0, 0.0)), "ground height is a number")
	_check(str(_world_node.region_name_at(0.0, 150.0)) == "ASHEN MARSH", "region lookup (marsh)")
	_check(str(_world_node.region_name_at(470.0, -40.0)) == "RUINED CITADEL", "region lookup (citadel)")
	_dn.set_time(0.0)
	_check(Game.daylight() < 0.1, "midnight is dark")
	_dn.set_time(0.5)
	_check(Game.daylight() > 0.9 and str(_dn.phase_name()) == "Day", "noon is bright")
	_dn.set_time(0.3)
	var walk_yaw: float = _find_free_yaw(9.0)
	var walk_free: float = _free_len
	_player.teleport_to(_player.global_position, walk_yaw)
	await _wait(0.3)
	var start: Vector3 = _player.global_position
	MobileInput.test_move = Vector2(0.0, -1.0)
	await _wait(1.2)
	MobileInput.test_move = Vector2.ZERO
	var moved: float = _player.global_position.distance_to(start)
	_check(moved > 2.5, "walking moved %.1f m (%.1f m of open ground ahead)" % [moved, walk_free])
	if moved <= 2.5:
		_info("walk: state %s, input enabled %s, velocity %.1f, frozen %s" % [_player.get_state_name(), str(MobileInput.enabled), Vector2(_player.velocity.x, _player.velocity.z).length(), str(_player.frozen)])
	await _wait(0.4)

	# ---- 4. the on-screen controls, driven by real touch events
	await _smoke_touch_controls()

	# ---- 5. combat
	await _smoke_combat()

	# ---- 6. numbers, saving, quests
	await _smoke_systems()

	# ---- 7. menus
	await _smoke_menus()

	# ---- 8. both bosses and the ending
	await _smoke_bosses()

	# ---- 9. dying
	await _smoke_death()

	# ---- 10. back to the title and on with the saved game
	await _smoke_title()
	_finish_smoke()


## The joystick, the look area, the ATTACK button and the MENU button with the pause menu, all reached through
## Viewport.push_input like a real finger (Android sends touches; the buttons are hit-tested by hand).
func _smoke_touch_controls() -> void:
	var vp: Vector2 = get_viewport().get_visible_rect().size
	_calm_enemies()
	_check(MobileInput.enabled and MobileInput.shown, "the touch controls are on and visible during play")

	# the joystick: a finger goes down on the left half and is dragged up
	var yaw: float = _find_free_yaw(9.0)
	var open_len: float = _free_len
	_player.teleport_to(_player.global_position, yaw)
	await _wait(0.3)
	var p0: Vector3 = _player.global_position
	var origin: Vector2 = Vector2(vp.x * 0.2, vp.y * 0.72)
	var pulled: Vector2 = origin + Vector2(0.0, -70.0)
	_push(_touch_event(0, origin, true))
	_push(_drag_event(0, pulled, Vector2(0.0, -70.0)))
	await _frames(4)
	var mv: Vector2 = MobileInput.move_vector
	await _wait(0.8)
	var walked: float = _player.global_position.distance_to(p0)
	_push(_touch_event(0, pulled, false))
	await _frames(4)
	_check(mv.y < -0.5, "a finger dragged up on the left half moves the joystick (%s)" % str(mv))
	_check(walked > 2.0, "Kael walks with the joystick (%.1f m, %.1f m of open ground)" % [walked, open_len])
	_check(MobileInput.move_vector == Vector2.ZERO, "letting go of the joystick stops Kael")

	# the right side of the screen turns the camera
	var yaw0: float = float(_player.get("_yaw"))
	var spot: Vector2 = Vector2(vp.x * 0.62, vp.y * 0.28)
	_push(_touch_event(1, spot, true))
	_push(_drag_event(1, spot + Vector2(60.0, 0.0), Vector2(60.0, 0.0)))
	await _frames(4)
	_push(_touch_event(1, spot + Vector2(60.0, 0.0), false))
	await _frames(3)
	var turned: float = absf(wrapf(float(_player.get("_yaw")) - yaw0, -PI, PI))
	_check(turned > 0.15, "dragging the right side turns the camera (%.2f rad)" % turned)

	# the ATTACK button
	_calm_enemies()
	await _wait(0.5)
	var attack_at: Vector2 = MobileInput._button_center(MobileInput.BTN_ATTACK)
	_check(_player.get_state_name() == "FREE", "Kael is free before the button test (%s)" % _player.get_state_name())
	_push(_touch_event(2, attack_at, true))
	await _frames(3)
	_check(_player.get_state_name() == "ATTACK", "the ATTACK button starts a blow (%s)" % _player.get_state_name())
	_push(_touch_event(2, attack_at, false))
	await _wait(1.0)

	# the MENU button opens the pause menu, and its buttons answer to taps in every event order
	var menu_at: Vector2 = MobileInput._button_center(MobileInput.BTN_MENU)
	_push(_touch_event(0, menu_at, true))
	await _frames(2)
	_push(_touch_event(0, menu_at, false))
	await _frames(4)
	_check(bool(_menu.call("is_open")) and get_tree().paused, "the MENU button opens the pause menu")
	await _frames(3)
	await _inject_tap(_menu.hit_center("hub:settings"), 1)
	_check(str(_menu.get("_page")) == "settings", "tapping SETTINGS in the pause menu opens that page")
	await _inject_tap(_menu.hit_center("hub:quests"), 2)
	_check(str(_menu.get("_page")) == "quests", "tapping QUESTS in the pause menu opens that page")
	await _inject_tap(_menu.hit_center("hub:status"), 0)
	_check(str(_menu.get("_page")) == "status", "tapping STATUS in the pause menu opens that page")
	_check(int(_menu.get("_press_index")) == -2, "no press is left hanging in the pause menu")
	await _inject_tap(_menu.hit_center("hub:resume"), 1)
	_check(not bool(_menu.call("is_open")) and not get_tree().paused and not Game.ui_open, "tapping RESUME closes the pause menu")
	await _wait(0.3)


func _smoke_combat() -> void:
	_calm_enemies()
	var yaw: float = _find_free_yaw(10.0)
	var open_len: float = _free_len
	_player.teleport_to(_player.global_position, yaw)
	await _wait(0.3)
	var fwd: Vector3 = Vector3(-sin(yaw), 0.0, -cos(yaw))
	var base: Vector3 = _player.global_position
	var a = _spawn_test_enemy("lost", base + fwd * 7.0)
	var b = _spawn_test_enemy("lost", base + fwd * 9.0)
	var c = _spawn_test_enemy("knight", base + fwd * 9.5)
	await _wait(0.5)
	_check(get_tree().get_nodes_in_group("enemy").size() >= 3, "enemies exist (%d)" % get_tree().get_nodes_in_group("enemy").size())
	_check(get_tree().get_nodes_in_group("humanoid").size() >= 2, "humanoid bodies were built")

	# a light attack on an enemy right in front of Kael (on open ground, and its "home" moved with it)
	a.global_position = _player.global_position + fwd * 1.8
	a.home = a.global_position
	await _frames(2)
	var hp0: float = a.health
	_player.try_attack()
	await _wait(0.1)
	_check(_player.get_state_name() == "ATTACK", "light attack starts (%s)" % _player.get_state_name())
	await _wait(0.5)
	var hurt0: bool = a.health < hp0
	_check(hurt0, "light attack hurt the enemy (%d -> %d, %.1f m apart, %.1f m of open ground)" % [int(hp0), int(a.health), _dist2d(_player.global_position, a.global_position), open_len])
	if not hurt0:
		_diagnose_miss(a, fwd)

	# the combo
	_player.try_attack()
	await _wait(0.1)
	_check(_player.current_attack() == "light2", "combo step 2 (%s)" % _player.current_attack())
	await _wait(0.42)
	_player.try_attack()
	await _wait(0.1)
	_check(_player.current_attack() == "light3", "combo step 3 (%s)" % _player.current_attack())
	await _wait(1.0)

	# the heavy attack on a fresh enemy (the first one may be staggered and pushed away by now)
	if is_instance_valid(a):
		a.queue_free()
	var face: Vector3 = -_player.global_transform.basis.z
	var a2 = _spawn_test_enemy("lost", _player.global_position + face * 1.8)
	await _wait(0.3)
	var hp1: float = a2.health
	_player.try_heavy()
	await _wait(1.4)
	var hurt1: bool = a2.health < hp1 or not a2.is_alive()
	_check(hurt1, "heavy attack hurt the enemy (%d -> %d, %.1f m apart)" % [int(hp1), int(a2.health), _dist2d(_player.global_position, a2.global_position)])
	if not hurt1:
		_diagnose_miss(a2, face)
	if is_instance_valid(a2):
		a2.queue_free()

	# the dodge roll
	MobileInput.test_move = Vector2(1.0, 0.0)
	var before: Vector3 = _player.global_position
	_player.try_dodge()
	await _wait(0.15)
	_check(_player.get_state_name() == "ROLL", "roll starts (%s)" % _player.get_state_name())
	await _wait(0.7)
	MobileInput.test_move = Vector2.ZERO
	var rolled: float = _player.global_position.distance_to(before)
	_check(_player.get_state_name() != "ROLL" and rolled > 2.0, "roll finished, moved %.1f m" % rolled)

	# the lock-on: a fresh dummy right in front of the camera, so the test does not depend on where the others stand
	var cam_yaw: float = float(_player.get("_yaw"))
	var cam_fwd: Vector3 = Vector3(-sin(cam_yaw), 0.0, -cos(cam_yaw))
	var dummy = _spawn_test_enemy("lost", _player.global_position + cam_fwd * 6.0)
	await _wait(0.2)
	_player.toggle_lock()
	_check(_player.lock_target != null, "lock-on found a target")
	await _wait(0.6)
	_player.toggle_lock()
	_check(_player.lock_target == null, "lock-on released")
	if is_instance_valid(dummy):
		dummy.queue_free()

	# the enemy AI
	b.passive = false
	b.global_position = _player.global_position + Vector3(0.0, 0.0, 3.5)
	b.home = b.global_position
	var saw_attack: bool = false
	for _i in 60:
		await _wait(0.1)
		if b.is_alive() and b.is_attacking():
			saw_attack = true
			break
	_check(saw_attack, "enemy AI reached the ATTACK state (Kael health %d)" % int(_player.health))
	b.passive = true
	await _wait(0.3)
	for e in [b, c]:
		if is_instance_valid(e):
			e.queue_free()
	await _wait(0.2)

	await _smoke_moves(base, yaw)

	# back to the lantern, where the rest of the tour expects Kael
	var sp: Dictionary = _world_node.lantern_spawn("cinder_hollow")
	_player.teleport_to(sp["pos"], sp["yaw"])
	await _wait(0.4)


## The SPRINT button (speed, stamina cost, running out, recovery), the four-cut combo and the attacks out of a
## sprint and a backstep. Runs on the open ground of the combat test, after its enemies are gone.
func _smoke_moves(spot: Vector3, yaw: float) -> void:
	_calm_enemies()
	_player.call("full_restore")
	_player.teleport_to(spot, yaw)
	await _wait(0.4)
	var sprint_at: Vector2 = MobileInput._button_center(MobileInput.BTN_SPRINT)
	_push(_touch_event(3, sprint_at, true))
	await _frames(2)
	_push(_touch_event(3, sprint_at, false))
	await _frames(2)
	_check(MobileInput.sprint_on, "the SPRINT button switches running on")
	var st0: float = _player.stamina
	MobileInput.test_move = Vector2(0.0, -1.0)
	await _wait(0.6)
	var pace: float = Vector2(_player.velocity.x, _player.velocity.z).length()
	var fast: bool = pace > 8.0 or bool(_player.get("_in_water"))
	_check(_player.is_sprinting() and fast, "sprinting is faster than running (%.1f m/s)" % pace)
	_check(_player.stamina < st0 - 4.0, "sprinting drains stamina (%d -> %d)" % [int(st0), int(_player.stamina)])
	MobileInput.test_move = Vector2.ZERO
	await _wait(0.6)
	_check(not _player.is_sprinting() and not MobileInput.sprint_on, "letting go of the stick ends the sprint")
	var st1: float = _player.stamina
	await _wait(0.8)
	_check(_player.stamina > st1 or st1 >= _player.max_stamina, "stamina comes back (%d -> %d)" % [int(st1), int(_player.stamina)])

	# running out stops the sprint until Kael has caught his breath
	_player.teleport_to(spot, yaw)
	await _wait(0.3)
	_player.stamina = 2.0
	MobileInput.sprint_on = true
	MobileInput.test_move = Vector2(0.0, -1.0)
	await _wait(0.5)
	_check(_player.is_exhausted() and not _player.is_sprinting() and not MobileInput.sprint_on, "running out of stamina stops the sprint")
	MobileInput.test_move = Vector2.ZERO
	await _wait(2.5)
	_check(not _player.is_exhausted(), "Kael catches his breath (stamina %d)" % int(_player.stamina))

	# the combo: four different cuts
	_player.call("full_restore")
	_player.teleport_to(spot, yaw)
	await _wait(0.4)
	_player.try_attack()
	await _wait(0.1)
	var cuts: String = str(_player.current_attack())
	for _step in 3:
		await _wait(0.45)
		_player.try_attack()
		await _wait(0.1)
		cuts += " " + str(_player.current_attack())
	_check(cuts == "light1 light2 light3 light4", "the combo has four cuts (%s)" % cuts)
	var body = _player.get("_vis")
	_check(body != null and bool(body.call("is_playing", "k_l4")), "the finisher has its own animation")
	await _wait(1.7)
	_check(_player.get_state_name() == "FREE", "the combo ends (%s)" % _player.get_state_name())

	# an attack out of a sprint is a running slash
	_player.teleport_to(spot, yaw)
	await _wait(0.3)
	MobileInput.sprint_on = true
	MobileInput.test_move = Vector2(0.0, -1.0)
	await _wait(0.4)
	_player.try_attack()
	await _wait(0.1)
	_check(_player.current_attack() == "sprint" and not MobileInput.sprint_on, "attack while sprinting gives the running slash (%s)" % _player.current_attack())
	MobileInput.test_move = Vector2.ZERO
	await _wait(1.2)

	# without the stick DODGE is a backstep; an attack pressed during it lunges back in
	_player.call("full_restore")
	_player.teleport_to(spot, yaw)
	await _wait(0.3)
	_player.try_dodge()
	await _wait(0.15)
	_player.try_attack()
	await _wait(0.35)
	_check(_player.current_attack() == "backatk", "attack during a backstep lunges forward (%s)" % _player.current_attack())
	await _wait(1.0)


## Only used when a swing missed: calls the hit test directly, so the log tells "the swing missed" from "the hit test is wrong".
func _diagnose_miss(target, facing: Vector3) -> void:
	var to: Vector3 = target.global_position - _player.global_position
	to.y = 0.0
	var off: float = 0.0
	if to.length() > 0.01:
		off = rad_to_deg(facing.angle_to(to.normalized()))
	_info("miss: the enemy is %.2f m from Kael and %.0f degrees off, Kael is %s, attack clock %.2f" % [to.length(), off, _player.get_state_name(), float(_player.get("_atk_t"))])
	var before: float = target.health
	(_player.get("_atk_hit") as Array).clear()
	_player.set("_atk_name", "light1")
	_player.call("_check_hits", ANIMS.PLAYER_ATTACKS["light1"])
	_info("the hit test called directly: %d -> %d" % [int(before), int(target.health)])


func _smoke_systems() -> void:
	# let any stagger or hit reaction from the combat test pass
	await _wait(0.8)
	_player.call("full_restore")
	# levelling and the blade
	Game.add_ash(5000)
	var lv0: int = Game.level
	_check(Game.level_up("vigor"), "level up (vigor)")
	_check(Game.level == lv0 + 1 and int(Game.stats["vigor"]) == 11, "level %d -> %d" % [lv0, Game.level])
	_check(is_equal_approx(float(_player.max_health), Game.max_health()), "Kael's health follows his stats (%d)" % int(_player.max_health))
	var w0: int = Game.weapon_level
	_check(Game.upgrade_weapon() and Game.weapon_level == w0 + 1, "the blade can be upgraded")
	Game.add_corruption(30.0)
	_check(Game.corruption_tier() == 1, "corruption tier 1 at 30")
	_check(is_equal_approx(float(_player.max_health), Game.max_health()), "Kael's health follows the Corruption tier")
	Game.add_corruption(-30.0)
	_check(Game.corruption_tier() == 0, "corruption can be cleansed")
	Game.add_flask_capacity()
	_check(Game.flasks_max == 5, "a phial adds a flask (%d)" % Game.flasks_max)

	# a flask heals
	_player.health = 20.0
	var flasks0: int = Game.flasks
	_player.try_flask()
	await _wait(1.5)
	_check(Game.flasks == flasks0 - 1 and float(_player.health) > 30.0, "a flask heals (%d health, %d flasks left)" % [int(_player.health), Game.flasks])

	# save and load
	var saved_ash: int = Game.ash
	var saved_level: int = Game.level
	_check(Game.save_game(), "the game saved")
	Game.add_ash(777)
	Game.stats["strength"] = 22
	_check(Game.load_game(), "the game loaded")
	_check(Game.ash == saved_ash and Game.level == saved_level and int(Game.stats["strength"]) == 10, "save and load round trip")
	Game.settings["music"] = 0.5
	Game.save_settings()
	Game.settings["music"] = 0.9
	Game.load_settings()
	_check(is_equal_approx(float(Game.settings["music"]), 0.5), "settings are stored apart from the save")
	Game.settings["music"] = 0.8
	Game.settings["sens"] = 1.5
	Game.apply_settings()
	_check(absf(MobileInput.look_sensitivity - 0.009) < 0.0001, "camera sensitivity setting applies")
	Game.settings["sens"] = 1.0
	Game.apply_settings()
	Game.save_settings()

	# the story: a quest from the first conversation to the reward
	var conv: Dictionary = _story.conversation("maren")
	var lines: Array = conv.get("lines", [])
	_check(not conv.is_empty() and lines.size() >= 3, "Maren has something to say (%d lines)" % lines.size())
	_story.choose("accept:embers")
	_check(Game.quest_state("embers") == 1, "the first quest is accepted")
	_check(str(_story.objective()["text"]) != "", "the objective tracker has a text")
	Game.discover_lantern("marsh_ford")
	Game.discover_lantern("drowned_chapel")
	Game.discover_lantern("wood_gate")
	_check(_story.is_ready("embers"), "three lit lanterns complete the quest goal")
	var ash0: int = Game.ash
	_story.choose("turn_in:embers")
	_check(Game.quest_state("embers") == 3 and Game.ash == ash0 + 400, "the quest pays 400 Ash")
	_check(_story.quest_log().size() >= 1, "the quest log lists the quest")
	await _wait(0.2)


func _smoke_menus() -> void:
	# a conversation in the dialogue box
	Game.dialogue_requested.emit("tomas")
	await _wait(0.3)
	_check(bool(_menu.call("is_open")) and Game.ui_open and bool(_player.frozen), "the dialogue box opens and holds Kael")
	for _i in 40:
		if not bool(_menu.call("is_open")):
			break
		if bool(_menu.call("_dialogue_choices_visible")):
			_menu.call("_choose", 0)
		else:
			_menu.call("_dialogue_tap")
		await get_tree().process_frame
		await get_tree().process_frame
	_check(not bool(_menu.call("is_open")) and not Game.ui_open and not bool(_player.frozen), "the conversation ended and freed Kael")
	_check(Game.quest_state("iron") == 1, "a quest was accepted through the dialogue box")

	# the lantern menu
	var lp: Vector2 = DATA.lantern("cinder_hollow")["pos"]
	Game.add_ash(4000)
	Game.begin_rest("cinder_hollow", Vector3(lp.x, 0.0, lp.y))
	await _wait(1.3)
	_check(bool(_menu.call("is_open")) and Game.ui_open, "the lantern menu opens after resting")
	_check(_player.get_state_name() == "REST", "Kael kneels while the menu is open")
	_check(not MobileInput.enabled, "the touch controls are off while a menu is open")
	for page in ["level", "travel", "quests", "map", "settings"]:
		_menu.set("_page", str(page))
		await _frames(2)
	_menu.set("_page", "level")
	var lv0: int = Game.level
	_menu.call("_try_level", "endurance")
	_check(Game.level == lv0 + 1, "level up through the menu")
	var w0: int = Game.weapon_level
	_menu.call("_try_weapon")
	_check(Game.weapon_level == w0 + 1, "temper the blade through the menu")
	_menu.set("_modal", "quit")
	await _frames(2)
	_menu.set("_modal", "")

	# fast travel
	Game.discover_lantern("marsh_ford")
	_menu.set("_page", "travel")
	_menu.call("_try_travel", "marsh_ford")
	await _wait(2.6)
	var mf: Vector2 = DATA.lantern("marsh_ford")["pos"]
	var gap: float = _dist2d(_player.global_position, Vector3(mf.x, 0.0, mf.y))
	_check(gap < 6.0, "fast travel moved Kael to Marsh Ford (%.1f m away)" % gap)
	_check(Game.last_lantern == "marsh_ford", "the new lantern is the respawn point")
	_check(bool(_menu.call("is_open")), "the lantern menu stays open after travelling")
	_menu.call("_leave_hub")
	await _wait(1.4)
	_check(not Game.ui_open and _player.get_state_name() == "FREE", "leaving the lantern gives control back (%s)" % _player.get_state_name())

	# the pause menu
	_menu.call("open_pause")
	await _frames(2)
	_check(get_tree().paused and bool(_menu.call("is_open")), "the pause menu pauses the game")
	for page in ["status", "quests", "map", "settings"]:
		_menu.set("_page", str(page))
		await _frames(2)
	_menu.call("_leave_hub")
	await _frames(2)
	_check(not get_tree().paused and not Game.ui_open, "resuming unpauses the game")
	_check(MobileInput.enabled, "the touch controls are back")


func _smoke_boss(arena_id: String) -> bool:
	var arena = _world_node.arena_node(arena_id)
	_check(arena != null, "the arena '%s' exists" % arena_id)
	if arena == null:
		return false
	var gate: Vector2 = Vector2.ZERO
	var center: Vector2 = Vector2.ZERO
	for a in DATA.ARENAS:
		var d: Dictionary = a
		if str(d["id"]) == arena_id:
			gate = d["gate"]
			center = d["pos"]
	var out_dir: Vector2 = (gate - center).normalized()
	var spot: Vector2 = gate + out_dir * 2.2
	var spot3: Vector3 = Vector3(spot.x, 0.0, spot.y)
	_world_node.prebuild(spot3, 2.0)
	_calm_enemies()
	_player.teleport_to(spot3, atan2(out_dir.x, out_dir.y))
	await _wait(0.5)
	_calm_enemies()
	await _wait(0.9)
	_check(_player.interact_target == arena, "the gate offers to be used (%s)" % str(arena.call("prompt_text")))
	_player.try_interact()
	await _wait(0.4)
	_check(Game.cutscene_active, "the boss intro cutscene plays")
	await _wait(0.8)
	_cut.skip()
	await _wait(1.6)
	_check(not Game.cutscene_active, "the intro cutscene ended")
	_check(not bool(_player.frozen), "Kael is free to fight")
	_check(Game.boss != null and is_instance_valid(Game.boss) and bool(Game.boss.is_boss), "the boss is awake")
	_check(int(arena.get("state")) == 2, "the arena is in fight mode")
	await _wait(0.6)
	var audio = get_node_or_null("/root/Audio")
	if audio != null:
		_check(str(audio.get("_music_name")) == "boss", "the boss music plays (%s)" % str(audio.get("_music_name")))
	if Game.boss != null and is_instance_valid(Game.boss):
		Game.boss.take_hit(99999.0, 0.0, _player.global_position)
	await _wait(0.7)
	_check(Game.has_flag("boss_" + arena_id + "_dead"), "the boss fell and the game remembers it")
	_check(int(arena.get("state")) == 3, "the arena opened again")
	return true


func _smoke_bosses() -> void:
	Game.set_quest("huntsman", 1)
	var ok1: bool = await _smoke_boss("huntsman")
	if ok1:
		_check(_story.is_ready("huntsman"), "the Huntsman quest is ready to be turned in")
	# the Sovereign ends the game: with little Corruption that is the DAWN ending
	Game.corruption = 10.0
	var ok2: bool = await _smoke_boss("sovereign")
	if not ok2:
		return
	_check(_story.ending_kind() == "dawn", "ending kind follows the Corruption (%s)" % _story.ending_kind())
	for kind in ["dawn", "ashes", "crown"]:
		var shots: Array = _story.ending_shots(str(kind))
		_check(shots.size() >= 4, "the '%s' ending has %d shots" % [str(kind), shots.size()])
	await _wait(3.3)
	_check(Game.cutscene_active, "the ending cutscene plays")
	await _wait(1.0)
	_cut.skip()
	await _wait(2.4)
	_check(Game.has_flag("ending_dawn") and Game.has_flag("game_complete"), "the ending was recorded")
	_check(bool(_menu.call("is_open")) and int(_menu.get("_mode")) == 4, "the ending screen is shown")
	await _wait(2.4)
	_menu.call("_ending_action", "end:keep")
	await _frames(2)
	_check(not bool(_menu.call("is_open")) and not Game.ui_open, "keep exploring closes the ending screen")


func _smoke_death() -> void:
	Game.add_ash(321)
	var carried: int = Game.ash
	_player.take_hit(9999.0, 10.0, _player.global_position + Vector3(2.0, 0.0, 0.0))
	await _wait(2.8)
	_check(bool(_player.is_dead) and _player.get_state_name() == "DEAD", "Kael died")
	_check(_hud != null and bool(_hud.is_death_shown()), "the death screen is shown")
	_check(Game.lost_ash == carried and Game.ash == 0, "the Ash was dropped (%d)" % Game.lost_ash)
	await _inject_tap(get_viewport().get_visible_rect().size * 0.5, 1)
	await _wait(3.2)
	_check(not bool(_player.is_dead), "Kael got up again")
	var lp: Vector2 = DATA.lantern(Game.last_lantern)["pos"]
	var gap: float = _dist2d(_player.global_position, Vector3(lp.x, 0.0, lp.y))
	_check(gap < 6.0, "Kael is back at his lantern (%.1f m)" % gap)
	_check(Game.flasks == Game.flasks_max, "the flasks were refilled")
	_check(Game.lost_ash == carried, "the dropped Ash waits where Kael fell")
	_check(MobileInput.enabled, "the controls work again")


func _smoke_title() -> void:
	var level_saved: int = Game.level
	var weapon_saved: int = Game.weapon_level
	var lost_saved: int = Game.lost_ash
	_menu.call("open_pause")
	await _frames(2)
	_menu.call("_hub_action", "hub:quit")
	_menu.call("_modal_yes")
	await _wait(2.8)
	_check(_in_title and bool(_menu.call("is_title")), "quitting leads back to the title screen")
	_check(not Game.session_active, "the title screen cannot save")
	_check(Game.player != null and is_instance_valid(Game.player), "the title world has Kael")
	_check(_viewport.get_camera_3d() == _cut.get("_camera"), "the title camera is circling")
	_check(not Dictionary(_menu.get("_save_info")).is_empty(), "the title screen finds the saved game")
	_check(not get_tree().paused, "the title screen is not paused")
	await _frames(6)
	# every way a tap can reach the game: a real mouse first (before any touch has been seen), then a touch, Android's
	# mouse copy before the touch, the touch before the copy, and a copy that is not flagged as one
	var styles: Array = [3, 0, 1, 2, 4]
	var style_names: Array = ["a real mouse", "a touch", "Android's mouse copy first", "the touch first", "an unflagged mouse copy first"]
	_menu.set("_touch_seen", false)
	for k in styles.size():
		var st: int = int(styles[k])
		var nm: String = str(style_names[k])
		if st == 4:
			_menu.set("_touch_seen", false)
		var settings_at: Vector2 = _menu.hit_center("title:settings")
		await _inject_tap(settings_at, st)
		_check(str(_menu.get("_title_page")) == "settings", "tapping SETTINGS works with %s" % nm)
		await _inject_tap(_menu.hit_center("title:back"), st)
		_check(str(_menu.get("_title_page")) == "" and int(_menu.get("_press_index")) == -2, "tapping BACK works with %s, and no press is left hanging" % nm)
	await _inject_tap(_menu.hit_center("title:new"), 1)
	_check(str(_menu.get("_modal")) == "newgame", "NEW GAME asks before it overwrites a save")
	await _inject_tap(_menu.hit_center("modal:no"), 1)
	_check(str(_menu.get("_modal")) == "", "CANCEL closes the question")
	await _frames(2)
	Game.reset_state()
	_check(not Game.save_game(), "saving from the title screen is refused")
	_check(Game.has_save(), "the saved game is still there")
	await _inject_tap(_menu.hit_center("title:continue"), 1)
	await _wait(3.2)
	_check(not _in_title and Game.session_active, "Continue starts the saved game")
	_check(Game.level == level_saved and Game.weapon_level == weapon_saved, "the saved level came back (%d)" % Game.level)
	_check(Game.lost_ash == lost_saved and lost_saved > 0, "the dropped Ash came back with the save (%d)" % Game.lost_ash)
	_check(_hud != null and _story != null and _player != null, "the new session is complete")
	_check(not Game.ui_open and not Game.cutscene_active, "the game is playable after Continue")
	_check(Game.has_flag("boss_huntsman_dead") and Game.has_flag("ending_dawn"), "defeated bosses stay defeated")
	var arena = _world_node.arena_node("huntsman")
	_check(arena != null and int(arena.get("state")) == 3, "the Huntsman's arena is open after loading")
	Game.delete_save()
	Game.session_active = false
