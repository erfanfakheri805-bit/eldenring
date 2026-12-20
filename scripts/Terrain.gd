extends RefCounted
## Shape and colours of the ground: height(x, z), region weights, vertex colours and fog tint.
## Everything is a pure function of the position (seeded noise), so a chunk can be rebuilt at any time
## and always comes out the same. The map is Data.REGIONS blended softly, lakes only wading deep,
## steep mountains along the edge, and flat clearings around every lantern, person, pickup and arena.

const DATA = preload("res://scripts/Data.gd")

var _hills: FastNoiseLite
var _detail: FastNoiseLite
var _ridge: FastNoiseLite
var _pool: FastNoiseLite
var _tint: FastNoiseLite
var _forest: FastNoiseLite
var _cx: PackedFloat32Array = PackedFloat32Array()
var _cz: PackedFloat32Array = PackedFloat32Array()
var _cr: PackedFloat32Array = PackedFloat32Array()
var _w: PackedFloat32Array = PackedFloat32Array()
var _ground1: Array = []
var _ground2: Array = []
var _fog: Array = []
var _fog_mul: PackedFloat32Array = PackedFloat32Array()
## Flat clearings, stride 5: x, z, inner radius, outer radius, target height.
var _zone: PackedFloat32Array = PackedFloat32Array()
var _zone_n: int = 0
var _active: PackedInt32Array = PackedInt32Array()
var _use_active: bool = false


func _init() -> void:
	_hills = _make_noise(DATA.WORLD_SEED, 0.0022, 4)
	_detail = _make_noise(DATA.WORLD_SEED + 11, 0.012, 3)
	_ridge = _make_noise(DATA.WORLD_SEED + 23, 0.0035, 3)
	_pool = _make_noise(DATA.WORLD_SEED + 31, 0.009, 2)
	_tint = _make_noise(DATA.WORLD_SEED + 47, 0.03, 2)
	_forest = _make_noise(DATA.WORLD_SEED + 59, 0.013, 2)
	for r in DATA.REGIONS:
		var reg: Dictionary = r
		var c: Vector2 = reg["center"]
		_cx.append(c.x)
		_cz.append(c.y)
		_cr.append(float(reg["radius"]))
		_ground1.append(reg["ground"])
		_ground2.append(reg["ground2"])
		_fog.append(reg["fog"])
		_fog_mul.append(float(reg["fog_mul"]))
		_w.append(0.0)
	_build_zones()


func _make_noise(sd: int, freq: float, octaves: int) -> FastNoiseLite:
	var n: FastNoiseLite = FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = sd
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.fractal_gain = 0.5
	n.fractal_lacunarity = 2.0
	return n


func _add_zone(x: float, z: float, r_in: float, r_out: float, h: float) -> void:
	_zone.append(x)
	_zone.append(z)
	_zone.append(r_in)
	_zone.append(r_out)
	_zone.append(h)
	_zone_n += 1


func _build_zones() -> void:
	var floor_h: float = DATA.WATER_Y + 1.3
	for a in DATA.ARENAS:
		var ad: Dictionary = a
		var ap: Vector2 = ad["pos"]
		var rad: float = float(ad["radius"])
		_add_zone(ap.x, ap.y, rad + 3.0, rad + 22.0, maxf(raw_height(ap.x, ap.y), floor_h))
	var lantern_h: Array = []
	for l in DATA.LANTERNS:
		var ld: Dictionary = l
		var lp: Vector2 = ld["pos"]
		var lh: float = maxf(raw_height(lp.x, lp.y), floor_h)
		lantern_h.append(lh)
		_add_zone(lp.x, lp.y, 13.0, 28.0, lh)
	for n in DATA.NPCS:
		var nd: Dictionary = n
		var np: Vector2 = nd["pos"]
		var target: float = maxf(raw_height(np.x, np.y), floor_h)
		for i in DATA.LANTERNS.size():
			var ld2: Dictionary = DATA.LANTERNS[i]
			var lp2: Vector2 = ld2["pos"]
			if lp2.distance_to(np) < 40.0:
				target = float(lantern_h[i])
		_add_zone(np.x, np.y, 4.0, 10.0, target)
	for o in DATA.ORBS:
		var od: Dictionary = o
		var op: Vector2 = od["pos"]
		_add_zone(op.x, op.y, 2.5, 7.0, maxf(raw_height(op.x, op.y), floor_h))


## Soft region weights at a point; the result is written into the member array _w (read it right away).
func _weights(x: float, z: float) -> void:
	var n: int = _cr.size()
	var total: float = 0.0
	for i in n:
		var dx: float = x - _cx[i]
		var dz: float = z - _cz[i]
		var d: float = sqrt(dx * dx + dz * dz)
		var w: float = 1.0 - smoothstep(_cr[i] * 0.55, _cr[i] * 1.15, d)
		_w[i] = w
		total += w
	if total < 0.001:
		var best: int = 0
		var best_d: float = 1.0e9
		for i in n:
			var dx2: float = x - _cx[i]
			var dz2: float = z - _cz[i]
			var d2: float = sqrt(dx2 * dx2 + dz2 * dz2) - _cr[i]
			if d2 < best_d:
				best_d = d2
				best = i
		for i in n:
			_w[i] = 1.0 if i == best else 0.0
	else:
		for i in n:
			_w[i] = _w[i] / total


## The index of the region that dominates a point.
func region_at(x: float, z: float) -> int:
	_weights(x, z)
	var best: int = 0
	var best_w: float = -1.0
	for i in _w.size():
		if _w[i] > best_w:
			best_w = _w[i]
			best = i
	return best


## Ground height without the clearings (used to decide the clearings' own heights).
func raw_height(x: float, z: float) -> float:
	_weights(x, z)
	var hills: float = _hills.get_noise_2d(x, z)
	var detail: float = _detail.get_noise_2d(x, z)
	var ridge: float = 1.0 - absf(_ridge.get_noise_2d(x, z))
	ridge = ridge * ridge
	# marsh: low and flat, with pools that dip under the water line
	var marsh: float = 1.1 + hills * 3.0 + detail * 0.4
	var pool: float = smoothstep(-0.18, -0.5, _pool.get_noise_2d(x, z))
	marsh -= pool * 5.6
	var wood: float = 4.0 + hills * 10.0 + detail * 1.1
	var frost: float = 14.0 + hills * 12.0 + ridge * 26.0 + detail * 1.5
	var citadel: float = 7.0 + hills * 3.5 + detail * 0.6
	var spire: float = 9.0 + hills * 9.0 + ridge * 14.0 + detail * 1.8
	var h: float = marsh * _w[0] + wood * _w[1] + frost * _w[2] + citadel * _w[3] + spire * _w[4]
	var edge: float = smoothstep(690.0, 772.0, maxf(absf(x), absf(z)))
	h += edge * (62.0 + 36.0 * ridge)
	return h


## While a chunk is being built only the clearings that can reach it need to be looked at.
func begin_chunk(mid_x: float, mid_z: float, half: float) -> void:
	_active.clear()
	for k in _zone_n:
		var o: int = k * 5
		var dx: float = mid_x - _zone[o]
		var dz: float = mid_z - _zone[o + 1]
		var reach: float = half + _zone[o + 3]
		if dx * dx + dz * dz < reach * reach:
			_active.append(k)
	_use_active = true


func end_chunk() -> void:
	_use_active = false


func _apply_zone(h: float, x: float, z: float, k: int) -> float:
	var o: int = k * 5
	var dx: float = x - _zone[o]
	var dz: float = z - _zone[o + 1]
	var rout: float = _zone[o + 3]
	var d2: float = dx * dx + dz * dz
	if d2 >= rout * rout:
		return h
	var t: float = 1.0 - smoothstep(_zone[o + 2], rout, sqrt(d2))
	return lerpf(h, _zone[o + 4], t)


func height(x: float, z: float) -> float:
	var h: float = raw_height(x, z)
	if _use_active:
		for k in _active:
			h = _apply_zone(h, x, z, k)
	else:
		for k in _zone_n:
			h = _apply_zone(h, x, z, k)
	return maxf(h, DATA.WATER_Y - 1.2)


## Vertex colour of the ground: region colours, rock on steep slopes, mud near the water.
func ground_color(x: float, z: float, h: float, slope: float) -> Color:
	_weights(x, z)
	var t: float = clampf(_tint.get_noise_2d(x, z) * 0.9 + 0.5, 0.0, 1.0)
	var r: float = 0.0
	var g: float = 0.0
	var b: float = 0.0
	for i in _w.size():
		var w: float = _w[i]
		if w <= 0.001:
			continue
		var c1: Color = _ground1[i]
		var c2: Color = _ground2[i]
		var c: Color = c1.lerp(c2, t)
		r += c.r * w
		g += c.g * w
		b += c.b * w
	var col: Color = Color(r, g, b)
	col = col.lerp(Color(0.31, 0.3, 0.3), smoothstep(0.55, 1.0, slope))
	if h < DATA.WATER_Y + 0.8:
		col = col.lerp(Color(0.1, 0.1, 0.07), smoothstep(DATA.WATER_Y + 0.8, DATA.WATER_Y - 0.3, h))
	return col


## 0..1 density of vegetation / rubble at a point: clusters scenery into groves and fields of ruins.
func forest_at(x: float, z: float) -> float:
	return clampf(_forest.get_noise_2d(x, z) * 0.9 + 0.5, 0.0, 1.0)


## Fog colour and density multiplier at a point (blended over the regions).
func fog_color_at(x: float, z: float) -> Color:
	_weights(x, z)
	var r: float = 0.0
	var g: float = 0.0
	var b: float = 0.0
	for i in _w.size():
		var c: Color = _fog[i]
		r += c.r * _w[i]
		g += c.g * _w[i]
		b += c.b * _w[i]
	return Color(r, g, b)


func fog_mul_at(x: float, z: float) -> float:
	_weights(x, z)
	var m: float = 0.0
	for i in _w.size():
		m += _fog_mul[i] * _w[i]
	return m
