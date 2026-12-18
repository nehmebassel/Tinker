#!/usr/bin/env python3
"""Generates levels/campaign/NNN.json and index.json — the hand-made campaign (6 worlds).

Coordinates are integer cells (24 px); stage 45 x 60; y grows downward. Keep fixed parts out of
the PLAY corner (x > 35.5 and y > 48). A floor plank is 10 cells wide, top surface at y - 0.5.

Every level has a stable id. Ids "c001".."c040" are the original 40 levels and keep their meaning
(content unchanged, so their determinism hashes stay the same; only their number and world
moved). New or reworked levels get new ids from "c101" up; a reworked level names the old id it
"replaces" in the index, so an old save keeps its "solved" mark (not its score). Save files and
the server map old level numbers by id: old number N == id "c%03d" % N.

Each world teaches one idea, then combines two, then chains several, with fewer spare parts as it
goes; its last level is a boss level against Vanta Krook ("boss": true in index.json).
Every level carries a short real-world "note" {title, text, law}.

Reference solutions come from the old campaign, from the physics test rigs in
levels/tests/make_tests.py (parts moved from "fixed" into the tray) or from
game/tests/design_levels.gd searches. game/tests/check_levels.gd checks every level quickly
(reference reaches the goal, nothing placed does not); run_tests.gd checks the same in CI.

Run:  python3 levels/campaign/make_campaign.py
"""
import json
import math
import os

OUT = os.path.dirname(os.path.abspath(__file__))
levels = []
_world = [1]
_pending = {}


def P(part, x, y, rot=0, **state):
    d = {"part": part, "x": x, "y": y, "rot": rot}
    if state:
        d["state"] = state
    return d


def S(part, x, y, rot=0):
    return {"part": part, "x": x, "y": y, "rot": rot}


def floor(x0, y, n):
    return [P("plank", x0 + 5 + 10 * i, y) for i in range(n)]


def aim(ax, ay, bx, by):
    """rot step (15 degrees) that points from cell A to cell B."""
    return int(round(math.degrees(math.atan2(by - ay, bx - ax)) / 15.0)) % 24


def level(n, title, hint, fixed, tray, solution, goal=None, slots=None, teaches=""):
    """An ORIGINAL campaign level (id c%03d of its old number). Kept byte-for-byte; placed by world()."""
    _pending[n] = {
        "id": "c%03d" % n, "title": title, "hint": hint, "teaches": teaches,
        "goal": goal or {"type": "basket", "count": 1},
        "fixed": fixed,
        "tray": [{"part": p, "count": c} for p, c in tray],
        "slots": slots if slots is not None else sum(c for _, c in tray),
        "reference_solution": solution,
        "expect": "goal",
    }


def new(nid, title, hint, fixed, tray, solution, goal, slots=None, teaches="", replaces=None):
    """A NEW level (id c1NN). goal["target"] = a dict from `fixed` (or ("player", k)) becomes goal["index"]."""
    g = dict(goal)
    t = g.pop("target", None)
    if t is not None:
        if isinstance(t, tuple):
            g["index"] = len(fixed) + t[1]
        else:
            g["index"] = next(i for i, f in enumerate(fixed) if f is t)
    d = {
        "id": "c%03d" % nid, "title": title, "hint": hint, "teaches": teaches, "goal": g, "fixed": fixed,
        "tray": [{"part": p, "count": c} for p, c in tray],
        "slots": slots if slots is not None else sum(c for _, c in tray),
        "reference_solution": solution, "expect": "goal",
    }
    if replaces:
        d["replaces"] = replaces
    return d


def put(d, note, boss=False):
    """Place level `d` (a new() dict, or an old number) next in the current world."""
    if isinstance(d, int):
        d = _pending[d]
    d = dict(d)
    d["world"] = _world[0]
    d["number"] = len(levels) + 1
    d["note"] = {"title": note[0], "law": note[1], "text": note[2]}
    if boss:
        d["boss"] = True
    levels.append(d)


def world(n):
    _world[0] = n


# ================================================================ the original 40 (kept ones are placed below)
level(1, "First drop", "Drag the plank under the ball. Tap it to rotate.",
      [P("plank", 8, 14, 1), P("ball", 8, 12), P("basket", 27, 52)],
      [("plank", 1)], [S("plank", 18, 39, 4)], teaches="drag and rotate")

level(2, "Across the gap", "The ball needs a push. Fans blow things away from their face.",
      [P("plank", 6, 30), P("ball", 6, 28), P("basket", 30, 50)],
      [("plank", 1), ("fan", 1)], [S("fan", 1, 28, 0), S("plank", 16, 38, 2)], teaches="movers")

level(3, "Up and over", "A spring throws whatever lands on it. Angle it.",
      [P("ball", 10, 28), P("plank", 10, 44), P("plank", 26, 34), P("basket", 26, 30)],
      [("spring", 1)], [S("spring", 10, 41, 1)], teaches="vertical launch, angle")

level(4, "Wrong way", "Parts have a direction. Place yours pointing the right way.",
      [P("conveyor", 14, 22, 12), P("ball", 14, 20), P("basket", 24, 50)],
      [("conveyor", 1)], [S("conveyor", 8, 28, 0)], teaches="direction")

level(5, "Long way round", "Small errors compound. Chain the fans.",
      [P("plank", 5, 14), P("ball", 5, 12), P("plank", 18, 34), P("basket", 31, 50)],
      [("fan", 2), ("plank", 1)], [S("fan", 0, 12, 0), S("fan", 12, 32, 0), S("plank", 28, 42, 3)], teaches="chains")

level(7, "Wrecking ball", "A rope ties two things together. Hang the ball from a pulley and let it swing.",
      [P("plank", 9, 32, 1), P("ball", 12, 30), P("plank", 25, 36), P("ball", 22, 34), P("basket", 31, 50)],
      [("rope", 1), ("pulley", 1)],
      [S("pulley", 22, 16), S("rope", 12, 30, 20)],
      teaches="connectors")

level(8, "Switched off", "That fan is off. Something has to step on the switch.",
      [P("plank", 5, 30, 1), P("ball", 5, 28), P("fan", 10, 46, 0, on=False), P("ball", 15, 44), P("plank", 16, 46),
       P("basket", 30, 50)],
      [("switch", 1), ("plank", 1)], [S("switch", 12, 34, 0), S("plank", 16, 38, 2)], teaches="sequences")

level(9, "Paddle", "A plank on a motor spins. Use it to whack the ball across.",
      [P("plank", 6, 30, 1), P("ball", 6, 28), P("basket", 28, 50)],
      [("plank", 1), ("motor", 1), ("rope", 1)], [S("motor", 15, 36, 0), S("plank", 15, 36, 6)], teaches="combinatorial toolbox")

level(12, "Two of three", "Two slots. The ball must travel a long way right.",
      [P("ball", 8, 10), P("plank", 8, 30, 1), P("basket", 30, 45)],
      [("conveyor", 1), ("fan", 1), ("plank", 1)], [S("conveyor", 19, 32, 0)], slots=2, teaches="choose movers")

level(13, "Headwind", "The fan blows the mouse back. Switch it off on the way.",
      floor(0, 40, 4) + [P("mouse", 2, 38), P("fan", 29, 34, 12), P("cheese", 33, 38)],
      [("switch", 1), ("plank", 1), ("bucket", 1)], [S("switch", 8, 39, 0)], slots=1,
      goal={"type": "cheese"}, teaches="switch off")

level(16, "Seesaw", "A plank on a motor that is off is just a seesaw. Drop something on the other end.",
      [P("motor", 20, 36, 0, on=False), P("plank", 20, 36, 0), P("cheese", 16, 34), P("plank", 11, 37), P("basket", 30, 36)],
      [("ball", 1), ("plank", 1)], [S("ball", 22, 10, 0)], slots=1, goal={"type": "caught", "index": 2}, teaches="see-saw launch")

level(19, "Chain reaction", "Ball A must start the motor before ball B reaches the paddle.",
      [P("plank", 6, 30, 1), P("ball", 6, 28), P("motor", 15, 36, 0, on=False), P("plank", 15, 36, 6),
       P("ball", 3, 8), P("basket", 28, 50)],
      [("switch", 1), ("plank", 1)], [S("switch", 3, 26, 0)], slots=2, teaches="sequences with slots")

level(20, "Dinner", "The belt pushes the mouse back. Stop it, then let the mouse walk.",
      [P("plank", 5, 40), P("mouse", 2, 38), P("conveyor", 16, 40, 12), P("motor", 16, 40, 0),
       P("plank", 27, 40), P("cheese", 30, 38), P("plank", 30, 14, 1), P("ball", 28, 12)],
      [("switch", 1), ("plank", 1), ("fan", 1)], [S("switch", 31, 39, 0)], slots=2,
      goal={"type": "cheese"}, teaches="world 2 finale")

level(21, "Double ramp", "Two balls, one basket, two slots.",
      [P("ball", 4, 12), P("ball", 41, 18), P("basket", 22, 52)],
      [("plank", 2), ("fan", 1)], [S("plank", 6, 32, 3), S("plank", 38, 36, 22)], slots=2,
      goal={"type": "basket", "count": 2}, teaches="two chains")

level(22, "Belt and braces", "The belt is off. Ball B can switch it on.",
      [P("conveyor", 14, 30, 0), P("motor", 14, 30, 0, on=False), P("ball", 10, 28), P("basket", 30, 44),
       P("plank", 36, 14, 23), P("ball", 38, 12)],
      [("switch", 1), ("plank", 1), ("fan", 1)], [S("switch", 22, 24, 0)], slots=1, teaches="switch via a second ball")

level(23, "Catapult", "Feed the mouse. The seesaw can throw.",
      [P("motor", 20, 36, 0, on=False), P("plank", 20, 36, 0), P("cheese", 16, 34), P("plank", 11, 37),
       P("plank", 31, 22), P("plank", 39, 22), P("mouse", 35, 20), P("plank", 43, 19, 6), P("plank", 26, 19, 6)],
      [("ball", 1), ("fan", 1)], [S("ball", 22, 2, 0)], slots=1, goal={"type": "cheese"}, teaches="see-saw + actor")

level(24, "High switch", "The switch has to be up where only the ball can reach it.",
      floor(0, 44, 4) + [P("mouse", 2, 42), P("fan", 29, 38, 12), P("cheese", 33, 42), P("plank", 14, 24), P("ball", 14, 8)],
      [("switch", 1), ("plank", 1)], [S("switch", 14, 23, 0)], slots=1, goal={"type": "cheese"}, teaches="switch placement")

level(26, "Conveyor escape", "The belt drags the mouse toward the cat. Stop it in time.",
      [P("conveyor", 14, 40, 12), P("motor", 14, 40, 0), P("mouse", 12, 38), P("cat", 4, 38), P("plank", 4, 40),
       P("plank", 25, 40), P("cheese", 29, 38), P("plank", 30, 14, 1), P("ball", 28, 12)],
      [("switch", 1), ("plank", 1), ("candle", 1)], [S("switch", 30, 38, 0)], slots=1,
      goal={"type": "cheese"}, teaches="timing")

level(28, "Spring board", "The cheese is up there. Mice can't climb, but they can be launched.",
      floor(0, 44, 3) + [P("plank", 4, 30), P("mouse", 2, 28), P("plank", 24, 34), P("cheese", 27, 32), P("plank", 29, 31, 6)],
      [("spring", 1), ("plank", 1), ("fan", 1)], [S("spring", 14, 37, 2)], slots=1, goal={"type": "cheese"},
      teaches="spring + actor")

level(31, 'Wrecking line', 'Tie the ball to the pulley. Let it swing.',
      [P("plank", 6, 18, 1), P("ball", 8, 16, 0), P("pulley", 18, 6, 0), P("plank", 27, 26, 0), P("ball", 24, 24, 0), P("basket", 33, 44, 0)],
      [("rope", 1)], [S("rope", 6, 18, 20)], slots=1, goal={"type": "basket", "count": 1}, teaches='rope pendulum')

level(33, 'Rig it yourself', 'No pulley this time. Hang one, then tie the ball to it.',
      [P("plank", 6, 18, 1), P("ball", 8, 16, 0), P("plank", 27, 26, 0), P("ball", 24, 24, 0), P("basket", 33, 44, 0)],
      [("pulley", 1), ("rope", 1)], [S("pulley", 22, 6, 0), S("rope", 8, 16, 21)], slots=2, goal={"type": "basket", "count": 1}, teaches='place pulley + rope')

level(38, 'Winch it up', 'A ball on the switch starts the winch. Get it there.',
      [P("pulley", 22, 8, 0), P("motor", 22, 8, 0, on=False), P("bucket", 22, 34, 0), P("rope", 22, 29, 18), P("balloon", 16, 30, 0), P("rope", 16, 32, 23), P("candle", 14, 16, 12), P("plank", 38, 24, 22), P("ball", 40, 21, 0), P("switch", 32, 43, 0), P("plank", 32, 45, 0)],
      [("plank", 1), ("ball", 1)], [S("plank", 32, 30, 0)], slots=1, goal={"type": "pop"}, teaches='switch + motor winch')

level(40, 'Master rigger', 'Pulley, rope and timing. Two slots.',
      [P("plank", 38, 18, 23), P("ball", 36, 16, 0), P("plank", 17, 26, 0), P("ball", 20, 24, 0), P("basket", 11, 44, 0)],
      [("pulley", 1), ("rope", 1), ("spring", 1)], [S("pulley", 22, 4, 0), S("rope", 36, 16, 14)], slots=2, goal={"type": "basket", "count": 1}, teaches='world 4 finale')

# ================================================================ new and reworked levels (c101+)
# --- forces and motion (items 7-11, 27)
_gate = P("gate", 26, 40, 6, min_speed=800)
L101 = new(101, "Free fall", "The gate wants a FAST ball. Fast means a long fall: steer the ball so it drops through.",
           [P("plank", 6, 12, 1), P("ball", 5, 10), _gate, P("plank", 26, 50)],
           [("plank", 1)], [S("plank", 12, 16, 1)], {"type": "state", "target": _gate, "key": "ok", "value": True},
           teaches="free fall: speed grows with the drop")
_c = P("cart", 18, 38)
L102 = new(102, "Equal and opposite", "A coil pushes both ways at once. Put it between the carts.",
           floor(0, 40, 5) + [_c, P("heavy_cart", 22, 38)],
           [("push_coil", 1)], [S("push_coil", 20, 38)], {"type": "displaced", "target": _c, "min_dx": -300},
           teaches="action and reaction")
L103 = new(103, "Heavy is slow", "The fan pushes every ball the same. Which one will it carry over the edge?",
           [P("plank", 10, 40), P("fan", 3, 38, 0), P("basket", 24, 52)],
           [("steel_ball", 1), ("wood_ball", 1)], [S("wood_ball", 15, 29)], {"type": "basket", "count": 1}, slots=1,
           teaches="same push, less mass, more speed")
_rb = P("rubber_ball", 12, 22)
L144 = new(144, "Bounce pad", "Rubber bounces back almost as high as it fell. Give it something to bounce off.",
           floor(0, 50, 3) + [_rb, P("basket", 30, 49)],
           [("plank", 1)], [S("plank", 12, 30, 3)], {"type": "displaced", "target": _rb, "min_dx": 700},
           teaches="elastic bounce")

# --- light (items 17-20) and circuits (item 21)
_s = P("light_sensor", 20, 32)
L104 = new(104, "Mirror, mirror", "The beam goes straight. A mirror turns it. Tap to tilt.",
           [P("laser", 6, 20), _s], [("mirror", 1)], [S("mirror", 20, 20, 3)],
           {"type": "state", "target": _s, "key": "ok", "value": True}, teaches="reflection")
L105 = new(105, "Light the wick", "The lamp is too weak on its own. Gather its light into one hot spot.",
           [P("lamp", 4, 20), P("candle", 18, 22, 0, lit=False)], [("lens", 1)], [S("lens", 12, 20, 6)],
           {"type": "candle"}, teaches="a lens focuses light")
_s = P("light_sensor", 15, 27)
L106 = new(106, "Bent beam", "Light bends when it enters glass, and can bounce inside it.",
           [P("laser", 15, 13, 3), _s], [("glass_block", 1), ("mirror", 1)], [S("glass_block", 20, 20, 6)],
           {"type": "state", "target": _s, "key": "ok", "value": True}, slots=1, teaches="refraction")
_s = P("light_sensor", 35, 25, 0, color="red")
L107 = new(107, "Red light only", "White light is every colour at once. Split it.",
           [P("laser", 6, 24, 23, color="white"), _s], [("prism", 1), ("mirror", 1)], [S("prism", 20, 20)],
           {"type": "state", "target": _s, "key": "ok", "value": True}, slots=1, teaches="a prism splits colours")
_b = P("bulb", 10, 20)
L108 = new(108, "Close the loop", "Current needs a full loop: out of the battery, through the bulb and back.",
           [P("battery", 10, 30), _b, P("wire", 11, 30, 18)], [("wire", 1)], [S("wire", 9, 30, 18)],
           {"type": "state", "target": _b, "key": "lit", "value": True}, teaches="a closed circuit")
_b = P("bulb", 17, 20)
L109 = new(109, "Light switch", "The loop has a gap. A switch closes it when something lands on it.",
           [P("battery", 6, 30, 6), _b, P("wire", 6, 31, aim(6, 31, 10, 30)),
            P("wire", 14, 30, aim(14, 30, 16, 20)), P("wire", 18, 20, aim(18, 20, 6, 29)), P("ball", 12, 24)],
           [("switch", 1), ("wire", 1)], [S("switch", 12, 30)], {"type": "state", "target": _b, "key": "lit", "value": True},
           slots=1, teaches="a switch in the loop")
_s = P("light_sensor", 32, 36)
L110 = new(110, "Periscope", "The sensor sits low and far away. Two mirrors can carry the beam down and across.",
           [P("laser", 6, 20), _s], [("mirror", 2)], [S("mirror", 20, 20, 3), S("mirror", 20, 36, 3)],
           {"type": "state", "target": _s, "key": "ok", "value": True}, slots=2, teaches="two reflections")
_s = P("light_sensor", 20, 32)
L111 = new(111, "Beam on a switch", "The laser is off. Turn it on, then send its beam down.",
           [P("laser", 6, 20, 0, on=False), _s, P("ball", 10, 24)], [("switch", 1), ("mirror", 1), ("lens", 1)],
           [S("switch", 10, 30), S("mirror", 20, 20, 3)], {"type": "state", "target": _s, "key": "ok", "value": True},
           slots=2, teaches="switch + reflection")
_pl = P("plank", 20, 16)
L112 = new(112, "Burn the rope", "Focused sunlight is hot enough to burn rope.",
           [P("pulley", 16, 8), _pl, P("rope", 16, 16, 18), P("lamp", 3, 12)], [("lens", 1), ("mirror", 1)],
           [S("lens", 10, 12, 6)], {"type": "displaced", "target": _pl, "min_dy": 300}, slots=1, teaches="focused light is hot")
_s = P("light_sensor", 31, 27, 0, color="blue")
L113 = new(113, "Blue bends most", "Each colour bends a different amount. Blue bends the most.",
           [P("laser", 6, 24, 23, color="white"), _s], [("prism", 1), ("mirror", 1), ("glass_block", 1)], [S("prism", 20, 20)],
           {"type": "state", "target": _s, "key": "ok", "value": True}, slots=1, teaches="dispersion")
_s = P("light_sensor", 24, 46)
L114 = new(114, "Krook's light trap", "Krook hung the ball out of reach. Burn it down, let it switch on the laser, then aim the beam.",
           [P("pulley", 16, 8), P("ball", 16, 16), P("rope", 16, 16, 18), P("lamp", 3, 12),
            P("plank", 16, 32), P("laser", 4, 38, 0, on=False), _s],
           [("lens", 1), ("switch", 1), ("mirror", 1), ("prism", 1)],
           [S("lens", 10, 12, 6), S("switch", 16, 30), S("mirror", 24, 38, 3)],
           {"type": "state", "target": _s, "key": "ok", "value": True}, slots=3, teaches="boss: light chain")

# --- harbour: water, air, fizz and critters (items 12, 13, 40)
L115 = new(115, "Cat nap", "The cat guards the path. Cats hate flames, and the candle has no flame yet.",
           [P("plank", 5, 44), P("plank", 12, 44), P("plank", 17, 46), P("basket", 27, 46), P("cheese", 27, 44),
            P("mouse", 3, 42), P("cat", 10, 42), P("candle", 10, 38, 0, lit=False), P("lamp", 24, 36, 12)],
           [("lens", 1), ("mirror", 1)], [S("lens", 16, 36, 6)], {"type": "cheese"}, slots=1,
           teaches="lens + critters", replaces="c010")
L116 = new(116, "Will it float?", "Water pushes up on anything in it. Some things it can hold up, some it can't.",
           [P("water_tank", 20, 40)], [("steel_ball", 1), ("wood_ball", 1)], [S("wood_ball", 20, 30)],
           {"type": "float", "target": ("player", 0)}, slots=1, teaches="Archimedes: floating")
_sy = P("syringe", 20, 40)
L117 = new(117, "Squeeze", "Squash the air in the syringe to half its size.",
           [_sy], [("rubber_ball", 1), ("steel_ball", 1)], [S("steel_ball", 20, 28)],
           {"type": "at_least", "target": _sy, "key": "pressure_pct", "value": 200}, slots=1, teaches="Boyle: pressure and volume")
_ct = P("cart", 26, 41)
L118 = new(118, "Through the hose", "Push one plunger in and the air pushes the other one out.",
           floor(20, 42, 2) + [P("syringe", 12, 40), P("syringe", 20, 40, 6), _ct],
           [("steel_ball", 1), ("rubber_ball", 1)], [S("steel_ball", 12, 28)], {"type": "displaced", "target": _ct, "min_dx": 60},
           slots=1, teaches="air pressure moves things")
L119 = new(119, "Fizz pop", "The bottle needs one more ingredient before it reacts.",
           [P("fizz_bottle", 14, 40)], [("tablet", 1), ("ball", 1)], [S("tablet", 14, 30)],
           {"type": "displaced", "index": 2, "min_dy": -250}, slots=1, teaches="a reaction makes gas")
L120 = new(120, "Bridge", "The mouse can't jump, and the far side is lower. Close the gap.",
           [P("plank", 5, 40), P("plank", 30, 46), P("mouse", 3, 38), P("cheese", 32, 44)],
           [("plank", 1), ("conveyor", 1), ("spring", 1)], [S("plank", 15, 39, 23)], {"type": "cheese"}, slots=1,
           teaches="bridging a drop", replaces="c014")
L121 = new(121, "Dinner from above", "The cheese hangs on a rope. Focused light can cut it.",
           [P("pulley", 26, 8), P("cheese", 26, 20), P("rope", 26, 20, 18), P("lamp", 13, 14),
            P("plank", 10, 44), P("plank", 20, 44), P("plank", 30, 44), P("mouse", 6, 42)],
           [("lens", 1), ("mirror", 1)], [S("lens", 20, 14, 6)], {"type": "cheese"}, slots=1,
           teaches="lens + critters", replaces="c036")
L122 = new(122, "Guard cat", "The lamp is off. Let the mouse switch it on as it walks.",
           [P("plank", 5, 44), P("plank", 12, 44), P("plank", 17, 46), P("basket", 27, 46), P("cheese", 27, 44),
            P("mouse", 3, 42), P("cat", 12, 42), P("candle", 12, 38, 0, lit=False), P("lens", 18, 36, 6),
            P("lamp", 26, 36, 12, on=False)],
           [("switch", 1), ("fan", 1)], [S("switch", 6, 43)], {"type": "cheese"}, slots=1,
           teaches="chain: switch, lamp, lens, candle", replaces="c017")
L143 = new(143, "Cut the right rope", "Two ropes, one lens. Only one rope holds dinner.",
           [P("pulley", 10, 8), P("cheese", 10, 22), P("rope", 10, 22, 18), P("pulley", 22, 8), P("ball", 22, 22),
            P("rope", 22, 22, 18), P("lamp", 40, 14, 12), P("basket", 10, 50)],
           [("lens", 1), ("mirror", 1)], [S("lens", 16, 14, 6)], {"type": "basket", "count": 1}, slots=1,
           teaches="read the setup", replaces="c027")

# --- building site: pendulums, pulleys, Pythagoras (items 24, 25, and 10/11 maths)
_rb = P("rubber_ball", 16, 18)
L123 = new(123, "Swing low", "A weight on a string swings down and back. Let one go.",
           floor(4, 20, 3) + [_rb], [("pendulum", 1)], [S("pendulum", 14, 10, 6)],
           {"type": "displaced", "target": _rb, "min_dx": 150}, teaches="pendulum")
_st = P("steel_ball", 20, 30)
L124 = new(124, "Double the pull", "A moving pulley shares the load between two ropes. Hang the counterweight.",
           [P("pulley", 16, 8), P("pulley", 24, 8), P("pulley_block", 20, 22), _st,
            P("rope", 16, 8, 5), P("rope", 20, 22, 19), P("rope", 24, 18, 18), P("rope", 20, 30, 18)] + floor(4, 40, 3),
           [("ball", 1), ("wood_ball", 1)], [S("ball", 24, 18)], {"type": "displaced", "target": _st, "min_dy": -48},
           slots=1, teaches="mechanical advantage")
L125 = new(125, "Corner ramp", "A plank laid across a corner is the long side of a right triangle.",
           [P("plank", 6, 18, 1), P("ball", 5, 15), P("plank", 26, 34), P("basket", 30, 46)],
           [("plank", 1)], [S("plank", 20, 40, 1)], {"type": "basket", "count": 1}, teaches="Pythagoras")
L142 = new(142, "Two for one", "Both balls into the basket, with only one part. Which part does two jobs?",
           [P("ball", 5, 12), P("ball", 5, 30), P("basket", 24, 50)],
           [("plank", 1), ("fan", 1), ("spring", 1)], [S("plank", 8, 32, 2)], {"type": "basket", "count": 2}, slots=1,
           teaches="one part, two jobs", replaces="c015")

# --- castle: gears, motors, magnets (item 39)
_pl = P("plank", 18, 20)
L126 = new(126, "Gear up", "A small gear turns a big one slowly. Mesh them.",
           [P("motor", 12, 20), P("gear_small", 12, 20), _pl], [("gear_large", 1)], [S("gear_large", 18, 20)],
           {"type": "rotated", "target": _pl, "min_abs_rad": 1.5}, teaches="gears")
_st = P("steel_ball", 14, 38)
L127 = new(127, "Steel follows", "Magnets pull iron and steel.",
           floor(10, 40, 3) + [_st], [("magnet", 1)], [S("magnet", 24, 38, 12)],
           {"type": "displaced", "target": _st, "min_dx": 150}, teaches="magnetism")
_mc = P("magnet_cart", 19, 38, 0)
L128 = new(128, "Like poles", "Two magnets push apart when the same ends face each other.",
           floor(0, 40, 5) + [_mc], [("magnet_cart", 1)], [S("magnet_cart", 23, 38, 12)],
           {"type": "displaced", "target": _mc, "min_dx": -150}, teaches="like poles repel")
_st = P("steel_ball", 14, 38)
L129 = new(129, "Make a magnet", "Current through a coil makes a magnet. Finish the loop.",
           floor(10, 40, 3) + [_st, P("electromagnet", 24, 38, 12, turns=2), P("battery", 24, 30), P("wire", 25, 30, 6)],
           [("wire", 1)], [S("wire", 23, 30, 6)], {"type": "displaced", "target": _st, "min_dx": 150}, teaches="electromagnet")
L130 = new(130, "Only steel sticks", "The coil is live. Which ball will it pull?",
           floor(10, 40, 3) + [P("electromagnet", 24, 38, 12, turns=2), P("battery", 24, 30), P("wire", 25, 30, 6), P("wire", 23, 30, 6)],
           [("wood_ball", 1), ("steel_ball", 1)], [S("steel_ball", 14, 38)],
           {"type": "displaced", "target": ("player", 0), "min_dx": 150}, slots=1, teaches="what is magnetic")
_pl = P("plank", 20, 30)
L131 = new(131, "Motor on", "A motor turns when current flows through it.",
           [P("battery", 10, 30), P("motor", 20, 30), _pl, P("wire", 11, 30, aim(11, 30, 19, 31))],
           [("wire", 1)], [S("wire", 19, 31, aim(19, 31, 9, 30))], {"type": "rotated", "target": _pl, "min_abs_rad": 1.5},
           teaches="electric motor")
L141 = new(141, "Pick one", "Three parts, one slot, and a wall in the way.",
           [P("plank", 6, 14, 1), P("ball", 6, 12), P("basket", 30, 50), P("plank", 24, 40, 6)],
           [("plank", 1), ("fan", 1), ("spring", 1)], [S("plank", 14, 19, 1)], {"type": "basket", "count": 1}, slots=1, teaches="slots < tray", replaces="c011")
_pl = P("plank", 18, 20)
L132 = new(132, "Krook's clockwork", "Krook took the gears. Put them back, then start the motor.",
           [P("motor", 12, 20, 0, on=False), _pl, P("ball", 12, 26), P("plank", 12, 34)],
           [("gear_small", 1), ("gear_large", 1), ("switch", 1), ("magnet", 1)],
           [S("gear_small", 12, 20), S("gear_large", 18, 20), S("switch", 12, 33)],
           {"type": "rotated", "target": _pl, "min_abs_rad": 1.5}, slots=3, teaches="boss: gear chain")

# --- star lab: projectiles, sound (items 15, 41)
L133 = new(133, "Fire!", "The cannon waits for a signal. Give the ball something to land on.",
           floor(0, 50, 3) + [P("cannon", 6, 48, 21, charge=1, delay=-1), P("basket", 26, 49), P("ball", 16, 30)],
           [("switch", 1)], [S("switch", 16, 49)], {"type": "basket", "count": 1}, teaches="projectile")
L134 = new(134, "Over the wall", "Aim the cannon. Steeper goes higher, flatter goes farther.",
           floor(0, 50, 3) + [P("plank", 16, 44, 6), P("basket", 28, 49)],
           [("cannon", 1)], [S("cannon", 8, 32, 19)], {"type": "basket", "count": 1}, teaches="launch angle")
L135 = new(135, "Press to fire", "A push button only closes the loop while something holds it down.",
           floor(0, 50, 3) + [P("cannon", 6, 48, 21, charge=1, delay=-1), P("basket", 26, 49), P("battery", 6, 40),
                              P("ball", 14, 34), P("wire", 7, 40, 0), P("wire", 15, 40, 9), P("wire", 6, 49, 17)],
           [("button", 1), ("switch", 1)], [S("button", 14, 40)], {"type": "basket", "count": 1}, slots=1, teaches="button circuit")
_g = P("wine_glass", 16, 30, 0, pitch=5)
L136 = new(136, "Sing it", "Every glass has its own note. Turn the dial to find it.",
           floor(4, 40, 3) + [_g, P("rubber_ball", 16, 27)], [("tone_box", 1)], [S("tone_box", 10, 30, 4)],
           {"type": "state", "target": _g, "key": "shattered", "value": True}, teaches="resonance")
_g = P("wine_glass", 16, 30, 0, pitch=5)
L137 = new(137, "Ring the switch", "The note is right, but nobody pressed play.",
           floor(4, 40, 3) + [P("tone_box", 10, 30, 4, on=False), _g, P("ball", 10, 33)], [("switch", 1)], [S("switch", 10, 36)],
           {"type": "state", "target": _g, "key": "shattered", "value": True}, teaches="sound chain")
_s = P("light_sensor", 31, 27, 0, color="blue")
L139 = new(139, "Starlight", "Switch the white laser on, then split it so only blue reaches the sensor.",
           [P("laser", 6, 24, 23, color="white", on=False), _s, P("ball", 10, 26)], [("switch", 1), ("prism", 1), ("mirror", 1)],
           [S("switch", 10, 32), S("prism", 20, 20)], {"type": "state", "target": _s, "key": "ok", "value": True},
           slots=2, teaches="switch + dispersion")
L140 = new(140, "Krook's last stand", "Cut the ball loose, let it press the switch, and the cannon does the rest.",
           floor(0, 50, 3) + [P("cannon", 6, 48, 21, charge=1, delay=-1), P("basket", 26, 49), P("pulley", 14, 20),
                              P("ball", 14, 30), P("rope", 14, 30, 18), P("lamp", 1, 24)],
           [("lens", 1), ("switch", 1), ("mirror", 1), ("tone_box", 1)],
           [S("lens", 8, 24, 6), S("switch", 14, 49)], {"type": "basket", "count": 1}, slots=2, teaches="boss: everything")
# ================================================================ the campaign, world by world
# World names match the art themes (game/scripts/ui/art/world_themes.gd), in the same order.
WORLD_NAMES = {1: "Attic workshop", 2: "Glow lab", 3: "Gull harbour", 4: "Sky-high building site",
               5: "Clockwork castle", 6: "Star lab in orbit"}
WORLD_IDEAS = {1: "Gravity and pushes", 2: "Light and electricity", 3: "Water, air and critters",
               4: "Ropes, pulleys and swings", 5: "Gears and magnets", 6: "Flight and sound"}

world(1)
put(1, ("Gravity", "Gravity", "Everything falls toward the ground, speeding up as it goes. A ramp turns some of that fall into sideways roll."))
put(2, ("Keep rolling", "Newton's first law", "A moving ball keeps moving until something stops it. Bowling balls roll the length of the lane after one push."))
put(3, ("Springs", "Hooke's law", "A squashed spring pushes back harder the more you squash it. Trampolines and pogo sticks store your weight and give it back."))
put(4, ("Direction", "Vectors", "A push has a size and a direction. Airport belts and escalators only help if they point where you want to go."))
put(L101, ("Free fall", "v = gt", "A falling object gains about 10 metres per second of speed every second. Drop from higher up and you hit the ground faster."))
put(5, ("Chain reactions", "Energy transfer", "Each part hands its energy to the next. Dominoes topple a long line with one small tap."))
put(L102, ("Equal and opposite", "Newton's third law", "When something pushes, it gets pushed back just as hard. A rocket pushes gas down and the gas pushes the rocket up."))
put(L103, ("Heavy is slow", "Newton's second law", "The same push speeds up a light thing more than a heavy one: force equals mass times acceleration. An empty shopping cart is easier to start than a full one."))
put(8, ("Switches", "Cause and effect", "A pressure plate turns a small weight into a big action. Shop doors open when you step on the mat."))
put(9, ("Rotation", "Torque", "A spinning arm moves fastest at its tip. That is why bats and tennis rackets hit hard at the end."))
put(19, ("Timing", "Speed = distance / time", "Two things racing to the same spot arrive together only if speed and distance match. Traffic lights are timed for cars moving at the speed limit."), boss=True)

world(2)
put(L104, ("Reflection", "Angle in = angle out", "A mirror sends light off at the same angle it came in. Periscopes use two mirrors to see over walls."))
put(L105, ("Lenses", "Focusing", "A curved lens bends light from a wide area into one small, hot spot. A magnifying glass in sunshine can light paper."))
put(L106, ("Refraction", "Snell's law", "Light slows down in glass and bends as it goes in. Inside, it can bounce off the walls, which is how optical fibres carry internet signals."))
put(L107, ("Colours of light", "Dispersion", "White light is a mix of every colour. A prism bends each colour by a different amount and spreads them out, like raindrops making a rainbow."))
put(L108, ("Circuits", "Closed loop", "Electricity only flows around a complete loop. A torch lights up when its switch closes the gap."))
put(L109, ("Switches in a circuit", "Open and closed", "A switch is a gap you can close. Light switches in your house open and close the loop to the bulb."))
put(L110, ("Periscope", "Law of reflection", "A mirror sends light off at the same angle it came in. Two tilted mirrors in a tube let submarine crews see above the waves."))
put(L111, ("Signals", "Chain of events", "One event can start the next: a switch turns on a light that reaches a sensor. Burglar alarms work this way."))
put(L112, ("Focused heat", "Energy density", "Light carries energy. Packed into a small spot it heats things fast, which is how solar furnaces melt metal."))
put(L113, ("Blue bends most", "Dispersion", "Blue light bends more than red when it enters glass. That is why the blue band sits on the inside of a rainbow."))
put(L114, ("Light machines", "Chains of energy", "Light can cut, switch and signal. Factories use lasers to cut metal and light beams to count parts on a belt."), boss=True)

world(3)
# dropped (cat chain stalls in every placement, see docs/progress/levels.md): put(L115, ("Fire and fear", "Focusing light", "A lens can start a fire without a match. Animals keep away from flames, which is why campfires keep wildlife back."))
put(13, ("Turning things off", "Forces cancel", "A push against you can stop you dead. Switch it off and you move freely again, like walking out of the wind."))
put(L116, ("Floating", "Archimedes' principle", "Water pushes up with the weight of the water a thing moves aside. Wood is lighter than the same amount of water, so it floats; steel sinks."))
put(L117, ("Squeezing air", "Boyle's law", "Squash air into half the space and it pushes back twice as hard. Bike pumps and car tyres work on this."))
put(L118, ("Air power", "Pressure", "Pressure pushes equally through a closed tube. Air brakes on lorries use air in hoses to push the brakes on."))
put(L119, ("Reactions", "Chemistry", "Mixing two things can make a gas, and gas trapped in a bottle builds pressure. Fizzy tablets and baking soda volcanoes make carbon dioxide."))
put(L120, ("Bridges", "Ramps", "A ramp spans a gap and a drop at once. Wheelchair ramps trade a long slope for a small step."))
put(23, ("Levers", "Seesaw", "A drop on one end of a lever throws the other end up. Catapults used a heavy weight to fling stones."))
put(L121, ("Cutting with light", "Focused heat", "A lens packs sunlight into a spot hot enough to burn rope. Never leave a glass bottle in a dry field for this reason."))
# dropped (cat chain stalls in every placement, see docs/progress/levels.md): put(L122, ("Chains of events", "Cause and effect", "One small step can set off a whole chain. Your footstep on a doormat can ring a shop bell."))
put(L143, ("Read before you act", "Observation", "Scientists look at a setup carefully before they change it. Cutting the wrong wire is the classic mistake."))
put(28, ("Launching", "Spring energy", "A spring stores energy when squashed and gives it back as a jump. Diving boards launch divers this way."))
put(20, ("Stopping a belt", "Friction and force", "A moving belt keeps pushing until its motor stops. Supermarket checkout belts stop when the switch is pressed."), boss=True)

world(4)
put(7, ("Pendulums", "Swinging", "A weight on a rope swings down, speeds up, and swings back up. Wrecking balls knock down walls this way."))
put(31, ("Wrecking ball", "Energy of motion", "The faster and heavier a swinging ball is, the harder it hits. Demolition crews use heavy steel balls."))
put(33, ("Pulleys", "Changing direction", "A pulley wheel lets a rope turn a corner. Flagpoles use one so you pull down to lift the flag up."))
put(L123, ("Pendulum swing", "Pendulum", "A pendulum turns height into speed and back again. Clocks used pendulums because each swing takes the same time."))
put(L124, ("Moving pulleys", "Mechanical advantage", "A pulley that moves with the load halves the pull you need, but you pull twice as far. Cranes stack many pulleys to lift tonnes."))
put(L125, ("Right triangles", "Pythagoras: a² + b² = c²", "The slanted side of a right triangle is longer than either other side. Builders check square corners with a 3-4-5 triangle."))
put(16, ("Seesaws", "Lever", "A plank on a pivot turns a push down on one end into a lift on the other. Seesaws and crowbars are levers."))
put(L142, ("One ramp, two jobs", "Efficiency", "A good design does two jobs with one part. Builders angle one gutter to carry rain from two roofs."))
put(24, ("Placement", "Height", "Where you put something matters as much as what it is. Light switches sit at hand height so everyone can reach them."))
put(38, ("Winches", "Motors lift loads", "A motor winding a rope can lift heavy loads. Lifts and tow trucks use winches."))
put(40, ("Rigging", "Pendulum + pulley", "Riggers hang loads from pulleys and swing them into place. Stage crews and cranes do this every day."), boss=True)

world(5)
put(L126, ("Gears", "Gear ratio", "A small gear turning a big one makes it turn slower but stronger. Bikes use different gears for hills and flat roads."))
put(L127, ("Magnets", "Magnetism", "Magnets pull iron and steel without touching them. Fridge magnets and scrap-yard cranes use this pull."))
put(L128, ("Magnetic poles", "Like poles repel", "Every magnet has a north and a south end. Same ends push apart and opposite ends pull together; maglev trains float this way."))
put(L129, ("Electromagnets", "Current makes magnetism", "Electricity flowing through a coil makes a magnet you can switch on and off. Door locks and scrap-yard cranes use them."))
put(L130, ("What sticks", "Magnetic materials", "Only some metals are magnetic: iron and steel are, wood and plastic are not. Recycling plants use magnets to pull steel cans out of rubbish."))
put(L131, ("Motors", "Electric motor", "A motor turns electricity into spinning. Fans, drills and electric cars all run on motors."))
put(22, ("Belts", "Conveyors", "A motor-driven belt carries things along. Factories and airports move everything on belts."))
put(12, ("Choosing parts", "Engineering trade-offs", "Engineers pick the one part that does the job best. Fewer parts means fewer things that can break."))
put(L141, ("Fewer parts", "Simplicity", "The simplest machine that works is usually the best one. Every extra part is something else to fix."))
put(26, ("Timing a belt", "Speed and timing", "Stop a belt at the right moment and the load lands where you want. Packing lines stop for a fraction of a second to fill boxes."))
put(L132, ("Gear trains", "Gear chains", "Gears pass motion from a motor to where it is needed. Clocks use chains of gears to turn the hands at the right speed."), boss=True)

world(6)
put(L133, ("Projectiles", "Projectile motion", "A thrown ball flies forward while gravity pulls it down, so it travels in a curve. Basketball shots follow the same arc."))
put(L134, ("Launch angle", "Range", "Aim higher and it flies higher but lands closer; about 45 degrees goes farthest. Shot-putters aim close to that angle."))
put(L135, ("Push buttons", "Momentary switch", "A push button only closes the circuit while you hold it. Doorbells ring only while the button is pressed."))
put(L136, ("Resonance", "Natural frequency", "Every object has a note it likes to shake at. Play that note loud enough and it shakes until it breaks, which is why soldiers break step on bridges."))
put(L137, ("Sound chains", "Sound is vibration", "Sound is air shaking back and forth. Speakers push air with a vibrating cone."))
put(L144, ("Bouncing", "Elastic collisions", "A rubber ball gives back most of its energy when it bounces; a steel one hardly bounces on a hard floor. Tennis balls are tested by dropping them."))
put(L139, ("Starlight", "Spectroscopy", "Splitting starlight into colours tells astronomers what stars are made of. Each element leaves its own pattern of colours."))
put(21, ("Two at once", "Parallel paths", "Two jobs done side by side finish sooner. Factories run machines in parallel."))
put(L140, ("Everything together", "Systems", "Real machines join light, electricity and motion in one chain. Krook's last machine is a small version of a factory line."), boss=True)

# ================================================================ checks and output
PARTS_DIR = os.path.join(OUT, "..", "..", "game", "parts")


def half_size(part):
    """Half width/height in cells from the part's JSON shape (rect w/h or circle radius, in px)."""
    with open(os.path.join(PARTS_DIR, part + ".json")) as f:
        sh = json.load(f)["shape"]
    if "radius" in sh:
        r = float(sh["radius"]) / 24.0
        return r, r
    return float(sh.get("w", 0)) / 48.0, float(sh.get("h", 0)) / 48.0


ids = [l["id"] for l in levels]
assert len(ids) == len(set(ids)), "duplicate level id"
for l in levels:
    for f_ in l["fixed"]:
        if f_["part"] == "rope":
            continue
        hx, hy = half_size(f_["part"])
        if f_["rot"] in (6, 18):
            hx, hy = hy, hx
        # PLAY corner rule: nothing fixed may extend into x > 35.5 and y > 48 (the PLAY button).
        if f_["x"] + hx > 35.5 and f_["y"] + hy > 48:
            raise SystemExit("level %s: %s at (%d,%d) intrudes into the PLAY corner" % (l["id"], f_["part"], f_["x"], f_["y"]))
    assert l["goal"].get("index", 0) >= 0

for name in os.listdir(OUT):
    if len(name) == 8 and name.endswith(".json") and name[:3].isdigit():
        os.remove(os.path.join(OUT, name))  # stale numbered files from an older layout
for l in levels:
    with open(os.path.join(OUT, "%03d.json" % l["number"]), "w") as f:
        json.dump(l, f, indent=2)
        f.write("\n")

# index.json: what the game (and the server) loads. "replaces" maps a reworked level to the old id
# it took over; old ids that are in no entry were retired (see docs/progress/levels.md).
worlds = {}
for l in levels:
    e = {"number": l["number"], "id": l["id"], "title": l["title"], "file": "%03d.json" % l["number"]}
    if l.get("boss"):
        e["boss"] = True
    if l.get("replaces"):
        e["replaces"] = l["replaces"]
    worlds.setdefault(l["world"], []).append(e)
index = {
    "version": 2,
    "legacy_ids": "old level number N (save version 1, server rows before v2) is id c%03d of N",
    "retired": sorted({"c%03d" % n for n in range(1, 41)} - set(ids) - {l["replaces"] for l in levels if l.get("replaces")}),
    "worlds": [{"number": w, "name": WORLD_NAMES[w], "idea": WORLD_IDEAS[w], "levels": worlds[w]} for w in sorted(worlds)],
}
for w in index["worlds"]:
    assert sum(1 for e in w["levels"] if e.get("boss")) == 1 and w["levels"][-1].get("boss"), "world %d boss" % w["number"]
with open(os.path.join(OUT, "index.json"), "w") as f:
    json.dump(index, f, indent=2)
    f.write("\n")
print(f"{len(levels)} campaign levels written in {len(index['worlds'])} worlds")
