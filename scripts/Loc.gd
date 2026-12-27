extends RefCounted
## Localisation: Persian (the default) and English. Everything here is static; the state lives in Engine meta so any
## script can call it without an autoload (the UI helpers in Ui.gd are static too).
##   Loc.t("ATTACK")                 -> the text in the current language (numbers become Persian digits)
##   Loc.f("Level {0}", [3])         -> the translated template with {0} {1} ... filled by the (translated) arguments
##   Loc.up("Maren")                 -> upper case in English, unchanged in Persian (Persian has no capitals)
##   Loc.font(), Loc.pick(font)      -> a font that can draw the current language
##   Loc.fs(16)                      -> the font size to use for that language (Persian glyphs need a little more)
##   Loc.is_fa(), Loc.lang(), Loc.set_lang("fa" | "en")
## English texts stay the keys of the game (code, save files and the smoke test all use them); they are translated
## when they are drawn. A text with no entry in StringsFa.gd is simply shown in English.

const TABLE = preload("res://scripts/StringsFa.gd")
const FONT_PATH: String = "res://assets/fonts/DejaVuSans.ttf"
const CONFIG_PATH: String = "user://last_hunter_lang.cfg"
const META_KEY: String = "tlh_loc"
const FA_SCALE: float = 1.12
const CACHE_MAX: int = 3000


static func _st() -> Dictionary:
	if Engine.has_meta(META_KEY):
		return Engine.get_meta(META_KEY)
	var st: Dictionary = {"lang": "fa", "fa": false, "font": null, "cache": {}}
	Engine.set_meta(META_KEY, st)
	var cfg: ConfigFile = ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK:
		var saved: String = str(cfg.get_value("ui", "lang", "fa"))
		if saved == "en" or saved == "fa":
			st["lang"] = saved
	# Persian is only used when the bundled font loads and really has the letters (otherwise the game stays readable in English)
	var loaded = load(FONT_PATH)
	if loaded is Font and loaded.has_char(0x0628) and loaded.has_char(0x06CC) and loaded.has_char(0x06F5):
		st["font"] = loaded
	st["fa"] = str(st["lang"]) == "fa" and st["font"] is Font
	return st


## The language the player chose ("fa" or "en").
static func lang() -> String:
	return str(_st()["lang"])


## True when texts are shown in Persian (chosen and drawable).
static func is_fa() -> bool:
	return bool(_st()["fa"])


## True when the Persian font was found (the language button works).
static func font_ok() -> bool:
	return _st()["font"] is Font


static func set_lang(code: String) -> void:
	var st: Dictionary = _st()
	var wanted: String = "fa" if code == "fa" else "en"
	if str(st["lang"]) == wanted:
		return
	st["lang"] = wanted
	st["fa"] = wanted == "fa" and st["font"] is Font
	var cache: Dictionary = st["cache"]
	cache.clear()
	var cfg: ConfigFile = ConfigFile.new()
	cfg.set_value("ui", "lang", wanted)
	cfg.save(CONFIG_PATH)


# ------------------------------------------------------------------ fonts

## The bundled font that has the Persian letters (DejaVu Sans), or the engine font in English.
static func font() -> Font:
	var st: Dictionary = _st()
	if bool(st["fa"]):
		return st["font"]
	return ThemeDB.fallback_font


## The font a text helper should really use: the caller's font in English, the Persian-capable one in Persian.
static func pick(caller_font: Font) -> Font:
	var st: Dictionary = _st()
	if bool(st["fa"]):
		return st["font"]
	return caller_font


static func fs(px: int) -> int:
	if bool(_st()["fa"]):
		return int(round(float(px) * FA_SCALE))
	return px


# ------------------------------------------------------------------ text

static func digits(s: String) -> String:
	var out: String = ""
	for i in s.length():
		var c: int = s.unicode_at(i)
		if c >= 48 and c <= 57:
			out += String.chr(0x06F0 + c - 48)
		else:
			out += s.substr(i, 1)
	return out


static func has_fa(s: String) -> bool:
	for i in s.length():
		var c: int = s.unicode_at(i)
		if c >= 0x0600 and c <= 0x06FF:
			return true
	return false


static func _has_latin(s: String) -> bool:
	for i in s.length():
		var c: int = s.unicode_at(i)
		if (c >= 65 and c <= 90) or (c >= 97 and c <= 122):
			return true
	return false


## Translates one text. In English it is returned as it is.
static func t(text: String) -> String:
	var st: Dictionary = _st()
	if not bool(st["fa"]):
		return text
	var cache: Dictionary = st["cache"]
	if cache.has(text):
		return str(cache[text])
	var out: String = _translate(text)
	if cache.size() > CACHE_MAX:
		cache.clear()
	cache[text] = out
	return out


static func _translate(text: String) -> String:
	if text == "":
		return text
	if has_fa(text):
		return digits(text)
	var table: Dictionary = TABLE.T
	if table.has(text):
		return digits(str(table[text]))
	# "Level 12" -> key "Level #" (a number may hold commas and a decimal point: "1,234", "1.25")
	var key: String = ""
	var runs: Array = []
	var run: String = ""
	var count: int = text.length()
	for i in count:
		var c: int = text.unicode_at(i)
		var ch: String = text.substr(i, 1)
		var is_digit: bool = c >= 48 and c <= 57
		if not is_digit and run != "" and (ch == "," or ch == ".") and i + 1 < count:
			var nc: int = text.unicode_at(i + 1)
			if nc >= 48 and nc <= 57:
				run += ch
				continue
		if is_digit:
			run += ch
		else:
			if run != "":
				runs.append(run)
				key += "#"
				run = ""
			key += ch
	if run != "":
		runs.append(run)
		key += "#"
	if runs.size() > 0 and table.has(key):
		var tmpl: String = str(table[key])
		var out: String = ""
		var ri: int = 0
		for j in tmpl.length():
			var cj: String = tmpl.substr(j, 1)
			if cj == "#" and ri < runs.size():
				out += str(runs[ri])
				ri += 1
			else:
				out += cj
		return digits(out)
	if not _has_latin(text):
		return digits(text)
	return text


## A translated template with {0} {1} ... replaced by the arguments (strings are translated first, numbers are not).
static func f(template: String, args: Array = []) -> String:
	var s: String = template
	if is_fa():
		var table: Dictionary = TABLE.T
		if table.has(template):
			s = str(table[template])
	for i in args.size():
		var a = args[i]
		var rep: String = ""
		if typeof(a) == TYPE_STRING:
			rep = t(str(a))
		else:
			rep = str(a)
		s = s.replace("{" + str(i) + "}", rep)
	return t(s)


## Upper case in English (the UI shouts), unchanged in Persian.
static func up(s: String) -> String:
	if is_fa():
		return s
	return s.to_upper()


static func n(value) -> String:
	if is_fa():
		return digits(str(value))
	return str(value)
