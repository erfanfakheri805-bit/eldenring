extends Node3D
## The open world (1600 x 1600 m). Terrain is streamed in 48 m chunks around Kael and every chunk is built in small
## steps inside a per-frame time budget, so walking never hitches: heights -> ground mesh -> trees/rocks/ruins ->
## collision -> enemy camps. The ground itself is analytic (ground_height), characters do not need a physics floor.
## This node also owns the water plane, the lanterns / people / pickups / boss gates and the 64 enemy camps.

const DATA = preload("res://scripts/Data.gd")
const TERRAIN = preload("res://scripts/Terrain.gd")
const MESHBUF = preload("res://scripts/MeshBuf.gd")
const SCENERY = preload("res://scripts/Scenery.gd")

const CELLS: int = 16
const CELL: float = 3.0
const CHUNK: float = 48.0
const VERT_N: int = 17
const PAD_N: int = 19
const CHUNK_MIN: int = -18
const CHUNK_MAX: int = 17
const VIEW_RADIUS: float = 3.4
const KEEP_RADIUS: float = 4.7
const BUDGET_US: int = 3500
const WATER_SNAP: float = 8.0
const WATER_TILES: int = 112
const PLACES_EVERY: float = 0.5
const ATTEMPTS: Array = [40, 60, 44, 46, 44]
const STAGE_DONE: int = 7

const LANTERN_PATH: String = "res://scripts/Lantern.gd"
const NPC_PATH: String = "res://scripts/Npc.gd"
const PICKUP_PATH: String = "res://scripts/Pickup.gd"
const ARENA_PATH: String = "res://scripts/ArenaGate.gd"
const ENEMY_PATH: String = "res://scripts/Enemy.gd"

var terrain: TERRAIN = null
var scenery: SCENERY = null
var enemies_root: Node3D = null
var places_root: Node3D = null
## Enemy camps: {"pos": Vector3, "kinds": Array, "region": int}
var camps: Array = []

var _chunks: Dictionary = {}
var _building: Array = []
var _camps_by_chunk: Dictionary = {}
var _camp_enemies: Dictionary = {}
## Circles where nothing grows (scenery) and where no camp may stand, stride 3: x, z, radius.
var _pois: PackedFloat32Array = PackedFloat32Array()
var _camp_block: PackedFloat32Array = PackedFloat32Array()
var _places: Array = []
var _arenas: Array = []
var _lost_node = null
var _enemy_script = null
var _ground_idx: PackedInt32Array = PackedInt32Array()
var _ground_mat: StandardMaterial3D = null
var _scenery_mat: StandardMaterial3D = null
var _glow_mat: StandardMaterial3D = null
var _water: MeshInstance3D = null
var _water_mat: StandardMaterial3D = null
var _focus: Vector3 = Vector3.ZERO
var _last_cx: int = 99999
var _last_cz: int = 99999
var _stream_t: float = 0.0
var _places_t: float = 0.0
var _water_t: float = 0.0


func _init() -> void:
	_ensure_terrain()


func _ensure_terrain() -> void:
	if terrain == null:
		terrain = TERRAIN.new()
	if scenery == null:
		scenery = SCENERY.new()


func _ready() -> void:
	_ensure_terrain()
	add_to_group("world")
	Game.world = self
	_build_index()
	_build_materials()
	_build_water()
	enemies_root = Node3D.new()
	enemies_root.name = "Enemies"
	add_child(enemies_root)
	places_root = Node3D.new()
	places_root.name = "Places"
	add_child(places_root)
	_enemy_script = load(ENEMY_PATH)
	_make_places()
	_generate_camps()


func _exit_tree() -> void:
	if Game.world == self:
		Game.world = null


# ---------------------------------------------------------------- public API

## The height of the ground at a point. Inside a built chunk this is exactly the rendered triangle surface.
func ground_height(x: float, z: float) -> float:
	var cx: int = floori(x / CHUNK)
	var cz: int = floori(z / CHUNK)
	if cx >= CHUNK_MIN and cx <= CHUNK_MAX and cz >= CHUNK_MIN and cz <= CHUNK_MAX:
		var key: int = _key(cx, cz)
		if _chunks.has(key):
			var c: Dictionary = _chunks[key]
			if int(c["stage"]) >= 1:
				var hp: PackedFloat32Array = c["hp"]
				return _hp_height(hp, x - float(cx) * CHUNK, z - float(cz) * CHUNK)
	return terrain.height(x, z)


func water_level() -> float:
	return DATA.WATER_Y


func is_water_at(x: float, z: float) -> bool:
	return ground_height(x, z) < DATA.WATER_Y - 0.05


func region_index_at(x: float, z: float) -> int:
	return terrain.region_at(x, z)


func region_name_at(x: float, z: float) -> String:
	var reg: Dictionary = DATA.REGIONS[terrain.region_at(x, z)]
	return str(reg["name"])


## Where the streaming is centred when there is no player yet (title screen).
func set_focus(p: Vector3) -> void:
	_focus = p


func focus_pos() -> Vector3:
	var p = Game.player
	if p != null and is_instance_valid(p):
		return p.global_position
	return _focus


## DayNight tints the water with the colour of the sky.
func set_water_tint(c: Color) -> void:
	if _water_mat != null:
		_water_mat.albedo_color = Color(c.r, c.g, c.b, 0.74)


## Builds every chunk whose centre is within radius_chunks of `center`, right now (loading screens, fast travel).
func prebuild(center: Vector3, radius_chunks: float) -> void:
	var cx0: int = floori(center.x / CHUNK)
	var cz0: int = floori(center.z / CHUNK)
	var span: int = int(ceil(radius_chunks)) + 1
	var list: Array = []
	for dz in range(-span, span + 1):
		for dx in range(-span, span + 1):
			var cx: int = cx0 + dx
			var cz: int = cz0 + dz
			if cx < CHUNK_MIN or cx > CHUNK_MAX or cz < CHUNK_MIN or cz > CHUNK_MAX:
				continue
			var d: float = _chunk_dist(cx, cz, center)
			if d <= radius_chunks * CHUNK:
				list.append([d, cx, cz])
	list.sort_custom(_cmp_first)
	for item in list:
		var ia: Array = item
		var key: int = _key(int(ia[1]), int(ia[2]))
		_request_chunk(int(ia[1]), int(ia[2]))
		_finish_chunk(key)


## True when every chunk within radius_m of the point is completely built.
func area_ready(center: Vector3, radius_m: float) -> bool:
	var cx0: int = floori(center.x / CHUNK)
	var cz0: int = floori(center.z / CHUNK)
	var span: int = int(ceil(radius_m / CHUNK)) + 1
	for dz in range(-span, span + 1):
		for dx in range(-span, span + 1):
			var cx: int = cx0 + dx
			var cz: int = cz0 + dz
			if cx < CHUNK_MIN or cx > CHUNK_MAX or cz < CHUNK_MIN or cz > CHUNK_MAX:
				continue
			if _chunk_dist(cx, cz, center) > radius_m:
				continue
			var key: int = _key(cx, cz)
			if not _chunks.has(key):
				return false
			var c: Dictionary = _chunks[key]
			if int(c["stage"]) < STAGE_DONE:
				return false
	return true


## Where Kael appears at a lantern (fast travel / respawn): beside it, facing it.
func lantern_spawn(id: String) -> Dictionary:
	var ld: Dictionary = DATA.lantern(id)
	var lp: Vector2 = Vector2.ZERO
	if not ld.is_empty():
		lp = ld["pos"]
	var sx: float = lp.x + 1.8
	var sz: float = lp.y + 2.2
	prebuild(Vector3(sx, 0.0, sz), 2.0)
	var yaw: float = atan2(sx - lp.x, sz - lp.y)
	return {"pos": Vector3(sx, ground_height(sx, sz), sz), "yaw": yaw}


## Resting at a lantern brings every camp back (and a boss that was not beaten).
func reset_camps() -> void:
	for k in _chunks.keys():
		var c: Dictionary = _chunks[k]
		var lst: Array = c["enemies"]
		for e in lst:
			if is_instance_valid(e):
				e.queue_free()
		lst.clear()
		c["spawn"] = null
		if int(c["stage"]) >= STAGE_DONE:
			c["stage"] = 6
			if not _building.has(int(k)):
				_building.append(int(k))
	_camp_enemies.clear()
	for a in _arenas:
		if is_instance_valid(a):
			a.call("reset")
	refresh_lost()


## Shows (or removes) the glowing marker where Kael dropped his Ash.
func refresh_lost() -> void:
	if _lost_node != null and is_instance_valid(_lost_node):
		_lost_node.queue_free()
	_lost_node = null
	if Game.lost_ash <= 0 or places_root == null:
		return
	var n: Node3D = _spawn_place(PICKUP_PATH)
	if n == null:
		return
	n.set("lost", true)
	n.set("amount", Game.lost_ash)
	n.position = Game.lost_pos
	places_root.add_child(n)
	_places.append([n, 140.0])
	_lost_node = n


func arena_node(id: String):
	for a in _arenas:
		if is_instance_valid(a) and str(a.get("arena_id")) == id:
			return a
	return null


func chunk_done_count() -> int:
	var n: int = 0
	for k in _chunks.keys():
		var c: Dictionary = _chunks[k]
		if int(c["stage"]) >= STAGE_DONE:
			n += 1
	return n


func stats() -> Dictionary:
	var alive: int = 0
	for e in get_tree().get_nodes_in_group("enemy"):
		if is_instance_valid(e):
			alive += 1
	return {"chunks": _chunks.size(), "done": chunk_done_count(), "building": _building.size(), "enemies": alive,
		"camps": camps.size(), "places": _places.size()}


# ---------------------------------------------------------------- per frame

func _process(delta: float) -> void:
	var fp: Vector3 = focus_pos()
	_water_t += delta
	if _water != null:
		_water.position = Vector3(snappedf(fp.x, WATER_SNAP), DATA.WATER_Y, snappedf(fp.z, WATER_SNAP))
		_water_mat.uv1_offset = Vector3(_water_t * 0.012, _water_t * 0.007, 0.0)
	var cx: int = floori(fp.x / CHUNK)
	var cz: int = floori(fp.z / CHUNK)
	_stream_t -= delta
	if cx != _last_cx or cz != _last_cz or _stream_t <= 0.0:
		_last_cx = cx
		_last_cz = cz
		_stream_t = 1.0
		_refresh_wanted(fp)
	_run_builder(BUDGET_US)
	_places_t -= delta
	if _places_t <= 0.0:
		_places_t = PLACES_EVERY
		_update_places(fp)


func _update_places(fp: Vector3) -> void:
	var i: int = _places.size() - 1
	while i >= 0:
		var item: Array = _places[i]
		var n = item[0]
		if not is_instance_valid(n):
			_places.remove_at(i)
		else:
			var dx: float = n.position.x - fp.x
			var dz: float = n.position.z - fp.z
			var on: bool = sqrt(dx * dx + dz * dz) < float(item[1])
			if n.visible != on:
				n.visible = on
		i -= 1


# ---------------------------------------------------------------- streaming

func _key(cx: int, cz: int) -> int:
	return (cx + 64) * 256 + (cz + 64)


func _chunk_dist(cx: int, cz: int, p: Vector3) -> float:
	var dx: float = float(cx) * CHUNK + CHUNK * 0.5 - p.x
	var dz: float = float(cz) * CHUNK + CHUNK * 0.5 - p.z
	return sqrt(dx * dx + dz * dz)


func _cmp_first(a: Array, b: Array) -> bool:
	return float(a[0]) < float(b[0])


func _refresh_wanted(fp: Vector3) -> void:
	var cx0: int = floori(fp.x / CHUNK)
	var cz0: int = floori(fp.z / CHUNK)
	var span: int = int(ceil(KEEP_RADIUS)) + 1
	var fresh: Array = []
	for dz in range(-span, span + 1):
		for dx in range(-span, span + 1):
			var cx: int = cx0 + dx
			var cz: int = cz0 + dz
			if cx < CHUNK_MIN or cx > CHUNK_MAX or cz < CHUNK_MIN or cz > CHUNK_MAX:
				continue
			var d: float = _chunk_dist(cx, cz, fp)
			if d <= VIEW_RADIUS * CHUNK and not _chunks.has(_key(cx, cz)):
				fresh.append([d, cx, cz])
	for f in fresh:
		var fa: Array = f
		_request_chunk(int(fa[1]), int(fa[2]))
	var drop: Array = []
	for k in _chunks.keys():
		var c: Dictionary = _chunks[k]
		if _chunk_dist(int(c["cx"]), int(c["cz"]), fp) > KEEP_RADIUS * CHUNK:
			drop.append(int(k))
	for k in drop:
		_free_chunk(int(k))
	# the unfinished chunks nearest to Kael are built first
	var order: Array = []
	for k in _building:
		if _chunks.has(int(k)):
			var c2: Dictionary = _chunks[int(k)]
			order.append([_chunk_dist(int(c2["cx"]), int(c2["cz"]), fp), int(k)])
	order.sort_custom(_cmp_first)
	_building = []
	for o in order:
		var oa: Array = o
		_building.append(int(oa[1]))


func _request_chunk(cx: int, cz: int) -> void:
	var key: int = _key(cx, cz)
	if _chunks.has(key):
		return
	var hp: PackedFloat32Array = PackedFloat32Array()
	hp.resize(PAD_N * PAD_N)
	_chunks[key] = {"key": key, "cx": cx, "cz": cz, "stage": 0, "row": 0, "hp": hp, "node": null, "enemies": [], "spawn": null}
	_building.append(key)


func _free_chunk(key: int) -> void:
	if not _chunks.has(key):
		return
	var c: Dictionary = _chunks[key]
	var node = c["node"]
	if node != null and is_instance_valid(node):
		node.queue_free()
	var lst: Array = c["enemies"]
	for e in lst:
		if is_instance_valid(e):
			e.queue_free()
	if _camps_by_chunk.has(key):
		var ids: Array = _camps_by_chunk[key]
		for i in ids:
			_camp_enemies.erase(int(i))
	_chunks.erase(key)
	_building.erase(key)


func _run_builder(budget_us: int) -> void:
	var t0: int = Time.get_ticks_usec()
	while _building.size() > 0:
		var key: int = int(_building[0])
		if not _chunks.has(key):
			_building.remove_at(0)
			continue
		if _advance(key, t0):
			_building.remove_at(0)
		if Time.get_ticks_usec() - t0 >= budget_us:
			break


func _finish_chunk(key: int) -> void:
	var t_inf: int = Time.get_ticks_usec() + 100000000000
	var guard: int = 0
	while _chunks.has(key) and guard < 4000:
		guard += 1
		if _advance(key, t_inf):
			break
	_building.erase(key)


## Runs the next piece of work of a chunk. Returns true when the whole chunk is finished.
func _advance(key: int, t0: int) -> bool:
	var c: Dictionary = _chunks[key]
	var stage: int = int(c["stage"])
	var done: bool = false
	if stage == 0:
		done = _st_heights(c, t0)
	elif stage == 1:
		done = _st_ground_verts(c, t0)
	elif stage == 2:
		done = _st_ground_mesh(c)
	elif stage == 3:
		done = _st_scenery(c, t0)
	elif stage == 4:
		done = _st_scenery_mesh(c)
	elif stage == 5:
		done = _st_collision(c, t0)
	elif stage == 6:
		done = _st_enemies(c)
	else:
		return true
	if done:
		c["stage"] = stage + 1
		c["row"] = 0
	return int(c["stage"]) >= STAGE_DONE


# ---------------------------------------------------------------- chunk stages

## Stage 0: the padded 19 x 19 height grid (one ring around the 17 x 17 vertices, for smooth normals).
func _st_heights(c: Dictionary, t0: int) -> bool:
	var hp: PackedFloat32Array = c["hp"]
	var row: int = int(c["row"])
	var ox: float = float(int(c["cx"])) * CHUNK
	var oz: float = float(int(c["cz"])) * CHUNK
	terrain.begin_chunk(ox + CHUNK * 0.5, oz + CHUNK * 0.5, CHUNK * 0.8)
	while row < PAD_N:
		var z: float = oz + float(row - 1) * CELL
		var base: int = row * PAD_N
		for i in PAD_N:
			hp[base + i] = terrain.height(ox + float(i - 1) * CELL, z)
		row += 1
		if Time.get_ticks_usec() - t0 > BUDGET_US:
			break
	terrain.end_chunk()
	c["hp"] = hp
	c["row"] = row
	return row >= PAD_N


## Stage 1: vertex positions, smooth normals, colours and texture coordinates of the ground.
func _st_ground_verts(c: Dictionary, t0: int) -> bool:
	var row: int = int(c["row"])
	var hp: PackedFloat32Array = c["hp"]
	var verts: PackedVector3Array = PackedVector3Array()
	var norms: PackedVector3Array = PackedVector3Array()
	var cols: PackedColorArray = PackedColorArray()
	var uvs: PackedVector2Array = PackedVector2Array()
	if row == 0:
		verts.resize(VERT_N * VERT_N)
		norms.resize(VERT_N * VERT_N)
		cols.resize(VERT_N * VERT_N)
		uvs.resize(VERT_N * VERT_N)
	else:
		verts = c["verts"]
		norms = c["norms"]
		cols = c["cols"]
		uvs = c["uvs"]
	var ox: float = float(int(c["cx"])) * CHUNK
	var oz: float = float(int(c["cz"])) * CHUNK
	while row < VERT_N:
		for ix in VERT_N:
			var q: int = (row + 1) * PAD_N + ix + 1
			var h: float = hp[q]
			var n: Vector3 = Vector3(hp[q - 1] - hp[q + 1], 2.0 * CELL, hp[q - PAD_N] - hp[q + PAD_N]).normalized()
			var wx: float = ox + float(ix) * CELL
			var wz: float = oz + float(row) * CELL
			var vi: int = row * VERT_N + ix
			verts[vi] = Vector3(float(ix) * CELL, h, float(row) * CELL)
			norms[vi] = n
			cols[vi] = terrain.ground_color(wx, wz, h, 1.0 - n.y)
			uvs[vi] = Vector2(wx * 0.09, wz * 0.09)
		row += 1
		if Time.get_ticks_usec() - t0 > BUDGET_US:
			break
	c["verts"] = verts
	c["norms"] = norms
	c["cols"] = cols
	c["uvs"] = uvs
	c["row"] = row
	return row >= VERT_N


## Stage 2: the chunk node and its ground mesh.
func _st_ground_mesh(c: Dictionary) -> bool:
	var node: Node3D = Node3D.new()
	node.position = Vector3(float(int(c["cx"])) * CHUNK, 0.0, float(int(c["cz"])) * CHUNK)
	add_child(node)
	c["node"] = node
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = c["verts"]
	arrays[Mesh.ARRAY_NORMAL] = c["norms"]
	arrays[Mesh.ARRAY_COLOR] = c["cols"]
	arrays[Mesh.ARRAY_TEX_UV] = c["uvs"]
	arrays[Mesh.ARRAY_INDEX] = _ground_idx
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _ground_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(mi)
	c["verts"] = null
	c["norms"] = null
	c["cols"] = null
	c["uvs"] = null
	return true


## Stage 3: trees, rocks, ruins, crystals ... scattered with a seeded generator (the same chunk always looks the same).
func _st_scenery(c: Dictionary, t0: int) -> bool:
	var cx: int = int(c["cx"])
	var cz: int = int(c["cz"])
	var ox: float = float(cx) * CHUNK
	var oz: float = float(cz) * CHUNK
	if not c.has("rng"):
		var r0: RandomNumberGenerator = RandomNumberGenerator.new()
		r0.seed = DATA.WORLD_SEED * 31 + int(c["key"])
		c["rng"] = r0
		c["mb"] = MESHBUF.new()
		c["mg"] = MESHBUF.new()
		c["coll"] = []
		c["att"] = 0
		c["pois"] = _pois_near(ox, oz)
		var reg0: int = terrain.region_at(ox + CHUNK * 0.5, oz + CHUNK * 0.5)
		c["total"] = int(ATTEMPTS[reg0])
	var rng: RandomNumberGenerator = c["rng"]
	var mb: MESHBUF = c["mb"]
	var mg: MESHBUF = c["mg"]
	var coll: Array = c["coll"]
	var hp: PackedFloat32Array = c["hp"]
	var pois: PackedFloat32Array = c["pois"]
	var total: int = int(c["total"])
	var n: int = int(c["att"])
	while n < total:
		n += 1
		var lx: float = rng.randf_range(1.5, CHUNK - 1.5)
		var lz: float = rng.randf_range(1.5, CHUNK - 1.5)
		var wx: float = ox + lx
		var wz: float = oz + lz
		if _in_circles(pois, wx, wz):
			continue
		var h: float = _hp_height(hp, lx, lz)
		var gx: float = (_hp_height(hp, minf(lx + 2.0, CHUNK - 0.01), lz) - _hp_height(hp, maxf(lx - 2.0, 0.0), lz)) * 0.25
		var gz: float = (_hp_height(hp, lx, minf(lz + 2.0, CHUNK - 0.01)) - _hp_height(hp, lx, maxf(lz - 2.0, 0.0))) * 0.25
		var grad: float = sqrt(gx * gx + gz * gz)
		var region: int = terrain.region_at(wx, wz)
		var wet: bool = h < DATA.WATER_Y + 0.3
		if grad < 1.0 and (not wet or region == 0):
			var slope: float = 1.0 - 1.0 / sqrt(1.0 + grad * grad)
			scenery.place(mb, mg, coll, rng, region, Vector3(lx, h, lz), terrain.forest_at(wx, wz), wet, slope)
		if Time.get_ticks_usec() - t0 > BUDGET_US:
			break
	c["att"] = n
	return n >= total


## Stage 4: the merged scenery meshes (lit and glowing).
func _st_scenery_mesh(c: Dictionary) -> bool:
	var node: Node3D = c["node"]
	var mb: MESHBUF = c["mb"]
	var mg: MESHBUF = c["mg"]
	if mb.triangle_count > 0:
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = mb.build()
		mi.material_override = _scenery_mat
		node.add_child(mi)
	if mg.triangle_count > 0:
		var mi2: MeshInstance3D = MeshInstance3D.new()
		mi2.mesh = mg.build()
		mi2.material_override = _glow_mat
		mi2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(mi2)
	c["mb"] = null
	c["mg"] = null
	return true


## Stage 5: solid shapes for trees, rocks and walls (layer 1).
func _st_collision(c: Dictionary, t0: int) -> bool:
	var coll: Array = c["coll"]
	if coll.is_empty():
		c["coll"] = null
		return true
	var node: Node3D = c["node"]
	var body: StaticBody3D = null
	var i: int = int(c["row"])
	if i == 0:
		body = StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		node.add_child(body)
		c["body"] = body
	else:
		body = c["body"]
	while i < coll.size():
		var e: Array = coll[i]
		var centre: Vector3 = e[1]
		var cs: CollisionShape3D = CollisionShape3D.new()
		if str(e[0]) == "cyl":
			var cyl: CylinderShape3D = CylinderShape3D.new()
			cyl.radius = float(e[2])
			cyl.height = float(e[3])
			cs.shape = cyl
			cs.position = centre
		else:
			var box: BoxShape3D = BoxShape3D.new()
			var size: Vector3 = e[2]
			box.size = size
			cs.shape = box
			cs.position = centre
			cs.rotation.y = float(e[3])
		body.add_child(cs)
		i += 1
		if Time.get_ticks_usec() - t0 > BUDGET_US:
			break
	c["row"] = i
	if i >= coll.size():
		c["coll"] = null
		return true
	return false


## Stage 6: the enemies of the camps in this chunk, one per call.
func _st_enemies(c: Dictionary) -> bool:
	if c["spawn"] == null:
		var list: Array = []
		var key: int = int(c["key"])
		if _camps_by_chunk.has(key) and _enemy_script != null:
			var ids: Array = _camps_by_chunk[key]
			for ci in ids:
				var camp_i: int = int(ci)
				if Game.cleared_camps.has(str(camp_i)):
					continue
				var camp: Dictionary = camps[camp_i]
				var kinds: Array = camp["kinds"]
				var base: Vector3 = camp["pos"]
				for j in kinds.size():
					var a: float = TAU * float(j) / float(kinds.size()) + float(camp_i) * 0.7
					var r: float = 1.8 + 0.9 * float(j)
					list.append([camp_i, str(kinds[j]), base.x + cos(a) * r, base.z + sin(a) * r, a])
		c["spawn"] = list
	var spawn: Array = c["spawn"]
	if spawn.is_empty():
		return true
	var item: Array = spawn.pop_back()
	_spawn_enemy(c, item)
	return spawn.is_empty()


func _spawn_enemy(c: Dictionary, item: Array) -> void:
	var camp_i: int = int(item[0])
	var x: float = float(item[2])
	var z: float = float(item[3])
	var h: float = ground_height(x, z)
	if h < DATA.WATER_Y + 0.2:
		var camp: Dictionary = camps[camp_i]
		var base: Vector3 = camp["pos"]
		x = lerpf(x, base.x, 0.8)
		z = lerpf(z, base.z, 0.8)
		h = ground_height(x, z)
	var e = CharacterBody3D.new()
	e.set_script(_enemy_script)
	e.call("configure", str(item[1]), camp_i)
	e.position = Vector3(x, h, z)
	e.rotation.y = float(item[4]) + PI
	enemies_root.add_child(e)
	e.connect("died", _on_enemy_died)
	var lst: Array = c["enemies"]
	lst.append(e)
	if not _camp_enemies.has(camp_i):
		_camp_enemies[camp_i] = []
	var group: Array = _camp_enemies[camp_i]
	group.append(e)


func _on_enemy_died(enemy) -> void:
	var camp_i: int = int(enemy.camp)
	if camp_i < 0 or not _camp_enemies.has(camp_i):
		return
	var group: Array = _camp_enemies[camp_i]
	for e in group:
		if is_instance_valid(e) and bool(e.call("is_alive")):
			return
	Game.cleared_camps[str(camp_i)] = true


# ---------------------------------------------------------------- helpers for the stages

## Height of the chunk surface at chunk-local (lx, lz): exactly the triangle the mesh draws there.
func _hp_height(hp: PackedFloat32Array, lx: float, lz: float) -> float:
	var gx: float = lx / CELL
	var gz: float = lz / CELL
	var ix: int = clampi(int(floor(gx)), 0, CELLS - 1)
	var iz: int = clampi(int(floor(gz)), 0, CELLS - 1)
	var u: float = gx - float(ix)
	var v: float = gz - float(iz)
	var i00: int = (iz + 1) * PAD_N + ix + 1
	var h00: float = hp[i00]
	var h10: float = hp[i00 + 1]
	var h01: float = hp[i00 + PAD_N]
	var h11: float = hp[i00 + PAD_N + 1]
	if u >= v:
		return h00 + (h10 - h00) * u + (h11 - h10) * v
	return h00 + (h11 - h01) * u + (h01 - h00) * v


func _in_circles(list: PackedFloat32Array, x: float, z: float) -> bool:
	var i: int = 0
	while i < list.size():
		var dx: float = x - list[i]
		var dz: float = z - list[i + 1]
		var r: float = list[i + 2]
		if dx * dx + dz * dz < r * r:
			return true
		i += 3
	return false


## The no-scenery circles that touch the chunk whose south-west corner is (ox, oz).
func _pois_near(ox: float, oz: float) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	var i: int = 0
	while i < _pois.size():
		var px: float = _pois[i]
		var pz: float = _pois[i + 1]
		var r: float = _pois[i + 2]
		var nx: float = clampf(px, ox, ox + CHUNK)
		var nz: float = clampf(pz, oz, oz + CHUNK)
		var dx: float = nx - px
		var dz: float = nz - pz
		if dx * dx + dz * dz < (r + 1.0) * (r + 1.0):
			out.append(px)
			out.append(pz)
			out.append(r)
		i += 3
	return out


# ---------------------------------------------------------------- setup

func _build_index() -> void:
	_ground_idx = PackedInt32Array()
	for iz in CELLS:
		for ix in CELLS:
			var i00: int = iz * VERT_N + ix
			var i10: int = i00 + 1
			var i01: int = i00 + VERT_N
			var i11: int = i01 + 1
			_ground_idx.append(i00)
			_ground_idx.append(i10)
			_ground_idx.append(i11)
			_ground_idx.append(i00)
			_ground_idx.append(i11)
			_ground_idx.append(i01)


func _build_materials() -> void:
	_ground_mat = StandardMaterial3D.new()
	_ground_mat.vertex_color_use_as_albedo = true
	_ground_mat.albedo_texture = _make_grain(64, 0.72, 1.0, 5)
	_ground_mat.roughness = 1.0
	_ground_mat.metallic_specular = 0.0
	_scenery_mat = StandardMaterial3D.new()
	_scenery_mat.vertex_color_use_as_albedo = true
	_scenery_mat.roughness = 1.0
	_scenery_mat.metallic_specular = 0.0
	_scenery_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_glow_mat = StandardMaterial3D.new()
	_glow_mat.vertex_color_use_as_albedo = true
	_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow_mat.cull_mode = BaseMaterial3D.CULL_DISABLED


## A small seamless grayscale grain texture (periodic sines plus speckle), values between lo and hi.
func _make_grain(size: int, lo: float, hi: float, sd: int) -> ImageTexture:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = sd
	var data: PackedByteArray = PackedByteArray()
	data.resize(size * size * 3)
	var idx: int = 0
	for y in size:
		var fy: float = float(y) / float(size) * TAU
		for x in size:
			var fx: float = float(x) / float(size) * TAU
			var w: float = sin(fx * 3.0 + sin(fy * 2.0) * 1.7) * 0.5 + sin(fy * 5.0 + sin(fx * 3.0) * 1.3) * 0.3 + sin((fx + fy) * 7.0) * 0.2
			var g: float = lerpf(lo, hi, clampf(w * 0.35 + 0.5 + rng.randf_range(-0.12, 0.12), 0.0, 1.0))
			var b: int = int(clampf(g, 0.0, 1.0) * 255.0)
			data[idx] = b
			data[idx + 1] = b
			data[idx + 2] = b
			idx += 3
	var img: Image = Image.create_from_data(size, size, false, Image.FORMAT_RGB8, data)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _build_water() -> void:
	var size: float = float(WATER_TILES) * WATER_SNAP
	var pm: PlaneMesh = PlaneMesh.new()
	pm.size = Vector2(size, size)
	pm.subdivide_width = 24
	pm.subdivide_depth = 24
	_water_mat = StandardMaterial3D.new()
	_water_mat.albedo_color = Color(0.16, 0.26, 0.28, 0.74)
	_water_mat.albedo_texture = _make_grain(64, 0.7, 1.0, 99)
	_water_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_water_mat.roughness = 0.25
	_water_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_water_mat.uv1_scale = Vector3(float(WATER_TILES), float(WATER_TILES), 1.0)
	_water = MeshInstance3D.new()
	_water.mesh = pm
	_water.material_override = _water_mat
	_water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_water.position = Vector3(0.0, DATA.WATER_Y, 0.0)
	add_child(_water)


# ---------------------------------------------------------------- lanterns, people, pickups, boss gates

func _spawn_place(path: String) -> Node3D:
	var scr = load(path)
	if scr == null:
		push_warning("World: could not load " + path)
		return null
	var n: Node3D = Node3D.new()
	n.set_script(scr)
	return n


func _add_block(p: Vector2, scenery_r: float, camp_r: float) -> void:
	if scenery_r > 0.0:
		_pois.append(p.x)
		_pois.append(p.y)
		_pois.append(scenery_r)
	if camp_r > 0.0:
		_camp_block.append(p.x)
		_camp_block.append(p.y)
		_camp_block.append(camp_r)


func _make_places() -> void:
	for l in DATA.LANTERNS:
		var ld: Dictionary = l
		var lp: Vector2 = ld["pos"]
		_add_block(lp, 14.0, 40.0)
		var n: Node3D = _spawn_place(LANTERN_PATH)
		if n == null:
			continue
		n.set("lantern_id", str(ld["id"]))
		n.set("after_boss", str(ld.get("after_boss", "")))
		n.position = Vector3(lp.x, terrain.height(lp.x, lp.y), lp.y)
		places_root.add_child(n)
		_places.append([n, 170.0])
	for p in DATA.NPCS:
		var pd: Dictionary = p
		var pp: Vector2 = pd["pos"]
		_add_block(pp, 6.0, 30.0)
		var n2: Node3D = _spawn_place(NPC_PATH)
		if n2 == null:
			continue
		n2.set("npc_id", str(pd["id"]))
		n2.position = Vector3(pp.x, terrain.height(pp.x, pp.y), pp.y)
		places_root.add_child(n2)
		_places.append([n2, 90.0])
	for o in DATA.ORBS:
		var od: Dictionary = o
		var op: Vector2 = od["pos"]
		_add_block(op, 5.0, 8.0)
		var n3: Node3D = _spawn_place(PICKUP_PATH)
		if n3 == null:
			continue
		n3.set("pickup_id", str(od["id"]))
		n3.position = Vector3(op.x, terrain.height(op.x, op.y), op.y)
		places_root.add_child(n3)
		_places.append([n3, 90.0])
	for a in DATA.ARENAS:
		var ad: Dictionary = a
		var ap: Vector2 = ad["pos"]
		var rad: float = float(ad["radius"])
		var gp: Vector2 = ad["gate"]
		var out_dir: Vector2 = (gp - ap).normalized()
		_add_block(ap, rad + 7.0, rad + 45.0)
		_add_block(gp + out_dir * 10.0, 9.0, 0.0)
		var n4: Node3D = _spawn_place(ARENA_PATH)
		if n4 == null:
			continue
		n4.set("arena_id", str(ad["id"]))
		n4.position = Vector3(ap.x, terrain.height(ap.x, ap.y), ap.y)
		places_root.add_child(n4)
		_places.append([n4, 175.0])
		_arenas.append(n4)


# ---------------------------------------------------------------- enemy camps

func _camp_ok(x: float, z: float) -> bool:
	if absf(x) > 700.0 or absf(z) > 700.0:
		return false
	if _in_circles(_camp_block, x, z):
		return false
	for c in camps:
		var cd: Dictionary = c
		var cp: Vector3 = cd["pos"]
		var dx: float = x - cp.x
		var dz: float = z - cp.z
		if dx * dx + dz * dz < 3600.0:
			return false
	var h: float = terrain.height(x, z)
	if h < DATA.WATER_Y + 0.9:
		return false
	var sx: float = absf(terrain.height(x + 3.0, z) - h)
	var sz: float = absf(terrain.height(x, z + 3.0) - h)
	return maxf(sx, sz) / 3.0 < 0.4


func _add_camp(x: float, z: float, kinds: Array) -> void:
	var region: int = terrain.region_at(x, z)
	camps.append({"pos": Vector3(x, terrain.height(x, z), z), "kinds": kinds, "region": region})
	var idx: int = camps.size() - 1
	var key: int = _key(floori(x / CHUNK), floori(z / CHUNK))
	if not _camps_by_chunk.has(key):
		_camps_by_chunk[key] = []
	var ids: Array = _camps_by_chunk[key]
	ids.append(idx)
	_pois.append(x)
	_pois.append(z)
	_pois.append(6.0)


func _generate_camps() -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = DATA.WORLD_SEED * 7 + 3
	# two hand-placed starter camps close to the first lantern, then the rest scattered by the seed
	var forced: Array = [Vector2(-38.0, 92.0), Vector2(64.0, -82.0)]
	for f in forced:
		var fv: Vector2 = f
		var found: bool = false
		var tries_f: int = 0
		while not found and tries_f < 60:
			var ang: float = float(tries_f) * 2.4
			var rad: float = float(tries_f) * 1.5
			var fx: float = fv.x + cos(ang) * rad
			var fz: float = fv.y + sin(ang) * rad
			if _camp_ok(fx, fz):
				_add_camp(fx, fz, ["lost", "lost"])
				found = true
			tries_f += 1
	var tries: int = 0
	while camps.size() < DATA.CAMP_COUNT and tries < 6000:
		tries += 1
		var x: float = rng.randf_range(-700.0, 700.0)
		var z: float = rng.randf_range(-700.0, 700.0)
		if x * x + z * z < 75.0 * 75.0:
			continue
		if not _camp_ok(x, z):
			continue
		var tier: int = int(DATA.REGIONS[terrain.region_at(x, z)]["tier"])
		var table: Array = DATA.CAMP_TABLE[tier]
		var kinds: Array = table[rng.randi_range(0, table.size() - 1)]
		_add_camp(x, z, kinds)
