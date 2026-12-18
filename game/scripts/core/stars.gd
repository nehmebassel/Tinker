class_name Stars
extends RefCounted
## Stars — 1 to 3 stars for a solved campaign level (items 32/33, 2026-12-18). The same rule as the
## server (server/src/campaign.js starsFor), which recomputes the stars from the replayed solution, so
## the number on screen is the number on the board:
##   3 stars: parts <= three   (level JSON "stars": {"three": n}, else the reference solution's size)
##   2 stars: parts <= two     (level JSON "stars": {"two": n}, else three + the console's slack)
##   1 star : solved at all
## The slack is the admin console's Campaign "two-star slack" (economy.campaign.two_star_slack, 1).

const DEFAULT_SLACK := 1


static func rule(three: int, two: int, parts: int) -> int:
	return 3 if parts <= three else (2 if parts <= two else 1)


## Thresholds from a level's raw JSON (a Dictionary as stored in res://levels/campaign/*.json).
static func thresholds(level: Dictionary, slack: int = -1) -> Vector2i:
	if slack < 0:
		slack = console_slack()
	var st: Dictionary = level.get("stars", {}) if level.get("stars") is Dictionary else {}
	var ref: Variant = level.get("reference_solution", [])
	var three := _whole(st.get("three"), ref.size() if ref is Array else 0)
	var two := _whole(st.get("two"), three + slack)
	return Vector2i(three, two)


## A whole number from JSON (which reads numbers as floats), else the fallback.
static func _whole(v: Variant, fallback: int) -> int:
	if (v is float or v is int) and float(v) == floorf(float(v)):
		return int(v)
	return fallback


static func for_level_json(level: Dictionary, parts: int, slack: int = -1) -> int:
	var t := thresholds(level, slack)
	return rule(t.x, t.y, parts)


## Stars for campaign level `number` solved with `parts` parts (0 when the level can't be read).
static func for_level(number: int, parts: int) -> int:
	var p := Campaign.path_for(number)
	if p == "" or not FileAccess.file_exists(p):
		return 0
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	return for_level_json(d, parts) if d is Dictionary else 0


static func console_slack() -> int:
	var c: Variant = Economy.current().cfg.get("campaign", {})
	return int(c.get("two_star_slack", DEFAULT_SLACK)) if c is Dictionary else DEFAULT_SLACK
