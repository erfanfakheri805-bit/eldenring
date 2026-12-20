extends RefCounted
## Collects flat-shaded, vertex-coloured triangles for one merged scenery mesh (trees, rocks, ruins of a chunk).
## Every solid sets `center` first: a triangle whose normal points toward that centre is flipped, so the winding
## is always right (Godot's front faces are clockwise) without thinking about it. Works for convex solids.

var verts: PackedVector3Array = PackedVector3Array()
var normals: PackedVector3Array = PackedVector3Array()
var colors: PackedColorArray = PackedColorArray()
var center: Vector3 = Vector3.ZERO
var triangle_count: int = 0


## Transform helper: origin at `pos`, turned by `yaw`, then leaned by tilt_x / tilt_z (radians).
func make_xf(pos: Vector3, yaw: float = 0.0, tilt_x: float = 0.0, tilt_z: float = 0.0) -> Transform3D:
	var b: Basis = Basis.from_euler(Vector3(tilt_x, yaw, tilt_z))
	return Transform3D(b, pos)


func tri_c(a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color) -> void:
	var n: Vector3 = (c - a).cross(b - a)
	if n.length_squared() < 0.0000001:
		return
	n = n.normalized()
	var mid: Vector3 = (a + b + c) / 3.0
	if n.dot(mid - center) < 0.0:
		var tv: Vector3 = b
		b = c
		c = tv
		var tc: Color = cb
		cb = cc
		cc = tc
		n = -n
	verts.append(a)
	verts.append(b)
	verts.append(c)
	normals.append(n)
	normals.append(n)
	normals.append(n)
	colors.append(ca)
	colors.append(cb)
	colors.append(cc)
	triangle_count += 1


func quad_c(a: Vector3, b: Vector3, c: Vector3, d: Vector3, ca: Color, cb: Color, cc: Color, cd: Color) -> void:
	tri_c(a, b, c, ca, cb, cc)
	tri_c(a, c, d, ca, cc, cd)


## A cone or frustum standing on xf's origin: radius r0 at the bottom, r1 at the top (0 = a point).
func frustum(xf: Transform3D, r0: float, r1: float, h: float, sides: int, c0: Color, c1: Color, cap_top: bool = false) -> void:
	center = xf * Vector3(0.0, h * 0.5, 0.0)
	var step: float = TAU / float(sides)
	var top_mid: Vector3 = xf * Vector3(0.0, h, 0.0)
	for k in sides:
		var a0: float = float(k) * step
		var a1: float = float(k + 1) * step
		var b0: Vector3 = xf * Vector3(cos(a0) * r0, 0.0, sin(a0) * r0)
		var b1: Vector3 = xf * Vector3(cos(a1) * r0, 0.0, sin(a1) * r0)
		var t0: Vector3 = xf * Vector3(cos(a0) * r1, h, sin(a0) * r1)
		var t1: Vector3 = xf * Vector3(cos(a1) * r1, h, sin(a1) * r1)
		tri_c(b0, t0, b1, c0, c1, c0)
		tri_c(b1, t0, t1, c0, c1, c1)
		if cap_top and r1 > 0.001:
			tri_c(top_mid, t0, t1, c1, c1, c1)


## A box standing on xf's origin (the middle of its bottom face). The bottom is left out.
func box(xf: Transform3D, size: Vector3, c0: Color, c1: Color) -> void:
	var hx: float = size.x * 0.5
	var hz: float = size.z * 0.5
	var h: float = size.y
	center = xf * Vector3(0.0, h * 0.5, 0.0)
	var b00: Vector3 = xf * Vector3(-hx, 0.0, -hz)
	var b10: Vector3 = xf * Vector3(hx, 0.0, -hz)
	var b11: Vector3 = xf * Vector3(hx, 0.0, hz)
	var b01: Vector3 = xf * Vector3(-hx, 0.0, hz)
	var t00: Vector3 = xf * Vector3(-hx, h, -hz)
	var t10: Vector3 = xf * Vector3(hx, h, -hz)
	var t11: Vector3 = xf * Vector3(hx, h, hz)
	var t01: Vector3 = xf * Vector3(-hx, h, hz)
	quad_c(b00, b10, t10, t00, c0, c0, c1, c1)
	quad_c(b10, b11, t11, t10, c0, c0, c1, c1)
	quad_c(b11, b01, t01, t11, c0, c0, c1, c1)
	quad_c(b01, b00, t00, t01, c0, c0, c1, c1)
	quad_c(t00, t10, t11, t01, c1, c1, c1, c1)


## A low-poly boulder: a jittered six-sided double pyramid half sunk into the ground.
func rock(pos: Vector3, radius: float, col: Color, rng: RandomNumberGenerator) -> void:
	var sides: int = 6
	var ring_y: float = radius * 0.28
	center = pos + Vector3(0.0, ring_y, 0.0)
	var top: Vector3 = pos + Vector3(rng.randf_range(-0.2, 0.2) * radius, radius * rng.randf_range(0.75, 1.0), rng.randf_range(-0.2, 0.2) * radius)
	var bottom: Vector3 = pos + Vector3(0.0, -radius * 0.35, 0.0)
	var ring: Array = []
	var phase: float = rng.randf() * TAU
	for k in sides:
		var a: float = phase + float(k) * TAU / float(sides)
		var rr: float = radius * rng.randf_range(0.8, 1.2)
		ring.append(pos + Vector3(cos(a) * rr, ring_y + rng.randf_range(-0.15, 0.15) * radius, sin(a) * rr))
	var dark: Color = col.darkened(0.35)
	var light: Color = col.lightened(0.12)
	for k in sides:
		var p0: Vector3 = ring[k]
		var p1: Vector3 = ring[(k + 1) % sides]
		tri_c(p0, top, p1, col, light, col)
		tri_c(p1, bottom, p0, col, dark, col)


## A single flat-lying quad (used for snow patches, water edges and the like).
func flat_quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	center = (a + b + c + d) * 0.25 - Vector3(0.0, 1.0, 0.0)
	quad_c(a, b, c, d, col, col, col, col)


func build() -> ArrayMesh:
	var mesh: ArrayMesh = ArrayMesh.new()
	if verts.size() == 0:
		return mesh
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
