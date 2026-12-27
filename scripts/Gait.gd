extends RefCounted
## Procedural locomotion for Humanoid.gd (idle, walk, run, sprint, strafe, back-step).
##
## The feet are planted: the stance foot stays where it landed (heel strike, flat, toe-off) while the hips travel over
## it, the swing foot flies to the next step, both legs are solved with two-bone IK and the hips height follows the
## legs, so feet neither slide nor float. The upper body adds arm swing, hip / chest counter twist, lean, a roll into
## turns, breathing and idle weight shifts. Output is a flat array of joint angles (degrees, YXZ).

const L1: float = 0.44          # thigh
const L2: float = 0.44          # shin
const HIP_X: float = 0.12       # half distance between the hip joints
const HIP_DROP: float = 0.02    # hip joints sit this far below the hips origin
const SOLE: float = 0.07        # ankle height above the sole
const HEEL: float = 0.075       # sole: heel behind the ankle
const TOE: float = 0.195        # sole: toe ahead of the ankle
const REACH: float = 0.868      # longest the leg may stretch

# state array indices (Humanoid fills it every frame)
const S_PHASE: int = 0
const S_SPEED: int = 1          # metres per second
const S_FWD: int = 2            # +1 moving the way the body faces, -1 backwards
const S_SIDE: int = 3           # +1 moving to the right of the body, -1 to the left
const S_ACCEL: int = 4          # m/s^2
const S_TURN: int = 5           # radians per second, + = turning left
const S_TIRED: int = 6          # 0..1
const S_CARRY: int = 7          # 0..1 relaxed travel pose (out of combat)
const S_TIME: int = 8
const S_SIZE: int = 9
const OUT_SIZE: int = 48        # 15 joints x 3, then hips x, hips height above the ground, hips z

# style per stance: [foot clearance, lean, arm swing, extra stance width, slump, cadence, drag of the right leg]
const STYLE: Dictionary = {
	"kael": [1.0, 1.0, 1.0, 0.0, 0.0, 1.0, 0.0],
	"lost": [0.55, 1.4, 0.6, 0.05, 1.0, 0.85, 0.45],
}


## Steps per second / 2 (full gait cycles per second) at speed v. Strafing takes quicker, shorter steps.
static func cadence(v: float, side: float) -> float:
	var f: float = 0.70 + 0.22 * v
	if v > 5.4:
		f = 1.888 + 0.08 * (v - 5.4)
	return f * (1.0 + 0.7 * absf(side))


## Share of a gait cycle that each foot stays on the ground.
static func duty(v: float) -> float:
	if v < 1.5:
		return 0.64
	if v < 4.0:
		return 0.64 - 0.096 * (v - 1.5)
	return maxf(0.40 - 0.032 * (v - 4.0), 0.22)


static func style(stance: String) -> Array:
	if STYLE.has(stance):
		return STYLE[stance]
	return STYLE["kael"]


## Fills o (OUT_SIZE floats). base: 45 floats (guard pose). arms: "carry" / "run" / "sprint" -> 18 floats
## (sh_l el_l wr_l sh_r el_r wr_r), may be empty. state: S_SIZE floats.
## Returns the 0..1 weight of the walking legs (0 = the guard stance).
static func pose(o: Array, base: Array, arms: Dictionary, stance: String, state: Array) -> float:
	var st: Array = style(stance)
	var ph: float = state[S_PHASE]
	var v: float = state[S_SPEED]
	var hf: float = state[S_FWD]
	var hs: float = state[S_SIDE]
	var accel: float = state[S_ACCEL]
	var turn: float = state[S_TURN]
	var tired: float = state[S_TIRED]
	var carry: float = state[S_CARRY]
	var t: float = state[S_TIME]
	var move: float = smoothstep(0.08, 0.7, v)
	var idle: float = 1.0 - move
	var fwd: float = maxf(hf, 0.0)
	var run: float = smoothstep(2.4, 4.8, v) * fwd
	var sprint: float = smoothstep(6.2, 8.4, v) * fwd
	for i in range(45):
		o[i] = float(base[i])

	# ---- legs: planted-foot gait
	var d: float = duty(v)
	var travel: float = minf(v / maxf(cadence(v, hs), 0.1) * d, 1.0)
	var heel_pitch: float = lerpf(15.0, 8.0, run) * fwd
	var toe_pitch: float = lerpf(28.0, 46.0, run) * fwd
	var clear: float = minf(0.02 + 0.045 * v, 0.36) * float(st[0])
	var width: float = float(st[3]) + 0.10 * absf(hs)
	var cl: Array = _foot(ph, d, travel, heel_pitch, toe_pitch, clear)
	var cr: Array = _foot(fposmod(ph + 0.5, 1.0), d, travel, heel_pitch, toe_pitch, clear * (1.0 - float(st[6])))

	var bob: float = cos(TAU * 2.0 * (ph - d * 0.5))
	var hop: float = 0.35 * maxf(0.5 - d, 0.0)
	var walk_bob: float = 0.016 * clampf((d - 0.42) / 0.15, 0.0, 1.0)
	var height: float = 0.945 - 0.014 * v + hop * (1.0 - bob) * 0.5 + walk_bob * (1.0 + bob) * 0.5
	var sway: float = -0.022 * cos(TAU * (ph - d * 0.5)) * (1.0 - 0.6 * run) * absf(hf)
	var lf: float = float(cl[0]) * hf
	var rf: float = float(cr[0]) * hf
	var ls: float = float(cl[0]) * hs - width - sway
	var rs: float = float(cr[0]) * hs + width - sway
	height = _soft_min(height, float(cl[1]) + HIP_DROP + sqrt(maxf(REACH * REACH - lf * lf - ls * ls, 0.12)))
	height = _soft_min(height, float(cr[1]) + HIP_DROP + sqrt(maxf(REACH * REACH - rf * rf - rs * rs, 0.12)))
	_leg(o, 8, 13, lf, ls, float(cl[1]) - (height - HIP_DROP), float(cl[2]), float(cl[3]))
	_leg(o, 10, 14, rf, rs, float(cr[1]) - (height - HIP_DROP), float(cr[2]), float(cr[3]))
	for j in [8, 9, 10, 11, 13, 14]:
		for c in range(3):
			var k: int = j * 3 + c
			o[k] = lerpf(float(base[k]), float(o[k]), move)

	# ---- hips and chest: counter twist, lean, roll into turns, breathing
	var step: float = cos(TAU * ph)        # +1 as the left foot lands
	var twist: float = (4.0 + 3.0 * run) * fwd
	var pelvis_yaw: float = -twist * step
	var chest_yaw: float = 2.0 * twist * step
	var lean: float = (1.0 + 0.9 * v + 11.0 * sprint) * float(st[1]) * fwd + clampf(accel * 0.5, -7.0, 8.0)
	var roll: float = clampf(turn * v * 1.4, -10.0, 10.0)
	var breath: float = sin(t * (1.7 + 2.4 * tired))
	var keep: float = 1.0 - 0.75 * move    # how much of the guard's chest twist stays while moving
	_put(o, 0, lerpf(float(base[0]), 0.0, move), lerpf(float(base[1]), pelvis_yaw, move), lerpf(float(base[2]), 0.0, move))
	var torso_x: float = float(base[3]) - (lean + 5.0 * float(st[4])) * move + breath * (0.9 + 2.2 * tired) - 6.0 * tired * (1.0 - run)
	var torso_y: float = float(base[4]) * keep + chest_yaw * move
	var torso_z: float = float(base[5]) + roll * move + 0.8 * sin(t * 0.55 + 0.4) * idle
	_put(o, 1, torso_x, torso_y, torso_z)
	var head_x: float = float(base[6]) + lean * 0.65 * move - breath * (0.5 + 1.2 * tired) - 4.0 * tired + 1.0 * sin(t * 0.53) * idle
	var head_y: float = float(base[7]) * keep - (pelvis_yaw + chest_yaw) * 0.8 * move + (2.5 * sin(t * 0.37) + 1.5 * sin(t * 0.91 + 1.7)) * idle
	_put(o, 2, head_x, head_y, float(base[8]) - roll * 0.6 * move)

	# ---- arms: guard -> run / carry / sprint pose, plus the counter swing
	var joints: Array = [3, 4, 12, 5, 6, 7]
	var names: Array = ["run", "carry", "sprint"]
	var weights: Array = [run, carry, sprint]
	for n in range(3):
		var w: float = weights[n]
		if w <= 0.001 or not arms.has(names[n]):
			continue
		var tab: Array = arms[names[n]]
		for a in range(6):
			for c2 in range(3):
				var idx: int = int(joints[a]) * 3 + c2
				o[idx] = lerpf(float(o[idx]), float(tab[a * 3 + c2]), w)
	var loose: float = maxf(run, carry)
	var amp: float = minf(5.0 + 5.2 * v, 42.0) * float(st[2]) * move
	var left_amp: float = amp * (0.3 + 0.7 * loose)
	var sword_amp: float = amp * 0.24 * loose
	o[9] = float(o[9]) - left_amp * step
	o[12] = float(o[12]) + (4.0 + 2.2 * v) * (0.5 - 0.5 * step) * loose * move
	o[15] = float(o[15]) + sword_amp * step
	o[21] = float(o[21]) - sword_amp * step * 0.6
	o[11] = float(o[11]) - breath * (0.7 + 1.5 * tired)
	o[17] = float(o[17]) + breath * (0.7 + 1.5 * tired)

	o[45] = sway * move + 0.012 * sin(t * 0.55) * idle
	o[46] = height
	o[47] = 0.0
	return move


## Ankle [forward, up, foot pitch] during stance, u = 0 heel strike .. 1 toe-off, relative to the mid-stance point.
static func _stance(u: float, heel_pitch: float, toe_pitch: float) -> Array:
	var f: float = 0.02
	var y: float = SOLE
	var p: float = 0.0
	if u < 0.15:
		var k: float = u / 0.15
		p = heel_pitch * (1.0 - k * k * (3.0 - 2.0 * k))
		var a: float = deg_to_rad(p)
		f = 0.02 - HEEL + HEEL * cos(a) - SOLE * sin(a)
		y = HEEL * sin(a) + SOLE * cos(a)
	elif u > 0.58:
		var k2: float = (u - 0.58) / 0.42
		p = -toe_pitch * k2 * k2 * (3.0 - 2.0 * k2)
		var a2: float = deg_to_rad(p)
		f = 0.02 + TOE - TOE * cos(a2) - SOLE * sin(a2)
		y = -TOE * sin(a2) + SOLE * cos(a2)
	return [f, y, p]


## Ankle [along the travel direction, up, foot pitch, follow-the-shin] relative to the hips, ph = 0..1 of the gait cycle of one leg.
static func _foot(ph: float, d: float, travel: float, heel_pitch: float, toe_pitch: float, clear: float) -> Array:
	if ph < d:
		var u: float = ph / d
		var a: Array = _stance(u, heel_pitch, toe_pitch)
		return [float(a[0]) - travel * (u - 0.5), a[1], a[2], 0.0]
	var w: float = (ph - d) / (1.0 - d)
	var off: Array = _stance(1.0, heel_pitch, toe_pitch)
	var nxt: Array = _stance(0.0, heel_pitch, toe_pitch)
	var f0: float = float(off[0]) - travel * 0.5
	var f1: float = float(nxt[0]) + travel * 0.5
	var m: float = -travel * (1.0 - d) / d          # leaves and lands with the ground speed
	var w2: float = w * w
	var w3: float = w2 * w
	var along: float = (2.0 * w3 - 3.0 * w2 + 1.0) * f0 + (w3 - 2.0 * w2 + w) * m + (-2.0 * w3 + 3.0 * w2) * f1 + (w3 - w2) * m
	var e: float = w * w * (3.0 - 2.0 * w)
	var up: float = lerpf(float(off[1]), float(nxt[1]), e) + clear * sin(PI * pow(w, 0.8))
	var pitch: float = lerpf(float(off[2]), float(nxt[2]), e) + 8.0 * sin(PI * w)
	return [along, up, pitch, 0.85 * sin(PI * w)]


## Two-bone IK: f forward, s sideways, y up (negative) of the ankle relative to the hip joint.
static func _leg(o: Array, thigh: int, ankle: int, f: float, s: float, y: float, pitch: float, loose: float) -> void:
	var flat: float = sqrt(f * f + y * y)
	var d: float = clampf(sqrt(f * f + y * y + s * s), 0.2, L1 + L2 - 0.003)
	var flex: float = PI - acos(clampf((L1 * L1 + L2 * L2 - d * d) / (2.0 * L1 * L2), -1.0, 1.0))
	var beta: float = acos(clampf((L1 * L1 + d * d - L2 * L2) / (2.0 * L1 * d), -1.0, 1.0))
	var th: float = atan2(f, -y) + beta
	var side: float = atan2(s, flat)
	_put(o, thigh, rad_to_deg(th), 0.0, rad_to_deg(side))
	_put(o, thigh + 1, -rad_to_deg(flex), 0.0, 0.0)
	var flat_pitch: float = pitch - rad_to_deg(th) + rad_to_deg(flex)
	_put(o, ankle, lerpf(flat_pitch, -10.0, loose), 0.0, -rad_to_deg(side))


static func _put(o: Array, j: int, x: float, y: float, z: float) -> void:
	o[j * 3] = x
	o[j * 3 + 1] = y
	o[j * 3 + 2] = z


static func _soft_min(a: float, b: float) -> float:
	var h: float = clampf(0.5 + 0.5 * (b - a) / 0.03, 0.0, 1.0)
	return lerpf(b, a, h) - 0.03 * h * (1.0 - h)
