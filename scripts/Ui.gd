extends RefCounted
## Small drawing helpers shared by the HUD, the menus and the cutscene player.
## All UI of the game is drawn in code (no textures, no theme files), so every screen needs the same few things:
## shadowed and letter-spaced text, word wrap, bars and framed panels. Every helper takes the CanvasItem to draw on
## and must be called while that item is drawing (inside its draw handler).

const LOC = preload("res://scripts/Loc.gd")

const GOLD: Color = Color(0.86, 0.72, 0.38)
const GOLD_DIM: Color = Color(0.52, 0.43, 0.24)
const INK: Color = Color(0.94, 0.91, 0.84)
const INK_DIM: Color = Color(0.64, 0.61, 0.56)
const BLOOD: Color = Color(0.72, 0.09, 0.12)
const BLIGHT: Color = Color(0.72, 0.32, 1.0)
const PANEL: Color = Color(0.035, 0.03, 0.045, 0.92)
const PANEL_HOT: Color = Color(0.16, 0.12, 0.06, 0.95)


## Every text helper takes the UNSCALED font size and the English text: it translates the text (Loc.t), swaps in the
## Persian-capable font and scales the size when the game is in Persian. Callers never convert anything themselves.
static func text_width(font: Font, text: String, font_size: int) -> float:
	return _raw_width(LOC.pick(font), LOC.t(text), LOC.fs(font_size))


static func _raw_width(font: Font, text: String, size: int) -> float:
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x


static func _raw_shadow(ci: CanvasItem, font: Font, pos: Vector2, text: String, size: int, color: Color) -> void:
	ci.draw_string(font, pos + Vector2(1.5, 1.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, Color(0.0, 0.0, 0.0, color.a * 0.75))
	ci.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, color)


## Text with a soft drop shadow; pos is the left end of the baseline.
static func shadow(ci: CanvasItem, font: Font, pos: Vector2, text: String, font_size: int, color: Color) -> void:
	_raw_shadow(ci, LOC.pick(font), pos, LOC.t(text), LOC.fs(font_size), color)


## Text centred on x (baseline y).
static func centered(ci: CanvasItem, font: Font, text: String, x: float, y: float, font_size: int, color: Color) -> void:
	var f: Font = LOC.pick(font)
	var s: String = LOC.t(text)
	var sz: int = LOC.fs(font_size)
	_raw_shadow(ci, f, Vector2(x - _raw_width(f, s, sz) * 0.5, y), s, sz, color)


## Text ending at x (baseline y).
static func right(ci: CanvasItem, font: Font, text: String, x: float, y: float, font_size: int, color: Color) -> void:
	var f: Font = LOC.pick(font)
	var s: String = LOC.t(text)
	var sz: int = LOC.fs(font_size)
	_raw_shadow(ci, f, Vector2(x - _raw_width(f, s, sz), y), s, sz, color)


## One line of a paragraph that is `w` wide starting at x: left-aligned in English, right-aligned in Persian.
static func para_line(ci: CanvasItem, font: Font, x: float, y: float, w: float, text: String, font_size: int, color: Color) -> void:
	if LOC.is_fa():
		right(ci, font, text, x + w, y, font_size, color)
	else:
		shadow(ci, font, Vector2(x, y), text, font_size, color)


static func spaced_width(font: Font, text: String, font_size: int, spacing: float) -> float:
	var f: Font = LOC.pick(font)
	var s: String = LOC.t(text)
	var sz: int = LOC.fs(font_size)
	if LOC.has_fa(s):
		return _raw_width(f, s, sz)
	var total: float = 0.0
	for i in s.length():
		total += _raw_width(f, s.substr(i, 1), sz) + spacing
	return maxf(0.0, total - spacing)


## Big letter-spaced text centred on `center` (baseline y), the way titles and banners are drawn.
## Persian letters join each other, so Persian text is drawn whole, without spacing.
static func spaced(ci: CanvasItem, font: Font, text: String, center: Vector2, font_size: int, color: Color, spacing: float) -> void:
	var f: Font = LOC.pick(font)
	var s: String = LOC.t(text)
	var sz: int = LOC.fs(font_size)
	if LOC.has_fa(s):
		_raw_shadow(ci, f, Vector2(center.x - _raw_width(f, s, sz) * 0.5, center.y), s, sz, color)
		return
	var x: float = center.x - spaced_width(font, text, font_size, spacing) * 0.5
	for i in s.length():
		var ch: String = s.substr(i, 1)
		_raw_shadow(ci, f, Vector2(x, center.y), ch, sz, color)
		x += _raw_width(f, ch, sz) + spacing


## Greedy word wrap. Explicit "\n" starts a new line. The text is translated first, so the lines are already in the
## current language. Returns an Array of Strings.
static func wrap(font: Font, text: String, font_size: int, max_w: float) -> Array:
	var f: Font = LOC.pick(font)
	var sz: int = LOC.fs(font_size)
	var out: Array = []
	var paragraphs: PackedStringArray = text.split("\n", true)
	for para in paragraphs:
		var line: String = ""
		var words: PackedStringArray = LOC.t(para).split(" ", false)
		for w in words:
			var trial: String = w if line == "" else line + " " + w
			if line != "" and _raw_width(f, trial, sz) > max_w:
				out.append(line)
				line = w
			else:
				line = trial
		out.append(line)
	return out


## A horizontal bar: dark back plate, coloured fill, optional pale "trail" behind the fill.
static func bar(ci: CanvasItem, rect: Rect2, ratio: float, fill: Color, trail_ratio: float = -1.0, trail: Color = Color(0.86, 0.72, 0.32, 0.9)) -> void:
	ci.draw_rect(Rect2(rect.position - Vector2(2.0, 2.0), rect.size + Vector2(4.0, 4.0)), Color(0.0, 0.0, 0.0, 0.72))
	if trail_ratio > ratio:
		ci.draw_rect(Rect2(rect.position, Vector2(rect.size.x * clampf(trail_ratio, 0.0, 1.0), rect.size.y)), trail)
	ci.draw_rect(Rect2(rect.position, Vector2(rect.size.x * clampf(ratio, 0.0, 1.0), rect.size.y)), fill)
	ci.draw_rect(Rect2(rect.position, Vector2(rect.size.x * clampf(ratio, 0.0, 1.0), maxf(2.0, rect.size.y * 0.3))), Color(1.0, 1.0, 1.0, 0.16))


## A framed panel with little gold corner ticks.
static func panel(ci: CanvasItem, rect: Rect2, fill: Color = PANEL, border: Color = GOLD_DIM) -> void:
	ci.draw_rect(rect, fill)
	ci.draw_rect(rect, border, false, 2.0)
	var t: float = minf(14.0, minf(rect.size.x, rect.size.y) * 0.25)
	var tl: Vector2 = rect.position
	var br: Vector2 = rect.position + rect.size
	ci.draw_line(tl + Vector2(-3.0, -3.0), tl + Vector2(t, -3.0), GOLD, 2.0)
	ci.draw_line(tl + Vector2(-3.0, -3.0), tl + Vector2(-3.0, t), GOLD, 2.0)
	ci.draw_line(br + Vector2(3.0, 3.0), br + Vector2(-t, 3.0), GOLD, 2.0)
	ci.draw_line(br + Vector2(3.0, 3.0), br + Vector2(3.0, -t), GOLD, 2.0)


## A menu button: label centred in the rect. `hot` = highlighted (just pressed or selected), `enabled` false = greyed out.
static func button(ci: CanvasItem, font: Font, rect: Rect2, label: String, font_size: int, hot: bool = false, enabled: bool = true) -> void:
	var fill: Color = PANEL_HOT if hot else Color(0.07, 0.06, 0.08, 0.9)
	var border: Color = GOLD if hot else GOLD_DIM
	if not enabled:
		fill = Color(0.05, 0.05, 0.06, 0.8)
		border = Color(0.3, 0.3, 0.3, 0.7)
	ci.draw_rect(rect, fill)
	ci.draw_rect(rect, border, false, 2.0)
	var ink: Color = INK if enabled else Color(0.45, 0.45, 0.45)
	if hot and enabled:
		ink = Color(1.0, 0.93, 0.7)
	centered(ci, font, label, rect.position.x + rect.size.x * 0.5, rect.position.y + rect.size.y * 0.5 + float(font_size) * 0.35, font_size, ink)


## Where a drawn circle of the given radius at `c` is pressed by `p` (a little generous for thumbs).
static func in_rect(p: Vector2, rect: Rect2) -> bool:
	return rect.grow(4.0).has_point(p)


## "1234" -> "1,234"
static func thousands(n: int) -> String:
	var s: String = str(absi(n))
	var out: String = ""
	var count: int = 0
	for i in range(s.length() - 1, -1, -1):
		out = s.substr(i, 1) + out
		count += 1
		if count % 3 == 0 and i > 0:
			out = "," + out
	if n < 0:
		out = "-" + out
	return out
