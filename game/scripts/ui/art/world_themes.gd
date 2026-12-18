class_name WorldThemes
extends RefCounted
## WorldThemes — the look of each world (item 28, Bassel 2026-12-18: "make every level on a different
## background", "cartoonish, but anime. Style"). Pure data: palettes and a scenery kind per world.
## WorldBackdrop (level screen) and the map (world_select.gd) both draw from it, so a world looks the
## same everywhere. All of it is original and drawn in code: no textures, nothing taken from any
## existing game or show.
##
## Worlds come from levels/campaign/index.json. A world number without its own entry here gets the
## theme of (number - 1) % THEMES.size() with its hue turned a little, so new worlds added by the
## level designers always get a backdrop, and a different one from their neighbour.
##
## Keys:
##   kind       scenery drawn by WorldBackdrop: workshop | lab | harbour | site | castle | sky
##   sky        [top, horizon] gradient colours
##   sun        disc colour (a moon for the night worlds)
##   far, mid   silhouette colours for the far and middle layers (cel shaded with `shade`)
##   ground     floor / water colour under the stage
##   accent     signs, flags, lamps
##   cloud      cloud fill
##   wash       light tint laid over the stage so parts stay readable on the scenery
##   ink        outline colour for this world (slightly tinted, never pure black)
##   story      one or two lines for the map's story card (hero Pip vs the rival Vanta Krook)

const THEMES := [
	{
		"kind": "workshop", "title": "Attic workshop",
		"sky": [Color("ffb37a"), Color("ffe2b0")], "sun": Color("fff1c9"),
		"far": Color("c98b5e"), "mid": Color("a8673f"), "ground": Color("7d4a2c"),
		"accent": Color("ffd43b"), "cloud": Color("fff4e2"), "wash": Color("fff8ea"), "ink": Color("2a1a22"),
		"story": "Vanta Krook stole the plans for Pip's Great Machine.\nWarm up in the attic and build a way out!",
	},
	{
		"kind": "lab", "title": "Glow lab",
		"sky": [Color("3ec9c0"), Color("bff5e8")], "sun": Color("e9fffb"),
		"far": Color("2a8f9a"), "mid": Color("1f6c80"), "ground": Color("1b4b63"),
		"accent": Color("b6ff5c"), "cloud": Color("e6fffa"), "wash": Color("f2fffc"), "ink": Color("10283a"),
		"story": "Krook's lab is cramped and bubbling.\nSqueeze every part into the tiniest gaps.",
	},
	{
		"kind": "harbour", "title": "Gull harbour",
		"sky": [Color("6fb6ff"), Color("ffd6e7")], "sun": Color("fff3c4"),
		"far": Color("7c8fd6"), "mid": Color("4f69b8"), "ground": Color("2d6fb2"),
		"accent": Color("ff6b6b"), "cloud": Color("ffffff"), "wash": Color("f6f9ff"), "ink": Color("1c2148"),
		"story": "Krook let the harbour cats loose!\nOutsmart the cats, mice and balloons on the docks.",
	},
	{
		"kind": "site", "title": "Sky-high building site",
		"sky": [Color("ffa94d"), Color("ffe8a3")], "sun": Color("fff6d6"),
		"far": Color("b08f7a"), "mid": Color("7a6a8f"), "ground": Color("5a4a63"),
		"accent": Color("ffd000"), "cloud": Color("fff7ea"), "wash": Color("fffaf0"), "ink": Color("2a2033"),
		"story": "Krook's tower is going up fast.\nRig ropes and pulleys to beat him to the top.",
	},
	{
		"kind": "castle", "title": "Clockwork castle",
		"sky": [Color("8e6bff"), Color("ffb3d9")], "sun": Color("fff0f8"),
		"far": Color("8a6fc2"), "mid": Color("5e4a99"), "ground": Color("3f3166"),
		"accent": Color("ffcf4d"), "cloud": Color("fde8ff"), "wash": Color("fbf6ff"), "ink": Color("21163d"),
		"story": "The castle ticks with Krook's traps.\nTurn his own gears and magnets against him.",
	},
	{
		"kind": "sky", "title": "Star lab in orbit",
		"sky": [Color("1b1d4d"), Color("6a4fb3")], "sun": Color("f3f0ff"),
		"far": Color("4b3f99"), "mid": Color("33306e"), "ground": Color("23214d"),
		"accent": Color("63e6ff"), "cloud": Color("b9a8ff"), "wash": Color("f4f2ff"), "ink": Color("0f0f2a"),
		"story": "The final showdown, above the clouds.\nLight, sound and force: everything Pip has learned.",
	},
]

## Fallback for screens that are not part of a world (Daily, Sandbox, shared levels): picked from the
## level's own number or code so each one still looks different, never random.
static func for_world(number: int) -> Dictionary:
	if number <= 0:
		number = 1
	var i := (number - 1) % THEMES.size()
	var t: Dictionary = THEMES[i].duplicate()
	var lap := (number - 1) / THEMES.size()
	if lap > 0:
		var turn := 0.13 * lap
		for k in ["sky", "far", "mid", "ground", "accent", "cloud"]:
			if t[k] is Array:
				t[k] = [_turn(t[k][0], turn), _turn(t[k][1], turn)]
			else:
				t[k] = _turn(t[k], turn)
	t["number"] = number
	return t


## Theme for a level that is not in a world (Daily, Sandbox): stable per seed.
static func for_seed(seed: int) -> Dictionary:
	return for_world(1 + absi(seed) % THEMES.size())


static func _turn(c: Color, h: float) -> Color:
	return Color.from_hsv(fposmod(c.h + h, 1.0), c.s, c.v, c.a)


## Cel shade: the darker band on the shadow side of a shape.
static func shade(c: Color, k: float = 0.18) -> Color:
	return Color.from_hsv(fposmod(c.h + 0.02, 1.0), minf(1.0, c.s * 1.08 + 0.04), c.v * (1.0 - k), c.a)


## Rim light: the bright edge on the lit side.
static func light(c: Color, k: float = 0.22) -> Color:
	return c.lerp(Color.WHITE, k)
