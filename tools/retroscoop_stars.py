#!/usr/bin/env python3
"""Star data for games/retroscoop.lua, from the HYG database (astronexus/HYG-Database, CC BY-SA 4.0):
Hipparcos, Yale Bright Star and Gliese catalogues, with the IAU proper names.

    curl -LO https://raw.githubusercontent.com/astronexus/HYG-Database/main/hyg/CURRENT/hygdata_v41.csv
    python3 tools/retroscoop_stars.py hygdata_v41.csv   -> games/retroscoop_stars.lua

NAMED   stars with an IAU name, a known distance, visible to the eye (mag <= 6.5) and rising above the
        horizon in Holland (dec > -38): { name, ra, dec, light years, mag, colour index, constellation }.
        These are the stars a player can pick: a star N light years away sees the Earth of N years ago.
        Distances are Hipparcos parallaxes: good to a few percent nearby, rough beyond ~1000 light years.
FIELD   the other stars brighter than mag 5: { ra, dec, mag, colour index }, the sky behind them.
LINES   stick figures of a few constellations, as pairs of NAMED names.
CON     the constellations in Dutch.
Angles stored as degrees x 100, mag and colour index x 100.
"""
import csv
import sys
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "games/retroscoop_stars.lua"
PC_LY = 3.26156

CON = {
    "And": "Andromeda", "Ant": "Luchtpomp", "Aps": "Paradijsvogel", "Aql": "Arend", "Aqr": "Waterman", "Ara": "Altaar",
    "Ari": "Ram", "Aur": "Voerman", "Boo": "Ossenhoeder", "CMa": "Grote Hond", "CMi": "Kleine Hond", "CVn": "Jachthonden",
    "Cae": "Graveerstift", "Cam": "Giraffe", "Cap": "Steenbok", "Car": "Kiel", "Cas": "Cassiopeia", "Cen": "Centaur",
    "Cep": "Cepheus", "Cet": "Walvis", "Cha": "Kameleon", "Cir": "Passer", "Cnc": "Kreeft", "Col": "Duif",
    "Com": "Hoofdhaar", "CrA": "Zuiderkroon", "CrB": "Noorderkroon", "Crt": "Beker", "Cru": "Zuiderkruis", "Crv": "Raaf",
    "Cyg": "Zwaan", "Del": "Dolfijn", "Dor": "Goudvis", "Dra": "Draak", "Equ": "Veulen", "Eri": "Eridanus",
    "For": "Oven", "Gem": "Tweelingen", "Gru": "Kraanvogel", "Her": "Hercules", "Hor": "Slingeruurwerk",
    "Hya": "Waterslang", "Hyi": "Kleine Waterslang", "Ind": "Indiaan", "LMi": "Kleine Leeuw", "Lac": "Hagedis",
    "Leo": "Leeuw", "Lep": "Haas", "Lib": "Weegschaal", "Lup": "Wolf", "Lyn": "Lynx", "Lyr": "Lier", "Men": "Tafelberg",
    "Mic": "Microscoop", "Mon": "Eenhoorn", "Mus": "Vlieg", "Nor": "Winkelhaak", "Oct": "Octant", "Oph": "Slangendrager",
    "Ori": "Orion", "Pav": "Pauw", "Peg": "Pegasus", "Per": "Perseus", "Phe": "Feniks", "Pic": "Schilder",
    "PsA": "Zuidervis", "Psc": "Vissen", "Pup": "Achtersteven", "Pyx": "Kompas", "Ret": "Net", "Scl": "Beeldhouwer",
    "Sco": "Schorpioen", "Sct": "Schild", "Ser": "Slang", "Sex": "Sextant", "Sge": "Pijl", "Sgr": "Boogschutter",
    "Tau": "Stier", "Tel": "Telescoop", "TrA": "Zuiderdriehoek", "Tri": "Driehoek", "Tuc": "Toekan",
    "UMa": "Grote Beer", "UMi": "Kleine Beer", "Vel": "Zeilen", "Vir": "Maagd", "Vol": "Vliegende Vis", "Vul": "Vosje",
}

# stick figures, by IAU name (only names that are in NAMED)
FIGURES = {
    "Orion": [("Betelgeuse", "Meissa"), ("Meissa", "Bellatrix"), ("Betelgeuse", "Alnitak"), ("Bellatrix", "Mintaka"),
              ("Alnitak", "Alnilam"), ("Alnilam", "Mintaka"), ("Alnitak", "Saiph"), ("Mintaka", "Rigel")],
    "Grote Beer": [("Dubhe", "Merak"), ("Merak", "Phecda"), ("Phecda", "Megrez"), ("Megrez", "Dubhe"),
                   ("Megrez", "Alioth"), ("Alioth", "Mizar"), ("Mizar", "Alkaid")],
    "Kleine Beer": [("Polaris", "Yildun"), ("Kochab", "Pherkad")],
    "Cassiopeia": [("Caph", "Schedar"), ("Schedar", "Cih"), ("Cih", "Ruchbah"), ("Ruchbah", "Segin")],
    "Zwaan": [("Deneb", "Sadr"), ("Sadr", "Albireo"), ("Aljanah", "Sadr"), ("Sadr", "Fawaris")],
    "Lier": [("Vega", "Sheliak"), ("Sheliak", "Sulafat"), ("Sulafat", "Vega")],
    "Stier": [("Elnath", "Ain"), ("Ain", "Secunda Hyadum"), ("Secunda Hyadum", "Prima Hyadum"),
              ("Prima Hyadum", "Aldebaran"), ("Aldebaran", "Tianguan")],
    "Leeuw": [("Regulus", "Algieba"), ("Algieba", "Adhafera"), ("Adhafera", "Rasalas"), ("Algieba", "Zosma"),
              ("Zosma", "Denebola"), ("Denebola", "Chertan"), ("Chertan", "Regulus")],
    "Grote Hond": [("Sirius", "Mirzam"), ("Sirius", "Wezen"), ("Wezen", "Adhara"), ("Wezen", "Aludra")],
    "Schorpioen": [("Acrab", "Dschubba"), ("Dschubba", "Fang"), ("Dschubba", "Alniyat"), ("Alniyat", "Antares"),
                   ("Antares", "Paikauhale"), ("Paikauhale", "Larawag"), ("Larawag", "Shaula"),
                   ("Shaula", "Lesath")],
    "Tweelingen": [("Castor", "Pollux"), ("Castor", "Mebsuta"), ("Pollux", "Wasat"), ("Mebsuta", "Tejat"),
                   ("Wasat", "Alhena")],
    "Pegasus": [("Markab", "Scheat"), ("Scheat", "Alpheratz"), ("Alpheratz", "Algenib"), ("Algenib", "Markab"),
                ("Markab", "Homam"), ("Homam", "Enif")],
}


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main():
    named, field = [], []
    for r in csv.DictReader(open(sys.argv[1], encoding="utf-8")):
        if r["proper"] == "Sol" or not r["mag"]:
            continue
        mag, dec = float(r["mag"]), float(r["dec"])
        ra = float(r["ra"]) * 15                          # hours -> degrees
        ci = float(r["ci"]) if r["ci"] else 0.6
        dist = float(r["dist"])
        if dec < -38:
            continue
        if r["proper"] and 0 < dist < 99999 and mag <= 6.5:
            named.append((r["proper"], ra, dec, round(dist * PC_LY), mag, ci, r["con"]))
        elif mag < 5.0:
            field.append((ra, dec, mag, ci))
    named.sort(key=lambda s: s[3])
    names = {s[0] for s in named}
    lines = []
    for fig, pairs in FIGURES.items():
        for a, b in pairs:
            if a in names and b in names:
                lines.append((a, b))
            else:
                print(f"  {fig}: {a}-{b} not in NAMED, skipped")
    lua = ["-- generated by tools/retroscoop_stars.py from the HYG database (CC BY-SA 4.0) - do not edit",
           f"-- NAMED {len(named)} stars (by distance), FIELD {len(field)}; degrees x 100, mag and colour x 100",
           "local M = {}",
           "M.NAMED = {\n" + ",\n".join(
               f"{{{lua_str(n)},{round(ra * 100)},{round(dec * 100)},{ly},{round(mag * 100)},{round(ci * 100)},{lua_str(c)}}}"
               for n, ra, dec, ly, mag, ci, c in named) + "\n}",
           "M.FIELD = {" + ",".join(f"{round(ra * 100)},{round(dec * 100)},{round(mag * 100)},{round(ci * 100)}"
                                    for ra, dec, mag, ci in field) + "}",
           "M.LINES = {" + ",".join(f"{{{lua_str(a)},{lua_str(b)}}}" for a, b in lines) + "}",
           "M.CON = {" + ",".join(f"{k}={lua_str(v)}" if k.isidentifier() else f"[{lua_str(k)}]={lua_str(v)}"
                                  for k, v in CON.items()) + "}",
           "return M", ""]
    OUT.write_text("\n".join(lua), encoding="utf-8")
    print(f"{OUT}: {len(named)} named, {len(field)} field, {len(lines)} lines, {OUT.stat().st_size // 1024} kB")


if __name__ == "__main__":
    main()
