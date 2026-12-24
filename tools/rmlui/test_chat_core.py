#!/usr/bin/env python3
"""Standalone tests for api_rmlui_chat_core.lua (message classification + formatting).

Run from the repository root: python3 tools/rmlui/test_chat_core.py
"""
import sys

from lupa import LuaRuntime

CORE_PATH = "LuaUI/Widgets/api_rmlui_chat_core.lua"

failures = []


def check(name, cond, detail=""):
    if cond:
        print(f"  PASS {name}")
    else:
        print(f"FAIL {name} {detail}")
        failures.append(name)


def run_tests():
    lua = LuaRuntime(unpack_returned_tuples=True)
    factory = lua.execute(f"return dofile('{CORE_PATH}')")
    assert factory is not None, "core did not return a factory"

    core = factory(lua.eval("{}"))
    check("factory exposes rules", core.rules is not None)

    # ------------------------------------------------------------------
    # Output format resolution for every rule type
    # ------------------------------------------------------------------
    expected_formats = {
        'player_to_allies': '#p<$playername> #a$argument',  # default output #2
        'player_to_player_received': '#p*$playername* $argument',
        'player_to_player_sent': '#p -> *$playername* $argument',
        'player_to_specs': '#p<$playername> #s$argument',
        'player_to_everyone': '#p<$playername> #e$argument',
        'spec_to_specs': '#s[$playername] $argument',
        'spec_to_allies': '#s[$playername] $argument',
        'spec_to_everyone': '#s[$playername] #e$argument',
        'replay_spec_to_specs': '#s[$playername (replay)] $argument',
        'replay_spec_to_allies': '#s[$playername (replay)] $argument',
        'replay_spec_to_everyone': '#s[$playername (replay)] #e$argument',
        'label': "#p *** $playername added label '$argument'",
        'point': '#p *** $playername added point',
        'autohost': '#o> $argument',
        'other': '#o$text',
        'game_message': '#o$text',
        'game_priority_message': '#o$text',
        'userinfo': '#o$text',
    }
    for msgtype, expected in expected_formats.items():
        got = core.getOutputFormat(msgtype)
        check(f"format {msgtype}", got == expected, f"got {got!r}")

    check("unknown type returns nil", core.getOutputFormat('made_up_type') is None)

    # Explicit selection overrides the default-flagged entry.
    sel1core = factory(lua.eval("{outputFormats = {player_to_allies = 1}}"))
    check("allies output 1 selectable",
          sel1core.getOutputFormat('player_to_allies') == '#p<#e$playername#p> #a$argument')
    sel3core = factory(lua.eval("{outputFormats = {player_to_allies = 3}}"))
    check("allies output 3 selectable",
          sel3core.getOutputFormat('player_to_allies') == '#p<$playername> $argument')

    # Custom rules: multi-output selection and unflagged default (first).
    custom = lua.execute("""
        return {
            rules = {
                allies = {
                    output = {
                        { format = 'ONE $x' },
                        { format = 'TWO $x' },
                        { format = 'THREE $x' },
                    },
                },
                plain = { format = 'P $x' },
            },
            outputFormats = { allies = 2 },
        }
    """)
    core2 = factory(custom)
    check("multi-output honors selection", core2.getOutputFormat('allies') == 'TWO $x')
    check("multi-output unflagged default is first", core2.getOutputFormat('plain') == 'P $x')

    check("getMessageRuleOptionName",
          core.getMessageRuleOptionName('player_to_allies', 'output_format')
          == 'player_to_allies_output_format')

    # ------------------------------------------------------------------
    # MessageIsChatInfo
    # ------------------------------------------------------------------
    check("info 'Speed set to'",
          core.MessageIsChatInfo(lua.eval("{argument = 'Speed set to 10'}")) == True)
    check("info 'Connection attempted'",
          core.MessageIsChatInfo(lua.eval("{argument = 'Connection attempted from x'}")) == True)
    check("info 'paused the game'",
          core.MessageIsChatInfo(lua.eval("{argument = 'Bob paused the game'}")) == True)
    check("info 'Sync error for'",
          core.MessageIsChatInfo(lua.eval("{argument = 'Sync error for 3'}")) == True)
    check("info 'Player left the game' combo",
          core.MessageIsChatInfo(lua.eval("{argument = 'Player Bob left the game'}")) == True)
    check("'left the game' without 'Player' is not info",
          core.MessageIsChatInfo(lua.eval("{argument = 'connection left the game loop'}")) == False)
    check("info negative",
          core.MessageIsChatInfo(lua.eval("{argument = 'hello there'}")) == False)
    check("info nil argument", core.MessageIsChatInfo(lua.eval("{}")) == False)
    check("info nil msg", core.MessageIsChatInfo(None) == False)

    # ------------------------------------------------------------------
    # detectHighlight: private shortcut, source gate, name pattern
    # ------------------------------------------------------------------
    check("nil msg safe", core.detectHighlight(None) == False)

    # No pattern and no options: never highlights, never mutates.
    m = lua.eval("{msgtype = 'player_to_everyone', source = 'ally', argument = 'hi there'}")
    check("no pattern no highlight", core.detectHighlight(m) == False)
    check("no highlight flag set", m.highlight is None)

    core_hl = factory(lua.eval(
        "{ highlight_all_private = true,"
        " highlight_filter_allies = true,"
        " highlight_filter_enemies = true,"
        " highlight_filter_specs = true,"
        " highlight_filter_other = false }"))
    core_hl.setHighlightPattern(core_hl.buildHighlightPattern('Bob'))
    check("getHighlightPattern returns escaped pattern",
        str(core_hl.getHighlightPattern()).find('[bB]') >= 0, repr(str(core_hl.getHighlightPattern())))

    m = lua.eval("{msgtype = 'player_to_player_received', source = 'enemy', argument = 'psst'}")
    check("private shortcut highlights without pattern match",
          core_hl.detectHighlight(m) == True and m.highlight == True)

    m = lua.eval("{msgtype = 'player_to_everyone', source = 'ally', argument = 'hello Bob!'}")
    check("name match highlights ally msg", core_hl.detectHighlight(m) == True)

    m = lua.eval("{msgtype = 'player_to_everyone', source = 'ally', argument = 'nothing here'}")
    check("no name match no highlight", core_hl.detectHighlight(m) == False)

    m = lua.eval("{msgtype = 'player_to_everyone', source = 'ally', argument = 'yo BOB read this'}")
    check("pattern is case-insensitive", core_hl.detectHighlight(m) == True)

    core_noally = factory(lua.eval("{ highlight_filter_allies = false }"))
    core_noally.setHighlightPattern(core_noally.buildHighlightPattern('Bob'))
    m = lua.eval("{msgtype = 'player_to_everyone', source = 'ally', argument = 'Bob?'}")
    check("disabled ally filter blocks highlight", core_noally.detectHighlight(m) == False)

    m = lua.eval("{msgtype = 'player_to_everyone', source = 'enemy', argument = 'Bob?'}")
    check("enemy source match highlights", core_hl.detectHighlight(m) == True)

    m = lua.eval("{msgtype = 'spec_to_everyone', source = 'spec', argument = 'Bob?'}")
    check("spec source match highlights", core_hl.detectHighlight(m) == True)

    m = lua.eval("{msgtype = 'autohost', source = 'other', argument = 'Bob joined'}")
    check("other source gated off by default", core_hl.detectHighlight(m) == False)

    core_other = factory(lua.eval("{ highlight_filter_other = true }"))
    core_other.setHighlightPattern(core_other.buildHighlightPattern('Bob'))
    m = lua.eval("{msgtype = 'autohost', source = 'other', argument = 'Bob joined'}")
    check("other source match when enabled", core_other.detectHighlight(m) == True)

    core_hl.setHighlightPattern(core_hl.buildHighlightPattern('Fred'))
    m = lua.eval("{msgtype = 'player_to_everyone', source = 'ally', argument = 'go Fred go'}")
    check("pattern replaceable at runtime", core_hl.detectHighlight(m) == True)
    m = lua.eval("{msgtype = 'player_to_everyone', source = 'ally', argument = 'Bob again'}")
    check("old name no longer matches", core_hl.detectHighlight(m) == False)

    # ------------------------------------------------------------------
    # hideMessage (with chat-info exemption for log messages)
    # ------------------------------------------------------------------
    core_hide = factory(lua.eval(
        "{ options = {"
        "hideSpec = {value = true},"
        "hideAlly = {value = false},"
        "hidePoint = {value = true},"
        "hideLabel = {value = false},"
        "hideLog = {value = true} } }"))
    check("hide spec msg", core_hide.hideMessage(lua.eval("{msgtype = 'spec_to_everyone'}")) == True)
    check("keep ally msg", core_hide.hideMessage(lua.eval("{msgtype = 'player_to_allies'}")) == False)
    check("hide point", core_hide.hideMessage(lua.eval("{msgtype = 'point'}")) == True)
    check("keep label", core_hide.hideMessage(lua.eval("{msgtype = 'label'}")) == False)
    check("hide log spam", core_hide.hideMessage(
        lua.eval("{msgtype = 'other', argument = 'random spam'}")) == True)
    check("keep engine info despite hideLog",
          core_hide.hideMessage(lua.eval("{msg_type_placeholder = 0, msgtype = 'other', argument = 'Speed set to 10'}")) == False)
    check("keep game_message", core_hide.hideMessage(lua.eval("{msgtype = 'game_message'}")) == False)
    check("hide nil msg safe", core_hide.hideMessage(None) == False)

    # ------------------------------------------------------------------
    # getSource (pure; myTeamID injected)
    # ------------------------------------------------------------------
    check("source spec", core.getSource(True, 0, 0) == 'spec')
    check("source ally", core.getSource(False, 0, 0) == 'ally')
    check("source enemy", core.getSource(False, 1, 0) == 'enemy')
    check("source nil ally", core.getSource(False, None, 0) == 'enemy')

    # ------------------------------------------------------------------
    # formatMessage (flat string)
    # ------------------------------------------------------------------
    incolors = lua.eval("{['#a'] = 'ALLY', ['#e'] = 'EVERY', ['#o'] = 'OTHER',"
                        " ['#s'] = 'SPEC', ['#h'] = 'HIGH'}")
    inc_player = lua.eval("{['#a'] = 'ALLY', ['#e'] = 'EVERY', ['#o'] = 'OTHER',"
                          " ['#s'] = 'SPEC', ['Bob'] = 'PBBOB'}")

    out = core.formatMessage(
        lua.eval("{msgtype = 'player_to_allies', playername = 'Bob', argument = 'hi'}"),
        incolors)
    check("flat allies: #p falls back to other", out == "OTHER<Bob> ALLYhi", repr(out))

    out = core.formatMessage(
        lua.eval("{msgtype = 'player_to_allies', playername = 'Bob', argument = 'hi'}"),
        inc_player)
    check("flat allies: #p resolves player color", out == "PBBOB<Bob> ALLYhi", repr(out))

    out = core.formatMessage(
        lua.eval("{msgtype = 'spec_to_everyone', playername = 'S', argument = 'x'}"),
        incolors)
    check("flat spec_to_everyone", out == "SPEC[S] EVERYx", repr(out))

    out = core.formatMessage(lua.eval("{msgtype = 'other', text = 'engine says hi'}"), incolors)
    check("flat other uses $text", out == "OTHERengine says hi", repr(out))

    out = core.formatMessage(lua.eval("{msgtype = 'autohost', argument = 'join us'}"),
                             lua.eval("{}"))
    check("flat missing incolor keeps token", out == "#o> join us", repr(out))

    check("flat unknown type empty", core.formatMessage(lua.eval("{msgtype = 'zz'}"), incolors) == "")
    check("flat nil msg safe", core.formatMessage(None, incolors) == "")

    # ------------------------------------------------------------------
    # formatSegments (structural renderer output)
    # ------------------------------------------------------------------
    segs = list(core.formatSegments(
        lua.eval("{msgtype = 'player_to_allies', playername = 'Bob', argument = 'hi'}"),
        inc_player).values())
    check("segments count (allies default)", len(segs) == 2, repr(segs))
    if len(segs) == 2:
        check("seg0 playername in player color",
              segs[0]['text'] == '<Bob> ' and segs[0]['color'] == 'PBBOB', repr(segs[0]))
        check("seg1 message in ally color",
              segs[1]['text'] == 'hi' and segs[1]['color'] == 'ALLY', repr(segs[1]))

    segs = list(sel1core.formatSegments(
        lua.eval("{msgtype = 'player_to_allies', playername = 'Bob', argument = 'hi'}"),
        inc_player).values())
    # format 1: '#p<#e$playername#p> #a$argument'
    check("seg1 count (allies output 1)", len(segs) == 4, repr(segs))
    if len(segs) == 4:
        check("seg bracket in player color", segs[0]['text'] == '<' and segs[0]['color'] == 'PBBOB')
        check("seg name in everyone color", segs[1]['text'] == 'Bob' and segs[1]['color'] == 'EVERY')
        check("seg close bracket in player color", segs[2]['text'] == '> ' and segs[2]['color'] == 'PBBOB')
        check("seg message in ally color", segs[3]['text'] == 'hi' and segs[3]['color'] == 'ALLY')

    segs = list(core.formatSegments(
        lua.eval("{msgtype = 'other', text = 'hash #a inside'}"), incolors).values())
    check("var text keeps # literal",
          len(segs) == 1 and segs[0]['text'] == 'hash #a inside' and segs[0]['color'] == 'OTHER',
          repr(segs))

    segs = list(core.formatSegments(lua.eval("{msgtype = 'autohost', argument = 'x'}"), lua.eval("{}")).values())
    check("unknown token stays literal", len(segs) == 1 and segs[0]['text'] == '#o> x',
          repr(segs))

    segs = list(core.formatSegments(lua.eval("{msgtype = 'point', playername = 'Ghost'}"), incolors).values())
    check("unknown player falls back to other color",
          len(segs) == 1 and segs[0]['color'] == 'OTHER' and segs[0]['text'] == ' *** Ghost added point',
          repr(segs))

    check("segments nil msg", len(list(core.formatSegments(None, incolors).values())) == 0)
    check("segments unknown type", len(list(core.formatSegments(lua.eval("{msgtype = 'zz'}"), incolors).values())) == 0)

    print()
    if failures:
        print(f"FAILED: {len(failures)} checks")
        return 1
    print("ALL PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(run_tests())
