extends Node
## Sound for the whole game (autoload "Audio"): one-shot effects through a small pool of players, three music tracks
## that crossfade, and ambience loops. All sounds are WAV files in res://audio, synthesised by tools/make_audio.py.
## A missing or unreadable file only means silence for that sound; the game never fails because of audio.
##
##   Audio.play("hit", -2.0)             one-shot effect (volume in dB, tiny random pitch variation)
##   Audio.play_at("swing", pos, -3.0)   same, but quieter with distance from Kael
##   Audio.context = "title" / "game"    Main sets it; the music and ambience follow it
##   Audio.set_volumes(music, sfx)       0..1 each (the settings menu)

const SFX_NAMES: Array = [
	"step", "step_water", "hit", "hit_heavy", "swing", "swing_heavy", "roll", "drink", "blight", "death",
	"enemy_die", "boss_die", "pickup", "lantern", "level_up", "quest", "ui_move", "ui_select", "ui_back",
	"roar", "boom", "fog", "hurt", "deny",
]
const POOL_SIZE: int = 12
const MUSIC_DB: float = -11.0
const AMB_DB: float = -15.0
const SILENT_DB: float = -70.0
const HEAR_RANGE: float = 42.0

var music_volume: float = 0.8
var sfx_volume: float = 1.0
var context: String = "title"

var _sfx: Dictionary = {}
var _loops: Dictionary = {}
var _pool: Array = []
var _pool_i: int = 0
var _music: Array = []
var _music_i: int = 0
var _music_name: String = ""
var _amb: Array = []
var _amb_i: int = 0
var _amb_name: String = ""
var _tweens: Array = []
var _poll: float = 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i in POOL_SIZE:
		var p: AudioStreamPlayer = AudioStreamPlayer.new()
		add_child(p)
		_pool.append(p)
	for i in 2:
		var m: AudioStreamPlayer = AudioStreamPlayer.new()
		m.volume_db = SILENT_DB
		add_child(m)
		_music.append(m)
		var a: AudioStreamPlayer = AudioStreamPlayer.new()
		a.volume_db = SILENT_DB
		add_child(a)
		_amb.append(a)
	for n in SFX_NAMES:
		var res = _load_wav("sfx", str(n))
		if res != null:
			_sfx[str(n)] = res


# ---------------------------------------------------------------- loading

func _load_wav(kind: String, sound: String) -> AudioStream:
	var path: String = "res://audio/%s/%s.wav" % [kind, sound]
	if not ResourceLoader.exists(path):
		return null
	var res = load(path)
	if res is AudioStream:
		return res as AudioStream
	return null


## Music and ambience files loop; the loop points are marked in the files, this only repairs a stream whose import
## lost them.
func _loop_stream(kind: String, sound: String) -> AudioStream:
	var key: String = kind + "/" + sound
	if _loops.has(key):
		return _loops[key]
	var s: AudioStream = _load_wav(kind, sound)
	if s != null and s is AudioStreamWAV:
		var w: AudioStreamWAV = s as AudioStreamWAV
		if w.loop_mode == AudioStreamWAV.LOOP_DISABLED:
			var frames: int = floori(w.get_length() * float(w.mix_rate))
			if frames > 16:
				w.loop_mode = AudioStreamWAV.LOOP_FORWARD
				w.loop_begin = 0
				w.loop_end = frames - 1
	_loops[key] = s
	return s


# ---------------------------------------------------------------- effects

func play(sound: String, volume_db: float = 0.0, pitch_var: float = 0.05) -> void:
	if sfx_volume <= 0.001 or _pool.is_empty():
		return
	var s: AudioStream = _sfx.get(sound, null)
	if s == null:
		return
	var p: AudioStreamPlayer = _pool[_pool_i]
	_pool_i = (_pool_i + 1) % _pool.size()
	p.stream = s
	p.volume_db = volume_db + linear_to_db(sfx_volume)
	p.pitch_scale = 1.0 + randf_range(-pitch_var, pitch_var)
	p.play()


## A sound out in the world: quieter the further it is from Kael, silent beyond HEAR_RANGE.
func play_at(sound: String, pos: Vector3, volume_db: float = 0.0, pitch_var: float = 0.05) -> void:
	var pl = Game.player
	if pl == null or not is_instance_valid(pl):
		play(sound, volume_db, pitch_var)
		return
	var d: float = pl.global_position.distance_to(pos)
	if d > HEAR_RANGE:
		return
	play(sound, volume_db - d * 0.45, pitch_var)


## For the automated test: how many sounds were found and how many music / ambience loops loop.
func report() -> Dictionary:
	var loops: int = 0
	var looping: int = 0
	for key in ["music/title", "music/explore", "music/boss", "amb/wind", "amb/night", "amb/drone"]:
		var parts: PackedStringArray = str(key).split("/")
		var stream: AudioStream = _loop_stream(str(parts[0]), str(parts[1]))
		if stream == null:
			continue
		loops += 1
		var wav: AudioStreamWAV = stream as AudioStreamWAV
		if wav != null and wav.loop_mode != AudioStreamWAV.LOOP_DISABLED:
			looping += 1
	return {"sfx": _sfx.size(), "sfx_total": SFX_NAMES.size(), "loops": loops, "looping": looping}


# ---------------------------------------------------------------- volumes

func set_volumes(music: float, sfx: float) -> void:
	music_volume = clampf(music, 0.0, 1.0)
	sfx_volume = clampf(sfx, 0.0, 1.0)
	_kill_tweens()
	for i in 2:
		var m: AudioStreamPlayer = _music[i]
		m.volume_db = _music_db() if (i == _music_i and _music_name != "") else SILENT_DB
		var a: AudioStreamPlayer = _amb[i]
		a.volume_db = _amb_db() if (i == _amb_i and _amb_name != "") else SILENT_DB


func _music_db() -> float:
	return MUSIC_DB + linear_to_db(maxf(music_volume, 0.0001))


func _amb_db() -> float:
	return AMB_DB + linear_to_db(maxf(sfx_volume, 0.0001))


func _kill_tweens() -> void:
	for t in _tweens:
		var tw: Tween = t
		if tw != null and tw.is_valid():
			tw.kill()
	_tweens.clear()


# ---------------------------------------------------------------- music and ambience

func play_music(sound: String, fade: float = 1.8) -> void:
	if sound == _music_name:
		return
	_music_name = sound
	_swap(_music, _music_i, "music", sound, _music_db(), fade)
	_music_i = 1 - _music_i


func play_ambience(sound: String, fade: float = 2.5) -> void:
	if sound == _amb_name:
		return
	_amb_name = sound
	_swap(_amb, _amb_i, "amb", sound, _amb_db(), fade)
	_amb_i = 1 - _amb_i


## Fades players[old_i] out and starts `sound` on the other player of the pair, fading it in.
func _swap(players: Array, old_i: int, kind: String, sound: String, target_db: float, fade: float) -> void:
	var old_p: AudioStreamPlayer = players[old_i]
	var new_p: AudioStreamPlayer = players[1 - old_i]
	if old_p.playing:
		var tw: Tween = create_tween()
		tw.tween_property(old_p, "volume_db", SILENT_DB, fade)
		tw.tween_callback(old_p.stop)
		_tweens.append(tw)
	if sound == "":
		return
	var s: AudioStream = _loop_stream(kind, sound)
	if s == null:
		return
	new_p.stream = s
	new_p.volume_db = SILENT_DB
	new_p.play()
	var tw2: Tween = create_tween()
	tw2.tween_property(new_p, "volume_db", target_db, fade)
	_tweens.append(tw2)


# ---------------------------------------------------------------- what plays when

func _process(delta: float) -> void:
	_poll -= delta
	if _poll > 0.0:
		return
	_poll = 0.4
	var want: String = "title"
	var amb: String = ""
	if context == "game":
		want = "explore"
		var boss = Game.boss
		if boss != null and is_instance_valid(boss) and bool(boss.call("is_alive")) and not bool(boss.get("passive")):
			want = "boss"
		amb = _pick_ambience()
	play_music(want)
	play_ambience(amb)


func _pick_ambience() -> String:
	var region: int = 0
	var pl = Game.player
	var world = Game.world
	if pl != null and is_instance_valid(pl) and world != null:
		region = int(world.call("region_index_at", pl.global_position.x, pl.global_position.z))
	if region >= 3:
		return "drone"
	if Game.daylight() < 0.3:
		return "night"
	return "wind"
