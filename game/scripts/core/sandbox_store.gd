class_name SandboxStore
extends RefCounted
## SandboxStore — the player's own levels (M5), in user://sandbox.json.
## A draft: {uid, title, goal: {type, count?}, fixed: [placement dicts], tray: [{part, count}],
##           slots, solution: [placement dicts] (the author's, once solved), published_id,
##           theme (0 = picked from the title, 1..6 = a campaign world's look)}
## The level a draft becomes is to_level(): the same JSON as campaign levels, so the server's
## validator and replay accept it as-is. The newer sandbox goals (sensor, glass, bulb, squeeze) are
## stored by name in the draft and turned into a campaign goal aimed at the first matching part of
## the layout by to_level(); old drafts and old shares (basket, candle, cheese, pop) are unchanged.

const PATH := "user://sandbox.json"
const GOALS := ["basket", "candle", "cheese", "pop", "sensor", "glass", "bulb", "squeeze"]
## Sandbox goal name -> the part it needs on the board, and the campaign goal it becomes.
const NEEDS := {"basket": "basket", "candle": "candle", "cheese": "cheese", "pop": "balloon",
	"sensor": "light_sensor", "glass": "wine_glass", "bulb": "bulb", "squeeze": "syringe"}
const TARGETED := {
	"sensor": {"type": "state", "key": "ok", "value": true},
	"glass": {"type": "state", "key": "shattered", "value": true},
	"bulb": {"type": "state", "key": "lit", "value": true},
	"squeeze": {"type": "at_least", "key": "pressure_pct", "value": 200},
}
## Campaign worlds a sandbox level can borrow its look from (0 = chosen from the title).
const THEMES := 6
## Same limit as the server's validLevel() (server/src/validate.js: fixed.length <= 64).
const MAX_LAYOUT_PARTS := 64

var drafts: Array = []
var _path := PATH


static func load_or_new(path: String = PATH) -> SandboxStore:
	var s := SandboxStore.new()
	s._path = path
	if FileAccess.file_exists(path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if d is Dictionary and d.get("drafts") is Array:
			s.drafts = d["drafts"]
	return s


func save() -> void:
	var f := FileAccess.open(_path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"drafts": drafts}, "  "))


static func new_draft(title: String = "My machine") -> Dictionary:
	var uid := "%d%04d" % [Time.get_unix_time_from_system(), randi() % 10000]
	return {"uid": uid, "title": title, "goal": {"type": "basket", "count": 1}, "fixed": [],
		"tray": [{"part": "plank", "count": 1}], "slots": 1, "solution": [], "published_id": "", "theme": 0}


## A shared level (as served by GET /level/:id) turned into an editable copy.
static func remix_of(level: Dictionary, code: String) -> Dictionary:
	var d := new_draft(("Remix of " + str(level.get("title", code))).substr(0, 60))
	d["fixed"] = level.get("fixed", []).duplicate(true)
	d["goal"] = goal_name_of(level.get("goal", d["goal"]), d["fixed"])
	d["theme"] = clampi(int(level.get("theme", 0)), 0, THEMES)
	d["tray"] = level.get("tray", d["tray"]).duplicate(true)
	d["slots"] = int(level.get("slots", 1))
	return d


func add(draft: Dictionary) -> int:
	drafts.append(draft)
	save()
	return drafts.size() - 1


func put(index: int, draft: Dictionary) -> void:
	if index >= 0 and index < drafts.size():
		drafts[index] = draft
		save()


func remove(index: int) -> void:
	if index >= 0 and index < drafts.size():
		drafts.remove_at(index)
		save()


## A level's goal as the sandbox names it: a state/at_least goal aimed at a sensor, glass, bulb or
## syringe becomes "sensor"/"glass"/"bulb"/"squeeze"; anything else is kept as it is.
static func goal_name_of(goal: Dictionary, fixed: Array) -> Dictionary:
	var i := int(goal.get("index", -1))
	if i >= 0 and i < fixed.size():
		var part := str(fixed[i].get("part", ""))
		for name in TARGETED:
			var t: Dictionary = TARGETED[name]
			if NEEDS[name] == part and t["type"] == str(goal.get("type", "")) and t["key"] == str(goal.get("key", "")):
				return {"type": name}
	return goal.duplicate(true)


## The campaign goal a draft's goal becomes (index = the first matching part in the layout).
static func level_goal(d: Dictionary) -> Dictionary:
	var g: Dictionary = d.get("goal", {"type": "basket", "count": 1})
	var name := str(g.get("type", "basket"))
	if not TARGETED.has(name):
		return g.duplicate(true)
	var out: Dictionary = TARGETED[name].duplicate(true)
	out["index"] = -1
	var fixed: Array = d.get("fixed", [])
	for i in fixed.size():
		if str(fixed[i].get("part", "")) == NEEDS[name]:
			out["index"] = i
			break
	return out


static func to_level(d: Dictionary, with_solution: bool = true) -> Dictionary:
	var lvl := {
		"id": "draft-" + str(d.get("uid", "x")),
		"title": str(d.get("title", "My machine")).substr(0, 60),
		"hint": "",
		"goal": level_goal(d),
		"fixed": d.get("fixed", []).duplicate(true),
		"tray": d.get("tray", []).duplicate(true),
		"slots": int(d.get("slots", 1)),
		"expect": "goal",
		"reference_solution": d.get("solution", []).duplicate(true) if with_solution else [],
	}
	var theme := clampi(int(d.get("theme", 0)), 0, THEMES)
	if theme > 0:
		lvl["theme"] = theme
	return lvl


## "" when the draft can be play-tested as a puzzle; otherwise what is missing, in plain words.
static func problem(d: Dictionary) -> String:
	var fixed: Array = d.get("fixed", [])
	var tray: Array = d.get("tray", [])
	var total := 0
	for t in tray:
		total += int(t.get("count", 0))
	if fixed.is_empty():
		return "Build something first: drag parts onto the board."
	if fixed.size() > MAX_LAYOUT_PARTS:
		return "Too many parts: a level holds at most %d (this one has %d)." % [MAX_LAYOUT_PARTS, fixed.size()]
	if total < 1:
		return "Give the player at least one part."
	if int(d.get("slots", 0)) < 1 or int(d.get("slots", 0)) > total:
		return "Slots must be between 1 and the number of player parts."
	var need := NEEDS
	var g := str(d.get("goal", {}).get("type", "basket"))
	var has := false
	for p in fixed:
		if str(p.get("part", "")) == need.get(g, ""):
			has = true
	if not TARGETED.has(g):
		for t in tray:
			if str(t.get("part", "")) == need.get(g, ""):
				has = true
	if not has:
		if TARGETED.has(g):
			# These goals watch one part of the layout, so it has to be on the board.
			return "This goal needs a %s on the board." % str(need.get(g, g)).replace("_", " ")
		return "The goal needs a %s on the board or in the player's parts." % need.get(g, g)
	if g == "candle":
		# Player parts always start in their default state (a lit candle), so the goal needs an UNLIT
		# candle in the layout (select it in the editor and tap Unlit).
		var unlit := false
		for p in fixed:
			if str(p.get("part", "")) == "candle" and p.get("state", {}).get("lit", true) == false:
				unlit = true
		if not unlit:
			return "A candle goal needs an unlit candle on the board: select a candle and tap Unlit."
	if g == "cheese":
		var mouse := false
		for p in fixed:
			mouse = mouse or str(p.get("part", "")) == "mouse"
		if not mouse:
			return "A cheese goal needs a mouse on the board."
	return ""
