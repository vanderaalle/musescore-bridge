# Changelog

## 0.1.1 (2026-12-17)

- `fix_dynamics.py`: turns silent text dynamics in a .mscz into real ones that play.

## 0.1.0 (2026-12-17)

First public version.

- Plugin `msbridge` for MuseScore Studio 4.7: websocket server on port 8765, token-checked.
- Commands: add (notes, chords, rests, tuplets), dynamic, text, harmony, artic, tempo, repeat,
  bars, add_bars, slur, action, script, read, info. A batch of edits is one undo step and is
  rolled back on error.
- Client `msbridge.py`: `install` (copies the plugin with a random token), `info`, `read`, `send`.
- `test_msbridge.py`: end-to-end test on a new empty score.
- Demo video in `demo/`.
