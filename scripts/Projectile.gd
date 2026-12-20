extends Node3D
## A slow bolt of Blight thrown by acolytes and bosses. It hurts Kael once, and vanishes when it touches
## the ground or runs out of time. Kael can roll through it (the roll's invulnerability frames ignore it).

var velocity: Vector3 = Vector3.ZERO
var damage: float = 20.0
var poise: float = 18.0
var color: Color = Color(0.72, 0.32, 1.0)
var life: float = 3.4
var hit_radius: float = 0.5

var _t: float = 0.0
var _target = null


func _ready() -> void:
	var sphere: SphereMesh = SphereMesh.new()
	sphere.radius = 0.2
	sphere.height = 0.4
	sphere.radial_segments = 8
	sphere.rings = 4
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color.lightened(0.55)
	var core: MeshInstance3D = MeshInstance3D.new()
	core.mesh = sphere
	core.material_override = mat
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(core)
	add_child(Fx.make_glow(color, 1.5))


func _physics_process(delta: float) -> void:
	_t += delta
	global_position += velocity * delta
	if _t >= life:
		_vanish(false)
		return
	var p: Vector3 = global_position
	if p.y < Game.ground_height(p.x, p.z) + 0.05:
		_vanish(true)
		return
	if _target == null or not is_instance_valid(_target):
		_target = get_tree().get_first_node_in_group("player")
		if _target == null:
			return
	var centre: Vector3 = _target.global_position + Vector3(0.0, 1.0, 0.0)
	if p.distance_to(centre) <= hit_radius + 0.35:
		var back: Vector3 = p - velocity.normalized() * 0.5
		if bool(_target.call("take_hit", damage, poise, back)):
			_vanish(true)


func _vanish(impact: bool) -> void:
	if impact:
		Fx.burst("blight", global_position, Vector3.UP)
	queue_free()
