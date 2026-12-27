extends Node
## The story layer: quests, the conversations with the people of the Ashen lands, the intro, the tutorial hints
## and the three endings. The content lives here; the Menu shows the conversations and the HUD shows the tracker.
##
## Quest states (Game.quests): 0 = unknown, 1 = active, 3 = finished. "Ready" = active and the goal is reached.
## A conversation is a Dictionary: {"npc", "name", "title", "lines": [String], "choices": [{"label", "action"}], "idle"}.
## Choosing an action (choose()) returns the follow-up conversation, or {} when the dialogue is over.

signal ending_finished(ending: String)

const DATA = preload("res://scripts/Data.gd")
const LOC = preload("res://scripts/Loc.gd")

const GOLD: Color = Color(1.0, 0.85, 0.45)
const QUEST_ORDER: Array = ["embers", "huntsman", "iron", "purge", "crown"]
const QUESTS: Dictionary = {
	"embers": {
		"title": "Embers in the Dark", "giver": "maren", "need": 3,
		"desc": "Maren needs the old lanterns burning again. Light three of them anywhere in the Ashen lands.",
		"goal": "Lanterns lit", "reward": "400 Ash",
	},
	"huntsman": {
		"title": "The Fallen Captain", "giver": "maren", "need": 1,
		"desc": "The Hollow Huntsman, once Captain of the Order, haunts the courtyard of the Ruined Citadel. End his hunt.",
		"goal": "Huntsman slain", "reward": "A phial that holds one more flask",
	},
	"iron": {
		"title": "Iron for the Forge", "giver": "tomas", "need": 8, "kind": "lost",
		"desc": "Old Tomas needs the iron that runs in the bones of the Lost. Cut down eight of them.",
		"goal": "The Lost slain", "reward": "A free weapon upgrade",
	},
	"purge": {
		"title": "Purge the Blight", "giver": "isolde", "need": 3, "kind": "acolyte",
		"desc": "Isolde wants the Blight Acolytes of the Frostpeak silenced. Slay three of them.",
		"goal": "Acolytes slain", "reward": "Salt of Cleansing (-30 Corruption)",
	},
	"crown": {
		"title": "The Crowned Blight", "giver": "isolde", "need": 1,
		"desc": "Climb the Blight Spire and face the Sovereign who wears the crown.",
		"goal": "Sovereign slain", "reward": "The end of the Blight",
	},
}

const ACCEPT_LINES: Dictionary = {
	"embers": ["Thank you, Kael. Start with the Marsh Ford, south of here. The flame remembers every hand that lit it."],
	"huntsman": ["He will not know you. Do not be gentle with him. He would not have wanted gentleness."],
	"iron": ["Good lad. Come back when you have bled them for iron. They gather thick in the Wood."],
	"purge": ["Good. Their song carries in the cold. Follow it and you will find them."],
	"crown": ["Then climb, Kael. Whatever you decide up there, decide it as yourself."],
}
const THANKS_LINES: Dictionary = {
	"embers": ["You did it. I felt each flame wake, like a candle behind my eyes.", "Take this Ash. It is all the Hollow has left to give."],
	"huntsman": ["The courtyard lantern lit by itself. I felt it from here. He is at peace.", "Take the phial. It was mine once. It holds more than it looks."],
	"iron": ["Eight. Good. Hold out that blade.", "There. She cuts clean now. Mind the edge."],
	"purge": ["I felt the song crack from here. Well done.", "Take the salt. It will burn some of the Blight out of you."],
	"crown": [],
}

const TUTORIAL: Array = [
	{"id": "move", "text": "Use the LEFT THUMB to move", "limit": 40.0},
	{"id": "look", "text": "Drag the RIGHT SIDE of the screen to turn the camera", "limit": 6.0},
	{"id": "sprint", "text": "Tap SPRINT to run faster. Running, attacking and rolling all use stamina", "limit": 25.0},
	{"id": "talk", "text": "Walk to Maren, the hooded keeper by the lantern, and press USE to talk", "limit": 100.0},
	{"id": "attack", "text": "Tap ATTACK to swing your blade. Tap again to chain a combo", "limit": 60.0},
	{"id": "dodge", "text": "DODGE rolls through attacks. It costs stamina, so do not spam it", "limit": 60.0},
	{"id": "lock", "text": "LOCK focuses the nearest enemy. Flick the right side to switch targets", "limit": 50.0},
	{"id": "rest", "text": "Rest at lanterns to heal, level up and save. Dying drops your Ash: reclaim it where you fell", "limit": 11.0},
]

var _announced: Dictionary = {}
var _ending_wait: float = -1.0
var _tut_step: int = -1
var _tut_t: float = 0.0
var _tut_origin: Vector3 = Vector3.ZERO
var _tut_seen: bool = false
var _poll: float = 0.0


func _ready() -> void:
	Game.story = self
	Game.boss_defeated.connect(_on_boss_defeated)
	Game.quest_changed.connect(_check_quests)
	Game.lantern_lit.connect(_on_lantern_lit)


# ---------------------------------------------------------------- sessions

## Called by Main when a game starts (new game or loaded save).
func begin_session(is_new: bool) -> void:
	_announced = {}
	_ending_wait = -1.0
	_tut_step = -1
	_tut_t = 0.0
	for id in QUEST_ORDER:
		if is_ready(id):
			_announced[id] = true
	Game.hint("")
	if is_new:
		play_intro()
	elif not Game.has_flag("tutorial_done"):
		start_tutorial()


func _process(delta: float) -> void:
	if _ending_wait > 0.0:
		_ending_wait -= delta
		if _ending_wait <= 0.0:
			_ending_wait = -1.0
			_play_ending()
	if _tut_step >= 0 and not Game.ui_open and not Game.cutscene_active:
		_tick_tutorial(delta)


# ---------------------------------------------------------------- quests

func quest_def(id: String) -> Dictionary:
	if QUESTS.has(id):
		return QUESTS[id]
	return {}


func need(id: String) -> int:
	return int(quest_def(id).get("need", 1))


func progress(id: String) -> int:
	var q: Dictionary = quest_def(id)
	if q.is_empty():
		return 0
	var n: int = 0
	if id == "embers":
		n = Game.discovered.size() - 1
	elif id == "huntsman":
		n = 1 if Game.has_flag("boss_huntsman_dead") else 0
	elif id == "crown":
		n = 1 if Game.has_flag("boss_sovereign_dead") else 0
	elif q.has("kind"):
		var base: int = int(Game.quest_progress.get(id + "_base", 0))
		n = Game.kill_count(str(q["kind"])) - base
	return clampi(n, 0, need(id))


func is_ready(id: String) -> bool:
	return Game.quest_state(id) == 1 and progress(id) >= need(id)


## Quests the player knows about, for the quest log.
func quest_log() -> Array:
	var out: Array = []
	for id in QUEST_ORDER:
		var st: int = Game.quest_state(id)
		if st == 0:
			continue
		var q: Dictionary = QUESTS[id]
		out.append({
			"id": id,
			"title": str(q["title"]),
			"desc": str(q["desc"]),
			"goal": str(q["goal"]),
			"reward": str(q["reward"]),
			"giver": _npc_name(str(q["giver"])),
			"state": st,
			"progress": progress(id),
			"need": need(id),
			"ready": is_ready(id),
		})
	return out


func _check_quests() -> void:
	for id in QUEST_ORDER:
		var st: int = Game.quest_state(id)
		if st != 1:
			_announced.erase(id)
			continue
		if progress(id) >= need(id) and not _announced.has(id):
			_announced[id] = true
			var q: Dictionary = QUESTS[id]
			if id == "crown":
				continue
			Game.toast(LOC.f("OBJECTIVE COMPLETE: {0} - return to {1}", [str(q["title"]), _npc_name(str(q["giver"]))]), GOLD)


func _on_lantern_lit(_id: String) -> void:
	_check_quests()


## The main objective for the HUD: {"text", "has_pos", "pos"}.
func objective() -> Dictionary:
	var out: Dictionary = {"text": "Explore the Ashen lands", "has_pos": false, "pos": Vector3.ZERO}
	if Game.has_flag("boss_sovereign_dead"):
		out["text"] = "The Blight is ended. Explore the Ashen lands"
		return out
	var st_e: int = Game.quest_state("embers")
	var st_h: int = Game.quest_state("huntsman")
	if st_e == 0:
		return _obj(out, "Speak with Maren", _npc_pos("maren"))
	if st_e == 1:
		if is_ready("embers"):
			return _obj(out, "Return to Maren", _npc_pos("maren"))
		return _obj(out, "Light the lanterns: %d / %d" % [progress("embers"), need("embers")], _nearest_unlit())
	if st_h == 0:
		return _obj(out, "Speak with Maren", _npc_pos("maren"))
	if st_h == 1:
		if Game.has_flag("boss_huntsman_dead"):
			return _obj(out, "Return to Maren", _npc_pos("maren"))
		return _obj(out, "Defeat the Hollow Huntsman in the Ruined Citadel", _gate_pos("huntsman"))
	return _obj(out, "Climb the Blight Spire", _gate_pos("sovereign"))


func _obj(out: Dictionary, text: String, pos) -> Dictionary:
	out["text"] = text
	if typeof(pos) == TYPE_VECTOR3:
		out["has_pos"] = true
		out["pos"] = pos
	return out


func _npc_pos(id: String):
	for n in DATA.NPCS:
		var d: Dictionary = n
		if str(d["id"]) == id:
			var p: Vector2 = d["pos"]
			return Vector3(p.x, 0.0, p.y)
	return null


func _gate_pos(arena_id: String):
	for a in DATA.ARENAS:
		var d: Dictionary = a
		if str(d["id"]) == arena_id:
			var p: Vector2 = d["gate"]
			return Vector3(p.x, 0.0, p.y)
	return null


func _nearest_unlit():
	var origin: Vector2 = Vector2.ZERO
	var pl = Game.player
	if pl != null and is_instance_valid(pl):
		origin = Vector2(pl.global_position.x, pl.global_position.z)
	var best = null
	var best_d: float = 1.0e12
	for l in DATA.LANTERNS:
		var d: Dictionary = l
		if bool(Game.discovered.get(str(d["id"]), false)):
			continue
		var after: String = str(d.get("after_boss", ""))
		if after != "" and not Game.has_flag("boss_" + after + "_dead"):
			continue
		var p: Vector2 = d["pos"]
		var dist: float = origin.distance_to(p)
		if dist < best_d:
			best_d = dist
			best = Vector3(p.x, 0.0, p.y)
	return best


func _npc(id: String) -> Dictionary:
	for n in DATA.NPCS:
		var d: Dictionary = n
		if str(d["id"]) == id:
			return d
	return {}


func _npc_name(id: String) -> String:
	return str(_npc(id).get("name", id))


# ---------------------------------------------------------------- conversations

func conversation(npc_id: String) -> Dictionary:
	if npc_id == "maren":
		return _talk_maren()
	if npc_id == "tomas":
		return _talk_tomas()
	if npc_id == "isolde":
		return _talk_isolde()
	return {}


func _conv(npc_id: String, lines: Array, choices: Array, idle: bool = false) -> Dictionary:
	var npc: Dictionary = _npc(npc_id)
	return {
		"npc": npc_id,
		"name": str(npc.get("name", npc_id)),
		"title": str(npc.get("title", "")),
		"lines": lines,
		"choices": choices,
		"idle": idle,
	}


func _choice(label: String, action: String) -> Dictionary:
	return {"label": label, "action": action}


func _offer(id: String) -> Array:
	return [_choice("Accept the task", "accept:" + id), _choice("Not now", "later")]


func _talk_maren() -> Dictionary:
	var first: bool = not Game.has_flag("met_maren")
	Game.set_flag("met_maren")
	var st_e: int = Game.quest_state("embers")
	var st_h: int = Game.quest_state("huntsman")
	if st_e == 0:
		if first:
			return _conv("maren", [
				"You are awake. Good. The lantern kept you warm through the worst of it.",
				"I am Maren. I tend this flame, and this flame is all that keeps the Blight out of the Hollow.",
				"You are Kael, the last of the Hunters. Look at your hands. The black veins. The Order made you strong with the Blight, and the Blight never gives without taking.",
				"Use its strength and it will use you. But only a Hunter with the Blight in his blood can climb the Spire.",
				"The lanterns across these lands are dying. Light them again, and the roads will open to you. Will you help me?",
			], _offer("embers"))
		return _conv("maren", [
			"Back again. The lanterns will not light themselves, Kael.",
			"Will you walk the old roads for me?",
		], _offer("embers"))
	if st_e == 1:
		if is_ready("embers"):
			return _conv("maren", [
				"Three flames, burning. I can feel them from here.",
				"Come, take what I can give.",
			], [_choice("Take the Ash", "turn_in:embers")])
		return _conv("maren", [
			"Light the lanterns, Kael. The Marsh Ford lies south, the Withered Gate west. Rest at each one; the flame remembers you.",
			"%d of %d are burning." % [progress("embers"), need("embers")],
		], [])
	if st_h == 0:
		return _conv("maren", [
			"There is one more thing. East, in the Ruined Citadel, the Hollow Huntsman walks the courtyard. He was Captain of the Order once.",
			"Free him, Kael. The Order deserves a death with honour. And the road to the Spire runs past his gate.",
		], _offer("huntsman"))
	if st_h == 1:
		if is_ready("huntsman"):
			return _conv("maren", [
				"The courtyard lantern lit by itself. I felt it from here. He is at peace.",
				"Take this phial. It was mine once.",
			], [_choice("Accept the phial", "turn_in:huntsman")])
		return _conv("maren", [
			"The Citadel lies east of the old gate. He guards a courtyard of fog. Step through when you are ready, and not before.",
			"Rest at the Citadel Gate first. Bring every flask you have.",
		], [])
	if not Game.has_flag("maren_choice"):
		return _conv("maren", [
			"Kael, before you climb... I can draw some of the Blight out of you. A little. It will cost you its strength.",
			"Or you can keep it. The Sovereign will not be beaten by a man who is afraid of his own hands.",
			"Choose. Both roads end at the Spire.",
		], [
			_choice("Cleanse me", "cleanse"),
			_choice("I will keep it", "embrace"),
			_choice("Let me think", "later"),
		])
	var tier: int = Game.corruption_tier()
	var line: String = "The flame burns steady around you. That is rare."
	if tier == 1:
		line = "There is a shadow behind your eyes now. Not yet a danger."
	elif tier == 2:
		line = "Your veins are dark to the elbow. Rest often, and keep your hands busy."
	elif tier >= 3:
		line = "I hardly know you, Kael. Whatever you mean to do, do it before it finishes you."
	return _conv("maren", [line, "The Spire waits to the north-east. The light goes with you."], [], true)


func _talk_tomas() -> Dictionary:
	var first: bool = not Game.has_flag("met_tomas")
	Game.set_flag("met_tomas")
	var st: int = Game.quest_state("iron")
	if st == 0:
		if first:
			return _conv("tomas", [
				"Hm. Another one who walks like a Hunter. Thought I had buried the last of you.",
				"Tomas. I forged for the Order thirty years. Now I forge for whoever is still breathing.",
				"Bring Ash to any lantern and the flame will temper your blade. That is my craft, taught to Maren. I only wish I could do it with my own hands again.",
				"But the iron I need runs in the bones of the Lost that wander the Wood. Cut eight of them down and I will put an edge on you myself.",
			], _offer("iron"))
		return _conv("tomas", ["Eight of the Lost, lad. That is all I ask.", "Well?"], _offer("iron"))
	if st == 1:
		if is_ready("iron"):
			return _conv("tomas", ["Eight, is it? Good. Let me see that blade."], [_choice("Hand it over", "turn_in:iron")])
		return _conv("tomas", [
			"Eight of the Lost, lad. You have cut down %d." % progress("iron"),
			"The Wood is thick with them. West and south of here.",
		], [])
	var tier: int = Game.corruption_tier()
	var line: String = "She cuts clean now. Keep her oiled and keep yourself alive."
	if tier >= 2:
		line = "That blade hums wrong when you hold it. The Blight is in the steel, boy. Be careful."
	return _conv("tomas", [line], [], true)


func _talk_isolde() -> Dictionary:
	var first: bool = not Game.has_flag("met_isolde")
	Game.set_flag("met_isolde")
	var st: int = Game.quest_state("purge")
	if st == 0:
		if first:
			return _conv("isolde", [
				"Easy. I am not one of them. Isolde. A Hunter, once, before the Order burned.",
				"I have walked the Frostpeak for a year. The Blight pours down from the Spire, and the Acolytes feed it.",
				"They kneel in these snows and sing the crown awake. Kill three, and the song will falter.",
			], _offer("purge"))
		return _conv("isolde", ["The Acolytes are still singing. Three of them, Kael.", "Will you do it?"], _offer("purge"))
	if st == 1:
		if is_ready("purge"):
			return _conv("isolde", ["The song has changed. Fewer voices. You did that."], [_choice("Take the salt", "turn_in:purge")])
		return _conv("isolde", [
			"Three of the hooded singers. You will hear them before you see them, up in the pass.",
			"You have silenced %d." % progress("purge"),
		], [])
	if Game.has_flag("boss_huntsman_dead") and not Game.has_flag("isolde_warned"):
		return _conv("isolde", [
			"The Huntsman is gone? Then the Spire is open to you.",
			"Listen, Kael. The crown the Sovereign wears was forged for the Order. It does not destroy the Blight. It commands it.",
			"Whoever wears it holds the whole Blight in his hand. I do not know if a man could ever put it down again.",
			"Whatever it offers you up there, remember who you were before the Order found you.",
		], [_choice("I understand", "lore:isolde")])
	if not Game.has_flag("boss_huntsman_dead"):
		return _conv("isolde", [
			"Come back when the Huntsman is dead. The road to the Spire runs through his courtyard.",
		], [], true)
	var tier: int = Game.corruption_tier()
	var line: String = "The Spire is north-east, past the Citadel. Go carefully."
	if tier >= 2:
		line = "I can see the Blight in you from here. Hold on to yourself, Kael."
	return _conv("isolde", [line], [], true)


## Applies a dialogue choice. Returns the follow-up conversation, or {} when the dialogue is over.
func choose(action: String) -> Dictionary:
	var parts: PackedStringArray = action.split(":")
	var verb: String = parts[0]
	var arg: String = ""
	if parts.size() > 1:
		arg = parts[1]
	if verb == "accept":
		return _accept(arg)
	if verb == "turn_in":
		return _turn_in(arg)
	if verb == "lore":
		return _lore(arg)
	if verb == "cleanse":
		Game.set_flag("maren_choice")
		Game.add_corruption(-30.0)
		Game.toast("The Blight recedes. You feel lighter, and weaker.", Color(0.7, 0.9, 1.0))
		return _conv("maren", ["There. Breathe. You will feel lighter, and weaker. Both are true."], [], true)
	if verb == "embrace":
		Game.set_flag("maren_choice")
		Game.set_flag("embraced")
		Game.add_corruption(10.0)
		return _conv("maren", ["Then carry it well. Do not let it carry you."], [], true)
	return {}


func _accept(id: String) -> Dictionary:
	if Game.quest_state(id) != 0 or not QUESTS.has(id):
		return {}
	var q: Dictionary = QUESTS[id]
	Game.set_quest(id, 1)
	if q.has("kind"):
		Game.quest_progress[id + "_base"] = Game.kill_count(str(q["kind"]))
	_announced.erase(id)
	Game.toast(LOC.f("QUEST ACCEPTED: {0}", [str(q["title"])]), GOLD)
	Game.sfx("quest", -3.0)
	var lines: Array = ACCEPT_LINES.get(id, [])
	return _conv(str(q["giver"]), lines, [], true)


func _turn_in(id: String) -> Dictionary:
	if not is_ready(id):
		return {}
	var q: Dictionary = QUESTS[id]
	Game.set_quest(id, 3)
	if id == "embers":
		Game.add_ash(400)
	elif id == "huntsman":
		Game.add_flask_capacity()
	elif id == "iron":
		Game.weapon_level = mini(Game.WEAPON_MAX, Game.weapon_level + 1)
		Game.stats_changed.emit()
	elif id == "purge":
		Game.add_corruption(-30.0)
	Game.banner("QUEST COMPLETE", GOLD)
	Game.toast(LOC.f("{0}: {1}", [str(q["title"]), str(q["reward"])]), GOLD)
	Game.sfx("quest", -1.0)
	var giver: String = str(q["giver"])
	var next: Dictionary = conversation(giver)
	var lines: Array = []
	var thanks: Array = THANKS_LINES.get(id, [])
	for l in thanks:
		lines.append(l)
	if not next.is_empty() and not bool(next.get("idle", false)):
		var more: Array = next["lines"]
		for l in more:
			lines.append(l)
		next["lines"] = lines
		return next
	return _conv(giver, lines, [], true)


func _lore(arg: String) -> Dictionary:
	if arg == "isolde":
		Game.set_flag("isolde_warned")
		if Game.quest_state("crown") == 0:
			Game.set_quest("crown", 1)
			Game.toast("QUEST ACCEPTED: " + str(QUESTS["crown"]["title"]), GOLD)
			Game.sfx("quest", -3.0)
		return _conv("isolde", ACCEPT_LINES["crown"], [], true)
	return {}


# ---------------------------------------------------------------- bosses and endings

func _on_boss_defeated(kind: String) -> void:
	Game.set_flag("boss_" + kind + "_dead")
	_check_quests()
	if kind == "huntsman":
		Game.banner("HUNTSMAN FELLED", GOLD)
		Game.toast("A lantern burns again in the courtyard", Color(1.0, 0.85, 0.5))
		Game.save_game()
	elif kind == "sovereign":
		Game.banner("THE SOVEREIGN FALLS", Color(0.8, 0.5, 1.0))
		_ending_wait = 3.6


## "dawn" (little Corruption), "ashes" (some) or "crown" (a lot).
func ending_kind() -> String:
	if Game.corruption < 30.0:
		return "dawn"
	if Game.corruption < 70.0:
		return "ashes"
	return "crown"


func _play_ending() -> void:
	var cut = Game.cutscene
	var pl = Game.player
	if cut == null or not is_instance_valid(cut) or pl == null or not is_instance_valid(pl):
		_finish_ending()
		return
	cut.connect("finished", _finish_ending, CONNECT_ONE_SHOT)
	cut.call("play", ending_shots(ending_kind()))


func _finish_ending() -> void:
	var kind: String = ending_kind()
	Game.set_flag("ending_" + kind)
	Game.set_flag("game_complete")
	Game.save_game()
	ending_finished.emit(kind)


## The closing cutscene for an ending ("dawn", "ashes" or "crown"). Public so the smoke test can build it.
func ending_shots(kind: String) -> Array:
	var k: Vector3 = Vector3.ZERO
	var pl = Game.player
	if pl != null and is_instance_valid(pl):
		k = pl.global_position
	var spire: Vector3 = k + Vector3(0.0, 40.0, 0.0)
	var lines: Array = []
	var title: String = ""
	var coda: String = ""
	if kind == "dawn":
		title = "DAWN"
		lines = [
			"The crown cracks, and the Blight pours out of the Spire like smoke from a dying fire.",
			"Kael lights the last lantern with his own hands. The black veins fade from his skin, one by one.",
			"Far below, Maren feels the flame turn white. For the first time in a hundred years, the sun rises.",
		]
		coda = "The Last Hunter did what the Order never could."
	elif kind == "ashes":
		title = "ASHES"
		lines = [
			"The crown shatters. The Blight does not die. It settles into the one who ended it.",
			"Kael walks down from the Spire as the lanterns gutter behind him, then flare again, brighter.",
			"He carries the Blight now, and he carries it carefully. Someone must.",
		]
		coda = "The Blight sleeps. The Hunter walks on."
	else:
		title = "THE CROWN OF BLIGHT"
		lines = [
			"Kael lifts the crown from the ashes. It is warm. It has been waiting for him.",
			"The Blight bows. Every Lost, every Acolyte, every Brute turns its face toward the Spire.",
			"Far below, a lantern goes dark, and Maren does not relight it.",
		]
		coda = "The last Hunter was the first of the new age."
	var shots: Array = []
	shots.append({
		"from": k + Vector3(4.5, 1.5, 4.5), "to": k + Vector3(-3.5, 2.2, 5.0),
		"look": k + Vector3(0.0, 1.4, 0.0), "time": 4.6, "fov": 50.0, "fade_in": 0.9,
		"text": str(lines[0]),
	})
	shots.append({
		"from": k + Vector3(7.0, 1.0, 7.0), "to": k + Vector3(7.0, 4.0, 7.0),
		"look": k + Vector3(0.0, 6.0, 0.0), "look_to": spire, "time": 5.0, "fov": 62.0, "fade_in": 0.5,
		"text": str(lines[1]),
	})
	shots.append({
		"from": k + Vector3(-9.0, 14.0, 12.0), "to": k + Vector3(-5.0, 6.0, 7.0),
		"look": k + Vector3(0.0, 1.6, 0.0), "time": 5.2, "fov": 56.0, "fade_in": 0.5, "fade_out": 0.7,
		"text": str(lines[2]),
	})
	shots.append({
		"from": k + Vector3(0.0, 8.0, 10.0), "to": k + Vector3(0.0, 8.0, 10.0), "look": k, "time": 5.6,
		"dark": 1.0, "fade_in": 0.6, "banner": title, "banner_color": _ending_color(kind), "text": coda,
	})
	shots.append({
		"from": k + Vector3(0.0, 8.0, 10.0), "to": k + Vector3(0.0, 8.0, 10.0), "look": k, "time": 4.4,
		"dark": 1.0, "fade_in": 0.3, "fade_out": 0.8, "banner": "THE END", "banner_color": Color(0.85, 0.8, 0.7),
		"text": "Thank you for playing THE LAST HUNTER.",
	})
	return shots


func _ending_color(kind: String) -> Color:
	if kind == "dawn":
		return Color(1.0, 0.86, 0.5)
	if kind == "ashes":
		return Color(0.82, 0.8, 0.78)
	return Color(0.78, 0.4, 1.0)


# ---------------------------------------------------------------- the intro

func play_intro() -> void:
	var cut = Game.cutscene
	if cut == null or not is_instance_valid(cut) or Game.world == null or Game.player == null:
		start_tutorial()
		return
	cut.connect("finished", start_tutorial, CONNECT_ONE_SHOT)
	cut.call("play", intro_shots())


func intro_shots() -> Array:
	var sp: Dictionary = Game.world.call("lantern_spawn", "cinder_hollow")
	var k: Vector3 = sp["pos"]
	var yaw: float = float(sp["yaw"])
	var lp: Vector2 = DATA.lantern("cinder_hollow")["pos"]
	var lamp: Vector3 = Vector3(lp.x, Game.ground_height(lp.x, lp.y) + 2.2, lp.y)
	var fwd: Vector3 = Vector3(-sin(yaw), 0.0, -cos(yaw))
	var back: Vector3 = -fwd
	var right: Vector3 = fwd.cross(Vector3.UP)
	return [
		{
			"from": lamp + Vector3(-26.0, 22.0, 30.0), "to": lamp + Vector3(-26.0, 22.0, 30.0), "look": lamp,
			"time": 5.2, "dark": 1.0, "fade_in": 1.0, "banner": "THE LAST HUNTER",
			"banner_color": Color(0.92, 0.8, 0.46),
			"text": "The Order is ash. The lanterns are dying. And the Blight is awake.",
		},
		{
			"from": lamp + Vector3(-26.0, 22.0, 30.0), "to": lamp + Vector3(-15.0, 13.0, 19.0),
			"look": lamp + Vector3(0.0, 5.0, 0.0), "time": 6.4, "fov": 55.0, "fade_in": 1.4,
			"text": "They called it the Blight. It fell from the Spire, and the world forgot how to live.",
		},
		{
			"from": k + back * 3.2 + right * 1.2 + Vector3(0.0, 1.5, 0.0),
			"to": k + back * 4.6 + right * 0.2 + Vector3(0.0, 2.3, 0.0),
			"look": k + Vector3(0.0, 1.5, 0.0), "look_to": lamp, "time": 5.4, "fov": 52.0,
			"fade_in": 0.6, "fade_out": 0.6,
			"text": "One hunter remains.",
		},
	]


# ---------------------------------------------------------------- tutorial hints

func start_tutorial() -> void:
	if Game.has_flag("tutorial_done"):
		return
	_tut_step = 0
	_tut_t = 0.0
	_tut_seen = false
	var pl = Game.player
	if pl != null and is_instance_valid(pl):
		_tut_origin = pl.global_position
	_show_step()


func _show_step() -> void:
	if _tut_step < 0 or _tut_step >= TUTORIAL.size():
		return
	var step: Dictionary = TUTORIAL[_tut_step]
	Game.hint(str(step["text"]))


func _tick_tutorial(delta: float) -> void:
	_tut_t += delta
	if _tut_step >= TUTORIAL.size():
		return
	var pl = Game.player
	if pl == null or not is_instance_valid(pl):
		return
	var step: Dictionary = TUTORIAL[_tut_step]
	var id: String = str(step["id"])
	var done: bool = false
	if id == "move":
		var d: Vector3 = pl.global_position - _tut_origin
		d.y = 0.0
		done = d.length() > 4.0
	elif id == "look" or id == "rest":
		done = false
	elif id == "sprint":
		var running: bool = bool(pl.call("is_sprinting"))
		if running:
			_tut_seen = true
		done = _tut_seen and not running
	elif id == "talk":
		done = Game.has_flag("met_maren")
	elif id == "attack":
		var st: String = str(pl.call("get_state_name"))
		if st == "ATTACK":
			_tut_seen = true
		done = _tut_seen and st != "ATTACK"
	elif id == "dodge":
		var st2: String = str(pl.call("get_state_name"))
		if st2 == "ROLL":
			_tut_seen = true
		done = _tut_seen and st2 != "ROLL"
	elif id == "lock":
		done = pl.get("lock_target") != null
	if done or _tut_t >= float(step["limit"]):
		_next_step()


func _next_step() -> void:
	_tut_step += 1
	_tut_t = 0.0
	_tut_seen = false
	if _tut_step >= TUTORIAL.size():
		_tut_step = -1
		Game.set_flag("tutorial_done")
		Game.hint("")
		return
	_show_step()
