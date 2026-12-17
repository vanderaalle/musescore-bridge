#!/usr/bin/env python3
"""Make silent text dynamics in a MuseScore 4 file (.mscz) real ones that play.

A dynamic written as plain text (by an older plugin, an import, or msbridge's fallback) is saved as
<subtype>other-dynamics</subtype> with text "mf": it shows, but playback ignores it. This turns every
such dynamic whose text is a known marking (pp, mf, sfz, ...) into the real one, with MuseScore's
default velocity, exactly as if it came from the palette. Parts (excerpts) are fixed too.

    fix_dynamics.py FILE.mscz...          close the score in MuseScore first

FILE is changed in place; the previous version is kept as FILE.mscz.bak. Python standard library only.
"""
import re
import shutil
import sys
import zipfile
import xml.etree.ElementTree as ET
from collections import Counter
from pathlib import Path

# MuseScore's default velocity per dynamic
VELOCITY = {"pppppp": 1, "ppppp": 5, "pppp": 10, "ppp": 16, "pp": 33, "p": 49, "mp": 64, "mf": 80,
            "f": 96, "ff": 112, "fff": 126, "ffff": 127, "fffff": 127, "ffffff": 127,
            "fp": 96, "pf": 49, "sf": 112, "sfz": 112, "sff": 126, "sffz": 126, "sfff": 127,
            "sfffz": 127, "sfp": 112, "sfpp": 112, "rfz": 112, "rf": 112, "fz": 112}


def fix_tree(root):
    """other-dynamics with a known plain text -> that dynamic; returns a Counter of what changed."""
    done = Counter()
    for d in root.iter("Dynamic"):
        sub = d.find("subtype")
        txt = re.sub(r"<[^>]+>", "", d.findtext("text") or "").strip()
        if sub is None or sub.text != "other-dynamics" or txt not in VELOCITY:
            continue
        sub.text = txt
        text_el = d.find("text")
        if text_el is not None:
            d.remove(text_el)           # a real dynamic draws its own symbol
        if d.find("velocity") is None:
            v = ET.Element("velocity")
            v.text = str(VELOCITY[txt])
            v.tail = sub.tail
            d.insert(list(d).index(sub) + 1, v)
        done[txt] += 1
    return done


def fix_file(path):
    path = Path(path)
    with zipfile.ZipFile(path) as z:
        entries = {i.filename: z.read(i.filename) for i in z.infolist()}
    total = Counter()
    for name, data in entries.items():
        if not name.endswith(".mscx"):
            continue
        root = ET.fromstring(data)
        done = fix_tree(root)
        if done:
            entries[name] = ET.tostring(root, encoding="UTF-8", xml_declaration=True)
            if "/" not in name:         # count the main score, not the parts again
                total += done
    if not total:
        return total
    entries.pop("Thumbnails/thumbnail.png", None)   # MuseScore makes a new one on the next save
    shutil.copy2(path, path.with_name(path.name + ".bak"))
    tmp = path.with_name(path.name + ".tmp")
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in entries.items():
            z.writestr(name, data)
    tmp.replace(path)
    return total


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return
    for f in argv:
        done = fix_file(f)
        print(f"{f}: " + (", ".join(f"{k} x{n}" for k, n in sorted(done.items())) or "nothing to fix"))


if __name__ == "__main__":
    main(sys.argv[1:])
