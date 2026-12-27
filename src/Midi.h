#pragma once
// MIDI controllers: what a message means, which parameter each control moves, and how a fader
// takes over a value without a jump. No macOS code here; the Mac's MIDI input is in Midi.mm.
#include <cmath>
#include <cstdint>
#include <map>
#include <string>
#include <tuple>
#include <vector>
#include "Params.h"

// Tap tempo is not a parameter, but a button can be assigned to it.
enum { kMidiTap = P_COUNT };

// One knob, fader or button of one device. kind: 0xB0 control change, 0x90 note, 0xE0 pitch bend.
struct MidiControl {
    std::string device; int kind = 0, channel = 0, number = 0;
    bool operator<(const MidiControl& o) const { return std::tie(device, kind, channel, number) < std::tie(o.device, o.kind, o.channel, o.number); }
    bool operator==(const MidiControl& o) const { return !(*this < o) && !(o < *this); }
    std::string label() const { return kind == 0xE0 ? "PB " + std::to_string(channel + 1) : (kind == 0x90 ? "N " : "CC ") + std::to_string(number); }
};
using MidiMap = std::map<MidiControl, int>;      // control -> parameter id or kMidiTap

// Calls found(kind, channel, number, value 0 to 1) for every fader, knob or button message.
template <class F> void parseMidi(const uint8_t* b, size_t n, F found) {
    for (size_t i = 0; i < n;) {
        const int kind = b[i] & 0xF0, ch = b[i] & 15;
        if (b[i] < 0x80 || b[i] >= 0xF0) { i++; continue; }       // system messages, and the data inside them
        const size_t len = kind == 0xC0 || kind == 0xD0 ? 2 : 3;
        if (i + len > n) return;
        const int d1 = b[i + 1] & 127, d2 = len > 2 ? b[i + 2] & 127 : 0;
        if (kind == 0xB0 && d1 < 120) found(0xB0, ch, d1, d2 / 127.);          // 120 and up are channel modes
        else if (kind == 0x90) found(0x90, ch, d1, d2 ? 1. : 0.);
        else if (kind == 0x80) found(0x90, ch, d1, 0.);
        else if (kind == 0xE0) found(0xE0, ch, 0, (d1 | d2 << 7) / 16383.);
        i += len;
    }
}

// The faders have no motors, so after a change made elsewhere (window, phone, automation) the fader is
// not where the value is. It takes over when it reaches the value or goes past it.
struct Takeover {
    double pos = -1;            // where the fader is, -1 until it moves
    double sent = -1;           // last value it set: while the parameter still has it, the fader is in charge
    bool holds(double now) const { return sent >= 0 && fabs(now - sent) < 0.004; }
    // Both 0 to 1. True when the fader now sets the parameter; `step` is half the distance between two list values.
    bool move(double to, double now, double step = 0) {
        const double near = std::max(0.02, step);
        const bool take = holds(now) || fabs(to - now) <= near || (pos >= 0 && (pos - now) * (to - now) <= 0);
        pos = to;
        if (!take) sent = -1;
        return take;
    }
};

// Assigns a control to a target. One control moves one thing, and one thing has one control.
inline void assignMidi(MidiMap& map, const MidiControl& c, int target) {
    for (auto i = map.begin(); i != map.end();) i = i->second == target ? map.erase(i) : std::next(i);
    map[c] = target;
}
inline const MidiControl* controlOf(const MidiMap& map, int target) {
    for (auto& x : map) if (x.second == target) return &x.first;
    return nullptr;
}

struct Plugin;
// One MIDI input shared by every Jota Delay in this program. Main thread only.
struct MidiInput {
    MidiMap map;
    int learning = -1;                          // target waiting for a control to move, -1 none
    static MidiInput& shared();
    void add(Plugin* p);                        // starts listening the first time
    void learn(int target);                     // -1 cancels
    void forget(int target);
    void restoreDefaults();
    bool connected() const;                     // any MIDI device plugged in
    void receive(const MidiControl& c, double value, double seconds);
private:
    std::map<MidiControl, double> first;        // where each control was when learning began
    void mapChanged();
    void save();
};
