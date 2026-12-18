#!/usr/bin/env python3
"""Generates levels/tests/*.json — one level per interaction in the parts table (docs/DESIGN.md).

Every level has no tray: all parts are fixed, the reference solution is empty, and the
determinism harness (game/tests/run_tests.gd) replays it 100 times and checks the goal.
Coordinates are integer cells (24 px). Stage is 45 x 60 cells, y grows downward.
Part indices in goals refer to the order of the `fixed` list (0-based).

Run:  python3 levels/tests/make_tests.py   then   godot --headless --fixed-fps 60 --path game -s res://tests/run_tests.gd
"""
import json
import os

OUT = os.path.dirname(os.path.abspath(__file__))
levels = []


def P(part, x, y, rot=0, **state):
    d = {"part": part, "x": x, "y": y, "rot": rot}
    if state:
        d["state"] = state
    return d


def level(id, title, fixed, goal, expect="goal", note=""):
    levels.append({
        "id": id, "title": title, "hint": note, "test": True,
        "goal": goal, "fixed": fixed, "tray": [], "slots": 0,
        "reference_solution": [], "expect": expect,
    })


def floor(x0, y, n):
    """n planks laid end to end (10 cells each) with top surface at y - 0.5 cells."""
    return [P("plank", x0 + 5 + 10 * i, y) for i in range(n)]


# ---------------------------------------------------------------- fan
level("t_fan_ball", "Fan pushes ball (weakly)",
      floor(4, 40, 3) + [P("ball", 14, 38), P("fan", 6, 37, 0)],
      {"type": "displaced", "index": 3, "min_dx": 120}, note="fan -> ball")
level("t_fan_balloon", "Fan drifts balloon",
      [P("balloon", 10, 30), P("fan", 4, 28, 0)],
      {"type": "displaced", "index": 0, "min_dx": 300}, note="fan -> balloon")
level("t_fan_mouse", "Fan pushes mouse",
      floor(4, 40, 3) + [P("mouse", 14, 38), P("fan", 6, 37, 0)],
      {"type": "displaced", "index": 3, "min_dx": 120}, note="fan -> mouse (idle, no cheese)")
level("t_fan_paddle", "Fan turns a see-saw",
      [P("motor", 22, 30, 0, on=False), P("plank", 22, 30, 0), P("fan", 26, 24, 6)],
      {"type": "rotated", "index": 1, "min_abs_rad": 0.5}, note="fan -> plank on pivot")

# ---------------------------------------------------------------- conveyor
level("t_conveyor_ball", "Conveyor carries ball into basket",
      [P("conveyor", 14, 30, 0), P("ball", 10, 27), P("basket", 28, 36)],
      {"type": "basket", "count": 1}, note="conveyor -> ball")
level("t_conveyor_bucket", "Conveyor carries bucket",
      [P("conveyor", 14, 30, 0), P("bucket", 10, 27)],
      {"type": "displaced", "index": 1, "min_dx": 150}, note="conveyor -> bucket")
level("t_conveyor_mouse", "Conveyor carries idle mouse",
      [P("conveyor", 14, 30, 0), P("mouse", 10, 28)],
      {"type": "displaced", "index": 1, "min_dx": 150}, note="conveyor -> mouse")
level("t_conveyor_cat", "Conveyor carries sleeping cat",
      [P("conveyor", 14, 30, 0), P("cat", 10, 28)],
      {"type": "displaced", "index": 1, "min_dx": 150}, note="conveyor -> cat")

# ---------------------------------------------------------------- spring
level("t_spring_ball", "Spring launches ball",
      [P("spring", 20, 40, 0), P("ball", 20, 28)],
      {"type": "displaced", "index": 1, "min_dy": -100}, note="spring -> ball")
level("t_spring_mouse", "Spring launches mouse",
      [P("spring", 20, 40, 0), P("mouse", 20, 30)],
      {"type": "displaced", "index": 1, "min_dy": -100}, note="spring -> mouse")
level("t_spring_bucket", "Spring launches bucket",
      [P("spring", 20, 40, 0), P("bucket", 20, 28)],
      {"type": "displaced", "index": 1, "min_dy": -60}, note="spring -> bucket")

# ---------------------------------------------------------------- motor
level("t_motor_paddle", "Motor spins a paddle that hits the ball",
      floor(14, 40, 2) + [P("motor", 20, 34, 0), P("plank", 20, 34, 6), P("ball", 24, 38)],
      {"type": "displaced", "index": 4, "min_dx": 80}, note="motor -> plank (paddle) -> ball")
level("t_motor_winch", "Motor on pulley winches a bucket up",
      [P("pulley", 20, 10), P("motor", 20, 10, 0), P("bucket", 20, 22), P("rope", 20, 17, 18)],
      {"type": "displaced", "index": 2, "min_dy": -100}, note="motor -> pulley (winch) -> rope -> bucket")
level("t_motor_conveyor_off", "Motor off keeps conveyor still",
      [P("conveyor", 14, 30, 0), P("motor", 14, 30, 0, on=False), P("ball", 14, 28), P("basket", 28, 36)],
      {"type": "basket", "count": 1}, expect="stalled", note="motor (off) -> conveyor")

# ---------------------------------------------------------------- switch
level("t_switch_ball_motor_conveyor", "Ball on switch starts the conveyor",
      [P("conveyor", 14, 30, 0), P("motor", 14, 30, 0, on=False), P("ball", 14, 28), P("basket", 28, 36),
       P("switch", 8, 44, 0), P("ball", 8, 36)],
      {"type": "basket", "count": 1}, note="ball -> switch -> motor -> conveyor -> ball -> basket")
level("t_switch_mouse_fan", "Mouse trips switch, fan turns off",
      floor(4, 40, 3) + [P("mouse", 8, 38), P("switch", 16, 39, 0), P("cheese", 28, 38), P("fan", 20, 20, 0)],
      {"type": "state", "index": 6, "key": "on", "value": False}, note="mouse -> switch -> fan")
level("t_switch_cat_motor", "Cat chasing mouse trips switch, motor turns off",
      floor(4, 40, 3) + [P("cat", 8, 38), P("switch", 16, 39, 0), P("mouse", 24, 38), P("motor", 20, 20, 0)],
      {"type": "state", "index": 6, "key": "on", "value": False}, note="cat -> switch -> motor")
level("t_switch_bucket_conveyor", "Bucket lands on switch, conveyor turns off",
      [P("switch", 16, 40, 0), P("bucket", 16, 30), P("conveyor", 30, 40, 0)],
      {"type": "state", "index": 2, "key": "on", "value": False}, note="bucket -> switch -> conveyor")
level("t_switch_balloon_fan", "Balloon rises into an upside-down switch",
      [P("switch", 16, 10, 12), P("balloon", 16, 30), P("fan", 30, 30, 0)],
      {"type": "state", "index": 2, "key": "on", "value": False}, note="balloon -> switch -> fan")

# ---------------------------------------------------------------- rope / pulley / bucket
level("t_rope_pulley_buckets", "Ball into bucket lifts the other bucket",
      [P("pulley", 20, 8), P("bucket", 20, 20), P("bucket", 26, 18),
       P("rope", 20, 15, 18), P("rope", 26, 13, 15), P("ball", 20, 12)],
      {"type": "displaced", "index": 2, "min_dy": -100}, note="ball -> bucket -> rope -> pulley -> bucket")
level("t_rope_plank_hangs", "Plank tied by one end swings down on its rope",
      [P("pulley", 16, 8), P("plank", 20, 16), P("rope", 16, 16, 18)],
      {"type": "rotated", "index": 1, "min_abs_rad": 1.0}, note="rope ties the plank's END snap point: it hangs and turns")
level("t_rope_balloon_cheese", "Balloon lifts cheese on a rope",
      [P("balloon", 20, 30), P("cheese", 20, 42), P("rope", 20, 42, 18)],
      {"type": "displaced", "index": 1, "min_dy": -100}, note="balloon -> rope -> cheese")
level("t_pulley_plank_bucket", "Ball into bucket raises a hanging plank",
      [P("pulley", 20, 8), P("plank", 28, 16), P("bucket", 20, 20),
       P("rope", 28, 16, 15), P("rope", 20, 15, 18), P("ball", 20, 12)],
      {"type": "displaced", "index": 1, "min_dy": -60}, note="pulley -> plank")

# ---------------------------------------------------------------- balloon / candle
level("t_balloon_candle_pop", "Balloon rises into a flame and pops",
      [P("candle", 16, 12, 12), P("balloon", 16, 30)],
      {"type": "state", "index": 1, "key": "popped", "value": True}, note="candle -> balloon")
level("t_candle_lights_candle", "Lit candle lights its neighbour",
      [P("candle", 16, 30), P("candle", 17, 30, 0, lit=False)],
      {"type": "candle"}, note="candle -> candle")
level("t_candle_scares_cat", "Awake cat flees a candle",
      floor(4, 40, 3) + [P("cat", 14, 38, 0, awake=True), P("candle", 10, 38)],
      {"type": "displaced", "index": 3, "min_dx": 150}, note="candle -> cat")

# ---------------------------------------------------------------- actors / basket
level("t_mouse_cheese", "Mouse runs to the cheese",
      floor(4, 40, 3) + [P("mouse", 8, 38), P("cheese", 28, 38)],
      {"type": "cheese"}, note="mouse -> cheese")
level("t_cat_catches_mouse", "Cat catches the mouse",
      floor(4, 40, 3) + [P("mouse", 18, 38), P("cat", 8, 38), P("cheese", 32, 38), P("plank", 34, 35, 6)],
      {"type": "state", "index": 3, "key": "caught", "value": True}, note="cat -> mouse")
level("t_basket_mouse", "Mouse falls into a basket on the way to the cheese",
      floor(4, 36, 1) + [P("mouse", 6, 34), P("basket", 18, 46), P("cheese", 30, 36)],
      {"type": "basket", "count": 1}, note="basket <- mouse")
level("t_basket_cheese", "Cheese drops into the basket",
      [P("cheese", 20, 20), P("basket", 20, 36)],
      {"type": "basket", "count": 1}, note="basket <- cheese")
level("t_bucket_ball_switch", "Ball lands in a bucket that sits on a switch",
      [P("switch", 16, 40, 0), P("bucket", 16, 34), P("ball", 16, 20), P("fan", 30, 40, 0)],
      {"type": "state", "index": 3, "key": "on", "value": False}, note="ball -> bucket -> switch -> fan")

# ---------------------------------------------------------------- regressions (PR #1 review)
level("t_reg_plank_not_caught", "A plank poking into the basket does not count",
      [P("basket", 20, 36), P("plank", 20, 34, 6)],
      {"type": "basket", "count": 1}, expect="stalled", note="basket must ignore planks")
level("t_reg_switch_before_conveyor", "Switch created before the motor-powered conveyor still targets the motor",
      [P("switch", 8, 44, 0), P("ball", 8, 36), P("conveyor", 14, 30, 0), P("motor", 14, 30, 0, on=False), P("ball", 14, 28), P("basket", 28, 36)],
      {"type": "basket", "count": 1}, note="switch -> motor regardless of creation order")

level("t_reg_rope_slack_on_pop", "Cheese falls when its balloon pops",
      [P("candle", 20, 14, 12), P("balloon", 20, 34), P("cheese", 20, 46), P("rope", 20, 46, 18)],
      {"type": "displaced", "index": 2, "min_dy": 150}, note="popped balloon must not anchor the rope")

level("t_reg_winch_motor_first", "Winch works when the motor is created before the pulley",
      [P("motor", 20, 10, 0), P("pulley", 20, 10), P("bucket", 20, 22), P("rope", 20, 17, 18)],
      {"type": "displaced", "index": 2, "min_dy": -100}, note="rope must tie to the pulley, not the co-located motor")

# ================================================================ PHYSICS fork (docs/progress/physics.md)
# ---------------------------------------------------------------- balls (27)
def bounce_rig(kind):
    return floor(0, 50, 5) + [P(kind, 12, 22), P("plank", 12, 30, 3), P("basket", 30, 49)]
level("t_rubber_ball_bounce", "Rubber ball bounces right over the basket",
      bounce_rig("rubber_ball"), {"type": "displaced", "index": 5, "min_dx": 700}, note="rubber ball -> plank -> basket rim (restitution 0.85)")
level("t_steel_ball_dead", "Steel ball barely bounces",
      bounce_rig("steel_ball"), {"type": "displaced", "index": 5, "min_dx": 700}, expect="stalled", note="steel ball -> plank, stops at the basket (restitution 0.05)")
level("t_wood_ball_bounce", "Wooden ball bounces a little",
      bounce_rig("wood_ball"), {"type": "displaced", "index": 5, "min_dx": 700}, expect="stalled", note="wood ball -> plank, stops at the basket (restitution 0.35)")

# ---------------------------------------------------------------- cannon (15)
level("t_cannon_basket", "Cannon at 45 degrees lobs into the basket",
      floor(0, 50, 5) + [P("cannon", 6, 48, 21, charge=1, delay=10), P("basket", 26, 49)],
      {"type": "basket", "count": 1}, note="cannon -> cannonball -> basket")
level("t_switch_cannon", "A ball on the switch fires the cannon",
      floor(0, 50, 5) + [P("cannon", 6, 48, 21, charge=1, delay=-1), P("basket", 26, 49), P("switch", 40, 49, 0), P("ball", 40, 30)],
      {"type": "basket", "count": 1}, note="ball -> switch -> cannon")

# ---------------------------------------------------------------- free fall / speed (7-11)
level("t_gate_free_fall", "Free fall: the gate reads about 767 px/s after a 300 px drop",
      floor(10, 40, 2) + [P("ball", 20, 10), P("gate", 20, 24, 6, min_speed=700)],
      {"type": "state", "index": 3, "key": "ok", "value": True}, note="ball -> gate (v = sqrt(2gh))")
level("t_gate_too_slow", "The same drop is not fast enough for a 900 px/s gate",
      floor(10, 40, 2) + [P("ball", 20, 10), P("gate", 20, 24, 6, min_speed=900)],
      {"type": "state", "index": 3, "key": "ok", "value": True}, expect="stalled", note="ball -> gate (too slow)")

# ---------------------------------------------------------------- Newton 3 (7-11)
level("t_newton_carts", "A spring pushes a light and a heavy cart apart",
      floor(0, 40, 5) + [P("cart", 18, 38), P("push_coil", 20, 38), P("heavy_cart", 22, 38)],
      {"type": "displaced", "index": 5, "min_dx": -300}, note="push_coil -> cart + heavy_cart")
level("t_newton_heavy_slow", "The heavy cart gets the same push but a third of the speed",
      floor(0, 40, 5) + [P("cart", 18, 38), P("push_coil", 20, 38), P("heavy_cart", 22, 38)],
      {"type": "displaced", "index": 7, "min_dx": 80}, note="heavy cart recoils the other way")

# ---------------------------------------------------------------- circuits (21)
import math
def aim(ax, ay, bx, by):
    """rot step (15 degrees) that points from cell A to cell B."""
    return int(round(math.degrees(math.atan2(by - ay, bx - ax)) / 15.0)) % 24

def loop(extra=(), w2=True):
    # battery at (10,30): - (9,30), + (11,30); bulb at (10,20): a (9,20), b (11,20)
    f = [P("battery", 10, 30), P("bulb", 10, 20), P("wire", 11, 30, 18)]
    if w2:
        f.append(P("wire", 9, 30, 18))
    return f + list(extra)

level("t_circuit_bulb", "A closed loop lights the bulb",
      loop(), {"type": "state", "index": 1, "key": "lit", "value": True}, note="battery -> wire -> bulb -> wire")
level("t_circuit_open", "An open loop does not",
      loop(w2=False), {"type": "state", "index": 1, "key": "lit", "value": True}, expect="stalled", note="open circuit")
level("t_circuit_short", "A short circuit starves the bulb",
      loop([P("wire", 9, 30, 0)]), {"type": "state", "index": 1, "key": "lit", "value": True}, expect="stalled", note="short circuit")
# switch in series: battery upright at (6,30): - (6,29), + (6,31); switch (12,30): (10,30), (14,30); bulb (17,20): (16,20), (18,20)
level("t_circuit_switch", "A ball lands on the switch and closes the loop",
      [P("battery", 6, 30, 6), P("switch", 12, 30), P("bulb", 17, 20), P("wire", 6, 31, aim(6, 31, 10, 30)),
       P("wire", 14, 30, aim(14, 30, 16, 20)), P("wire", 18, 20, aim(18, 20, 6, 29)), P("ball", 12, 24)],
      {"type": "state", "index": 2, "key": "lit", "value": True}, note="ball -> switch -> circuit -> bulb")
level("t_circuit_motor", "A battery drives a motor that turns a paddle",
      [P("battery", 10, 30), P("motor", 20, 30), P("plank", 20, 30), P("wire", 11, 30, aim(11, 30, 19, 31)), P("wire", 19, 31, aim(19, 31, 9, 30))],
      {"type": "rotated", "index": 2, "min_abs_rad": 1.5}, note="battery -> motor -> plank")
level("t_circuit_motor_unwired", "A wired motor with a broken loop stays still",
      [P("battery", 10, 30), P("motor", 20, 30), P("plank", 20, 30), P("wire", 11, 30, aim(11, 30, 19, 31))],
      {"type": "rotated", "index": 2, "min_abs_rad": 1.5}, expect="stalled", note="open circuit -> motor off")
level("t_button_cannon", "A ball holds the push button down and the cannon fires",
      floor(0, 50, 5) + [P("cannon", 6, 48, 21, charge=1, delay=-1), P("basket", 26, 49), P("battery", 6, 40), P("button", 14, 40),
                         P("ball", 14, 34), P("wire", 7, 40, 0), P("wire", 15, 40, 9), P("wire", 6, 49, 17)],
      {"type": "basket", "count": 1}, note="ball -> button -> circuit -> cannon")
level("t_timer_bulb", "A timer closes the loop after two seconds",
      [P("battery", 10, 30), P("bulb", 10, 20), P("wire", 11, 30, 18), P("timer", 9, 25, 4), P("wire", 9, 30, aim(9, 30, 8, 25)), P("wire", 10, 25, aim(10, 25, 9, 20))],
      {"type": "state", "index": 1, "key": "lit", "value": True}, note="timer (rot 4 = 2 s) -> bulb")

# ---------------------------------------------------------------- magnets and electromagnets (39)
def emag(ball, wired=True, turns=2):
    f = floor(10, 40, 3) + [P(ball, 14, 38), P("electromagnet", 24, 38, 12, turns=turns), P("battery", 24, 30), P("wire", 25, 30, 6)]
    if wired:
        f.append(P("wire", 23, 30, 6))
    return f
level("t_electromagnet_pull", "A live electromagnet pulls the steel ball",
      emag("steel_ball"), {"type": "displaced", "index": 3, "min_dx": 150}, note="battery -> electromagnet -> steel ball")
level("t_electromagnet_off", "No current, no pull",
      emag("steel_ball", wired=False), {"type": "displaced", "index": 3, "min_dx": 150}, expect="stalled", note="open circuit -> electromagnet off")
level("t_electromagnet_wood", "Wood is not magnetic",
      emag("wood_ball"), {"type": "displaced", "index": 3, "min_dx": 150}, expect="stalled", note="electromagnet ignores wood")
level("t_magnet_steel", "A permanent magnet pulls the steel ball",
      floor(10, 40, 3) + [P("steel_ball", 14, 38), P("magnet", 24, 38, 12)],
      {"type": "displaced", "index": 3, "min_dx": 150}, note="magnet -> steel ball")
level("t_magnet_carts_repel", "Like poles push the magnet carts apart",
      floor(0, 40, 5) + [P("magnet_cart", 19, 38, 0), P("magnet_cart", 23, 38, 12)],
      {"type": "displaced", "index": 5, "min_dx": -150}, note="magnet cart <-> magnet cart (repel)")
level("t_magnet_carts_attract", "Unlike poles pull the magnet carts together",
      floor(0, 40, 5) + [P("magnet_cart", 16, 38, 0), P("magnet_cart", 24, 38, 0)],
      {"type": "displaced", "index": 5, "min_dx": 40}, note="magnet cart <-> magnet cart (attract)")

# ---------------------------------------------------------------- gears and motor speed (39)
level("t_gears_ratio", "A small gear drives a large one at half speed",
      [P("motor", 12, 20), P("gear_small", 12, 20), P("gear_large", 18, 20), P("plank", 18, 20)],
      {"type": "rotated", "index": 3, "min_abs_rad": 1.5}, note="motor -> small gear -> large gear -> plank")
level("t_gears_jam", "Two motors fighting through the gears jam them",
      [P("motor", 12, 20), P("gear_small", 12, 20), P("motor", 18, 20), P("gear_large", 18, 20), P("plank", 18, 20)],
      {"type": "rotated", "index": 4, "min_abs_rad": 1.5}, expect="stalled", note="gear train jam")
level("t_motor_fast", "Motor speed setting 3 spins twice as fast",
      [P("motor", 20, 30, 0, level=3), P("plank", 20, 30)],
      {"type": "rotated", "index": 1, "min_abs_rad": 1.0}, note="motor level 3")
level("t_motor_slow", "Motor speed setting 1 spins at half speed",
      [P("motor", 20, 30, 0, level=1), P("plank", 20, 30)],
      {"type": "rotated", "index": 1, "min_abs_rad": 1.0}, note="motor level 1")

# ---------------------------------------------------------------- optics (17-20)
level("t_laser_sensor", "A laser beam reaches the light sensor",
      [P("laser", 6, 20), P("light_sensor", 30, 20)],
      {"type": "state", "index": 1, "key": "ok", "value": True}, note="laser -> light sensor")
level("t_sensor_wrong_color", "A green sensor ignores a red laser",
      [P("laser", 6, 20), P("light_sensor", 30, 20, 0, color="green")],
      {"type": "state", "index": 1, "key": "ok", "value": True}, expect="stalled", note="colour sensor rejects other colours")
level("t_mirror_bounce", "A mirror at 45 degrees turns the beam down to the sensor",
      [P("laser", 6, 20), P("mirror", 20, 20, 3), P("light_sensor", 20, 32)],
      {"type": "state", "index": 2, "key": "ok", "value": True}, note="laser -> mirror -> sensor")
level("t_switch_laser", "A ball lands on the switch and the laser turns on",
      [P("laser", 6, 20, 0, on=False), P("light_sensor", 30, 20), P("switch", 10, 30), P("ball", 10, 24)],
      {"type": "state", "index": 1, "key": "ok", "value": True}, note="ball -> switch -> laser -> sensor")
level("t_lens_candle", "A lens focuses the sun lamp and lights the candle",
      [P("lamp", 4, 20), P("lens", 12, 20, 6), P("candle", 18, 22, 0, lit=False)],
      {"type": "candle"}, note="lamp -> lens -> candle")
level("t_lamp_no_lens", "Unfocused light is not hot enough to light a candle",
      [P("lamp", 4, 20), P("candle", 18, 22, 0, lit=False)],
      {"type": "candle"}, expect="stalled", note="no lens -> no fire")
level("t_lens_rope", "Focused light burns through the rope and the plank falls",
      [P("pulley", 16, 8), P("plank", 20, 16), P("rope", 16, 16, 18), P("lamp", 3, 12), P("lens", 10, 12, 6)],
      {"type": "displaced", "index": 1, "min_dy": 300}, note="lamp -> lens -> rope burns")

level("t_rope_lamp_no_lens", "Unfocused light does not burn the rope",
      [P("pulley", 16, 8), P("plank", 20, 16), P("rope", 16, 16, 18), P("lamp", 3, 12)],
      {"type": "displaced", "index": 1, "min_dy": 300}, expect="timeout", note="no lens -> rope holds (the plank keeps swinging)")
level("t_glass_tir", "Inside the glass the beam reflects off the side and leaves to the left",
      [P("laser", 15, 13, 3), P("glass_block", 20, 20, 6), P("light_sensor", 15, 27)],
      {"type": "state", "index": 2, "key": "ok", "value": True}, note="laser -> glass (refraction + total internal reflection) -> sensor")
level("t_prism_red", "A prism splits white light; the red sensor catches the red beam",
      [P("laser", 6, 24, 23, color="white"), P("prism", 20, 20), P("light_sensor", 35, 25, 0, color="red")],
      {"type": "state", "index": 2, "key": "ok", "value": True}, note="white laser -> prism -> red sensor")
level("t_prism_blue", "Blue bends the most: the blue sensor sits lower",
      [P("laser", 6, 24, 23, color="white"), P("prism", 20, 20), P("light_sensor", 31, 27, 0, color="blue")],
      {"type": "state", "index": 2, "key": "ok", "value": True}, note="white laser -> prism -> blue sensor")
level("t_prism_wrong_color", "A green sensor in the red beam stays dark",
      [P("laser", 6, 24, 23, color="white"), P("prism", 20, 20), P("light_sensor", 35, 25, 0, color="green")],
      {"type": "state", "index": 2, "key": "ok", "value": True}, expect="stalled", note="colour sensor + prism")

# ---------------------------------------------------------------- pendulum (24)
level("t_pendulum_knock", "A pendulum let go from the side knocks the ball away",
      floor(4, 20, 3) + [P("pendulum", 14, 10, 6), P("rubber_ball", 16, 18)],
      {"type": "displaced", "index": 4, "min_dx": 150}, note="pendulum -> ball")
level("t_pendulum_short", "A short pendulum swings back and forth four times",
      [P("pendulum", 22, 10, 3, length=4)],
      {"type": "at_least", "index": 0, "key": "swings", "value": 4}, note="period with L = 4 cells (T about 2.0 s)")
level("t_pendulum_long", "A long pendulum takes longer for the same four swings",
      [P("pendulum", 22, 10, 3, length=12)],
      {"type": "at_least", "index": 0, "key": "swings", "value": 4}, note="period with L = 12 cells (T about 3.4 s)")

# ---------------------------------------------------------------- water tank (13)
level("t_water_wood_floats", "A wooden ball floats in the tank",
      [P("water_tank", 20, 40), P("wood_ball", 20, 30)],
      {"type": "float", "index": 1}, note="Archimedes: wood (0.6) floats")
level("t_water_rubber_floats", "A rubber ball floats low in the water",
      [P("water_tank", 20, 40), P("rubber_ball", 20, 30)],
      {"type": "float", "index": 1}, note="Archimedes: rubber (0.9) floats deep")
level("t_water_steel_sinks", "A steel ball sinks to the bottom",
      [P("water_tank", 20, 40), P("steel_ball", 20, 30)],
      {"type": "float", "index": 1}, expect="stalled", note="Archimedes: steel (7.8) sinks")

# ---------------------------------------------------------------- syringes (12)
level("t_syringe_boyle", "A steel ball squeezes the air to half its volume",
      [P("syringe", 20, 40), P("steel_ball", 20, 28)],
      {"type": "at_least", "index": 0, "key": "pressure_pct", "value": 200}, note="Boyle: P doubles when V halves")
level("t_syringe_light", "A light ball cannot squeeze the air that far",
      [P("syringe", 20, 40), P("rubber_ball", 20, 30)],
      {"type": "at_least", "index": 0, "key": "pressure_pct", "value": 200}, expect="stalled", note="Boyle: less weight, less squeeze")
level("t_syringe_pair", "Pressing one syringe pushes the other plunger out into the cart",
      floor(20, 42, 2) + [P("syringe", 12, 40), P("syringe", 20, 40, 6), P("steel_ball", 12, 28), P("cart", 26, 41)],
      {"type": "displaced", "index": 5, "min_dx": 60}, note="syringe -> hose -> syringe -> cart")

# ---------------------------------------------------------------- fizz bottle (40)
level("t_fizz_cork", "The fizzing bottle shoots its cork up",
      [P("fizz_bottle", 14, 40, 0, tablet=True)],
      {"type": "displaced", "index": 1, "min_dy": -250}, note="reaction -> pressure -> cork")
level("t_fizz_tablet_drop", "A tablet falls in, the bottle fizzes, the cork pops",
      [P("fizz_bottle", 14, 40), P("tablet", 14, 30)],
      {"type": "displaced", "index": 2, "min_dy": -250}, note="tablet -> fizz bottle -> cork")
level("t_fizz_no_tablet", "No tablet, no reaction",
      [P("fizz_bottle", 14, 40)],
      {"type": "displaced", "index": 1, "min_dy": -250}, expect="stalled", note="one reagent alone does nothing")

# ---------------------------------------------------------------- resonance (41)
level("t_tone_shatter", "The tone box plays the glass's own note and it shatters",
      floor(4, 40, 3) + [P("tone_box", 10, 30, 4), P("wine_glass", 16, 30, 0, pitch=5), P("rubber_ball", 16, 27)],
      {"type": "state", "index": 4, "key": "shattered", "value": True}, note="tone (pitch 5) -> glass (pitch 5)")
level("t_tone_wrong_pitch", "One note off: the glass only hums",
      floor(4, 40, 3) + [P("tone_box", 10, 30, 3), P("wine_glass", 16, 30, 0, pitch=5)],
      {"type": "state", "index": 4, "key": "shattered", "value": True}, expect="stalled", note="tone (pitch 4) -> glass (pitch 5)")
level("t_switch_tone", "A ball on the switch starts the tone and the glass breaks",
      floor(4, 40, 3) + [P("tone_box", 10, 30, 4, on=False), P("wine_glass", 16, 30, 0, pitch=5), P("switch", 10, 36), P("ball", 10, 33)],
      {"type": "state", "index": 4, "key": "shattered", "value": True}, note="ball -> switch -> tone -> glass")

# ---------------------------------------------------------------- pulley block (25: mechanical advantage)
level("t_block_lift", "A 10 kg ball lifts an 18 kg steel ball with a moving pulley",
      [P("pulley", 16, 8), P("pulley", 24, 8), P("pulley_block", 20, 22), P("ball", 24, 18), P("steel_ball", 20, 30),
       P("rope", 16, 8, 5), P("rope", 20, 22, 19), P("rope", 24, 18, 18), P("rope", 20, 30, 18)] + floor(4, 40, 3),
      {"type": "displaced", "index": 4, "min_dy": -48}, note="ball -> rope -> pulley -> block (x2) -> hook -> steel ball")
level("t_block_none", "Without the moving pulley the 18 kg ball wins",
      [P("pulley", 24, 8), P("ball", 24, 18), P("steel_ball", 20, 30),
       P("rope", 24, 18, 18), P("rope", 20, 30, 19)] + floor(4, 40, 3),
      {"type": "displaced", "index": 2, "min_dy": -48}, expect="timeout", note="one fixed pulley: no advantage (the steel ball sinks and swings on its rope)")

for l in levels:
    with open(os.path.join(OUT, l["id"] + ".json"), "w") as f:
        json.dump(l, f, indent=2)
        f.write("\n")
print(f"{len(levels)} test levels written to {OUT}")
