extends Node
## Global game state (autoload "Game"): stats, Ash, flasks, lanterns, flags, quests, settings and the save file.
## Everything the player earns lives here so that a respawn or a reload never loses it.

const DATA = preload("res://scripts/Data.gd")
const LOC = preload("res://scripts/Loc.gd")
const SAVE_PATH: String = "user://last_hunter_save.json"
const SETTINGS_PATH: String = "user://last_hunter_settings.json"
const SAVE_VERSION: int = 1
const WEAPON_MAX: int = 8
const AUTOSAVE_EVERY: float = 90.0

signal toast_requested(text: String, color: Color)
signal banner_requested(text: String, color: Color)
signal rest_started(id: String)
signal dialogue_requested(npc_id: String)
signal boss_defeated(kind: String)
signal ash_changed
signal stats_changed
signal flasks_changed
signal corruption_changed
signal quest_changed
signal lantern_lit(id: String)
signal game_saved
signal hint_requested(text: String)
signal event_fired(event_kind: String, event_id: String)
## Emitted by cave mouths / dungeon exits: Main fades out, calls the DungeonRunner and fades in. entering = false means "leave".
signal dungeon_requested(dungeon_id: String, mouth_id: String, entering: bool)

# runtime references (set by Main)
var world = null
var player = null
var boss = null
## The cutscene player (set by Main); arenas and the story use it to run camera sequences.
var cutscene = null
## The story layer (set by Main): quests, conversations, tutorial hints, endings.
var story = null
var ui_open: bool = false
## True only while a real game is running (Main sets it). The title screen shows a world too, but must never save over the player's file.
var session_active: bool = false
var cutscene_active: bool = false
## The id of the person Kael is talking to right now ("" = nobody); people gesture while this is their id.
var dialogue_npc: String = ""

# persistent state
var level: int = 1
var stats: Dictionary = {"vigor": 10, "endurance": 10, "strength": 10, "resolve": 10}
var ash: int = 0
var flasks_max: int = 4
var flasks: int = 4
var weapon_level: int = 0
var corruption: float = 0.0
var last_lantern: String = "cinder_hollow"
var discovered: Dictionary = {}
var flags: Dictionary = {}
var quests: Dictionary = {}
var quest_progress: Dictionary = {}
var kills: Dictionary = {}
var cleared_camps: Dictionary = {}
var lost_ash: int = 0
var lost_pos: Vector3 = Vector3.ZERO
var play_time: float = 0.0
var time_of_day: float = 0.3
var deaths: int = 0
## Counts of world events ("kind:id" -> times), see event().
var events_seen: Dictionary = {}
var settings: Dictionary = {"music": 0.8, "sfx": 1.0, "sens": 1.0, "fps": true, "quality": 0}

var _autosave_t: float = 0.0


func _ready() -> void:
	reset_state()
	load_settings()


func _process(delta: float) -> void:
	play_time += delta
	_autosave_t += delta
	if _autosave_t >= AUTOSAVE_EVERY:
		_autosave_t = 0.0
		if not ui_open and not cutscene_active and player != null and is_instance_valid(player):
			if bool(player.call("is_alive")):
				save_game()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST:
		if player != null and is_instance_valid(player):
			save_game()


# ------------------------------------------------------------------ state
func reset_state() -> void:
	level = 1
	stats = {"vigor": 10, "endurance": 10, "strength": 10, "resolve": 10}
	ash = 0
	flasks_max = 4
	flasks = 4
	weapon_level = 0
	corruption = 0.0
	last_lantern = "cinder_hollow"
	discovered = {"cinder_hollow": true}
	flags = {}
	quests = {}
	quest_progress = {}
	kills = {}
	cleared_camps = {}
	lost_ash = 0
	lost_pos = Vector3.ZERO
	play_time = 0.0
	time_of_day = 0.3
	deaths = 0
	events_seen = {}
	boss = null
	_autosave_t = 0.0


func new_game() -> void:
	reset_state()
	stats_changed.emit()
	ash_changed.emit()
	flasks_changed.emit()
	corruption_changed.emit()
	quest_changed.emit()


func recompute_level() -> void:
	var total: int = 0
	for id in DATA.STAT_IDS:
		total += int(stats[id])
	level = 1 + total - 4 * DATA.STAT_MIN


# ------------------------------------------------------------------ derived numbers
func corruption_tier() -> int:
	if corruption >= 75.0:
		return 3
	if corruption >= 50.0:
		return 2
	if corruption >= 25.0:
		return 1
	return 0


func max_health() -> float:
	var base: float = 100.0 + 6.0 * float(int(stats["vigor"]) - DATA.STAT_MIN)
	return base * (1.0 - 0.06 * float(corruption_tier()))


func max_stamina() -> float:
	return 100.0 + 2.5 * float(int(stats["endurance"]) - DATA.STAT_MIN)


func damage_scale() -> float:
	var s: float = 1.0 + 0.04 * float(int(stats["strength"]) - DATA.STAT_MIN)
	s *= 1.0 + 0.09 * float(weapon_level)
	s *= 1.0 + 0.08 * float(corruption_tier())
	return s


func damage_taken_scale() -> float:
	return maxf(0.55, 1.0 - 0.012 * float(int(stats["resolve"]) - DATA.STAT_MIN))


func poise_bonus() -> float:
	return 1.2 * float(int(stats["resolve"]) - DATA.STAT_MIN)


func flask_heal() -> float:
	return maxf(40.0, max_health() * 0.45)


# ------------------------------------------------------------------ Ash and levelling
func level_cost() -> int:
	var l: float = float(level)
	return int(round(70.0 + 24.0 * l + 0.6 * l * l))


func can_level(stat: String) -> bool:
	if not stats.has(stat):
		return false
	return int(stats[stat]) < DATA.STAT_MAX and ash >= level_cost()


func level_up(stat: String) -> bool:
	if not can_level(stat):
		return false
	ash -= level_cost()
	stats[stat] = int(stats[stat]) + 1
	recompute_level()
	ash_changed.emit()
	stats_changed.emit()
	sfx("level_up", -2.0)
	return true


func add_ash(amount: int) -> void:
	if amount == 0:
		return
	ash = maxi(0, ash + amount)
	ash_changed.emit()


func drop_ash_on_death(pos: Vector3) -> void:
	deaths += 1
	if ash > 0:
		lost_ash = ash
		lost_pos = pos
		ash = 0
		ash_changed.emit()


func recover_lost_ash() -> int:
	var got: int = lost_ash
	if got > 0:
		lost_ash = 0
		add_ash(got)
	return got


func weapon_cost() -> int:
	var w: float = float(weapon_level)
	return int(200.0 + 180.0 * w + 40.0 * w * w)


func upgrade_weapon() -> bool:
	if weapon_level >= WEAPON_MAX or ash < weapon_cost():
		return false
	ash -= weapon_cost()
	weapon_level += 1
	ash_changed.emit()
	stats_changed.emit()
	sfx("hit_heavy", -4.0)
	return true


# ------------------------------------------------------------------ flasks
func consume_flask() -> bool:
	if flasks <= 0:
		return false
	flasks -= 1
	flasks_changed.emit()
	return true


func refill_flasks() -> void:
	flasks = flasks_max
	flasks_changed.emit()


func add_flask_capacity() -> void:
	flasks_max = mini(flasks_max + 1, DATA.FLASK_CAP)
	flasks = flasks_max
	flasks_changed.emit()


# ------------------------------------------------------------------ corruption
func add_corruption(amount: float) -> void:
	var before: int = corruption_tier()
	corruption = clampf(corruption + amount, 0.0, 100.0)
	corruption_changed.emit()
	if corruption_tier() != before:
		stats_changed.emit()
		if corruption_tier() > before:
			toast("The Blight deepens within you...", Color(0.75, 0.4, 1.0))


# ------------------------------------------------------------------ flags, quests, lanterns
func set_flag(flag_name: String, value: bool = true) -> void:
	flags[flag_name] = value


func has_flag(flag_name: String) -> bool:
	return bool(flags.get(flag_name, false))


func quest_state(id: String) -> int:
	return int(quests.get(id, 0))


func set_quest(id: String, state: int) -> void:
	quests[id] = state
	quest_changed.emit()


func add_kill(kind: String) -> void:
	kills[kind] = int(kills.get(kind, 0)) + 1
	quest_changed.emit()


## World events the quest system listens to. Kinds in use: "enter" (dungeon id), "leave", "chest" (chest id),
## "reach" (place id), "secret" (secret id), "talk" (npc id), "boss" (boss kind), "lantern" (lantern id), "item" (item id),
## "interact" (any other id). Anything may call it; it is cheap.
func event(event_kind: String, event_id: String = "") -> void:
	var key: String = event_kind + ":" + event_id
	events_seen[key] = int(events_seen.get(key, 0)) + 1
	event_fired.emit(event_kind, event_id)


## Gives the contents of a chest. (Placeholder until the item system replaces it.)
func open_chest(chest_id: String, chest_tier: int, fixed_item: String) -> void:
	var amount: int = 40 * chest_tier
	add_ash(amount)
	toast("+" + str(amount) + " ASH", Color(1.0, 0.78, 0.35))


func event_count(event_kind: String, event_id: String) -> int:
	return int(events_seen.get(event_kind + ":" + event_id, 0))


func kill_count(kind: String) -> int:
	return int(kills.get(kind, 0))


func lantern_name(id: String) -> String:
	var d: Dictionary = DATA.lantern(id)
	return str(d.get("name", id))


func discover_lantern(id: String) -> void:
	if bool(discovered.get(id, false)):
		return
	discovered[id] = true
	lantern_lit.emit(id)
	toast(LOC.f("LANTERN LIT: {0}", [lantern_name(id)]), Color(1.0, 0.85, 0.5))


func rest_at(id: String) -> void:
	last_lantern = id
	discovered[id] = true
	refill_flasks()
	cleared_camps = {}
	if player != null and is_instance_valid(player):
		player.call("full_restore")
	if world != null and is_instance_valid(world):
		world.call("reset_camps")
	save_game()
	toast(LOC.f("Rested at {0}", [lantern_name(id)]), Color(1.0, 0.85, 0.5))
	sfx("lantern", -2.0)


## Kael kneels at a lantern: heal, refill flasks, reset the camps, save, and open the lantern menu.
func begin_rest(id: String, face_pos: Vector3) -> void:
	if player == null or not is_instance_valid(player):
		return
	player.call("begin_rest", face_pos)
	rest_at(id)
	rest_started.emit(id)


func end_rest() -> void:
	if player != null and is_instance_valid(player):
		player.call("end_rest")


## Fast travel to a lit lantern (the menu fades the screen around this call).
func fast_travel(id: String) -> void:
	if not bool(discovered.get(id, false)):
		return
	if world == null or player == null or not is_instance_valid(player):
		return
	var sp: Dictionary = world.call("lantern_spawn", id)
	player.call("teleport_to", sp["pos"], float(sp["yaw"]))
	var lp: Vector2 = DATA.lantern(id)["pos"]
	player.call("begin_rest", Vector3(lp.x, 0.0, lp.y))
	rest_at(id)


func toast(text: String, color: Color = Color(1.0, 1.0, 1.0)) -> void:
	toast_requested.emit(text, color)


## Big centred text ("ENEMY FELLED", "LANTERN LIT").
func banner(text: String, color: Color = Color(1.0, 0.85, 0.5)) -> void:
	banner_requested.emit(text, color)


## A tutorial line shown at the bottom of the screen until it is replaced or cleared with "".
func hint(text: String) -> void:
	hint_requested.emit(text)


## Plays a sound effect. The Audio autoload is optional, so the game never depends on it.
func sfx(sound: String, volume_db: float = 0.0) -> void:
	var a = get_node_or_null("/root/Audio")
	if a != null:
		a.call("play", sound, volume_db)


## Same, but out in the world (quieter with distance from Kael).
func sfx_at(sound: String, pos: Vector3, volume_db: float = 0.0) -> void:
	var a = get_node_or_null("/root/Audio")
	if a != null:
		a.call("play_at", sound, pos, volume_db)


func ground_height(x: float, z: float) -> float:
	if world != null and is_instance_valid(world):
		return float(world.ground_height(x, z))
	return 0.0


## 0 = deep night, 1 = full day. time_of_day: 0 = midnight, 0.25 = sunrise, 0.5 = noon, 0.75 = sunset.
func daylight() -> float:
	var elev: float = -cos(time_of_day * TAU)
	return smoothstep(-0.18, 0.3, elev)


# ------------------------------------------------------------------ settings
func apply_settings() -> void:
	MobileInput.look_sensitivity = 0.006 * float(settings.get("sens", 1.0))
	Quality.apply_choice(int(settings.get("quality", 0)))
	var audio = get_node_or_null("/root/Audio")
	if audio != null:
		audio.call("set_volumes", float(settings.get("music", 0.8)), float(settings.get("sfx", 1.0)))


# ------------------------------------------------------------------ settings file
## Settings (volumes, sensitivity, quality) are stored apart from the save, so the title screen can change them
## before any game is loaded and a new game never resets them.
func save_settings() -> void:
	var f: FileAccess = FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(settings))
	f.close()


func load_settings() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var d: Dictionary = parsed
	for k in d.keys():
		settings[str(k)] = d[k]


# ------------------------------------------------------------------ save / load
func has_save() -> bool:
	return FileAccess.file_exists(SAVE_PATH)


func delete_save() -> void:
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(SAVE_PATH)


func save_game() -> bool:
	if not session_active:
		return false
	var data: Dictionary = {
		"version": SAVE_VERSION,
		"level": level,
		"stats": stats,
		"ash": ash,
		"flasks_max": flasks_max,
		"flasks": flasks,
		"weapon_level": weapon_level,
		"corruption": corruption,
		"last_lantern": last_lantern,
		"discovered": discovered,
		"flags": flags,
		"quests": quests,
		"quest_progress": quest_progress,
		"kills": kills,
		"lost_ash": lost_ash,
		"lost_pos": [lost_pos.x, lost_pos.y, lost_pos.z],
		"play_time": play_time,
		"time_of_day": time_of_day,
		"deaths": deaths,
		"events": events_seen,
		"settings": settings,
	}
	var text: String = JSON.stringify(data)
	var tmp: String = SAVE_PATH + ".tmp"
	var f: FileAccess = FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	var err: int = DirAccess.rename_absolute(tmp, SAVE_PATH)
	if err != OK:
		# fall back to writing the file directly
		var f2: FileAccess = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		if f2 == null:
			return false
		f2.store_string(text)
		f2.close()
	game_saved.emit()
	return true


func load_game() -> bool:
	if not has_save():
		return false
	var text: String = FileAccess.get_file_as_string(SAVE_PATH)
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return false
	var d: Dictionary = parsed
	reset_state()
	var st: Dictionary = _int_dict(d.get("stats", {}))
	for id in DATA.STAT_IDS:
		stats[id] = clampi(int(st.get(id, DATA.STAT_MIN)), DATA.STAT_MIN, DATA.STAT_MAX)
	recompute_level()
	ash = maxi(0, int(d.get("ash", 0)))
	flasks_max = clampi(int(d.get("flasks_max", 4)), 1, DATA.FLASK_CAP)
	flasks = clampi(int(d.get("flasks", flasks_max)), 0, flasks_max)
	weapon_level = clampi(int(d.get("weapon_level", 0)), 0, WEAPON_MAX)
	corruption = clampf(float(d.get("corruption", 0.0)), 0.0, 100.0)
	last_lantern = str(d.get("last_lantern", "cinder_hollow"))
	if DATA.lantern(last_lantern).is_empty():
		last_lantern = "cinder_hollow"
	discovered = _bool_dict(d.get("discovered", {}))
	discovered[last_lantern] = true
	flags = _bool_dict(d.get("flags", {}))
	quests = _int_dict(d.get("quests", {}))
	quest_progress = _int_dict(d.get("quest_progress", {}))
	kills = _int_dict(d.get("kills", {}))
	lost_ash = maxi(0, int(d.get("lost_ash", 0)))
	var lp = d.get("lost_pos", [0.0, 0.0, 0.0])
	if typeof(lp) == TYPE_ARRAY and lp.size() >= 3:
		lost_pos = Vector3(float(lp[0]), float(lp[1]), float(lp[2]))
	play_time = float(d.get("play_time", 0.0))
	time_of_day = clampf(float(d.get("time_of_day", 0.3)), 0.0, 1.0)
	deaths = int(d.get("deaths", 0))
	events_seen = _int_dict(d.get("events", {}))
	stats_changed.emit()
	ash_changed.emit()
	flasks_changed.emit()
	corruption_changed.emit()
	quest_changed.emit()
	return true


func _int_dict(src) -> Dictionary:
	var out: Dictionary = {}
	if typeof(src) == TYPE_DICTIONARY:
		var d: Dictionary = src
		for k in d.keys():
			out[str(k)] = int(d[k])
	return out


func _bool_dict(src) -> Dictionary:
	var out: Dictionary = {}
	if typeof(src) == TYPE_DICTIONARY:
		var d: Dictionary = src
		for k in d.keys():
			out[str(k)] = bool(d[k])
	return out
