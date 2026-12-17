#!/usr/bin/env python3
"""Talk to the msbridge MuseScore plugin: edit the score open in MuseScore Studio 4.x from outside.

The plugin listens on ws://127.0.0.1:8765 inside MuseScore and applies JSON commands to the current
score; a batch of edits is one undo step (Ctrl+Z), and is rolled back whole if one fails.

    msbridge.py install [--plugins-dir DIR] [--new-token]
                                                 # copy the plugin into MuseScore with a random token
    msbridge.py info
    msbridge.py read Flute 5 8                   # staff (part-name prefix or index), bars 5-8
    msbridge.py send '{"cmds": [...]}'           # or: msbridge.py send file.json

Commands (positions: measure 1-based, beat = offset in whole notes, "1/4" = second beat in 4/4):
    {"op":"add", "staff":"Flute", "measure":5, "beat":"0", "events":[{"p":[60,63,67],"d":"1/2"}, {"r":true,"d":"1/4"}]}
    tuplet inside "add" events: {"t":[3,2], "d":"1/4", "events":[{"p":[43],"d":"1/8"}, ...]}
    {"op":"dynamic", "staff":..., "measure":..., "beat":..., "text":"mf"}
    {"op":"text", ... "text":"pizz."}        {"op":"harmony", ... "text":"Cm7", "play":false}
    {"op":"artic", ... "symbol":"articAccentAbove"}
    {"op":"tempo", "measure":1, "bpm":120}      (quarter = bpm, optional "text")
    {"op":"repeat", "from":1, "to":8, "count":2}   {"op":"bars"} (repeat flags, bar count)
    {"op":"add_bars", "count":8}                (empty bars at the end)
    {"op":"slur", "staff":..., "from":{"measure":1,"beat":"3/4"}, "to":{"measure":2,"beat":"0"}}
    (a batch with slurs is several undo steps: slurs use MuseScore's own add-slur action)
    {"op":"action", "name":"copy", "select":{"from":1, "to":8, "staves":[0, 1]}}
                                                any MuseScore command on a range (copy, paste, insert-measure, ...)
    {"op":"script", "code":"var t = newElement(Element.TIMESIG); ...; return x"}
                                                plugin code run inside MuseScore (one undo step)
    {"op":"read", "staff":..., "from":5, "to":8}    {"op":"info"}    (undo: Ctrl+Z in MuseScore)

Environment: MSBRIDGE_PLUGINS (MuseScore's Plugins folder), MSBRIDGE_URL (default ws://127.0.0.1:8765).
"""
import asyncio
import json
import os
import re
import secrets
import sys
from pathlib import Path

URL = os.environ.get("MSBRIDGE_URL", "ws://127.0.0.1:8765")
TEMPLATE = Path(__file__).resolve().parent / "plugin" / "msbridge.qml"
PLACEHOLDER = "__MSBRIDGE_TOKEN__"
TOKEN_RE = re.compile(r'property string token: "([0-9a-f]{32,})"')


def plugins_dir():
    """MuseScore 4's default Plugins folder (Preferences > Folders), unless MSBRIDGE_PLUGINS says otherwise."""
    env = os.environ.get("MSBRIDGE_PLUGINS")
    return Path(env).expanduser() if env else Path.home() / "Documents" / "MuseScore4" / "Plugins"


def installed_plugin(base=None):
    return (base or plugins_dir()) / "msbridge" / "msbridge.qml"


def token():
    """the shared secret, read from the installed plugin."""
    path = installed_plugin()
    m = TOKEN_RE.search(path.read_text()) if path.exists() else None
    if not m:
        sys.exit(f"no token in {path}: run 'msbridge.py install' first (or set MSBRIDGE_PLUGINS)")
    return m[1]


def install(args):
    """copy the plugin into MuseScore's Plugins folder, with a random token (kept on reinstall)."""
    base = plugins_dir()
    if "--plugins-dir" in args:
        base = Path(args[args.index("--plugins-dir") + 1]).expanduser()
    dest = installed_plugin(base)
    old = TOKEN_RE.search(dest.read_text()) if dest.exists() else None
    tok = old[1] if old and "--new-token" not in args else secrets.token_hex(16)
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(TEMPLATE.read_text().replace(PLACEHOLDER, tok))
    dest.chmod(0o600)
    print(f"installed {dest} ({'kept the existing' if old and tok == old[1] else 'new'} token)")
    print("Restart MuseScore, enable 'msbridge' in Home > Plugins, then start it from the Plugins menu.")


async def _send(payload, timeout=30):
    import websockets

    async with websockets.connect(URL, max_size=None) as ws:
        await ws.send(json.dumps({**payload, "token": token()}))
        return json.loads(await asyncio.wait_for(ws.recv(), timeout))


def send(payload):
    """send one command or {"cmds": [...]}; returns the plugin's reply."""
    return asyncio.run(_send(payload))


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return
    op, rest = argv[0], argv[1:]
    if op == "install":
        install(rest)
        return
    if op == "info":
        reply = send({"op": "info"})
    elif op == "read":
        staff = int(rest[0]) if rest[0].isdigit() else rest[0]
        a = int(rest[1]) if len(rest) > 1 else 1
        b = int(rest[2]) if len(rest) > 2 else a
        reply = send({"op": "read", "staff": staff, "from": a, "to": b})
    elif op == "send":
        arg = rest[0]
        reply = send(json.loads(Path(arg).read_text() if Path(arg).exists() else arg))
    else:
        sys.exit(f"unknown: {op}")
    print(json.dumps(reply, indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main(sys.argv[1:])
