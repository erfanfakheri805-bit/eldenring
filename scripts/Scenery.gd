extends RefCounted
## Scenery recipes: dead trees, pines, boulders, ruined walls, pillars, crystals ... as low-poly solids that are
## added to a chunk's two merged meshes (`mb` = lit, `mg` = glowing crystals) and a list of collision shapes.
## Collision entries: ["cyl", centre, radius, height] or ["box", centre, size, yaw]. Positions are chunk-local.

const MESHBUF = preload("res://scripts/MeshBuf.gd")


## Puts one thing at p (on the ground). `dens` is the local vegetation density (0..1), `wet` = standing in a pool.
func place(mb: MESHBUF, mg: MESHBUF, coll: Array, rng: RandomNumberGenerator, region: int, p: Vector3, dens: float, wet: bool, slope: float) -> void:
	var roll: float = rng.randf()
	var s: float = rng.randf_range(0.8, 1.35)
	if region == 0:
		_marsh(mb, coll, rng, p, dens, wet, roll, s)
	elif region == 1:
		_wood(mb, coll, rng, p, dens, roll, s)
	elif region == 2:
		_frost(mb, mg, coll, rng, p, dens, roll, s)
	elif region == 3:
		_citadel(mb, coll, rng, p, dens, roll, s, slope)
	else:
		_spire(mb, mg, coll, rng, p, dens, roll, s)


func _jit(c: Color, rng: RandomNumberGenerator, amt: float) -> Color:
	var f: float = 1.0 + rng.randf_range(-amt, amt)
	return Color(clampf(c.r * f, 0.0, 1.0), clampf(c.g * f, 0.0, 1.0), clampf(c.b * f, 0.0, 1.0))


# ---------------------------------------------------------------- per region

func _marsh(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, dens: float, wet: bool, roll: float, s: float) -> void:
	if wet:
		if roll < 0.55:
			_reeds(mb, rng, p, rng.randi_range(5, 8))
		return
	if roll < 0.28 and dens > 0.4:
		_dead_tree(mb, coll, rng, p, s, Color(0.23, 0.2, 0.16))
	elif roll < 0.62:
		_reeds(mb, rng, p, rng.randi_range(4, 7))
	elif roll < 0.8:
		_boulder(mb, coll, rng, p, rng.randf_range(0.7, 1.6), Color(0.3, 0.31, 0.28))


func _wood(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, dens: float, roll: float, s: float) -> void:
	if roll < 0.58 and dens > 0.3:
		_dead_tree(mb, coll, rng, p, s, Color(0.24, 0.18, 0.13))
	elif roll < 0.68:
		_stump(mb, coll, rng, p, s, Color(0.27, 0.2, 0.14))
	elif roll < 0.8:
		_boulder(mb, coll, rng, p, rng.randf_range(0.9, 2.2), Color(0.34, 0.31, 0.28))
	elif roll < 0.9:
		_log(mb, coll, rng, p, s, Color(0.25, 0.19, 0.14))


func _frost(mb: MESHBUF, mg: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, dens: float, roll: float, s: float) -> void:
	if roll < 0.5 and dens > 0.35:
		_pine(mb, coll, rng, p, s)
	elif roll < 0.72:
		_boulder(mb, coll, rng, p, rng.randf_range(1.2, 3.0), Color(0.5, 0.52, 0.57))
	elif roll < 0.84:
		_crystals(mg, coll, rng, p, Color(0.1, 0.28, 0.4), Color(0.65, 0.92, 1.0), 0.8)


func _citadel(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, dens: float, roll: float, s: float, slope: float) -> void:
	if roll < 0.3 and dens > 0.25:
		_wall(mb, coll, rng, p)
	elif roll < 0.5:
		_pillar(mb, coll, rng, p)
	elif roll < 0.72:
		_rubble(mb, rng, p)
	elif roll < 0.82:
		_boulder(mb, coll, rng, p, rng.randf_range(0.8, 1.8), Color(0.36, 0.34, 0.33))
	elif roll < 0.88 and slope < 0.2:
		_arch(mb, coll, rng, p)


func _spire(mb: MESHBUF, mg: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, dens: float, roll: float, s: float) -> void:
	if roll < 0.34:
		_crystals(mg, coll, rng, p, Color(0.2, 0.06, 0.34), Color(0.88, 0.5, 1.0), 1.0)
	elif roll < 0.55 and dens > 0.3:
		_twisted_tree(mb, coll, rng, p, s)
	elif roll < 0.8:
		_boulder(mb, coll, rng, p, rng.randf_range(0.9, 2.4), Color(0.2, 0.17, 0.23))
	else:
		_spike(mb, coll, rng, p)


# ---------------------------------------------------------------- recipes

func _dead_tree(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, s: float, bark: Color) -> void:
	var h: float = rng.randf_range(3.0, 5.0) * s
	var r: float = 0.24 * s
	var col: Color = _jit(bark, rng, 0.18)
	var xf: Transform3D = mb.make_xf(p + Vector3(0.0, -0.2, 0.0), rng.randf() * TAU, rng.randf_range(-0.1, 0.1), rng.randf_range(-0.1, 0.1))
	mb.frustum(xf, r, r * 0.3, h, 5, col.darkened(0.3), col.lightened(0.1))
	var nb: int = rng.randi_range(2, 4)
	for i in nb:
		var by: float = h * rng.randf_range(0.4, 0.88)
		var base: Vector3 = xf * Vector3(0.0, by, 0.0)
		var bl: float = rng.randf_range(1.0, 2.2) * s
		var bxf: Transform3D = mb.make_xf(base, rng.randf() * TAU, rng.randf_range(0.8, 1.35), 0.0)
		mb.frustum(bxf, r * 0.32, r * 0.06, bl, 4, col.darkened(0.1), col.lightened(0.05))
		if rng.randf() < 0.55:
			var tip: Vector3 = bxf * Vector3(0.0, bl * 0.6, 0.0)
			var txf: Transform3D = mb.make_xf(tip, rng.randf() * TAU, rng.randf_range(0.6, 1.2), 0.0)
			mb.frustum(txf, r * 0.14, 0.0, bl * 0.5, 3, col, col.lightened(0.1))
	coll.append(["cyl", Vector3(p.x, p.y + h * 0.5, p.z), r * 1.15, h])


func _twisted_tree(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, s: float) -> void:
	var col: Color = _jit(Color(0.16, 0.11, 0.2), rng, 0.2)
	var h1: float = rng.randf_range(1.8, 2.8) * s
	var h2: float = rng.randf_range(1.6, 2.6) * s
	var yaw: float = rng.randf() * TAU
	var xf1: Transform3D = mb.make_xf(p + Vector3(0.0, -0.2, 0.0), yaw, rng.randf_range(-0.2, 0.2), rng.randf_range(-0.2, 0.2))
	mb.frustum(xf1, 0.3 * s, 0.19 * s, h1, 5, col.darkened(0.3), col)
	var top1: Vector3 = xf1 * Vector3(0.0, h1, 0.0)
	var xf2: Transform3D = mb.make_xf(top1, yaw + rng.randf_range(-1.2, 1.2), rng.randf_range(0.35, 0.7), 0.0)
	mb.frustum(xf2, 0.19 * s, 0.04 * s, h2, 5, col, col.lightened(0.2))
	var nb: int = rng.randi_range(1, 3)
	for i in nb:
		var base: Vector3 = xf2 * Vector3(0.0, h2 * rng.randf_range(0.2, 0.7), 0.0)
		var bxf: Transform3D = mb.make_xf(base, rng.randf() * TAU, rng.randf_range(0.7, 1.3), 0.0)
		mb.frustum(bxf, 0.07 * s, 0.0, rng.randf_range(0.9, 1.8) * s, 4, col, col.lightened(0.15))
	coll.append(["cyl", Vector3(p.x, p.y + 1.2 * s, p.z), 0.34 * s, 2.4 * s])


func _pine(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, s: float) -> void:
	var green: Color = _jit(Color(0.1, 0.22, 0.19), rng, 0.2)
	var trunk: Color = Color(0.22, 0.16, 0.12)
	var xf: Transform3D = mb.make_xf(p + Vector3(0.0, -0.15, 0.0), rng.randf() * TAU)
	mb.frustum(xf, 0.2 * s, 0.12 * s, 1.8 * s, 5, trunk.darkened(0.2), trunk)
	var layers: int = 3
	if rng.randf() < 0.4:
		layers = 4
	for l in layers:
		var f: float = float(l) / float(layers)
		var base_y: float = (1.0 + f * 3.2) * s
		var rad: float = (2.0 - f * 1.2) * s
		var hgt: float = (2.6 - f * 0.6) * s
		var lxf: Transform3D = mb.make_xf(p + Vector3(0.0, base_y, 0.0), rng.randf() * TAU)
		var tip: Color = green.lightened(0.25)
		if l == layers - 1:
			tip = Color(0.86, 0.9, 0.95)
		mb.frustum(lxf, rad, 0.0, hgt, 6, green.darkened(0.2), tip)
	coll.append(["cyl", Vector3(p.x, p.y + 1.2 * s, p.z), 0.32 * s, 2.4 * s])


func _boulder(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, r: float, col: Color) -> void:
	mb.rock(p + Vector3(0.0, r * 0.1, 0.0), r, _jit(col, rng, 0.15), rng)
	coll.append(["cyl", Vector3(p.x, p.y + r * 0.5, p.z), r * 0.85, r * 1.1])


func _stump(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, s: float, col: Color) -> void:
	var r: float = 0.45 * s
	var h: float = rng.randf_range(0.5, 1.0)
	var c: Color = _jit(col, rng, 0.15)
	mb.frustum(mb.make_xf(p + Vector3(0.0, -0.1, 0.0), rng.randf() * TAU), r, r * 0.85, h, 6, c.darkened(0.3), c, true)
	coll.append(["cyl", Vector3(p.x, p.y + h * 0.5, p.z), r, h])


func _log(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, s: float, col: Color) -> void:
	var length: float = rng.randf_range(2.4, 4.2) * s
	var yaw: float = rng.randf() * TAU
	var c: Color = _jit(col, rng, 0.15)
	var along: Vector3 = Vector3(cos(yaw), 0.0, -sin(yaw))
	var xf: Transform3D = mb.make_xf(p + along * (length * 0.5) + Vector3(0.0, 0.32, 0.0), yaw, 0.0, PI * 0.5)
	mb.frustum(xf, 0.32 * s, 0.26 * s, length, 6, c.darkened(0.2), c, true)
	coll.append(["box", Vector3(p.x, p.y + 0.4, p.z), Vector3(length, 0.8, 0.7), yaw])


func _reeds(mb: MESHBUF, rng: RandomNumberGenerator, p: Vector3, count: int) -> void:
	var base: Color = Color(0.28, 0.32, 0.16)
	for i in count:
		var off: Vector3 = Vector3(rng.randf_range(-0.7, 0.7), -0.05, rng.randf_range(-0.7, 0.7))
		var h: float = rng.randf_range(1.0, 2.0)
		var xf: Transform3D = mb.make_xf(p + off, rng.randf() * TAU, rng.randf_range(-0.25, 0.25), rng.randf_range(-0.25, 0.25))
		mb.frustum(xf, 0.05, 0.0, h, 3, _jit(base, rng, 0.2).darkened(0.2), Color(0.58, 0.55, 0.32))


func _wall(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3) -> void:
	var length: float = rng.randf_range(3.0, 7.5)
	var h: float = rng.randf_range(1.5, 4.2)
	var th: float = rng.randf_range(0.7, 1.1)
	var yaw: float = rng.randf() * TAU
	var stone: Color = _jit(Color(0.36, 0.34, 0.32), rng, 0.15)
	mb.box(mb.make_xf(p + Vector3(0.0, -0.4, 0.0), yaw), Vector3(length, h + 0.4, th), stone.darkened(0.3), stone)
	# a broken crown: one lower block on top, off to one side
	var step_len: float = length * rng.randf_range(0.25, 0.45)
	var shift: float = rng.randf_range(-0.5, 0.5) * (length - step_len)
	var along: Vector3 = Vector3(cos(yaw), 0.0, -sin(yaw)) * shift
	mb.box(mb.make_xf(p + along + Vector3(0.0, h - 0.4, 0.0), yaw), Vector3(step_len, rng.randf_range(0.4, 1.2), th * 0.9), stone, stone.lightened(0.1))
	coll.append(["box", Vector3(p.x, p.y + h * 0.5 - 0.2, p.z), Vector3(length, h + 0.4, th), yaw])


func _pillar(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3) -> void:
	var h: float = rng.randf_range(2.5, 6.0)
	var r: float = rng.randf_range(0.45, 0.65)
	var stone: Color = _jit(Color(0.4, 0.38, 0.36), rng, 0.12)
	mb.frustum(mb.make_xf(p + Vector3(0.0, -0.3, 0.0), rng.randf() * TAU), r, r * 0.85, h, 6, stone.darkened(0.3), stone, true)
	coll.append(["cyl", Vector3(p.x, p.y + h * 0.5, p.z), r * 1.05, h])
	_rubble(mb, rng, p + Vector3(rng.randf_range(-1.2, 1.2), 0.0, rng.randf_range(-1.2, 1.2)))


func _rubble(mb: MESHBUF, rng: RandomNumberGenerator, p: Vector3) -> void:
	var n: int = rng.randi_range(2, 5)
	var stone: Color = Color(0.36, 0.34, 0.32)
	for i in n:
		var off: Vector3 = Vector3(rng.randf_range(-1.6, 1.6), -0.1, rng.randf_range(-1.6, 1.6))
		var sz: Vector3 = Vector3(rng.randf_range(0.5, 1.3), rng.randf_range(0.3, 0.9), rng.randf_range(0.5, 1.3))
		var c: Color = _jit(stone, rng, 0.2)
		mb.box(mb.make_xf(p + off, rng.randf() * TAU, rng.randf_range(-0.2, 0.2), rng.randf_range(-0.2, 0.2)), sz, c.darkened(0.25), c)


func _arch(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3) -> void:
	var yaw: float = rng.randf() * TAU
	var along: Vector3 = Vector3(cos(yaw), 0.0, -sin(yaw)) * 2.1
	var stone: Color = _jit(Color(0.4, 0.38, 0.36), rng, 0.1)
	var h: float = 4.6
	for sgn in [-1.0, 1.0]:
		var base: Vector3 = p + along * float(sgn)
		mb.frustum(mb.make_xf(base + Vector3(0.0, -0.3, 0.0), yaw), 0.6, 0.5, h, 6, stone.darkened(0.3), stone, true)
		coll.append(["cyl", Vector3(base.x, base.y + h * 0.5, base.z), 0.65, h])
	mb.box(mb.make_xf(p + Vector3(0.0, h - 0.3, 0.0), yaw), Vector3(5.6, 0.8, 1.1), stone.darkened(0.1), stone.lightened(0.1))


func _crystals(mg: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3, base_col: Color, tip_col: Color, size: float) -> void:
	var n: int = rng.randi_range(3, 6)
	for i in n:
		var off: Vector3 = Vector3(rng.randf_range(-1.1, 1.1), -0.1, rng.randf_range(-1.1, 1.1))
		var h: float = rng.randf_range(1.2, 4.8) * size
		var xf: Transform3D = mg.make_xf(p + off, rng.randf() * TAU, rng.randf_range(-0.35, 0.35), rng.randf_range(-0.35, 0.35))
		mg.frustum(xf, rng.randf_range(0.22, 0.5) * size, 0.0, h, 5, base_col, tip_col)
	coll.append(["cyl", Vector3(p.x, p.y + 1.0, p.z), 0.8, 2.0])


func _spike(mb: MESHBUF, coll: Array, rng: RandomNumberGenerator, p: Vector3) -> void:
	var h: float = rng.randf_range(3.0, 6.0)
	var c: Color = _jit(Color(0.17, 0.14, 0.21), rng, 0.15)
	mb.frustum(mb.make_xf(p + Vector3(0.0, -0.3, 0.0), rng.randf() * TAU, rng.randf_range(-0.12, 0.12), rng.randf_range(-0.12, 0.12)), rng.randf_range(0.5, 0.9), 0.0, h, 4, c.darkened(0.3), c.lightened(0.15))
	coll.append(["cyl", Vector3(p.x, p.y + h * 0.3, p.z), 0.6, h * 0.6])
