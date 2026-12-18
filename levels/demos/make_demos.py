#!/usr/bin/env python3
"""Demo scenes for the part info cards (tap the "i" on a tray part, or tap a fixed part).

Each part gets the smallest verified scene that shows what it does, copied from levels/tests
(those scenes replay to their goal in CI, so a demo can never show a broken mechanism).
Run from the repo root:  python3 levels/demos/make_demos.py
"""
import json, os

HERE = os.path.dirname(os.path.abspath(__file__))
TESTS = os.path.join(HERE, "..", "tests")

# part -> (test scene, seconds before the demo restarts)
DEMOS = {
    "ball": ("t_conveyor_ball", 5),
    "plank": ("t_motor_paddle", 5),
    "basket": ("t_conveyor_ball", 5),
    "fan": ("t_fan_balloon", 5),
    "conveyor": ("t_conveyor_ball", 5),
    "spring": ("t_spring_ball", 4),
    "motor": ("t_motor_paddle", 5),
    "rope": ("t_rope_balloon_cheese", 5),
    "pulley": ("t_rope_pulley_buckets", 5),
    "switch": ("t_switch_ball_motor_conveyor", 6),
    "balloon": ("t_balloon_candle_pop", 5),
    "bucket": ("t_rope_pulley_buckets", 5),
    "candle": ("t_candle_lights_candle", 4),
    "cheese": ("t_mouse_cheese", 6),
    "mouse": ("t_mouse_cheese", 6),
    "cat": ("t_cat_catches_mouse", 7),
    # PHYSICS fork
    "rubber_ball": ("t_rubber_ball_bounce", 5),
    "steel_ball": ("t_steel_ball_dead", 5),
    "wood_ball": ("t_wood_ball_bounce", 5),
    "cannon": ("t_cannon_basket", 4),
    "gate": ("t_gate_free_fall", 4),
    "cart": ("t_newton_carts", 4),
    "heavy_cart": ("t_newton_carts", 4),
    "push_coil": ("t_newton_carts", 4),
    "battery": ("t_circuit_switch", 4),
    "wire": ("t_circuit_switch", 4),
    "bulb": ("t_circuit_switch", 4),
    "button": ("t_button_cannon", 4),
    "timer": ("t_timer_bulb", 4),
    "electromagnet": ("t_electromagnet_pull", 4),
    "magnet": ("t_magnet_steel", 4),
    "magnet_cart": ("t_magnet_carts_repel", 4),
    "gear_small": ("t_gears_ratio", 5),
    "gear_large": ("t_gears_ratio", 5),
    "laser": ("t_mirror_bounce", 3),
    "lamp": ("t_lens_candle", 4),
    "mirror": ("t_mirror_bounce", 3),
    "glass_block": ("t_glass_tir", 3),
    "lens": ("t_lens_candle", 4),
    "prism": ("t_prism_red", 3),
    "light_sensor": ("t_prism_red", 3),
    "pendulum": ("t_pendulum_knock", 4),
    "water_tank": ("t_water_wood_floats", 5),
    "syringe": ("t_syringe_pair", 4),
    "fizz_bottle": ("t_fizz_tablet_drop", 4),
    "tablet": ("t_fizz_tablet_drop", 4),
    "tone_box": ("t_tone_shatter", 4),
    "wine_glass": ("t_tone_shatter", 4),
    "pulley_block": ("t_block_lift", 6),
}

for part, (src, secs) in DEMOS.items():
    with open(os.path.join(TESTS, src + ".json")) as f:
        level = json.load(f)
    level["id"] = "demo-" + part
    level["demo_seconds"] = secs
    level["source"] = src
    with open(os.path.join(HERE, part + ".json"), "w") as f:
        json.dump(level, f, indent=2)
        f.write("\n")
print("wrote %d demos" % len(DEMOS))
