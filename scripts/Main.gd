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

const DATA = preload("res://scripts/Data.gd")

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
	var audio = get_node_or_null("/root/Audio")
	_check(audio != null, "the Audio autoload is loaded")
	if audio != null:
		var rep: Dictionary = audio.call("report")
		_check(int(rep["sfx"]) == int(rep["sfx_total"]), "all sound effects were found (%d of %d)" % [int(rep["sfx"]), int(rep["sfx_total"])])
		_check(int(rep["loops"]) == 6 and int(rep["looping"]) == 6, "music and ambience loop (%d found, %d looping)" % [int(rep["loops"]), int(rep["looping"])])

	# ---- 2. the intro cutscene, skipped
	_check(Game.cutscene_active, "the intro cutscene started")
	_check(bool(_player.frozen), "Kael is held still during the intro")
	await _wait(1.2)
	_cut.skip()
	await _wait(1.4)
	_check(not Game.cutscene_active, "the intro cutscene ended")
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
	var start: Vector3 = _player.global_position
	MobileInput.test_move = Vector2(0.0, -1.0)
	await _wait(1.2)
	MobileInput.test_move = Vector2.ZERO
	var moved: float = _player.global_position.distance_to(start)
	_check(moved > 2.5, "walking moved %.1f m" % moved)
	await _wait(0.4)

	# ---- 4. combat
	await _smoke_combat()

	# ---- 5. numbers, saving, quests
	await _smoke_systems()

	# ---- 6. menus
	await _smoke_menus()

	# ---- 7. both bosses and the ending
	await _smoke_bosses()

	# ---- 8. dying
	await _smoke_death()

	# ---- 9. back to the title and on with the saved game
	await _smoke_title()
	_finish_smoke()


func _smoke_combat() -> void:
	_calm_enemies()
	var fwd: Vector3 = -_player.global_transform.basis.z
	var a = _spawn_test_enemy("lost", _player.global_position + fwd * 7.0)
	var b = _spawn_test_enemy("lost", _player.global_position + Vector3(0.0, 0.0, 9.0))
	var c = _spawn_test_enemy("knight", _player.global_position + Vector3(-9.0, 0.0, 0.0))
	await _wait(0.5)
	_check(get_tree().get_nodes_in_group("enemy").size() >= 3, "enemies exist (%d)" % get_tree().get_nodes_in_group("enemy").size())
	_check(get_tree().get_nodes_in_group("humanoid").size() >= 2, "humanoid bodies were built")

	# a light attack on an enemy right in front of Kael
	a.global_position = _player.global_position + fwd * 1.7
	var hp0: float = a.health
	_player.try_attack()
	await _wait(0.1)
	_check(_player.get_state_name() == "ATTACK", "light attack starts (%s)" % _player.get_state_name())
	await _wait(0.5)
	_check(a.health < hp0, "light attack hurt the enemy (%d -> %d)" % [int(hp0), int(a.health)])

	# the combo
	_player.try_attack()
	await _wait(0.1)
	_check(_player.current_attack() == "light2", "combo step 2 (%s)" % _player.current_attack())
	await _wait(0.42)
	_player.try_attack()
	await _wait(0.1)
	_check(_player.current_attack() == "light3", "combo step 3 (%s)" % _player.current_attack())
	await _wait(1.0)

	# the heavy attack
	var hp1: float = a.health
	_player.try_heavy()
	await _wait(1.4)
	_check(a.health < hp1 or not a.is_alive(), "heavy attack hurt the enemy (%d -> %d)" % [int(hp1), int(a.health)])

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
	var saw_attack: bool = false
	for _i in 60:
		await _wait(0.1)
		if b.is_alive() and b.is_attacking():
			saw_attack = true
			break
	_check(saw_attack, "enemy AI reached the ATTACK state (Kael health %d)" % int(_player.health))
	b.passive = true
	await _wait(0.3)
	for e in [a, b, c]:
		if is_instance_valid(e):
			e.queue_free()
	await _wait(0.2)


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
	_on_respawn_requested()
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
	await _frames(3)
	_menu.set("_title_page", "settings")
	await _frames(3)
	_menu.set("_title_page", "")
	_menu.set("_modal", "newgame")
	await _frames(3)
	_menu.set("_modal", "")
	await _frames(2)
	Game.reset_state()
	_check(not Game.save_game(), "saving from the title screen is refused")
	_check(Game.has_save(), "the saved game is still there")
	_menu.call("_title_action", "title:continue")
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
