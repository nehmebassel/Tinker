class_name Stars
extends RefCounted
## Stars — 1 to 3 stars for a solved campaign level (items 32/33, 2026-12-18).
## Since Dec 21, 2026 (Bassel): one star each for few parts, a quick solve and few attempts; at least
## one star for solving (criteria() below, same as server/src/campaign.js starsFor). The parts-only
## rule below is kept for boards and saves written before. The same rule as the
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


## The three-star rule (Dec 21, 2026): parts star (parts <= the level's three-star parts), time star
## (ms <= the level's stars.time_s, else the console's campaign.star_time_s) and attempts star
## (attempts <= the console's campaign.star_attempts). stars = how many, at least 1. Empty when the
## level can't be read.
static func criteria(number: int, parts: int, ms: int, attempts: int) -> Dictionary:
	var p := Campaign.path_for(number)
	if p == "" or not FileAccess.file_exists(p):
		return {}
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (d is Dictionary):
		return {}
	return criteria_json(d, parts, ms, attempts, console_campaign())


static func criteria_json(level: Dictionary, parts: int, ms: int, attempts: int, camp: Dictionary) -> Dictionary:
	var three := thresholds(level, 0).x
	var st: Dictionary = level.get("stars", {}) if level.get("stars") is Dictionary else {}
	var time_s := _whole(st.get("time_s"), int(camp.get("star_time_s", 60)))
	var max_attempts := int(camp.get("star_attempts", 1))
	var c := {"three": three, "time_s": time_s, "max_attempts": max_attempts,
		"parts_star": parts <= three, "time_star": ms > 0 and ms <= time_s * 1000,
		"attempts_star": attempts >= 1 and attempts <= max_attempts}
	c["stars"] = maxi(1, int(c["parts_star"]) + int(c["time_star"]) + int(c["attempts_star"]))
	return c


static func console_campaign() -> Dictionary:
	var c: Variant = Economy.current().cfg.get("campaign", {})
	return c if c is Dictionary else {}
