// Offline checks of the MIDI logic: messages, assignments and the takeover without jumps.
#include <cstdio>
#include "../src/Midi.h"
static int failures = 0;
static void check(bool ok, const char* what) { printf("%s  %s\n", ok ? "ok  " : "FAIL", what); failures += !ok; }
struct Got { int kind, ch, num; double v; };
static std::vector<Got> parse(std::vector<uint8_t> b) {
    std::vector<Got> g; parseMidi(b.data(), b.size(), [&](int k, int c, int n, double v) { g.push_back({k, c, n, v}); }); return g;
}
int main() {
    auto g = parse({0xB2, 7, 127, 0xB2, 8, 0, 0x90, 60, 100, 0x80, 60, 0, 0x90, 61, 0, 0xE1, 127, 127});
    check(g.size() == 6 && g[0].kind == 0xB0 && g[0].ch == 2 && g[0].num == 7 && g[0].v == 1 && g[1].v == 0, "control changes, several in one packet");
    check(g.size() == 6 && g[2].v == 1 && g[3].kind == 0x90 && g[3].v == 0 && g[4].v == 0 && g[5].v == 1, "notes on and off, pitch bend");
    check(parse({0xF0, 1, 2, 3, 0xF7, 0xF8, 0xB0, 1, 64}).size() == 1, "system messages are skipped");
    check(parse({0xB0, 123, 0, 0xB0, 1}).empty(), "channel modes and cut messages are ignored");

    Takeover t;
    check(!t.move(0.9, 0.45) && !t.move(0.6, 0.45), "a fader far from the value does not move it");
    check(t.move(0.3, 0.45), "it takes over when it goes past the value");
    t.sent = 0.3;
    check(t.move(0.9, 0.3), "then it follows, however fast");
    t.sent = 0.9;
    check(!t.move(0.8, 0.2), "a change made elsewhere takes the control away");
    check(!t.move(0.7, 0.2) && t.move(0.21, 0.2), "until the fader is back at the value");
    Takeover u;
    check(u.move(0, 0) , "a fader already at the value works from the first move");

    MidiMap m; MidiControl a{"x", 0xB0, 0, 1}, b{"x", 0xB0, 0, 2}, other{"y", 0xB0, 0, 1};
    assignMidi(m, a, P_FADER); assignMidi(m, b, P_FEEDBACK); assignMidi(m, other, P_DIVISION);
    check(m.size() == 3, "the same message from two devices is two controls");
    assignMidi(m, b, P_FADER);
    check(m.size() == 2 && *controlOf(m, P_FADER) == b && !controlOf(m, P_FEEDBACK), "assigning again replaces both sides");
    bool round = true;
    for (int i = 0; i < P_COUNT; i++) round &= fabs(fromUnit(i, toUnit(i, kParams[i].def)) - kParams[i].def) < 0.01 && fabs(fromUnit(i, 1) - kParams[i].max) < 0.01 * kParams[i].max + 1e-6;
    check(round, "every parameter goes to its position and back");
    printf("%d failures\n", failures); return failures != 0;
}
