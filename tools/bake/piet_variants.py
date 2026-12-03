#!/usr/bin/env python3
# Writes the Piet colour variants (recipes/piet_b.json, piet_c.json, ...) from recipes/piet.json:
# the same Piet with other doublet / hose colours, hair and skin, and maybe a sack on the back.
#   python3 tools/bake/piet_variants.py   then bake each with kaykit.py (see piet.json)
import copy, json
from pathlib import Path

R = Path(__file__).resolve().parent / "recipes"
BASE_MAIN, BASE_ALT = "#7b3fa6", "#f2c230"          # (piet.json: purple and yellow)

VARIANTS = {
    # name: main colour, its shade, second colour, hair, skin, sack
    "piet_b": dict(main="#1f5fbf", shade="#16438a", alt="#f08a24", hair="#17120f", skin="#a8714b", sack=True),
    "piet_c": dict(main="#2e8a3e", shade="#1f6029", alt="#e85a9a", hair="#8a3b1c", skin="#f0c7a8", sack=False),
    "piet_d": dict(main="#169c9c", shade="#0f6e6e", alt="#f2c230", hair="#5a3a22", skin="#d29a72", sack=False),
    # more skin tones and hair (René 2026-12-03: multicultural, quietly - recognizable by skin and hair, never caricature)
    "piet_e": dict(main="#c0392b", shade="#8e2a20", alt="#f2c230", hair="#0e0b0a", skin="#6b4430", sack=True),
    "piet_f": dict(main="#e0a020", shade="#a87414", alt="#c0392b", hair="#0b0a0a", skin="#ecc9a4", sack=False),
    "piet_g": dict(main="#6a3fb0", shade="#4b2c7e", alt="#2fb3a0", hair="#2b1a10", skin="#c39a6e", sack=True),
    # the Monteurpiet (the steamboat's mechanic): navy overalls, the usual roetveeg smudges (more of them
    # float off the face side-on: SOOT, unused), a big spanner in his right hand; bang = hits
    # the engine with it, fix = fiddles with it
    "piet_monteur": dict(main="#26406e", shade="#1a2d4f", alt="#3f6aa8", hair="#2a1d14", skin="#c48a62", sack=False,
                         wrench=True,
                         clips={"bang": {"action": "1H_Melee_Attack_Chop", "yaw": 60, "step": 2},
                                "fix": {"action": "Interact", "yaw": 60, "step": 2}}),
}

SOOT = [  # a few more smudges: forehead, nose, chin (head bone, as in piet.json)
    {"bone": "head", "shape": "sphere", "at": [0.05, -0.45, 0.8], "size": [0.12, 0.05, 0.04], "color": "#4a423e"},
    {"bone": "head", "shape": "sphere", "at": [-0.02, -0.5, 0.5], "size": [0.05, 0.04, 0.04], "color": "#4a423e"},
    {"bone": "head", "shape": "sphere", "at": [0.12, -0.44, 0.22], "size": [0.09, 0.05, 0.035], "color": "#4a423e"},
]
WRENCH = [  # a spanner held in the right hand (hand.r: along its length)
    {"bone": "hand.r", "shape": "cylinder", "at": [0, 0.16, 0], "size": [0.05, 0.62], "axis": "y", "color": "#b8bcc4", "name": "wrench"},
    {"bone": "hand.r", "shape": "cube", "at": [0, 0.5, 0], "size": [0.24, 0.09, 0.07], "color": "#b8bcc4", "name": "wrench_head"},
]

def main():
    base = json.loads((R / "piet.json").read_text())
    for name, v in VARIANTS.items():
        r = copy.deepcopy(base)
        r["_doc"] = f"Written by tools/bake/piet_variants.py from piet.json - edit that, not this. {base['_doc']}"
        t = r["recolor"]["rogue_texture"]
        for k, c in t.items():
            if c == BASE_MAIN: t[k] = v["main"]
            elif c == BASE_ALT: t[k] = v["alt"]
            elif c in ("#5c2c80",): t[k] = v["shade"]
        t["0,0"], t["1,0"], t["3,0"] = v["skin"], v["hair"], v["hair"]
        for p in r["props"]:
            if p["color"] == BASE_MAIN: p["color"] = v["main"]
            elif p["color"] == BASE_ALT: p["color"] = v["alt"]
        if v["sack"]:
            r["props"].append({"bone": "chest", "shape": "sphere", "at": [0, 0.42, 0.1],
                               "size": [0.36, 0.3, 0.42], "color": "#b98d5a", "name": "sack"})
            r["props"].append({"bone": "chest", "shape": "cylinder", "at": [0, 0.4, 0.5],
                               "size": [0.1, 0.12], "axis": "z", "color": "#8a6538", "name": "sack_neck"})
        if v.get("soot"):
            r["props"] += SOOT
        if v.get("wrench"):
            r["props"] += WRENCH
        if v.get("clips"):
            r["clips"].update(v["clips"])
        (R / f"{name}.json").write_text(json.dumps(r, indent=1) + "\n")
        print("wrote", name)

if __name__ == "__main__":
    main()
