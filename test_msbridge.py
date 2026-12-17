#!/usr/bin/env python3
"""End-to-end test of the msbridge plugin on a new, empty score.

In MuseScore: File > New, any single instrument in treble clef (e.g. Flute), 4/4, no pickup;
then Plugins > msbridge. Then run:  python3 test_msbridge.py
Edits go into bars 1-2 of the first staff, and every result is checked by reading it back.
Each step prints PASS/FAIL. Close the score without saving afterwards (or Ctrl+Z each step).
"""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from msbridge import send  # noqa: E402

fails = 0


def check(name, cond, detail=""):
    global fails
    print(("PASS " if cond else "FAIL ") + name + ("" if cond else f"   {detail}"))
    fails += 0 if cond else 1


r = send({"op": "info"})
check("info", r.get("ok"), r)
if not r.get("ok"):
    sys.exit("no answer from the plugin: is a score open and Plugins > msbridge started?")
info = r["results"][0]
print("   parts:", [p["name"] for p in info["parts"]], " bars:", info["measures"])
if info["measures"] < 2:
    r = send({"op": "add_bars", "count": 2 - info["measures"]})
    check("add_bars", r.get("ok"), r)

r = send({"op": "read", "staff": 0, "from": 1, "to": 1})
check("read (bar 1 is empty)", r.get("ok") and all(x.get("rest") for x in r["results"][0] if x["voice"] == 0), r)

# single steps, each printed before sending: if MuseScore crashes, the last line names the culprit
POS = {"staff": 0, "measure": 1}
STEPS = [
    ("notes", {"op": "add", **POS, "beat": "0",
               "events": [{"p": [72, 75, 79], "d": "1/2"}, {"r": True, "d": "1/4"}, {"p": [79], "d": "1/4"}]}),
    ("tuplet", {"op": "add", "staff": 0, "measure": 2, "beat": "0",
                "events": [{"t": [3, 2], "d": "1/4", "events": [{"p": [72], "d": "1/8"}, {"p": [74], "d": "1/8"},
                                                               {"p": [76], "d": "1/8"}]},
                           {"r": True, "d": "3/4"}]}),
    ("dynamic", {"op": "dynamic", **POS, "beat": "0", "text": "mf"}),
    ("staff text", {"op": "text", **POS, "beat": "0", "text": "bridge test"}),
    ("accent", {"op": "artic", **POS, "beat": "3/4", "symbol": "articAccentAbove"}),
    ("chord symbol", {"op": "harmony", **POS, "beat": "0", "text": "Cm"}),
    ("chord symbol, no play", {"op": "harmony", **POS, "beat": "1/2", "text": "Gm", "play": False}),
]
for name, cmd in STEPS:
    print(f"... sending {name}", flush=True)
    r = send(cmd)
    check(name, r.get("ok"), json.dumps(r))
    if name == "dynamic" and r.get("ok"):
        check("dynamic plays (dynamicType 8 = mf)", r["results"][0].get("dynamicType") == 8, json.dumps(r))

r = send({"op": "read", "staff": 0, "from": 1, "to": 1})
v0 = [x for x in r["results"][0] if x["voice"] == 0] if r.get("ok") else []
chord = [n["pitch"] for n in v0[0]["notes"]] if v0 and "notes" in v0[0] else []
check("read back: C-Eb-G half note", sorted(chord) == [72, 75, 79] and v0[0]["dur"] == "1/2", v0)
check("read back: rest then G", len(v0) >= 3 and v0[1].get("rest") and v0[2].get("notes", [{}])[0].get("pitch") == 79, v0)
print("   marks:", v0[0].get("marks") if v0 else None)

marks = {m["type"]: m for m in v0[0].get("marks", [])} if v0 else {}
check("read back: mf, text, Cm", {"Dynamic", "StaffText", "Harmony"} <= set(marks), v0)
check("read back: accent on the G", len(v0) >= 3 and v0[2].get("artic"), v0[2:3])
gm = [m for m in (v0[1].get("marks") or []) if m["type"] == "Harmony"] if len(v0) > 1 else []
check("read back: Gm does not play", gm and gm[0].get("play") is False, gm)

r = send({"op": "read", "staff": 0, "from": 2, "to": 2})
t = [x for x in r["results"][0] if x["voice"] == 0 and "notes" in x] if r.get("ok") else []
check("read back: triplet C-D-E", [x["notes"][0]["pitch"] for x in t] == [72, 74, 76], t)

r = send({"op": "slur", "staff": 0, "from": {"measure": 1, "beat": "0"}, "to": {"measure": 1, "beat": "3/4"}})
check("slur", r.get("ok"), r)

r = send({"op": "add", "staff": "Nonexistent", "measure": 1, "beat": "0", "events": [{"p": [60], "d": "1/4"}]})
check("bad staff gives an error, nothing applied", not r.get("ok"), r)
print("\n%d failed" % fails)
