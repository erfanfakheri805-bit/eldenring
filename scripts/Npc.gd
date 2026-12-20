extends Node3D
## A person who lives near a lantern. Stands there, turns to face Kael when he comes close, gestures while
## talking and answers when asked (what they say lives in Story.gd; the dialogue box is in Menu.gd).

const DATA = preload("res://scripts/Data.gd")

const REACH: float = 3.3
const NOTICE: float = 9.0
const LABEL_RANGE: float = 12.0

## Set by World before the node enters the tree.
var npc_id: String = ""
var display_name: String = ""

var _data: Dictionary = {}
var _vis = null
var _label: Label3D = null
var _home_yaw: float = 0.0
var _talking: bool = false
var _poll: float = 0.0


func _ready() -> void:
	for n in DATA.NPCS:
		var d: Dictionary = n
		if str(d["id"]) == npc_id:
			_data = d
	if _data.is_empty():
		push_warning("Npc: unknown id " + npc_id)
		return
	display_name = str(_data["name"])
	add_to_group("interactable")
	add_to_group("npc")
	_home_yaw = _yaw_toward_lantern()
	rotation.y = _home_yaw
	_build_body()
	_build_label()
	_build_collision()


# ---------------------------------------------------------------- interaction (called by Player)

func can_interact(pos: Vector3) -> bool:
	if _data.is_empty() or not visible or Game.cutscene_active:
		return false
	var dx: float = pos.x - global_position.x
	var dz: float = pos.z - global_position.z
	return dx * dx + dz * dz < REACH * REACH


func prompt_text() -> String:
	return "TALK"


func interact(_player) -> void:
	Game.dialogue_requested.emit(npc_id)


# ---------------------------------------------------------------- per frame

func _process(delta: float) -> void:
	if _vis == null or not is_visible_in_tree():
		return
	var near: float = 1.0e9
	var to_p: Vector3 = Vector3.ZERO
	var p = Game.player
	if p != null and is_instance_valid(p):
		to_p = p.global_position - global_position
		to_p.y = 0.0
		near = to_p.length()
	var want: float = _home_yaw
	if near < NOTICE:
		want = atan2(-to_p.x, -to_p.z)
	rotation.y = lerp_angle(rotation.y, want, minf(delta * 3.0, 1.0))
	_poll -= delta
	if _poll <= 0.0:
		_poll = 0.2
		_label.visible = near < LABEL_RANGE and not Game.cutscene_active
		var talk_now: bool = Game.dialogue_npc == npc_id
		if talk_now != _talking:
			_talking = talk_now
			_vis.play("npc_talk" if _talking else "npc_idle", 1.0)


# ---------------------------------------------------------------- building

## By default people face the nearest lantern (the Keeper gazes at her flame); they turn to Kael when he is near.
func _yaw_toward_lantern() -> float:
	var me: Vector2 = _data["pos"]
	var best: float = 40.0
	var yaw: float = deg_to_rad(float(_data["face"]))
	for l in DATA.LANTERNS:
		var ld: Dictionary = l
		var lp: Vector2 = ld["pos"]
		var d: float = lp.distance_to(me)
		if d < best and d > 0.5:
			best = d
			yaw = atan2(-(lp.x - me.x), -(lp.y - me.y))
	return yaw


func _build_body() -> void:
	var script: Script = load("res://scripts/Humanoid.gd")
	if script == null:
		push_warning("Npc: Humanoid.gd could not be loaded")
		return
	var node: Node3D = Node3D.new()
	node.set_script(script)
	add_child(node)
	_vis = node
	_vis.build({
		"stance": "kael",
		"skin": _data["skin"],
		"cloth": _data["cloth"],
		"armor": _data["armor"],
		"accent": _data["accent"],
		"eyes": Color(0.95, 0.95, 0.88),
		"hood": bool(_data["hood"]),
		"cape": true,
		"weapon": false,
		"trail": false,
		"scale": 1.0,
	})
	_vis.play("npc_idle", 1.0)


func _build_label() -> void:
	_label = Label3D.new()
	_label.text = display_name
	_label.font_size = 40
	_label.pixel_size = 0.005
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.modulate = Color(1.0, 0.92, 0.75, 0.92)
	_label.outline_size = 8
	_label.outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
	_label.position = Vector3(0.0, 2.3, 0.0)
	_label.visible = false
	add_child(_label)


func _build_collision() -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var cs: CollisionShape3D = CollisionShape3D.new()
	var cyl: CylinderShape3D = CylinderShape3D.new()
	cyl.radius = 0.45
	cyl.height = 1.9
	cs.shape = cyl
	cs.position = Vector3(0.0, 0.95, 0.0)
	body.add_child(cs)
	add_child(body)
