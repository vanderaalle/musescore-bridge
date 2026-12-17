# musescore-bridge

Edit the score that is **open in MuseScore Studio 4** from outside, while you watch it change.

A small QML plugin (`msbridge`) runs a websocket server inside MuseScore; a one-file Python client
(`msbridge.py`) sends it JSON commands: notes, chords, rests, tuplets, slurs, real (playing) dynamics,
articulations, chord symbols, tempo, repeats, extra bars, any MuseScore action, or arbitrary plugin
code. Every batch of edits is one undo step (Ctrl+Z in MuseScore), and a batch that fails is rolled
back whole. It was written so that an AI assistant (or any script) can make edits in a score you
are looking at, but nothing in it depends on a particular assistant.

Demo video (3 min, an assistant writing chords, a tremolo, dynamics and a crescendo into an open
score on request):



https://github.com/user-attachments/assets/9d5d55d4-ad15-4cda-8c83-389810925fca



Tested with MuseScore Studio 4.7.8 (Linux AppImage) and Python 3.12, `websockets` 10+.
The plugin, client and tests were written largely with an AI coding assistant and checked by hand
against a running MuseScore; treat it as a working tool, not a polished product.

## How it differs from mcp-score and mcp-musescore

Two projects use the same design (a QML websocket plugin on port 8765) and came first; credit to them:

- [tskovlund/mcp-score](https://github.com/tskovlund/mcp-score): an MCP server for MuseScore, Dorico and
  Sibelius, with score generation through music21. Use it if you want an MCP server or other notation
  programs.
- [ghchen99/mcp-musescore](https://github.com/ghchen99/mcp-musescore): an MCP server for MuseScore.

musescore-bridge is smaller and is not an MCP server: just a plugin and a command-line client you
can call from any tool or script. What it adds:

- chords, rests and tuplets in one `add` command, placed by bar and beat;
- dynamics that actually play (set through `dynamicType`, not as text);
- slurs, articulations, chord symbols (with playback off if wanted), tempo, repeat barlines;
- batches as one undo step, rolled back on error;
- `action` (any MuseScore command on a selection) and `script` (plugin code run inside MuseScore);
- a token, because the websocket listens on all network interfaces (see Security).

## Install

```bash
pip install websockets
git clone https://github.com/vanderaalle/musescore-bridge
cd musescore-bridge
python3 msbridge.py install
```

`install` copies `plugin/msbridge.qml` into MuseScore's Plugins folder
(`~/Documents/MuseScore4/Plugins/msbridge/`, the default on Linux, macOS and Windows) and writes a
fresh random token into the copy. The client reads the token from there. Use
`--plugins-dir DIR` (or the `MSBRIDGE_PLUGINS` variable, also read by the client) if you moved the
Plugins folder in MuseScore's Preferences, and `--new-token` to replace the token. Reinstalling
keeps the existing token.

Then restart MuseScore and enable **msbridge** in Home → Plugins.

## Start it (every time MuseScore starts)

Open a score, then choose **Plugins → msbridge**. Nothing visible happens; the plugin is now
listening on port 8765 (MuseScore's log says `msbridge: listening on 8765`).

This is needed after each MuseScore launch. Starting the plugin automatically (with an
`onpost_project_opened` exec point) fails an assert in MuseScore 4.7, so the plugin stays manual.

Check it:

```bash
python3 msbridge.py info
```

## Commands

From the shell:

```bash
python3 msbridge.py info
python3 msbridge.py read Flute 5 8
python3 msbridge.py send '{"cmds": [{"op": "add", "staff": "Flute", "measure": 1, "beat": "0", "events": [{"p": [72], "d": "1/4"}]}]}'
python3 msbridge.py send batch.json
```

From Python: `from msbridge import send; send({"cmds": [...]})` returns the plugin's reply,
`{"ok": true, "results": [...]}`, one result per command.

Positions: `measure` counts from 1; `beat` is the offset from the start of the bar in whole notes,
as a fraction (`"0"`, `"1/4"` = second beat in 4/4, `"3/8"`). `staff` is a staff index (from 0) or
the start of a part name (`"Fl"`). `voice` is 0-3 (default 0). Durations `d` are fractions of a whole
note (`"1/4"`, `"3/8"` for a dotted quarter).

| op | example | what it does |
|---|---|---|
| `add` | `{"op":"add", "staff":"Flute", "measure":5, "beat":"0", "events":[{"p":[60,63,67],"d":"1/2"}, {"r":true,"d":"1/4"}]}` | notes and chords (`p`: MIDI pitches), rests (`r`) |
| `add` with a tuplet | event `{"t":[3,2], "d":"1/4", "events":[{"p":[72],"d":"1/8"}, {"p":[74],"d":"1/8"}, {"p":[76],"d":"1/8"}]}` | 3 in the time of 2, filling a quarter |
| `dynamic` | `{"op":"dynamic", "staff":0, "measure":1, "beat":"0", "text":"mf"}` | a dynamic that plays (pp … fff, fp, sfz, …) |
| `text` | `{"op":"text", "staff":0, "measure":1, "beat":"0", "text":"pizz."}` | staff text |
| `harmony` | `{"op":"harmony", "staff":0, "measure":1, "beat":"0", "text":"Cm7", "play":false}` | chord symbol, optionally silent |
| `artic` | `{"op":"artic", "staff":0, "measure":1, "beat":"3/4", "symbol":"articAccentAbove"}` | articulation on the chord there (SMuFL name) |
| `tempo` | `{"op":"tempo", "measure":1, "bpm":120, "text":"Allegro"}` | tempo mark, quarter = bpm |
| `repeat` | `{"op":"repeat", "from":1, "to":8, "count":2}` | start and end repeat barlines |
| `bars` | `{"op":"bars", "from":1, "to":32}` | bar count, and bars with repeat flags |
| `add_bars` | `{"op":"add_bars", "count":8}` | append empty bars at the end |
| `slur` | `{"op":"slur", "staff":0, "from":{"measure":1,"beat":"0"}, "to":{"measure":1,"beat":"3/4"}}` | slur between two chords |
| `action` | `{"op":"action", "name":"copy", "select":{"from":1, "to":8, "staves":[0, 1]}}` | any MuseScore command, optionally on a range (bars inclusive; `staff` or `staves`) |
| `script` | `{"op":"script", "code":"return curScore.nstaves"}` | plugin code run inside MuseScore; the returned value comes back |
| `read` | `{"op":"read", "staff":0, "from":5, "to":8}` | notes, rests, durations, articulations and marks in those bars |
| `info` | `{"op":"info"}` | title, bar count, parts and their staff indices |

A hairpin has no command of its own yet: select the start note with `script`, then run the action,
for example

```json
{"cmds": [
  {"op": "script", "code": "var c = curScore.newCursor(); c.staffIdx = 0; c.rewindToTick(0); curScore.selection.clear(); curScore.selection.select(c.element.notes[0]); return true"},
  {"op": "action", "name": "add-hairpin"},
  {"op": "action", "name": "escape"}
]}
```

## Fixing silent dynamics

`fix_dynamics.py` repairs dynamics that show but do not play: ones saved as plain text
(`other-dynamics` with text "mf"), as older plugins, some imports, or msbridge's own fallback
write them. It turns every such dynamic with a known marking into the real one, with MuseScore's
default velocity, in the score and its parts. Close the score first; the old file is kept as `.bak`.

```bash
python3 fix_dynamics.py score.mscz
```

## Known limits

- Start the plugin by hand after every MuseScore launch (see above).
- MuseScore caches plugins: after changing or reinstalling the qml, restart MuseScore.
- `slur` and `action` run MuseScore's own actions, which make their own undo steps, so a batch that
  contains them is several Ctrl+Z, and they are not rolled back with the rest on error.
- `read` does not report slurs, hairpins or other spanners.
- A dynamic whose type MuseScore does not accept falls back to text, which shows but does not play;
  the reply then says `"silent": true` (fix it later with `fix_dynamics.py`).
- Positions are bar + beat only; pickup bars and mid-score time-signature changes are not handled
  specially.
- Plugin errors go to MuseScore's log (on Linux `~/.local/share/MuseScore/MuseScore4/logs/`).
- Only tested on Linux with MuseScore 4.7.8.

## Security

MuseScore's plugin websocket server (`api.websocketserver.listen`) takes no host argument, so it
**listens on all network interfaces**, not only on localhost: anyone who can reach your machine on
port 8765 can send it commands, and `script` runs arbitrary plugin code in MuseScore. The only
protection is the token: every message without the right token is refused. The token is generated
at install time, lives only in your installed copy of the plugin (file mode 600), and is not in this
repository; the plugin in the repository refuses to start without one. Stop the plugin (quit
MuseScore) when you are not using it on an untrusted network, or block port 8765 in your firewall.

## Test

```bash
python3 test_msbridge.py
```

on a new, empty score (File → New, one treble-clef instrument, 4/4), with the plugin started. It
writes into bars 1-2 of the first staff and reads everything back; close the score without saving
afterwards.

## License

MIT, see [LICENSE](LICENSE).
