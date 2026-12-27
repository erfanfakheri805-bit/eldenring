extends Control
## Every menu of the game, drawn in code (no textures, no theme files): the title screen, the pause menu, the lantern
## menu (level up, fast travel, quests, map, settings), the dialogue box and the ending screen.
## Main puts this Control on a CanvasLayer (layer 7) and listens to the signals below.
##
## Taps are hit-tested by hand. Every button registers its rectangle while it is drawn (see _button), so the drawing
## code is also the layout, and a button that is not drawn cannot be pressed. The screen is redrawn every frame while
## a menu is open; while none is open this node does nothing.
##
## Game.ui_open is true whenever a menu or a dialogue owns the screen (Main turns the touch controls off and the HUD
## hides itself). The pause menu also pauses the scene tree; the lantern menu does not (Kael kneels in a living world).

signal new_game_requested
signal continue_requested
signal quit_to_title_requested
signal ending_choice(go_title: bool)

const UI = preload("res://scripts/Ui.gd")
const DATA = preload("res://scripts/Data.gd")
const LOC = preload("res://scripts/Loc.gd")

const M_NONE: int = 0
const M_TITLE: int = 1
const M_HUB: int = 2
const M_DIALOGUE: int = 3
const M_ENDING: int = 4

const HUB_PAUSE: int = 0
const HUB_LANTERN: int = 1

## Android also sends a mouse copy of every touch (flagged with this device id), and that copy can arrive BEFORE the
## touch itself. Counting both locked the menus on their first tap, so the copies are ignored.
const EMULATED_DEVICE: int = -1
## A press that never got its release (app switched away, touch cancelled) is forgotten after this long.
const PRESS_STALE_MS: int = 1500

const MAP_CELLS: int = 72
const TYPE_SPEED: float = 55.0
const LANTERN_DELAY: float = 0.8
const TRAVEL_OUT: float = 0.45
const TRAVEL_IN: float = 0.7
const VERSION_TEXT: String = "v0.5.0 (alpha 2)"

const PAUSE_ITEMS: Array = [
	["resume", "RESUME"], ["status", "STATUS"], ["quests", "QUESTS"],
	["map", "MAP"], ["settings", "SETTINGS"], ["quit", "QUIT TO TITLE"],
]
const LANTERN_ITEMS: Array = [
	["level", "LEVEL UP"], ["travel", "FAST TRAVEL"], ["quests", "QUESTS"],
	["map", "MAP"], ["settings", "SETTINGS"], ["leave", "LEAVE"],
]
const QUALITY_NAMES: Array = ["AUTO", "LOW", "MEDIUM", "HIGH", "ULTRA"]
const TIER_NAMES: Array = ["CLEAN", "TAINTED", "CORRUPTED", "CONSUMED"]
const TIER_NOTES: Array = [
	"The Blight sleeps in your veins.",
	"Max health -6%, damage +8%.",
	"Max health -12%, damage +16%.",
	"Max health -18%, damage +24%.",
]
const STAT_GAIN: Dictionary = {
	"vigor": "+6 max health",
	"endurance": "+2.5 max stamina",
	"strength": "+4% damage",
	"resolve": "-1.2% damage taken",
}
const ENDINGS: Dictionary = {
	"dawn": {
		"title": "DAWN", "color": Color(1.0, 0.86, 0.5),
		"text": "The Blight is ended. For the first time in a hundred years the sun rises over the Ashen lands.",
	},
	"ashes": {
		"title": "ASHES", "color": Color(0.82, 0.8, 0.78),
		"text": "The Blight sleeps within the Last Hunter. He walks on, and he carries it carefully.",
	},
	"crown": {
		"title": "THE CROWN OF BLIGHT", "color": Color(0.78, 0.4, 1.0),
		"text": "The Blight bows to its new master. The age of the Hunters is over. The age of the Crown begins.",
	},
}

## Main sets this while it is changing scenes (fades, loading): the menus ignore taps meanwhile.
var busy: bool = false

var _mode: int = M_NONE
var _hub_kind: int = HUB_PAUSE
var _page: String = "status"
var _lantern_id: String = ""
var _modal: String = ""
var _title_page: String = ""
var _save_info: Dictionary = {}
var _clock: float = 0.0
var _u: float = 1.0
var _font: Font = null
var _was_open: bool = false

var _hits: Array = []
var _press_id: String = ""
var _press_index: int = -2
var _drag_id: String = ""
var _press_ms: int = 0
var _touch_seen: bool = false

var _lantern_wait: float = -1.0
var _pending_lantern: String = ""
var _travel_phase: int = 0
var _travel_t: float = 0.0
var _travel_id: String = ""

var _note: String = ""
var _note_t: float = 0.0
var _note_good: bool = true

var _conv: Dictionary = {}
var _line: int = 0
var _chars: float = 0.0

var _ending_kind: String = ""
var _ending_t: float = 0.0

var _map_tex: ImageTexture = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Game.rest_started.connect(_on_rest_started)
	Game.dialogue_requested.connect(_on_dialogue_requested)
	MobileInput.menu_pressed.connect(_on_menu_pressed)


# ------------------------------------------------------------------ public API (Main)

func is_open() -> bool:
	return _mode != M_NONE


func is_title() -> bool:
	return _mode == M_TITLE


func show_title() -> void:
	get_tree().paused = false
	_mode = M_TITLE
	_title_page = ""
	_modal = ""
	_press_id = ""
	_drag_id = ""
	_press_index = -2
	_clock = 0.0
	_travel_phase = 0
	_lantern_wait = -1.0
	_conv = {}
	busy = false
	Game.ui_open = true
	Game.dialogue_npc = ""
	_read_save_info()
	queue_redraw()


func hide_title() -> void:
	if _mode == M_TITLE:
		_mode = M_NONE
	busy = false
	Game.ui_open = false
	queue_redraw()


## The closing screen after the Sovereign has fallen and the ending cutscene is over.
func show_ending(kind: String) -> void:
	_ending_kind = kind
	_ending_t = 0.0
	_mode = M_ENDING
	_modal = ""
	busy = false
	Game.ui_open = true
	queue_redraw()


func open_pause() -> void:
	if _mode != M_NONE or busy or _lantern_wait > 0.0:
		return
	if not _game_ready():
		return
	_mode = M_HUB
	_hub_kind = HUB_PAUSE
	_page = "status"
	_modal = ""
	_press_id = ""
	_press_index = -2
	Game.ui_open = true
	get_tree().paused = true
	Game.sfx("ui_select", -4.0)
	queue_redraw()


func _game_ready() -> bool:
	var pl = Game.player
	if pl == null or not is_instance_valid(pl):
		return false
	if not bool(pl.call("is_alive")):
		return false
	if Game.cutscene_active or Game.ui_open:
		return false
	var cut = Game.cutscene
	if cut != null and is_instance_valid(cut):
		if float(cut.call("fade_alpha")) > 0.05:
			return false
	return true


# ------------------------------------------------------------------ events

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_on_menu_pressed()


func _on_menu_pressed() -> void:
	if _travel_phase != 0 or busy or _lantern_wait > 0.0:
		return
	if _modal != "":
		_modal = ""
		Game.sfx("ui_back", -4.0)
		return
	if _mode == M_TITLE:
		if _title_page != "":
			_title_page = ""
			Game.sfx("ui_back", -4.0)
		return
	if _mode == M_HUB:
		_leave_hub()
	elif _mode == M_DIALOGUE:
		_end_dialogue()
	elif _mode == M_NONE:
		open_pause()


func _on_rest_started(id: String) -> void:
	if _mode != M_NONE:
		return
	_pending_lantern = id
	_lantern_wait = LANTERN_DELAY


func _open_lantern(id: String) -> void:
	_mode = M_HUB
	_hub_kind = HUB_LANTERN
	_page = "level"
	_lantern_id = id
	_modal = ""
	_press_id = ""
	_press_index = -2
	_note_t = 0.0
	Game.ui_open = true
	queue_redraw()


func _on_dialogue_requested(npc_id: String) -> void:
	if _mode != M_NONE:
		return
	var story = Game.story
	if story == null or not is_instance_valid(story):
		return
	var conv: Dictionary = story.conversation(npc_id)
	if conv.is_empty():
		return
	var lines: Array = conv.get("lines", [])
	var choices: Array = conv.get("choices", [])
	if lines.is_empty() and choices.is_empty():
		return
	_conv = conv
	_line = 0
	_chars = 0.0
	_mode = M_DIALOGUE
	_press_id = ""
	_press_index = -2
	Game.ui_open = true
	Game.dialogue_npc = npc_id
	var pl = Game.player
	if pl != null and is_instance_valid(pl):
		pl.call("set_frozen", true)
	_face_npc(npc_id)
	Game.sfx("ui_select", -6.0)
	queue_redraw()


func _face_npc(npc_id: String) -> void:
	var pl = Game.player
	if pl == null or not is_instance_valid(pl):
		return
	var kael: Node3D = pl as Node3D
	if kael == null:
		return
	for n in get_tree().get_nodes_in_group("npc"):
		var npc: Node3D = n as Node3D
		if npc == null:
			continue
		if str(npc.get("npc_id")) != npc_id:
			continue
		var d: Vector3 = npc.global_position - kael.global_position
		d.y = 0.0
		if d.length() > 0.05:
			kael.rotation.y = atan2(-d.x, -d.z)
		return


func _end_dialogue() -> void:
	_conv = {}
	_mode = M_NONE
	Game.ui_open = false
	Game.dialogue_npc = ""
	var pl = Game.player
	if pl != null and is_instance_valid(pl):
		pl.call("set_frozen", false)
	Game.sfx("ui_back", -6.0)
	queue_redraw()


func _leave_hub() -> void:
	if _hub_kind == HUB_LANTERN:
		Game.end_rest()
	else:
		get_tree().paused = false
	_mode = M_NONE
	_modal = ""
	Game.ui_open = false
	Game.sfx("ui_back", -4.0)
	queue_redraw()


# ------------------------------------------------------------------ per frame

func _process(delta: float) -> void:
	_clock += delta
	if _note_t > 0.0:
		_note_t -= delta
	if _lantern_wait > 0.0:
		_lantern_wait -= delta
		if _lantern_wait <= 0.0:
			_lantern_wait = -1.0
			if _mode == M_NONE:
				_open_lantern(_pending_lantern)
	if _travel_phase != 0:
		_tick_travel(delta)
	if _mode == M_DIALOGUE:
		var lines: Array = _conv.get("lines", [])
		if _line < lines.size():
			_chars += TYPE_SPEED * delta
	elif _mode == M_ENDING:
		_ending_t += delta
	var open_now: bool = _mode != M_NONE
	if open_now or _was_open:
		queue_redraw()
	_was_open = open_now


func _tick_travel(delta: float) -> void:
	_travel_t -= delta
	var cut = Game.cutscene
	if _travel_phase == 1:
		if _travel_t <= 0.0:
			Game.fast_travel(_travel_id)
			_lantern_id = _travel_id
			_page = "level"
			_travel_phase = 2
			_travel_t = 0.45
	elif _travel_phase == 2:
		if _travel_t <= 0.0:
			if cut != null and is_instance_valid(cut):
				cut.call("fade_to", 0.0, TRAVEL_IN)
			_travel_phase = 3
			_travel_t = TRAVEL_IN
	elif _travel_phase == 3:
		if _travel_t <= 0.0:
			_travel_phase = 0


# ------------------------------------------------------------------ input

func _input(event: InputEvent) -> void:
	if _mode == M_NONE:
		if _press_index != -2:
			_forget_press()
		return
	if event is InputEventScreenTouch:
		var st: InputEventScreenTouch = event as InputEventScreenTouch
		_touch_seen = true
		_adopt_touch(st.index)
		if st.pressed:
			_press(st.position, st.index)
		else:
			_release(st.position, st.index)
	elif event is InputEventScreenDrag:
		var sd: InputEventScreenDrag = event as InputEventScreenDrag
		_touch_seen = true
		_adopt_touch(sd.index)
		_drag(sd.position, sd.index)
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT or mb.device == EMULATED_DEVICE or _touch_seen:
			return  # not a real mouse: the copy of a touch (the touch itself does the work)
		if mb.pressed:
			_press(mb.position, -1)
		else:
			_release(mb.position, -1)
	elif event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		if mm.device == EMULATED_DEVICE or _touch_seen:
			return
		_drag(mm.position, -1)


## A mouse press that came first and was then followed by the touch it was copied from belongs to that finger.
func _adopt_touch(index: int) -> void:
	if _press_index == -1:
		_press_index = index


func _blocked() -> bool:
	return busy or _travel_phase != 0 or _lantern_wait > 0.0


func _forget_press() -> void:
	_press_index = -2
	_press_id = ""
	_drag_id = ""


func _press(pos: Vector2, idx: int) -> void:
	if _press_index != -2:
		if Time.get_ticks_msec() - _press_ms < PRESS_STALE_MS:
			return
		_forget_press()
	if _blocked():
		return
	_press_index = idx
	_press_ms = Time.get_ticks_msec()
	_press_id = _hit_at(pos)
	if _press_id.begins_with("slider:"):
		_drag_id = _press_id
		_slider_move(pos.x)


func _drag(pos: Vector2, idx: int) -> void:
	if idx != _press_index or _drag_id == "":
		return
	_slider_move(pos.x)


func _release(pos: Vector2, idx: int) -> void:
	if idx != _press_index:
		return
	_press_index = -2
	var started: String = _press_id
	_press_id = ""
	if _drag_id != "":
		_drag_id = ""
		Game.apply_settings()
		Game.save_settings()
		Game.sfx("ui_move", -4.0)
		return
	if _blocked():
		return
	var id: String = _hit_at(pos)
	if started == "":
		if id == "":
			_background_tap()
	elif id == started:
		_activate(id)


func _hit_at(pos: Vector2) -> String:
	for i in range(_hits.size() - 1, -1, -1):
		var h: Dictionary = _hits[i]
		var r: Rect2 = h["rect"]
		if UI.in_rect(pos, r):
			return str(h["id"])
	return ""


## Centre of a button that is on screen right now (the automated test taps it), or (-1, -1).
func hit_center(id: String) -> Vector2:
	var info: Dictionary = _hit_info(id)
	if info.is_empty():
		return Vector2(-1.0, -1.0)
	var r: Rect2 = info["rect"]
	return r.position + r.size * 0.5


func _hit_info(id: String) -> Dictionary:
	for i in range(_hits.size() - 1, -1, -1):
		var h: Dictionary = _hits[i]
		if str(h["id"]) == id:
			return h
	return {}


func _slider_move(x: float) -> void:
	var info: Dictionary = _hit_info(_drag_id)
	if info.is_empty():
		return
	var tx: float = float(info["tx"])
	var tw: float = float(info["tw"])
	var lo: float = float(info["lo"])
	var hi: float = float(info["hi"])
	var ratio: float = clampf((x - tx) / maxf(tw, 1.0), 0.0, 1.0)
	var key: String = _drag_id.get_slice(":", 1)
	Game.settings[key] = snappedf(lo + (hi - lo) * ratio, 0.01)
	Game.apply_settings()


func _background_tap() -> void:
	if _mode == M_DIALOGUE:
		_dialogue_tap()


func _activate(id: String) -> void:
	if _modal != "":
		if id == "modal:yes":
			_modal_yes()
		elif id == "modal:no":
			_modal = ""
			Game.sfx("ui_back", -4.0)
		return
	if _settings_action(id):
		return
	if _mode == M_TITLE:
		_title_action(id)
	elif _mode == M_HUB:
		_hub_action(id)
	elif _mode == M_DIALOGUE:
		if id.begins_with("choice:"):
			_choose(int(id.get_slice(":", 1)))
	elif _mode == M_ENDING:
		_ending_action(id)


func _settings_action(id: String) -> bool:
	if id.begins_with("quality:"):
		Game.settings["quality"] = int(id.get_slice(":", 1))
		Game.apply_settings()
		Game.save_settings()
		Game.sfx("ui_select", -4.0)
		return true
	if id.begins_with("lang:"):
		LOC.set_lang(id.get_slice(":", 1))
		Game.sfx("ui_select", -4.0)
		queue_redraw()
		return true
	if id == "fps":
		Game.settings["fps"] = not bool(Game.settings.get("fps", true))
		Game.save_settings()
		Game.sfx("ui_select", -4.0)
		return true
	return false


func _title_action(id: String) -> void:
	if id == "title:continue":
		if _save_info.is_empty():
			Game.sfx("deny", -4.0)
			return
		busy = true
		Game.sfx("ui_select", -2.0)
		continue_requested.emit()
	elif id == "title:new":
		if _save_info.is_empty():
			busy = true
			Game.sfx("ui_select", -2.0)
			new_game_requested.emit()
		else:
			_modal = "newgame"
			Game.sfx("ui_move", -4.0)
	elif id == "title:settings":
		_title_page = "settings"
		Game.sfx("ui_move", -4.0)
	elif id == "title:back":
		_title_page = ""
		Game.sfx("ui_back", -4.0)


func _hub_action(id: String) -> void:
	if id.begins_with("hub:"):
		var key: String = id.get_slice(":", 1)
		if key == "resume" or key == "leave":
			_leave_hub()
		elif key == "quit":
			_modal = "quit"
			Game.sfx("ui_move", -4.0)
		else:
			_page = key
			Game.sfx("ui_move", -4.0)
	elif id.begins_with("stat:"):
		_try_level(id.get_slice(":", 1))
	elif id == "weapon":
		_try_weapon()
	elif id.begins_with("travel:"):
		_try_travel(id.get_slice(":", 1))


func _modal_yes() -> void:
	var which: String = _modal
	_modal = ""
	Game.sfx("ui_select", -3.0)
	if which == "newgame":
		busy = true
		new_game_requested.emit()
	elif which == "quit":
		Game.save_game()
		busy = true
		quit_to_title_requested.emit()


func _ending_action(id: String) -> void:
	if _ending_t < 2.0:
		return
	if id == "end:keep":
		_mode = M_NONE
		Game.ui_open = false
		Game.sfx("ui_back", -4.0)
		ending_choice.emit(false)
		queue_redraw()
	elif id == "end:title":
		busy = true
		Game.sfx("ui_select", -3.0)
		ending_choice.emit(true)


func _say(text: String, good: bool) -> void:
	_note = text
	_note_good = good
	_note_t = 2.2


func _try_level(stat: String) -> void:
	if Game.level_up(stat):
		_say("Your resolve hardens. Level " + str(Game.level) + ".", true)
		return
	Game.sfx("deny", -4.0)
	if int(Game.stats.get(stat, 0)) >= DATA.STAT_MAX:
		_say("This attribute cannot rise any further.", false)
	else:
		_say("Not enough Ash.", false)


func _try_weapon() -> void:
	if Game.weapon_level >= Game.WEAPON_MAX:
		Game.sfx("deny", -4.0)
		_say("The blade can be tempered no further.", false)
		return
	if Game.upgrade_weapon():
		_say("The blade is tempered. +" + str(Game.weapon_level), true)
		return
	Game.sfx("deny", -4.0)
	_say("Not enough Ash.", false)


func _try_travel(id: String) -> void:
	if _travel_phase != 0:
		return
	if not bool(Game.discovered.get(id, false)) or id == _lantern_id:
		Game.sfx("deny", -4.0)
		return
	_travel_id = id
	_travel_phase = 1
	_travel_t = TRAVEL_OUT + 0.05
	var cut = Game.cutscene
	if cut != null and is_instance_valid(cut):
		cut.call("fade_to", 1.0, TRAVEL_OUT)
	Game.sfx("ui_select", -3.0)


func _dialogue_tap() -> void:
	var lines: Array = _conv.get("lines", [])
	if _line < lines.size():
		var text: String = LOC.t(str(lines[_line]))
		if int(_chars) < text.length():
			_chars = float(text.length())
			return
		if _line < lines.size() - 1:
			_line += 1
			_chars = 0.0
			Game.sfx("ui_move", -8.0)
			return
	var choices: Array = _conv.get("choices", [])
	if choices.is_empty():
		_end_dialogue()


func _choose(index: int) -> void:
	var choices: Array = _conv.get("choices", [])
	if index < 0 or index >= choices.size():
		return
	var picked: Dictionary = choices[index]
	var action: String = str(picked.get("action", ""))
	Game.sfx("ui_select", -3.0)
	var follow: Dictionary = {}
	var story = Game.story
	if story != null and is_instance_valid(story):
		follow = story.choose(action)
	if follow.is_empty():
		_end_dialogue()
		return
	var lines: Array = follow.get("lines", [])
	var more: Array = follow.get("choices", [])
	if lines.is_empty() and more.is_empty():
		_end_dialogue()
		return
	_conv = follow
	_line = 0
	_chars = 0.0


func _dialogue_choices_visible() -> bool:
	var choices: Array = _conv.get("choices", [])
	if choices.is_empty():
		return false
	var lines: Array = _conv.get("lines", [])
	if lines.is_empty():
		return true
	if _line < lines.size() - 1:
		return false
	return int(_chars) >= LOC.t(str(lines[_line])).length()


# ------------------------------------------------------------------ small drawing helpers

func _fs(px: float) -> int:
	return int(round(px * _u))


func _t(x: float, y: float, text: String, px: float, color: Color) -> void:
	UI.shadow(self, _font, Vector2(x, y), text, _fs(px), color)


func _tr(x: float, y: float, text: String, px: float, color: Color) -> void:
	UI.right(self, _font, text, x, y, _fs(px), color)


func _tc(x: float, y: float, text: String, px: float, color: Color) -> void:
	UI.centered(self, _font, text, x, y, _fs(px), color)


## Draws a button and makes it tappable. `selected` highlights it (the current page of the menu).
func _button(rect: Rect2, label: String, id: String, px: float, enabled: bool = true, selected: bool = false) -> void:
	var hot: bool = selected or (enabled and _press_id == id)
	UI.button(self, _font, rect, label, _fs(px), hot, enabled)
	_hits.append({"rect": rect, "id": id})


func _rand01(i: int, salt: float) -> float:
	return fposmod(sin(float(i) * 12.9898 + salt * 78.233) * 43758.5453, 1.0)


func _fmt_time(seconds: float) -> String:
	var total: int = int(seconds)
	var hours: int = floori(float(total) / 3600.0)
	var minutes: int = floori(float(total - hours * 3600) / 60.0)
	return "%d:%02d" % [hours, minutes]


func _region_of(p: Vector2) -> String:
	var w = Game.world
	if w != null and is_instance_valid(w):
		return str(w.call("region_name_at", p.x, p.y))
	return ""


func _total_kills() -> int:
	var n: int = 0
	for k in Game.kills.keys():
		n += int(Game.kills[k])
	return n


func _read_save_info() -> void:
	_save_info = {}
	if not Game.has_save():
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(Game.SAVE_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var d: Dictionary = parsed
	var endings: Array = [false, false, false]
	var fl = d.get("flags", {})
	if typeof(fl) == TYPE_DICTIONARY:
		var fd: Dictionary = fl
		endings = [bool(fd.get("ending_dawn", false)), bool(fd.get("ending_ashes", false)), bool(fd.get("ending_crown", false))]
	var lantern_id: String = str(d.get("last_lantern", "cinder_hollow"))
	var lname: String = str(DATA.lantern(lantern_id).get("name", "Cinder Hollow"))
	_save_info = {
		"level": int(d.get("level", 1)),
		"lantern": lname,
		"time": float(d.get("play_time", 0.0)),
		"endings": endings,
	}


# ------------------------------------------------------------------ drawing

func _draw() -> void:
	_hits.clear()
	if _mode == M_NONE:
		return
	_font = ThemeDB.fallback_font
	if _font == null:
		return
	_u = clampf(size.y / 720.0, 0.5, 2.0)
	if _mode == M_TITLE:
		_draw_title()
	elif _mode == M_HUB:
		_draw_hub()
	elif _mode == M_DIALOGUE:
		_draw_dialogue()
	elif _mode == M_ENDING:
		_draw_ending()
	if _modal != "":
		_draw_modal()


func _draw_modal() -> void:
	_hits.clear()
	var u: float = _u
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.0, 0.0, 0.0, 0.62))
	var bw: float = minf(580.0 * u, size.x - 40.0 * u)
	var bh: float = 250.0 * u
	var r: Rect2 = Rect2((size.x - bw) * 0.5, (size.y - bh) * 0.5, bw, bh)
	UI.panel(self, r)
	var head: String = "BEGIN A NEW HUNT?"
	var body: String = "Your saved progress will be overwritten the next time the game saves."
	var yes: String = "BEGIN"
	var no: String = "CANCEL"
	if _modal == "quit":
		head = "QUIT TO TITLE?"
		body = "Your progress is saved. You will wake at the last lantern you rested at."
		yes = "QUIT"
		no = "STAY"
	_tc(r.position.x + bw * 0.5, r.position.y + 56.0 * u, head, 30.0, UI.GOLD)
	var lines: Array = UI.wrap(_font, body, _fs(21.0), bw - 70.0 * u)
	var ty: float = r.position.y + 100.0 * u
	for l in lines:
		_tc(r.position.x + bw * 0.5, ty, str(l), 21.0, UI.INK)
		ty += 28.0 * u
	var gap: float = 20.0 * u
	var bwid: float = (bw - 70.0 * u - gap) * 0.5
	var by: float = r.position.y + bh - 78.0 * u
	_button(Rect2(r.position.x + 35.0 * u, by, bwid, 56.0 * u), yes, "modal:yes", 24.0)
	_button(Rect2(r.position.x + 35.0 * u + bwid + gap, by, bwid, 56.0 * u), no, "modal:no", 24.0)


# ---------------------------------------------------------------- title screen

func _draw_title() -> void:
	var u: float = _u
	var w: float = size.x
	var h: float = size.y
	var a: float = clampf(_clock / 1.3, 0.0, 1.0)
	var bands: int = 12
	for i in bands:
		var f: float = float(i) / float(bands)
		var shade: float = 0.62 * (1.0 - f) * (1.0 - f)
		var bh: float = h * 0.5 / float(bands) + 1.0
		draw_rect(Rect2(0.0, h * 0.5 * f, w, bh), Color(0.0, 0.0, 0.0, shade))
		draw_rect(Rect2(0.0, h - h * 0.5 * f - bh, w, bh), Color(0.0, 0.0, 0.0, shade * 1.15))
	_draw_embers(a)
	if _title_page == "settings":
		_draw_title_settings()
		return
	var cx: float = w * 0.5
	var ty: float = h * 0.17
	UI.spaced(self, _font, "THE LAST", Vector2(cx, ty + 34.0 * u), _fs(36.0), Color(UI.INK.r, UI.INK.g, UI.INK.b, a), 16.0 * u)
	UI.spaced(self, _font, "HUNTER", Vector2(cx, ty + 138.0 * u), _fs(118.0), Color(UI.GOLD.r, UI.GOLD.g, UI.GOLD.b, a), 14.0 * u)
	var ly: float = ty + 168.0 * u
	var lc: Color = Color(UI.GOLD_DIM.r, UI.GOLD_DIM.g, UI.GOLD_DIM.b, a)
	draw_line(Vector2(cx - 230.0 * u, ly), Vector2(cx - 18.0 * u, ly), lc, 2.0)
	draw_line(Vector2(cx + 18.0 * u, ly), Vector2(cx + 230.0 * u, ly), lc, 2.0)
	var dm: float = 8.0 * u
	draw_colored_polygon(PackedVector2Array([Vector2(cx, ly - dm), Vector2(cx + dm, ly), Vector2(cx, ly + dm), Vector2(cx - dm, ly)]), Color(UI.GOLD.r, UI.GOLD.g, UI.GOLD.b, a))
	UI.spaced(self, _font, "A DARK FANTASY ACTION RPG", Vector2(cx, ly + 34.0 * u), _fs(19.0), Color(UI.INK_DIM.r, UI.INK_DIM.g, UI.INK_DIM.b, a), 6.0 * u)

	var bw: float = 400.0 * u
	var y: float = h * 0.585
	var has_save: bool = not _save_info.is_empty()
	var rc: Rect2 = Rect2(cx - bw * 0.5, y, bw, 78.0 * u)
	_button(rc, "", "title:continue", 26.0, has_save)
	var cc: Color = UI.INK if has_save else Color(0.45, 0.45, 0.45)
	_tc(cx, y + 34.0 * u, "CONTINUE", 27.0, cc)
	if has_save:
		var sub: String = LOC.f("Level {0}   -   {1}   -   {2}", [int(_save_info["level"]), str(_save_info["lantern"]), _fmt_time(float(_save_info["time"]))])
		_tc(cx, y + 60.0 * u, sub, 16.0, UI.GOLD_DIM)
	else:
		_tc(cx, y + 60.0 * u, "No saved hunt yet", 16.0, Color(0.45, 0.45, 0.45))
	y += 78.0 * u + 14.0 * u
	_button(Rect2(cx - bw * 0.5, y, bw, 62.0 * u), "NEW GAME", "title:new", 26.0)
	y += 62.0 * u + 14.0 * u
	_button(Rect2(cx - bw * 0.5, y, bw, 62.0 * u), "SETTINGS", "title:settings", 26.0)

	_t(24.0 * u, h - 22.0 * u, VERSION_TEXT, 16.0, UI.INK_DIM)
	var endings: Array = _save_info.get("endings", [false, false, false])
	var names: Array = ["DAWN", "ASHES", "CROWN"]
	var ex: float = w - 24.0 * u
	for i in range(2, -1, -1):
		var found: bool = bool(endings[i])
		var label: String = str(names[i])
		var col: Color = UI.GOLD if found else Color(0.4, 0.4, 0.4)
		_tr(ex, h - 22.0 * u, label, 16.0, col)
		var tw: float = UI.text_width(_font, label, _fs(16.0))
		var dc: Vector2 = Vector2(ex - tw - 14.0 * u, h - 28.0 * u)
		var dr: float = 6.0 * u
		var pts: PackedVector2Array = PackedVector2Array([dc + Vector2(0.0, -dr), dc + Vector2(dr, 0.0), dc + Vector2(0.0, dr), dc + Vector2(-dr, 0.0)])
		if found:
			draw_colored_polygon(pts, col)
		else:
			draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[0]]), col, 1.5)
		ex -= tw + 40.0 * u
	_tr(ex, h - 22.0 * u, "ENDINGS", 16.0, UI.INK_DIM)


func _draw_title_settings() -> void:
	var u: float = _u
	var w: float = size.x
	var h: float = size.y
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.0, 0.0, 0.0, 0.5))
	var pw: float = minf(900.0 * u, w - 60.0 * u)
	var ph: float = minf(600.0 * u, h - 80.0 * u)
	var r: Rect2 = Rect2((w - pw) * 0.5, (h - ph) * 0.5 - 10.0 * u, pw, ph)
	UI.panel(self, r)
	_page_settings(r)
	_button(Rect2(r.position.x + r.size.x * 0.5 - 130.0 * u, r.position.y + ph + 18.0 * u, 260.0 * u, 54.0 * u), "BACK", "title:back", 24.0)


func _draw_embers(a: float) -> void:
	for i in 34:
		var speed: float = 0.03 + 0.05 * _rand01(i, 1.0)
		var t: float = fposmod(_clock * speed + _rand01(i, 2.0), 1.0)
		var x: float = size.x * _rand01(i, 3.0) + sin(_clock * 0.7 + float(i)) * 18.0 * _u
		var y: float = size.y * (1.05 - t * 1.15)
		var rad: float = (1.2 + 2.2 * _rand01(i, 4.0)) * _u
		var fade: float = sin(t * PI)
		draw_circle(Vector2(x, y), rad, Color(1.0, 0.55 + 0.3 * _rand01(i, 5.0), 0.2, 0.6 * fade * a))


# ---------------------------------------------------------------- pause and lantern hub

func _draw_hub() -> void:
	var u: float = _u
	var w: float = size.x
	var h: float = size.y
	draw_rect(Rect2(0.0, 0.0, w, h), Color(0.0, 0.0, 0.0, 0.7))
	var m: float = 28.0 * u
	var top: float = 100.0 * u
	var kicker: String = "PAUSED"
	var title: String = "THE LAST HUNTER"
	if _hub_kind == HUB_LANTERN:
		kicker = "LANTERN"
		title = LOC.up(Game.lantern_name(_lantern_id))
	_t(m, 38.0 * u, kicker, 17.0, UI.GOLD_DIM)
	_t(m, 80.0 * u, title, 34.0, UI.GOLD)
	_tr(w - m, 52.0 * u, "ASH  " + UI.thousands(Game.ash), 28.0, UI.GOLD)
	_tr(w - m, 84.0 * u, "LEVEL " + str(Game.level), 20.0, UI.INK_DIM)
	draw_line(Vector2(m, top), Vector2(w - m, top), UI.GOLD_DIM, 2.0)

	var items: Array = PAUSE_ITEMS
	if _hub_kind == HUB_LANTERN:
		items = LANTERN_ITEMS
	var lw: float = 270.0 * u
	var bh: float = 56.0 * u
	var gap: float = 12.0 * u
	var by: float = top + 22.0 * u
	for i in items.size():
		var it: Array = items[i]
		var key: String = str(it[0])
		var rect: Rect2 = Rect2(m, by + float(i) * (bh + gap), lw, bh)
		_button(rect, str(it[1]), "hub:" + key, 24.0, true, key == _page)

	var px0: float = m + lw + 26.0 * u
	var pr: Rect2 = Rect2(px0, top + 22.0 * u, w - px0 - m, h - top - 22.0 * u - m)
	UI.panel(self, pr)
	if _page == "level":
		_page_level(pr)
	elif _page == "travel":
		_page_travel(pr)
	elif _page == "quests":
		_page_quests(pr)
	elif _page == "map":
		_page_map(pr)
	elif _page == "settings":
		_page_settings(pr)
	else:
		_page_status(pr)
	if _note_t > 0.0:
		var col: Color = UI.GOLD if _note_good else Color(1.0, 0.55, 0.45)
		col.a = clampf(_note_t / 0.5, 0.0, 1.0)
		_tc(pr.position.x + pr.size.x * 0.5, pr.position.y + pr.size.y - 14.0 * u, _note, 21.0, col)


func _kv(x: float, y: float, w: float, label: String, value: String, color: Color) -> void:
	_t(x, y, label, 20.0, UI.INK_DIM)
	_tr(x + w, y, value, 22.0, color)
	draw_line(Vector2(x, y + 9.0 * _u), Vector2(x + w, y + 9.0 * _u), Color(1.0, 1.0, 1.0, 0.07), 1.0)


func _page_status(r: Rect2) -> void:
	var u: float = _u
	var x: float = r.position.x + 26.0 * u
	var w: float = r.size.x - 52.0 * u
	var y: float = r.position.y + 18.0 * u
	_t(x, y + 28.0 * u, "KAEL, THE LAST HUNTER", 28.0, UI.GOLD)
	_tr(x + w, y + 28.0 * u, "LEVEL " + str(Game.level), 24.0, UI.INK)
	y += 62.0 * u
	var cw: float = w * 0.5 - 18.0 * u
	var x2: float = x + w * 0.5 + 18.0 * u
	var row: float = 38.0 * u
	_kv(x, y, cw, "HEALTH", str(int(Game.max_health())), UI.INK)
	_kv(x2, y, cw, "VIGOR", str(int(Game.stats.get("vigor", 10))), UI.INK)
	y += row
	_kv(x, y, cw, "STAMINA", str(int(Game.max_stamina())), UI.INK)
	_kv(x2, y, cw, "ENDURANCE", str(int(Game.stats.get("endurance", 10))), UI.INK)
	y += row
	_kv(x, y, cw, "DAMAGE", "x%.2f" % Game.damage_scale(), UI.INK)
	_kv(x2, y, cw, "STRENGTH", str(int(Game.stats.get("strength", 10))), UI.INK)
	y += row
	_kv(x, y, cw, "DAMAGE TAKEN", "x%.2f" % Game.damage_taken_scale(), UI.INK)
	_kv(x2, y, cw, "RESOLVE", str(int(Game.stats.get("resolve", 10))), UI.INK)
	y += row
	_kv(x, y, cw, "HUNTER'S BLADE", "+" + str(Game.weapon_level), UI.GOLD)
	_kv(x2, y, cw, "FLASKS", str(Game.flasks) + " / " + str(Game.flasks_max), UI.GOLD)
	y += row + 14.0 * u

	var tier: int = Game.corruption_tier()
	_t(x, y + 6.0 * u, "CORRUPTION", 20.0, UI.INK_DIM)
	_tr(x + w, y + 6.0 * u, LOC.f("{0}  {1}%", [str(TIER_NAMES[tier]), int(Game.corruption)]), 22.0, UI.BLIGHT)
	UI.bar(self, Rect2(x, y + 20.0 * u, w, 12.0 * u), Game.corruption / 100.0, UI.BLIGHT)
	for i in 3:
		var tx: float = x + w * float(i + 1) * 0.25
		draw_line(Vector2(tx, y + 18.0 * u), Vector2(tx, y + 34.0 * u), Color(1.0, 1.0, 1.0, 0.45), 2.0)
	_t(x, y + 62.0 * u, str(TIER_NOTES[tier]), 18.0, UI.INK_DIM)
	y += 92.0 * u

	var lit: int = 0
	for l in DATA.LANTERNS:
		var ld: Dictionary = l
		if bool(Game.discovered.get(str(ld["id"]), false)):
			lit += 1
	_kv(x, y, cw, "LANTERNS LIT", str(lit) + " / " + str(DATA.LANTERNS.size()), UI.INK)
	_kv(x2, y, cw, "TIME PLAYED", _fmt_time(Game.play_time), UI.INK)
	y += row
	_kv(x, y, cw, "FOES SLAIN", str(_total_kills()), UI.INK)
	_kv(x2, y, cw, "DEATHS", str(Game.deaths), UI.INK)
	y += row + 6.0 * u
	var story = Game.story
	if story != null and is_instance_valid(story):
		var obj: Dictionary = story.objective()
		_t(x, y + 6.0 * u, "OBJECTIVE", 20.0, UI.INK_DIM)
		_tr(x + w, y + 6.0 * u, str(obj.get("text", "")), 20.0, UI.GOLD)


func _page_level(r: Rect2) -> void:
	var u: float = _u
	var x: float = r.position.x + 22.0 * u
	var w: float = r.size.x - 44.0 * u
	var y: float = r.position.y + 18.0 * u
	var cost: int = Game.level_cost()
	var ink: Color = UI.INK
	if Game.ash < cost:
		ink = Color(1.0, 0.55, 0.45)
	_t(x, y + 26.0 * u, "ATTRIBUTES", 26.0, UI.GOLD)
	_tr(x + w, y + 26.0 * u, "Next level costs " + UI.thousands(cost) + " Ash", 21.0, ink)
	y += 46.0 * u
	var row_h: float = 72.0 * u
	for sid_v in DATA.STAT_IDS:
		var sid: String = str(sid_v)
		var value: int = int(Game.stats.get(sid, DATA.STAT_MIN))
		draw_rect(Rect2(x, y, w, row_h - 8.0 * u), Color(1.0, 1.0, 1.0, 0.045))
		_t(x + 16.0 * u, y + 28.0 * u, str(DATA.STAT_LABELS.get(sid, sid)), 24.0, UI.INK)
		_t(x + 16.0 * u, y + 51.0 * u, str(DATA.STAT_HINTS.get(sid, "")), 16.0, UI.INK_DIM)
		_tc(x + w * 0.44, y + 42.0 * u, str(value), 34.0, UI.GOLD)
		if value < DATA.STAT_MAX:
			_t(x + w * 0.50, y + 40.0 * u, str(STAT_GAIN.get(sid, "")), 18.0, UI.INK_DIM)
		else:
			_t(x + w * 0.50, y + 40.0 * u, "MAX", 18.0, UI.GOLD_DIM)
		_button(Rect2(x + w - 94.0 * u, y + 5.0 * u, 84.0 * u, row_h - 18.0 * u), "+", "stat:" + sid, 32.0, Game.can_level(sid))
		y += row_h
	# the blade
	draw_rect(Rect2(x, y, w, row_h - 8.0 * u), Color(1.0, 1.0, 1.0, 0.045))
	_t(x + 16.0 * u, y + 28.0 * u, "HUNTER'S BLADE", 24.0, UI.INK)
	_t(x + 16.0 * u, y + 51.0 * u, "Each level adds 9% damage", 16.0, UI.INK_DIM)
	_tc(x + w * 0.44, y + 42.0 * u, "+" + str(Game.weapon_level), 34.0, UI.GOLD)
	var wl: int = Game.weapon_level
	if wl >= Game.WEAPON_MAX:
		_t(x + w * 0.50, y + 40.0 * u, "MAX", 18.0, UI.GOLD_DIM)
		_button(Rect2(x + w - 164.0 * u, y + 5.0 * u, 154.0 * u, row_h - 18.0 * u), "MAX", "weapon", 22.0, false)
	else:
		_t(x + w * 0.50, y + 40.0 * u, "Next: " + UI.thousands(Game.weapon_cost()) + " Ash", 18.0, UI.INK_DIM)
		_button(Rect2(x + w - 164.0 * u, y + 5.0 * u, 154.0 * u, row_h - 18.0 * u), "TEMPER", "weapon", 22.0, Game.ash >= Game.weapon_cost())
	y += row_h + 8.0 * u
	var resist: int = int(round((1.0 - Game.damage_taken_scale()) * 100.0))
	var summary: String = "HEALTH %d      STAMINA %d      DAMAGE x%.2f      RESISTANCE %d%%" % [int(Game.max_health()), int(Game.max_stamina()), Game.damage_scale(), resist]
	_tc(x + w * 0.5, y + 22.0 * u, summary, 20.0, UI.INK)


func _page_travel(r: Rect2) -> void:
	var u: float = _u
	var x: float = r.position.x + 22.0 * u
	var w: float = r.size.x - 44.0 * u
	var y: float = r.position.y + 18.0 * u
	var lit: int = 0
	for l in DATA.LANTERNS:
		var ld: Dictionary = l
		if bool(Game.discovered.get(str(ld["id"]), false)):
			lit += 1
	_t(x, y + 26.0 * u, "FAST TRAVEL", 26.0, UI.GOLD)
	_tr(x + w, y + 26.0 * u, str(lit) + " / " + str(DATA.LANTERNS.size()) + " lanterns lit", 21.0, UI.INK_DIM)
	y += 52.0 * u
	var gap: float = 12.0 * u
	var bw: float = (w - gap) * 0.5
	var bh: float = 66.0 * u
	for i in DATA.LANTERNS.size():
		var d: Dictionary = DATA.LANTERNS[i]
		var id: String = str(d["id"])
		var col: int = i % 2
		var row: int = floori(float(i) / 2.0)
		var rect: Rect2 = Rect2(x + float(col) * (bw + gap), y + float(row) * (bh + gap), bw, bh)
		var known: bool = bool(Game.discovered.get(id, false))
		var here: bool = id == _lantern_id
		var enabled: bool = known and not here
		_button(rect, "", "travel:" + id, 20.0, enabled, here)
		var ink: Color = UI.INK if enabled else UI.INK_DIM
		if known:
			_t(rect.position.x + 16.0 * u, rect.position.y + 28.0 * u, str(d["name"]), 22.0, ink)
			var sub: String = _region_of(d["pos"])
			if here:
				sub = LOC.f("{0}   (you are here)", [sub])
			_t(rect.position.x + 16.0 * u, rect.position.y + 52.0 * u, sub, 15.0, UI.GOLD_DIM)
		else:
			_t(rect.position.x + 16.0 * u, rect.position.y + 28.0 * u, "? ? ?", 22.0, UI.INK_DIM)
			_t(rect.position.x + 16.0 * u, rect.position.y + 52.0 * u, "Not yet lit", 15.0, UI.INK_DIM)


func _page_quests(r: Rect2) -> void:
	var u: float = _u
	var x: float = r.position.x + 22.0 * u
	var w: float = r.size.x - 44.0 * u
	var y: float = r.position.y + 18.0 * u
	_t(x, y + 26.0 * u, "QUEST LOG", 26.0, UI.GOLD)
	y += 46.0 * u
	var qlog: Array = []
	var story = Game.story
	if story != null and is_instance_valid(story):
		qlog = story.quest_log()
	if qlog.is_empty():
		_tc(x + w * 0.5, y + 120.0 * u, "No tasks yet. Speak with the people of the Ashen lands.", 22.0, UI.INK_DIM)
		return
	var active: Array = []
	var done: Array = []
	for q in qlog:
		var qd: Dictionary = q
		if int(qd.get("state", 1)) == 3:
			done.append(qd)
		else:
			active.append(qd)
	var avail: float = r.position.y + r.size.y - 40.0 * u - y
	var inner_w: float = w - 32.0 * u
	var heights: Array = []
	var show_desc: bool = true
	for _pass in 2:
		heights = []
		var total: float = 34.0 * u * float(done.size())
		for qd2 in active:
			var qq: Dictionary = qd2
			var hh: float = 74.0 * u
			if show_desc:
				var dl: Array = UI.wrap(_font, str(qq["desc"]), _fs(18.0), inner_w)
				hh += 23.0 * u * float(dl.size())
			heights.append(hh)
			total += hh + 8.0 * u
		if total <= avail:
			break
		show_desc = false
	for i in active.size():
		var qa: Dictionary = active[i]
		var ch: float = float(heights[i])
		var ready: bool = bool(qa.get("ready", false))
		draw_rect(Rect2(x, y, w, ch), Color(1.0, 1.0, 1.0, 0.045))
		var edge: Color = UI.GOLD_DIM
		if ready:
			edge = UI.GOLD
		draw_rect(Rect2(x, y, 4.0 * u, ch), edge)
		_t(x + 18.0 * u, y + 29.0 * u, str(qa["title"]), 24.0, UI.GOLD)
		var tag: String = "IN PROGRESS"
		if ready:
			tag = LOC.f("RETURN TO {0}", [LOC.up(str(qa["giver"]))])
		_tr(x + w - 16.0 * u, y + 28.0 * u, tag, 17.0, UI.INK if ready else UI.INK_DIM)
		if show_desc:
			var dlines: Array = UI.wrap(_font, str(qa["desc"]), _fs(18.0), inner_w)
			var dy: float = y + 54.0 * u
			for dline in dlines:
				UI.para_line(self, _font, x + 18.0 * u, dy, inner_w, str(dline), _fs(18.0), UI.INK_DIM)
				dy += 23.0 * u
		var py: float = y + ch - 16.0 * u
		var prog: int = int(qa.get("progress", 0))
		var need_n: int = maxi(1, int(qa.get("need", 1)))
		UI.bar(self, Rect2(x + 18.0 * u, py - 11.0 * u, 150.0 * u, 10.0 * u), float(prog) / float(need_n), edge)
		_t(x + 184.0 * u, py, LOC.f("{0}: {1} / {2}", [str(qa["goal"]), prog, need_n]), 17.0, UI.INK)
		_tr(x + w - 16.0 * u, py, LOC.f("Reward: {0}", [str(qa["reward"])]), 17.0, UI.INK_DIM)
		y += ch + 8.0 * u
	for qd3 in done:
		var qf: Dictionary = qd3
		var cy: float = y + 22.0 * u
		draw_polyline(PackedVector2Array([Vector2(x + 14.0 * u, cy - 4.0 * u), Vector2(x + 22.0 * u, cy + 4.0 * u), Vector2(x + 36.0 * u, cy - 11.0 * u)]), UI.GOLD_DIM, 3.0)
		_t(x + 50.0 * u, cy + 5.0 * u, LOC.f("{0}  -  complete", [str(qf["title"])]), 19.0, UI.INK_DIM)
		y += 34.0 * u


# ---------------------------------------------------------------- settings

func _slider_row(x: float, y: float, w: float, label: String, key: String, lo: float, hi: float, value: float, value_text: String) -> void:
	var u: float = _u
	_t(x, y + 34.0 * u, label, 23.0, UI.INK)
	var tx: float = x + w * 0.32
	var tw: float = w * 0.48
	var ty: float = y + 24.0 * u
	var th: float = 10.0 * u
	var ratio: float = clampf((value - lo) / maxf(hi - lo, 0.0001), 0.0, 1.0)
	draw_rect(Rect2(tx - 2.0, ty - 2.0, tw + 4.0, th + 4.0), Color(0.0, 0.0, 0.0, 0.75))
	draw_rect(Rect2(tx, ty, tw * ratio, th), UI.GOLD_DIM)
	var knob: Vector2 = Vector2(tx + tw * ratio, ty + th * 0.5)
	var active: bool = _drag_id == "slider:" + key
	draw_circle(knob, 17.0 * u, Color(0.05, 0.04, 0.03, 0.9))
	draw_circle(knob, 13.0 * u, UI.GOLD if active else UI.INK)
	_tr(x + w, y + 34.0 * u, value_text, 22.0, UI.GOLD)
	_hits.append({
		"rect": Rect2(tx - 20.0 * u, y, tw + 40.0 * u, 62.0 * u), "id": "slider:" + key,
		"tx": tx, "tw": tw, "lo": lo, "hi": hi,
	})


func _page_settings(r: Rect2) -> void:
	var u: float = _u
	var x: float = r.position.x + 26.0 * u
	var w: float = r.size.x - 52.0 * u
	var y: float = r.position.y + 16.0 * u
	_t(x, y + 28.0 * u, "SETTINGS", 26.0, UI.GOLD)
	y += 46.0 * u
	var music: float = float(Game.settings.get("music", 0.8))
	var sfx: float = float(Game.settings.get("sfx", 1.0))
	var sens: float = float(Game.settings.get("sens", 1.0))
	_slider_row(x, y, w, "MUSIC", "music", 0.0, 1.0, music, str(int(round(music * 100.0))) + "%")
	y += 60.0 * u
	_slider_row(x, y, w, "SOUND EFFECTS", "sfx", 0.0, 1.0, sfx, str(int(round(sfx * 100.0))) + "%")
	y += 60.0 * u
	_slider_row(x, y, w, "CAMERA SPEED", "sens", 0.4, 2.0, sens, "%.1fx" % sens)
	y += 66.0 * u
	_t(x, y + 26.0 * u, "QUALITY", 23.0, UI.INK)
	var cur: int = int(Game.settings.get("quality", 0))
	var qx: float = x + w * 0.32
	var qw: float = w * 0.68
	var qgap: float = 8.0 * u
	var qb: float = (qw - qgap * 4.0) / 5.0
	for i in 5:
		var rect: Rect2 = Rect2(qx + float(i) * (qb + qgap), y, qb, 44.0 * u)
		_button(rect, str(QUALITY_NAMES[i]), "quality:" + str(i), 16.0, true, cur == i)
	y += 56.0 * u
	_t(x, y + 18.0 * u, "AUTO lowers or raises the picture resolution to keep the game smooth.", 16.0, UI.INK_DIM)
	y += 40.0 * u
	_t(x, y + 26.0 * u, "SHOW FPS", 23.0, UI.INK)
	var on: bool = bool(Game.settings.get("fps", true))
	var fl: String = "ON" if on else "OFF"
	_button(Rect2(x + w * 0.32, y, 130.0 * u, 44.0 * u), fl, "fps", 20.0, true, on)
	_t(x + w * 0.58, y + 26.0 * u, "LANGUAGE", 23.0, UI.INK)
	var lbx: float = x + w * 0.76
	var lbw: float = (x + w - lbx - 8.0 * u) * 0.5
	_button(Rect2(lbx, y, lbw, 44.0 * u), "فارسی", "lang:fa", 20.0, true, LOC.is_fa())
	_button(Rect2(lbx + lbw + 8.0 * u, y, lbw, 44.0 * u), "English", "lang:en", 20.0, true, not LOC.is_fa())
	y += 62.0 * u
	draw_line(Vector2(x, y), Vector2(x + w, y), Color(1.0, 1.0, 1.0, 0.1), 1.0)
	y += 8.0 * u
	_t(x, y + 22.0 * u, "CONTROLS", 20.0, UI.GOLD_DIM)
	var help: String = "Left thumb moves. Drag the right side to turn the camera. ATTACK and HEAVY chain combos, DODGE rolls through blows, LOCK targets the nearest foe, FLASK heals, BLIGHT unleashes the Surge (it feeds the Corruption). SPRINT runs (it uses stamina)."
	var lines: Array = UI.wrap(_font, help, _fs(16.0), w)
	var hy: float = y + 48.0 * u
	for l in lines:
		UI.para_line(self, _font, x, hy, w, str(l), _fs(16.0), UI.INK_DIM)
		hy += 21.0 * u


# ---------------------------------------------------------------- map

func _ensure_map() -> void:
	if _map_tex != null:
		return
	var world = Game.world
	if world == null or not is_instance_valid(world):
		return
	var n: int = MAP_CELLS
	var img: Image = Image.create(n, n, false, Image.FORMAT_RGB8)
	var half: float = DATA.WORLD_HALF
	for j in n:
		for i in n:
			var x: float = -half + (float(i) + 0.5) / float(n) * half * 2.0
			var z: float = -half + (float(j) + 0.5) / float(n) * half * 2.0
			var ri: int = int(world.call("region_index_at", x, z))
			var hgt: float = float(world.call("ground_height", x, z))
			var reg: Dictionary = DATA.REGIONS[ri]
			var c1: Color = reg["ground"]
			var c2: Color = reg["ground2"]
			var col: Color = c1.lerp(c2, 0.35)
			var shade: float = clampf(0.8 + hgt * 0.012, 0.55, 1.3)
			col = Color(minf(col.r * shade, 1.0), minf(col.g * shade, 1.0), minf(col.b * shade, 1.0))
			if hgt < DATA.WATER_Y - 0.05:
				col = Color(0.16, 0.26, 0.32)
			img.set_pixel(i, j, col)
	_map_tex = ImageTexture.create_from_image(img)


func _map_point(mr: Rect2, x: float, z: float) -> Vector2:
	var half: float = DATA.WORLD_HALF
	return mr.position + Vector2((x + half) / (half * 2.0), (z + half) / (half * 2.0)) * mr.size.x


func _diamond(c: Vector2, s: float, color: Color, filled: bool) -> void:
	var pts: PackedVector2Array = PackedVector2Array([c + Vector2(0.0, -s), c + Vector2(s, 0.0), c + Vector2(0.0, s), c + Vector2(-s, 0.0)])
	if filled:
		draw_colored_polygon(pts, color)
		draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[0]]), Color(0.0, 0.0, 0.0, 0.8), 1.5)
	else:
		draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[0]]), color, 2.0)


func _page_map(r: Rect2) -> void:
	_ensure_map()
	var u: float = _u
	var pad: float = 16.0 * u
	var side: float = minf(r.size.x - pad * 2.0, r.size.y - pad * 2.0)
	var mr: Rect2 = Rect2(r.position.x + (r.size.x - side) * 0.5, r.position.y + pad, side, side)
	if _map_tex != null:
		draw_texture_rect(_map_tex, mr, false)
	else:
		draw_rect(mr, Color(0.1, 0.1, 0.12))
	draw_rect(mr, UI.GOLD_DIM, false, 2.0)
	_tc(mr.position.x + side * 0.5, mr.position.y + 22.0 * u, "N", 18.0, Color(1.0, 1.0, 1.0, 0.8))
	for rg in DATA.REGIONS:
		var rd: Dictionary = rg
		var rc: Vector2 = rd["center"]
		var rp: Vector2 = _map_point(mr, rc.x, rc.y)
		_tc(rp.x, rp.y, str(rd["name"]), 14.0, Color(1.0, 1.0, 1.0, 0.5))
	# lanterns that have been lit
	var lit: int = 0
	for l in DATA.LANTERNS:
		var ld: Dictionary = l
		if not bool(Game.discovered.get(str(ld["id"]), false)):
			continue
		lit += 1
		var lp: Vector2 = ld["pos"]
		var p: Vector2 = _map_point(mr, lp.x, lp.y)
		var here: bool = str(ld["id"]) == _lantern_id and _hub_kind == HUB_LANTERN
		_diamond(p, 7.0 * u, UI.GOLD, true)
		if here:
			draw_arc(p, 12.0 * u, 0.0, TAU, 20, Color(1.0, 0.95, 0.7, 0.9), 2.0)
		_t(p.x + 11.0 * u, p.y + 5.0 * u, str(ld["name"]), 14.0, UI.INK)
	# people Kael has met
	for n in DATA.NPCS:
		var nd: Dictionary = n
		if not Game.has_flag("met_" + str(nd["id"])):
			continue
		var np: Vector2 = nd["pos"]
		var npp: Vector2 = _map_point(mr, np.x, np.y)
		draw_circle(npp, 5.0 * u, Color(0.45, 0.8, 0.85))
		draw_arc(npp, 5.0 * u, 0.0, TAU, 14, Color(0.0, 0.0, 0.0, 0.8), 1.5)
	# the Ash Kael dropped
	if Game.lost_ash > 0:
		var lap: Vector2 = _map_point(mr, Game.lost_pos.x, Game.lost_pos.z)
		draw_line(lap + Vector2(-6.0, -6.0) * u, lap + Vector2(6.0, 6.0) * u, UI.BLOOD, 3.0)
		draw_line(lap + Vector2(-6.0, 6.0) * u, lap + Vector2(6.0, -6.0) * u, UI.BLOOD, 3.0)
	# the objective
	var story = Game.story
	if story != null and is_instance_valid(story):
		var obj: Dictionary = story.objective()
		if bool(obj.get("has_pos", false)):
			var op: Vector3 = obj["pos"]
			var opp: Vector2 = _map_point(mr, op.x, op.z)
			var pulse: float = 0.5 + 0.5 * sin(_clock * 4.0)
			draw_arc(opp, (11.0 + 5.0 * pulse) * u, 0.0, TAU, 24, Color(1.0, 0.85, 0.4, 0.9), 3.0)
			draw_circle(opp, 4.0 * u, Color(1.0, 0.85, 0.4))
	# Kael
	var pl = Game.player
	if pl != null and is_instance_valid(pl):
		var kp: Vector3 = pl.global_position
		var kyaw: float = float(pl.rotation.y)
		var kc: Vector2 = _map_point(mr, kp.x, kp.z)
		var fwd: Vector2 = Vector2(-sin(kyaw), -cos(kyaw))
		var perp: Vector2 = Vector2(-fwd.y, fwd.x)
		var tri: PackedVector2Array = PackedVector2Array([kc + fwd * 13.0 * u, kc - fwd * 8.0 * u + perp * 8.0 * u, kc - fwd * 8.0 * u - perp * 8.0 * u])
		draw_colored_polygon(tri, Color(1.0, 1.0, 1.0))
		draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[0]]), Color(0.0, 0.0, 0.0, 0.9), 2.0)
	# the two side columns: where Kael is, and the legend
	var lx: float = r.position.x + 20.0 * u
	var colw: float = mr.position.x - r.position.x - 30.0 * u
	if colw > 110.0 * u:
		_t(lx, r.position.y + 48.0 * u, "YOU ARE IN", 15.0, UI.INK_DIM)
		var here_name: String = ""
		if pl != null and is_instance_valid(pl):
			var pp: Vector3 = pl.global_position
			here_name = _region_of(Vector2(pp.x, pp.z))
		var rl: Array = UI.wrap(_font, here_name, _fs(20.0), colw)
		var ry: float = r.position.y + 74.0 * u
		for rline in rl:
			_t(lx, ry, str(rline), 20.0, UI.GOLD)
			ry += 25.0 * u
		_t(lx, ry + 18.0 * u, str(lit) + " / " + str(DATA.LANTERNS.size()) + " lanterns", 17.0, UI.INK)
	var gx: float = mr.position.x + side + 20.0 * u
	if r.position.x + r.size.x - gx > 110.0 * u:
		var gy: float = r.position.y + 48.0 * u
		_t(gx, gy, "LEGEND", 15.0, UI.INK_DIM)
		gy += 32.0 * u
		_diamond(Vector2(gx + 8.0 * u, gy - 6.0 * u), 7.0 * u, UI.GOLD, true)
		_t(gx + 26.0 * u, gy, "Lantern", 17.0, UI.INK)
		gy += 30.0 * u
		draw_circle(Vector2(gx + 8.0 * u, gy - 6.0 * u), 5.0 * u, Color(0.45, 0.8, 0.85))
		_t(gx + 26.0 * u, gy, "Person", 17.0, UI.INK)
		gy += 30.0 * u
		draw_arc(Vector2(gx + 8.0 * u, gy - 6.0 * u), 8.0 * u, 0.0, TAU, 16, Color(1.0, 0.85, 0.4), 3.0)
		_t(gx + 26.0 * u, gy, "Objective", 17.0, UI.INK)
		gy += 30.0 * u
		draw_colored_polygon(PackedVector2Array([Vector2(gx + 8.0 * u, gy - 14.0 * u), Vector2(gx + 15.0 * u, gy), Vector2(gx + 1.0 * u, gy)]), Color(1.0, 1.0, 1.0))
		_t(gx + 26.0 * u, gy, "You", 17.0, UI.INK)
		gy += 30.0 * u
		draw_line(Vector2(gx + 2.0 * u, gy - 12.0 * u), Vector2(gx + 14.0 * u, gy), UI.BLOOD, 3.0)
		draw_line(Vector2(gx + 2.0 * u, gy), Vector2(gx + 14.0 * u, gy - 12.0 * u), UI.BLOOD, 3.0)
		_t(gx + 26.0 * u, gy, "Lost Ash", 17.0, UI.INK)


# ---------------------------------------------------------------- dialogue

func _draw_dialogue() -> void:
	var u: float = _u
	var lines: Array = _conv.get("lines", [])
	var text: String = ""
	if _line < lines.size():
		text = str(lines[_line])
	var text_len: int = LOC.t(text).length()
	var box_w: float = minf(size.x - 56.0 * u, 1040.0 * u)
	var wrapped: Array = UI.wrap(_font, text, _fs(23.0), box_w - 52.0 * u)
	var line_h: float = 31.0 * u
	var box_h: float = maxf(150.0 * u, 88.0 * u + line_h * float(wrapped.size()) + 18.0 * u)
	var bx: float = (size.x - box_w) * 0.5
	var by: float = size.y - box_h - 24.0 * u
	draw_rect(Rect2(0.0, by - 80.0 * u, size.x, size.y - by + 80.0 * u), Color(0.0, 0.0, 0.0, 0.3))
	UI.panel(self, Rect2(bx, by, box_w, box_h))
	var who: String = LOC.up(str(_conv.get("name", "")))
	var role: String = str(_conv.get("title", ""))
	if LOC.is_fa():
		_tr(bx + box_w - 26.0 * u, by + 38.0 * u, who, 27.0, UI.GOLD)
		if role != "":
			_tr(bx + box_w - 26.0 * u - UI.text_width(_font, who, _fs(27.0)) - 18.0 * u, by + 38.0 * u, role, 17.0, UI.GOLD_DIM)
	else:
		_t(bx + 26.0 * u, by + 38.0 * u, who, 27.0, UI.GOLD)
		if role != "":
			_t(bx + 26.0 * u + UI.text_width(_font, who, _fs(27.0)) + 18.0 * u, by + 38.0 * u, role, 17.0, UI.GOLD_DIM)
	draw_line(Vector2(bx + 22.0 * u, by + 52.0 * u), Vector2(bx + box_w - 22.0 * u, by + 52.0 * u), Color(0.52, 0.43, 0.24, 0.55), 1.5)
	var shown: int = int(_chars)
	var ty: float = by + 88.0 * u
	for l in wrapped:
		if shown <= 0:
			break
		var ls: String = str(l)
		UI.para_line(self, _font, bx + 26.0 * u, ty, box_w - 52.0 * u, ls.substr(0, mini(shown, ls.length())), _fs(23.0), UI.INK)
		shown -= ls.length() + 1
		ty += line_h
	var finished: bool = int(_chars) >= text_len
	if finished and not _dialogue_choices_visible():
		var blink: float = 0.55 + 0.45 * sin(_clock * 5.0)
		var tp: Vector2 = Vector2(bx + box_w - 38.0 * u, by + box_h - 28.0 * u)
		draw_colored_polygon(PackedVector2Array([tp + Vector2(-9.0, -6.0) * u, tp + Vector2(9.0, -6.0) * u, tp + Vector2(0.0, 7.0) * u]), Color(UI.GOLD.r, UI.GOLD.g, UI.GOLD.b, blink))
	if _dialogue_choices_visible():
		var choices: Array = _conv.get("choices", [])
		var cw: float = minf(560.0 * u, box_w)
		var chh: float = 54.0 * u
		var cy: float = by - 16.0 * u - chh
		for i in range(choices.size() - 1, -1, -1):
			var picked: Dictionary = choices[i]
			_button(Rect2(bx + box_w - cw, cy, cw, chh), str(picked.get("label", "...")), "choice:" + str(i), 22.0)
			cy -= chh + 10.0 * u


# ---------------------------------------------------------------- ending

func _draw_ending() -> void:
	var u: float = _u
	var w: float = size.x
	var h: float = size.y
	var a: float = clampf(_ending_t / 1.4, 0.0, 1.0)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.0, 0.0, 0.0, 0.84 * a))
	var info: Dictionary = ENDINGS.get(_ending_kind, ENDINGS["ashes"])
	var col: Color = info["color"]
	col.a = a
	var cx: float = w * 0.5
	UI.spaced(self, _font, "THE END", Vector2(cx, h * 0.15), _fs(28.0), Color(0.85, 0.8, 0.7, a), 14.0 * u)
	UI.spaced(self, _font, str(info["title"]), Vector2(cx, h * 0.15 + 82.0 * u), _fs(66.0), col, 10.0 * u)
	var lines: Array = UI.wrap(_font, str(info["text"]), _fs(22.0), minf(w - 80.0 * u, 760.0 * u))
	var y: float = h * 0.15 + 134.0 * u
	for l in lines:
		_tc(cx, y, str(l), 22.0, Color(UI.INK.r, UI.INK.g, UI.INK.b, a))
		y += 30.0 * u
	y += 20.0 * u
	var found: int = 0
	for k in ["ending_dawn", "ending_ashes", "ending_crown"]:
		if Game.has_flag(str(k)):
			found += 1
	var rows: Array = [
		["ENDINGS FOUND", str(found) + " / 3"],
		["TIME PLAYED", _fmt_time(Game.play_time)],
		["FOES SLAIN", str(_total_kills())],
		["DEATHS", str(Game.deaths)],
		["LEVEL", str(Game.level)],
		["CORRUPTION", str(int(Game.corruption)) + "%"],
	]
	var cw: float = minf(420.0 * u, w * 0.4)
	for i in rows.size():
		var rw: Array = rows[i]
		var colx: float = cx - cw - 20.0 * u if i % 2 == 0 else cx + 20.0 * u
		var rowy: float = y + float(floori(float(i) / 2.0)) * 40.0 * u
		_t(colx, rowy, str(rw[0]), 19.0, Color(UI.INK_DIM.r, UI.INK_DIM.g, UI.INK_DIM.b, a))
		_tr(colx + cw, rowy, str(rw[1]), 21.0, Color(UI.INK.r, UI.INK.g, UI.INK.b, a))
	y += 3.0 * 40.0 * u + 12.0 * u
	_tc(cx, y, "Your Corruption decides how the story ends. Other endings wait for other hunters.", 17.0, Color(UI.GOLD_DIM.r, UI.GOLD_DIM.g, UI.GOLD_DIM.b, a))
	if _ending_t >= 2.0:
		var bw: float = 330.0 * u
		var by: float = h - 96.0 * u
		_button(Rect2(cx - bw - 14.0 * u, by, bw, 60.0 * u), "KEEP EXPLORING", "end:keep", 24.0)
		_button(Rect2(cx + 14.0 * u, by, bw, 60.0 * u), "RETURN TO TITLE", "end:title", 24.0)
