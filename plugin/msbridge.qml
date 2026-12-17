// msbridge: edit the open score from outside MuseScore through a local websocket.
// Commands arrive as JSON ({"cmds": [...]}) and are applied to the current score as one undo step.
// Install with "python3 msbridge.py install", which copies this file into MuseScore's Plugins
// folder with a fresh random token. Written for MuseScore Studio 4.7.

import QtQuick
import MuseScore 3.0

MuseScore {
    id: root
    title: "msbridge"
    description: "Lets an external program edit the open score through a local websocket (port 8765)."
    version: "0.1.0"
    requiresScore: false

    property int port: 8765
    // shared secret: the websocket listens on all interfaces, so messages without it are ignored.
    // "msbridge.py install" writes a random one here, and the client reads it from the installed file.
    property string token: "__MSBRIDGE_TOKEN__"
    property bool listening: false

    function brLog(msg) {
        console.log("msbridge: " + msg)
    }

    // ---------- helpers ----------

    function brTicksOf(s) {            // "3/8" (of a whole note) -> ticks
        if (s === undefined || s === null || s === "")
            return 0
        var p = String(s).split("/")
        var n = parseFloat(p[0]), d = p.length > 1 ? parseFloat(p[1]) : 1
        return Math.round(n / d * division * 4)
    }

    function brDurPair(s) {
        var p = String(s).split("/")
        return [parseInt(p[0]), p.length > 1 ? parseInt(p[1]) : 1]
    }

    function brMeasureAt(m) {           // 1-based
        var meas = curScore.firstMeasure
        for (var i = 1; i < m && meas; i++)
            meas = meas.nextMeasure
        if (!meas)
            throw "no measure " + m
        return meas
    }

    function brStaffIndex(s) {         // index or (part of) a part name
        if (typeof s === "number")
            return s
        var want = String(s).toLowerCase()
        for (var i = 0; i < curScore.parts.length; i++) {
            var p = curScore.parts[i]
            var names = [p.longName, p.shortName, p.partName].map(function (x) { return String(x || "").toLowerCase() })
            for (var k = 0; k < names.length; k++)
                if (names[k] && names[k].indexOf(want) === 0)
                    return Math.floor(p.startTrack / 4)
        }
        throw "no staff '" + s + "'"
    }

    function brCursorAt(c) {
        var cur = curScore.newCursor()
        cur.staffIdx = brStaffIndex(c.staff)
        cur.voice = c.voice || 0
        cur.rewindToTick(brMeasureAt(c.measure).firstSegment.tick + brTicksOf(c.beat))
        return cur
    }

    function brReduce(n, d) {
        var a = n, b = d
        while (b) { var t = b; b = a % b; a = t }
        return (n / a) + "/" + (d / a)
    }

    function brFrac(f) {
        return f ? (f.numerator + "/" + f.denominator) : null
    }

    function brTextOf(el) {
        try { return el.text } catch (e) { return undefined }
    }

    // ---------- commands ----------

    function brInfo() {
        var parts = []
        for (var i = 0; i < curScore.parts.length; i++) {
            var p = curScore.parts[i]
            parts.push({ name: p.longName, short: p.shortName,
                         staff: Math.floor(p.startTrack / 4),
                         staves: Math.floor((p.endTrack - p.startTrack) / 4) })
        }
        return { title: curScore.title, measures: curScore.nmeasures, parts: parts }
    }

    function brRead(c) {
        var staff = brStaffIndex(c.staff)
        var from = c.from || 1, to = c.to || from
        var out = []
        for (var v = 0; v < 4; v++) {
            var cur = curScore.newCursor()
            cur.staffIdx = staff
            cur.voice = v
            var start = brMeasureAt(from).firstSegment.tick
            var endMeas = brMeasureAt(to).nextMeasure
            var end = endMeas ? endMeas.firstSegment.tick : curScore.lastSegment.tick + 1
            cur.rewindToTick(start)
            while (cur.segment && cur.tick < end) {
                var el = cur.element
                if (el) {
                    var m = 1, meas = curScore.firstMeasure
                    while (meas.nextMeasure && meas.nextMeasure.firstSegment.tick <= cur.tick) { meas = meas.nextMeasure; m++ }
                    var item = { measure: m, beat: brReduce(cur.tick - meas.firstSegment.tick, division * 4),
                                 voice: v, dur: brFrac(el.duration) }
                    if (el.type === Element.CHORD) {
                        item.notes = []
                        for (var k = 0; k < el.notes.length; k++)
                            item.notes.push({ pitch: el.notes[k].pitch, tpc: el.notes[k].tpc })
                        var arts = []
                        try {
                            for (var q = 0; q < el.articulations.length; q++)
                                arts.push(String(el.articulations[q].symbol))
                        } catch (e2) {}
                        if (arts.length) item.artic = arts
                    } else
                        item.rest = true
                    var ann = cur.segment.annotations
                    if (ann && ann.length) {
                        item.marks = []
                        for (var a = 0; a < ann.length; a++)
                            if (ann[a].track === cur.track || ann[a].staffIdx === staff)
                            {
                                var mk = { type: ann[a].name, text: brTextOf(ann[a]) }
                                if (ann[a].type === Element.HARMONY) { try { mk.play = ann[a].play } catch (e3) {} }
                                item.marks.push(mk)
                            }
                    }
                    out.push(item)
                }
                cur.next()
            }
        }
        return out
    }

    function brAdd(c) {
        // events: {p:[60,63,67], d:"1/4"}  {r:true, d:"1/8"}
        //         {t:[3,2], d:"1/4", events:[{p:[43], d:"1/8"}, ...]}   tuplet: 3 in the time of 2, filling a quarter
        var cur = brCursorAt(c)
        var tick = brMeasureAt(c.measure).firstSegment.tick + brTicksOf(c.beat)
        var added = 0
        for (var i = 0; i < c.events.length; i++) {
            var e = c.events[i]
            cur.rewindToTick(tick)       // every event placed by its exact time
            if (e.t) {
                var td = brDurPair(e.d)
                cur.addTuplet(fraction(e.t[0], e.t[1]), fraction(td[0], td[1]))
                for (var j = 0; j < e.events.length; j++) {   // inside the tuplet the cursor moves on by itself
                    var f = e.events[j], fd = brDurPair(f.d)
                    cur.setDuration(fd[0], fd[1])
                    if (f.r) cur.addRest()
                    else cur.addNote([].concat(f.p)[0], false)
                    added++
                }
            } else {
                var d = brDurPair(e.d)
                cur.setDuration(d[0], d[1])
                if (e.r)
                    cur.addRest()
                else {
                    var ps = [].concat(e.p)
                    cur.addNote(ps[0], false)
                    for (var k = 1; k < ps.length; k++) {
                        cur.rewindToTick(tick)
                        cur.addNote(ps[k], true)
                    }
                }
                added++
            }
            tick += brTicksOf(e.d)
        }
        return { added: added }
    }

    function brAnnotate(c, el) {
        var cur = brCursorAt(c)
        cur.add(el)
        return { ok: true }
    }

    // MuseScore's DynamicType order (engraving/types/types.h)
    property var dynTypes: ["other", "pppppp", "ppppp", "pppp", "ppp", "pp", "p", "mp", "mf", "f", "ff", "fff",
                            "ffff", "fffff", "ffffff", "fp", "pf", "sf", "sfz", "sff", "sffz", "sfff", "sfffz",
                            "sfp", "sfpp", "rfz", "rf", "fz", "m", "r", "s", "z", "n"]

    function brDynamic(c) {
        // the type goes in dynamicType, as a DynamicType number; plain text alone makes a silent "other-dynamics"
        var idx = root.dynTypes.indexOf(c.text)
        if (idx < 1)
            throw "unknown dynamic '" + c.text + "'"
        var el = newElement(Element.DYNAMIC)
        try { el.dynamicType = idx } catch (e) {}
        var cur = brCursorAt(c)
        cur.add(el)
        var r = { ok: true }
        try { el.dynamicType = idx } catch (e) { r.warn = "dynamicType: " + e }
        try { r.dynamicType = Number(el.dynamicType) } catch (e) {}
        if (r.dynamicType !== idx) {
            el.text = c.text        // fallback: shows, but does not play (mscz.py dynamics fixes it)
            r.silent = true
        }
        return r
    }

    function brNoteAt(staff, voice, pos) {
        var cur = brCursorAt({ staff: staff, voice: voice, measure: pos.measure, beat: pos.beat })
        var el = cur.element
        if (!el || el.type !== Element.CHORD)
            throw "no chord at measure " + pos.measure + " beat " + pos.beat
        return el.notes[0]
    }

    function brSlur(c) {             // {"op":"slur", "staff":..., "from":{"measure":1,"beat":"3/4"}, "to":{"measure":1,"beat":"11/12"}}
        var a = brNoteAt(c.staff, c.voice || 0, c.from), b = brNoteAt(c.staff, c.voice || 0, c.to)
        curScore.selection.clear()
        curScore.selection.select(a, false)
        curScore.selection.select(b, true)
        cmd("add-slur")
        cmd("escape")               // leave slur editing mode
        curScore.selection.clear()
        return { ok: true }
    }

    function brSelect(sel) {         // {"from":5, "to":8, "staff":"Bassoon"} or {"from":5, "to":8, "staves":[0, 3]} (bars inclusive)
        var a = brMeasureAt(sel.from)
        var endMeas = brMeasureAt(sel.to || sel.from).nextMeasure
        var t0 = a.firstSegment.tick
        var t1 = endMeas ? endMeas.firstSegment.tick : curScore.lastSegment.tick + 1
        var s0, s1
        if (sel.staves) { s0 = brStaffIndex(sel.staves[0]); s1 = brStaffIndex(sel.staves[1]) }
        else if (sel.staff !== undefined) { s0 = s1 = brStaffIndex(sel.staff) }
        else { s0 = 0; s1 = curScore.nstaves - 1 }
        curScore.selection.clear()
        return curScore.selection.selectRange(t0, t1, s0, s1 + 1)
    }

    function brAction(c) {           // {"op":"action", "name":"copy", "select":{...}}: any MuseScore command on a range
        if (c.select)
            brSelect(c.select)
        cmd(c.name)
        return { ok: true }
    }

    function brScript(c) {           // {"op":"script", "code":"...; return x"}: plugin code, run here (curScore, newElement, ...)
        var out = eval("(function () {\n" + c.code + "\n})()")
        return { ok: true, result: out === undefined ? null : JSON.parse(JSON.stringify(out)) }
    }

    function brTempo(c) {            // {"op":"tempo", "measure":1, "bpm":120, "text":"Allegro"}: quarter = bpm
        var el = newElement(Element.TEMPO_TEXT)
        var cur = brCursorAt({ staff: 0, measure: c.measure, beat: c.beat || "0" })
        cur.add(el)
        el.text = (c.text ? c.text + " " : "") + "\u2669 = " + c.bpm
        var r = { ok: true }
        try { el.tempo = c.bpm / 60 } catch (e) { r.warn = "tempo not settable: " + e }
        try { el.followText = true } catch (e) {}
        try { r.tempo = String(el.tempo) } catch (e) {}
        return r
    }

    function brRepeat(c) {           // {"op":"repeat", "from":1, "to":32, "count":2}: start repeat on "from", end repeat on "to"
        var a = brMeasureAt(c.from), b = brMeasureAt(c.to)
        var r = { ok: true }
        try { a.repeatStart = true } catch (e) { r.warn = "repeatStart: " + e }
        try { b.repeatEnd = true } catch (e) { r.warn = (r.warn ? r.warn + "; " : "") + "repeatEnd: " + e }
        if (c.count)
            try { b.repeatCount = c.count } catch (e) { r.warn = (r.warn ? r.warn + "; " : "") + "repeatCount: " + e }
        r.now = brBarInfo(a, c.from).concat(brBarInfo(b, c.to))
        return r
    }

    function brBarInfo(m, n) {
        var i = { measure: n }
        try { i.repeatStart = m.repeatStart } catch (e) {}
        try { i.repeatEnd = m.repeatEnd } catch (e) {}
        try { i.repeatCount = m.repeatCount } catch (e) {}
        return [i]
    }

    function brBars(c) {             // {"op":"bars", "from":1, "to":32}: repeat flags per bar, and the bar count
        var out = []
        var to = Math.min(c.to || curScore.nmeasures, curScore.nmeasures)
        for (var n = c.from || 1; n <= to; n++)
            out = out.concat(brBarInfo(brMeasureAt(n), n))
        return { measures: curScore.nmeasures, bars: out.filter(function (i) { return i.repeatStart || i.repeatEnd }) }
    }

    function brAddBars(c) {          // {"op":"add_bars", "count":8}: append empty bars at the end
        var before = curScore.nmeasures
        curScore.appendMeasures(c.count)
        return { ok: true, before: before, after: curScore.nmeasures }
    }

    function brStaffText(c) {
        var el = newElement(Element.STAFF_TEXT)
        el.text = c.text
        return brAnnotate(c, el)
    }

    function brHarmony(c) {
        // add the empty chord symbol first, then give it its text (setting the text before adding crashed 4.7)
        var el = newElement(Element.HARMONY)
        var cur = brCursorAt(c)
        cur.add(el)
        el.text = c.text
        var r = { ok: true }
        if (c.play === false) {
            try { el.play = false } catch (e) { r.warn = "play flag not settable" }
        }
        return r
    }

    function brArtic(c) {              // symbol: e.g. "articAccentAbove", "articTenutoAbove", "articStaccatoAbove"
        var cur = brCursorAt(c)
        var chord = cur.element
        if (!chord || chord.type !== Element.CHORD)
            throw "no chord at measure " + c.measure + " beat " + c.beat
        var el = newElement(Element.ARTICULATION)
        el.symbol = SymId[c.symbol]
        chord.add(el)
        return { ok: true }
    }

    function brDispatch(c) {
        switch (c.op) {
        case "info": return brInfo()
        case "read": return brRead(c)
        case "add": return brAdd(c)
        case "dynamic": return brDynamic(c)
        case "text": return brStaffText(c)
        case "tempo": return brTempo(c)
        case "repeat": return brRepeat(c)
        case "bars": return brBars(c)
        case "add_bars": return brAddBars(c)
        case "slur": return brSlur(c)
        case "action": return brAction(c)
        case "script": return brScript(c)
        case "harmony": return brHarmony(c)
        case "artic": return brArtic(c)
        }
        throw "unknown op " + c.op
    }

    function brHandle(msg) {
        var req
        try { req = JSON.parse(msg) } catch (e) { return JSON.stringify({ ok: false, error: "bad JSON: " + e }) }
        if (req.token !== root.token)
            return JSON.stringify({ ok: false, error: "bad token" })
        if (!curScore)
            return JSON.stringify({ ok: false, error: "no score open" })
        var cmds = req.cmds || [req]
        var EDITS = ["add", "dynamic", "text", "harmony", "artic", "tempo", "repeat", "add_bars", "script"]
        var ACTIONS = ["slur", "action"]      // these run MuseScore actions, which make their own undo step
        var results = []
        var ok = true
        var open = false
        for (var i = 0; i < cmds.length; i++) {
            var op = cmds[i].op
            if (ACTIONS.indexOf(op) >= 0 && open) { curScore.endCmd(false); open = false }
            if (EDITS.indexOf(op) >= 0 && !open) { curScore.startCmd(); open = true }
            try {
                results.push(brDispatch(cmds[i]))
            } catch (e) {
                results.push({ error: String(e) })
                ok = false
                break
            }
        }
        if (open)
            curScore.endCmd(!ok)       // rollback the open group if a command failed
        return JSON.stringify({ ok: ok, results: results })
    }

    onRun: {
        brLog("run")
        if (root.listening)
            return
        if (root.token.length < 16 || root.token.indexOf("__") === 0) {
            brLog("ERROR no token: install the plugin with 'python3 msbridge.py install'")
            return
        }
        try {
            api.websocketserver.listen(root.port, function (id) {
                brLog("client " + id)
                api.websocketserver.onMessage(id, function (msg) {
                    api.websocketserver.send(id, root.brHandle(msg))
                })
            })
            root.listening = true
            brLog("listening on " + root.port)
        } catch (e) {
            brLog("ERROR " + e)
        }
    }
}
