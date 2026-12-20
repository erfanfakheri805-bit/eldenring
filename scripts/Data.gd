extends RefCounted
## Static game data: world layout, regions, enemy kinds, stats and items.
## (Quests and dialogue live in Story.gd.) Positions are Vector2(x, z) in metres, -Z is north.

const WORLD_HALF: float = 800.0
const PLAY_HALF: float = 770.0
const WATER_Y: float = -2.0

# ------------------------------------------------------------------ stats
const STAT_IDS: Array = ["vigor", "endurance", "strength", "resolve"]
const STAT_LABELS: Dictionary = {
	"vigor": "VIGOR",
	"endurance": "ENDURANCE",
	"strength": "STRENGTH",
	"resolve": "RESOLVE",
}
const STAT_HINTS: Dictionary = {
	"vigor": "Maximum health",
	"endurance": "Maximum stamina",
	"strength": "Weapon damage",
	"resolve": "Damage resistance and poise",
}
const STAT_MIN: int = 10
const STAT_MAX: int = 40
const FLASK_CAP: int = 10

# ------------------------------------------------------------------ regions (soft Voronoi: nearest weighted centre wins)
const REGIONS: Array = [
	{"id": "marsh", "name": "ASHEN MARSH", "center": Vector2(0.0, 150.0), "radius": 380.0, "tier": 0,
		"ground": Color(0.20, 0.24, 0.15), "ground2": Color(0.13, 0.13, 0.09),
		"fog": Color(0.56, 0.61, 0.52), "fog_mul": 1.3},
	{"id": "wood", "name": "WITHERED WOOD", "center": Vector2(-480.0, 40.0), "radius": 340.0, "tier": 1,
		"ground": Color(0.18, 0.15, 0.11), "ground2": Color(0.13, 0.17, 0.10),
		"fog": Color(0.52, 0.47, 0.43), "fog_mul": 1.0},
	{"id": "frost", "name": "FROSTPEAK", "center": Vector2(-110.0, -520.0), "radius": 340.0, "tier": 2,
		"ground": Color(0.80, 0.84, 0.90), "ground2": Color(0.42, 0.44, 0.49),
		"fog": Color(0.74, 0.80, 0.90), "fog_mul": 0.9},
	{"id": "citadel", "name": "RUINED CITADEL", "center": Vector2(470.0, -40.0), "radius": 300.0, "tier": 3,
		"ground": Color(0.27, 0.26, 0.25), "ground2": Color(0.19, 0.18, 0.18),
		"fog": Color(0.58, 0.54, 0.54), "fog_mul": 0.9},
	{"id": "spire", "name": "BLIGHT SPIRE", "center": Vector2(430.0, -560.0), "radius": 260.0, "tier": 4,
		"ground": Color(0.17, 0.11, 0.19), "ground2": Color(0.09, 0.06, 0.12),
		"fog": Color(0.52, 0.36, 0.66), "fog_mul": 1.15},
]

# ------------------------------------------------------------------ places
const LANTERNS: Array = [
	{"id": "cinder_hollow", "name": "Cinder Hollow", "pos": Vector2(0.0, 0.0)},
	{"id": "marsh_ford", "name": "Marsh Ford", "pos": Vector2(-70.0, 260.0)},
	{"id": "drowned_chapel", "name": "Drowned Chapel", "pos": Vector2(210.0, 300.0)},
	{"id": "wood_gate", "name": "Withered Gate", "pos": Vector2(-340.0, 20.0)},
	{"id": "hunters_rest", "name": "Hunter's Rest", "pos": Vector2(-610.0, -120.0)},
	{"id": "frost_pass", "name": "Frostpass", "pos": Vector2(-120.0, -330.0)},
	{"id": "frozen_altar", "name": "Frozen Altar", "pos": Vector2(-60.0, -610.0)},
	{"id": "citadel_gate", "name": "Citadel Gate", "pos": Vector2(330.0, -50.0)},
	{"id": "courtyard", "name": "Huntsman's Courtyard", "pos": Vector2(612.0, -100.0), "after_boss": "huntsman"},
	{"id": "spire_foot", "name": "Spire Foot", "pos": Vector2(420.0, -430.0)},
	{"id": "last_light", "name": "The Last Light", "pos": Vector2(500.0, -640.0)},
]

const NPCS: Array = [
	{"id": "maren", "name": "Maren", "title": "Keeper of the Lantern", "pos": Vector2(5.0, 8.0), "face": 200.0,
		"skin": Color(0.74, 0.60, 0.52), "cloth": Color(0.30, 0.22, 0.16), "armor": Color(0.38, 0.30, 0.22),
		"accent": Color(0.75, 0.55, 0.15), "hood": true, "weapon": false},
	{"id": "tomas", "name": "Old Tomas", "title": "Blacksmith", "pos": Vector2(-598.0, -106.0), "face": 120.0,
		"skin": Color(0.70, 0.52, 0.44), "cloth": Color(0.20, 0.18, 0.17), "armor": Color(0.34, 0.30, 0.28),
		"accent": Color(0.55, 0.30, 0.10), "hood": false, "weapon": false},
	{"id": "isolde", "name": "Isolde", "title": "Wanderer", "pos": Vector2(-108.0, -318.0), "face": 250.0,
		"skin": Color(0.80, 0.66, 0.58), "cloth": Color(0.14, 0.20, 0.30), "armor": Color(0.42, 0.50, 0.58),
		"accent": Color(0.25, 0.45, 0.65), "hood": true, "weapon": false},
]

const ARENAS: Array = [
	{"id": "huntsman", "boss": "huntsman", "pos": Vector2(560.0, -100.0), "radius": 26.0,
		"gate": Vector2(534.0, -100.0), "gate_yaw": 90.0},
	{"id": "sovereign", "boss": "sovereign", "pos": Vector2(505.0, -705.0), "radius": 30.0,
		"gate": Vector2(505.0, -675.0), "gate_yaw": 0.0},
]

# one-time pickups: item "ash" (amount), "phial" (+1 flask), "salt" (-20 corruption)
const ORBS: Array = [
	{"id": "orb_m1", "pos": Vector2(92.0, 140.0), "item": "ash", "amount": 120},
	{"id": "orb_m2", "pos": Vector2(-150.0, 330.0), "item": "phial", "amount": 1},
	{"id": "orb_w1", "pos": Vector2(-420.0, -80.0), "item": "ash", "amount": 260},
	{"id": "orb_w2", "pos": Vector2(-540.0, 170.0), "item": "salt", "amount": 1},
	{"id": "orb_f1", "pos": Vector2(-200.0, -450.0), "item": "ash", "amount": 420},
	{"id": "orb_f2", "pos": Vector2(40.0, -560.0), "item": "phial", "amount": 1},
	{"id": "orb_c1", "pos": Vector2(400.0, 70.0), "item": "ash", "amount": 520},
	{"id": "orb_c2", "pos": Vector2(500.0, -200.0), "item": "salt", "amount": 1},
	{"id": "orb_s1", "pos": Vector2(380.0, -500.0), "item": "ash", "amount": 800},
	{"id": "orb_s2", "pos": Vector2(570.0, -620.0), "item": "phial", "amount": 1},
]

# ------------------------------------------------------------------ enemies
# attacks: names from Anims.ENEMY_ATTACKS. Bosses list their phases (the last entry whose "at" >= health ratio applies).
const ENEMIES: Dictionary = {
	"lost": {"name": "THE LOST", "hp": 110.0, "poise": 60.0, "dmg": 1.0, "scale": 1.0, "ash": 24, "speed": 3.5,
		"detect": 13.0, "anim": 1.0, "ranged": false, "keep": 0.0,
		"attacks": ["e_slash", "e_overhead", "e_lunge"],
		"skin": Color(0.55, 0.56, 0.50), "cloth": Color(0.20, 0.19, 0.17), "armor": Color(0.30, 0.29, 0.27),
		"accent": Color(0.30, 0.06, 0.06), "eyes": Color(1.0, 0.55, 0.15), "blade": Color(0.45, 0.45, 0.47),
		"hood": false, "cape": false},
	"knight": {"name": "LOST KNIGHT", "hp": 260.0, "poise": 130.0, "dmg": 1.35, "scale": 1.25, "ash": 90, "speed": 3.3,
		"detect": 15.0, "anim": 1.0, "ranged": false, "keep": 0.0,
		"attacks": ["e_slash", "e_overhead", "e_lunge"],
		"skin": Color(0.50, 0.52, 0.48), "cloth": Color(0.14, 0.13, 0.15), "armor": Color(0.36, 0.37, 0.42),
		"accent": Color(0.42, 0.06, 0.08), "eyes": Color(1.0, 0.35, 0.1), "blade": Color(0.62, 0.64, 0.70),
		"hood": true, "cape": true},
	"acolyte": {"name": "BLIGHT ACOLYTE", "hp": 90.0, "poise": 40.0, "dmg": 1.0, "scale": 1.05, "ash": 46, "speed": 3.2,
		"detect": 18.0, "anim": 1.0, "ranged": true, "keep": 9.0,
		"attacks": ["e_cast", "e_slash"],
		"skin": Color(0.50, 0.44, 0.56), "cloth": Color(0.16, 0.09, 0.22), "armor": Color(0.26, 0.16, 0.34),
		"accent": Color(0.45, 0.12, 0.60), "eyes": Color(0.80, 0.40, 1.0), "blade": Color(0.60, 0.40, 0.90),
		"hood": true, "cape": true},
	"brute": {"name": "BLIGHT BRUTE", "hp": 520.0, "poise": 220.0, "dmg": 1.6, "scale": 1.55, "ash": 170, "speed": 2.9,
		"detect": 14.0, "anim": 0.85, "ranged": false, "keep": 0.0,
		"attacks": ["b_slam", "b_sweep"],
		"skin": Color(0.46, 0.44, 0.48), "cloth": Color(0.15, 0.12, 0.16), "armor": Color(0.28, 0.25, 0.30),
		"accent": Color(0.36, 0.08, 0.30), "eyes": Color(0.9, 0.3, 0.8), "blade": Color(0.40, 0.38, 0.44),
		"hood": false, "cape": false},
	"huntsman": {"name": "THE HOLLOW HUNTSMAN", "boss": true, "hp": 1500.0, "poise": 420.0, "dmg": 1.0, "scale": 1.6,
		"ash": 2600, "speed": 3.8, "detect": 40.0, "anim": 1.0, "ranged": false, "keep": 0.0,
		"phases": [
			{"at": 1.0, "attacks": ["e_slash", "e_overhead", "e_lunge", "b_sweep"], "speed": 1.0},
			{"at": 0.5, "attacks": ["e_slash", "b_sweep", "b_slam", "b_leap", "b_spin"], "speed": 1.2},
		],
		"skin": Color(0.48, 0.50, 0.46), "cloth": Color(0.10, 0.10, 0.12), "armor": Color(0.30, 0.31, 0.35),
		"accent": Color(0.50, 0.07, 0.09), "eyes": Color(1.0, 0.25, 0.05), "blade": Color(0.70, 0.72, 0.78),
		"hood": true, "cape": true, "glow": Color(1.0, 0.35, 0.08)},
	"sovereign": {"name": "THE BLIGHT SOVEREIGN", "boss": true, "hp": 2600.0, "poise": 520.0, "dmg": 1.15, "scale": 1.75,
		"ash": 6000, "speed": 3.9, "detect": 50.0, "anim": 1.0, "ranged": false, "keep": 0.0,
		"phases": [
			{"at": 1.0, "attacks": ["b_sweep", "b_slam", "e_cast"], "speed": 1.0},
			{"at": 0.66, "attacks": ["b_sweep", "b_slam", "e_cast", "b_spin", "b_leap"], "speed": 1.15},
			{"at": 0.33, "attacks": ["b_sweep", "b_spin", "b_leap", "b_rain", "e_cast", "b_slam"], "speed": 1.3},
		],
		"skin": Color(0.46, 0.38, 0.55), "cloth": Color(0.10, 0.05, 0.16), "armor": Color(0.22, 0.12, 0.30),
		"accent": Color(0.40, 0.05, 0.55), "eyes": Color(0.85, 0.45, 1.0), "blade": Color(0.60, 0.35, 0.95),
		"hood": true, "cape": true, "glow": Color(0.65, 0.25, 1.0)},
}

# camp compositions by region tier (random pick, deterministic per camp)
const CAMP_TABLE: Array = [
	[["lost", "lost"], ["lost", "lost", "lost"], ["lost", "acolyte"]],
	[["lost", "lost", "lost"], ["lost", "lost", "acolyte"], ["knight", "lost"]],
	[["knight", "lost", "lost"], ["knight", "acolyte"], ["brute"]],
	[["knight", "knight", "acolyte"], ["brute", "lost", "lost"], ["knight", "brute"]],
	[["brute", "knight", "acolyte"], ["knight", "knight", "knight"], ["brute", "brute"]],
]
const CAMP_COUNT: int = 64
const WORLD_SEED: int = 7311

# ------------------------------------------------------------------ helpers
static func region_index(id: String) -> int:
	for i in REGIONS.size():
		var r: Dictionary = REGIONS[i]
		if str(r["id"]) == id:
			return i
	return 0


static func lantern(id: String) -> Dictionary:
	for l in LANTERNS:
		var d: Dictionary = l
		if str(d["id"]) == id:
			return d
	return {}
