"""registry_id: what cheap wedge readers type -> the phone's 10-digit id (lower 32 bits of EM4100)."""
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from kioskplayer import App as P   # noqa: E402

CASES = {
    "0008215582": "0008215582",      # 10 decimal digits (the usual 125 kHz wedge reader)
    "8215582": "0008215582",         # unpadded
    "12523582": "0008215582",        # Wiegand-26 facility 125 + card 23582 (bench log band 1)
    "125,23582": "0008215582",
    "126:35130": "0008292666",       # band 2: 88007e893a
    "007D5C1E": "0008215582",        # hex, 32 bits
    "88007d5c1e": "0008215582",      # hex, whole EM4100 id
    "88007E893A": "0008292666",
    "0000000077": "0000000077",
    "hello": "", "": "", "99999999999": "",  "300,1": "",
}
bad = 0
for raw, want in CASES.items():
    got = P.registry_id(raw)
    ok = got == want
    bad += not ok
    print(("ok  " if ok else "FAIL"), repr(raw), "->", repr(got), "" if ok else f"(want {want!r})")
print("all ok" if not bad else f"{bad} failed")
sys.exit(1 if bad else 0)
