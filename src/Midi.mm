// The Mac side of the MIDI control: listens to every device, remembers the assignments for this user
// (not in the session: they belong to the controller, not to the song) and moves the parameters.
#import <CoreMIDI/CoreMIDI.h>
#import <Foundation/Foundation.h>
#include <mach/mach_time.h>
#include "Plugin.h"

// Assignments out of the box, for the Toplionace controller: on channel 4, its faders send control
// changes 1 to 4 and its switches 5 to 8, left to right. A switch sends 127 or 0 at its ends and 63 in between, which is off.
static const struct { int kind, channel, number, target; } kDefaults[] = {
    // The Delay is the fader on the right, as in the window.
    {0xB0, 3, 1, P_BAND + 0 * kBandFields + F_FREQ},      // band 1, the low cut
    {0xB0, 3, 2, P_BAND + 5 * kBandFields + F_FREQ},      // band 6, the high cut
    {0xB0, 3, 3, P_FEEDBACK}, {0xB0, 3, 4, P_FADER},
    {0xB0, 3, 5, P_HOLD}, {0xB0, 3, 6, P_PINGPONG}, {0xB0, 3, 7, P_TAIL}, {0xB0, 3, 8, P_DRY},
};
static const char* const kDefaultDevice = "4D44FF04";       // the name it gives itself
static const CFStringRef kStore = CFSTR("com.josepbernad.jotadelay.midi"), kKey = CFSTR("map");

namespace {
struct Member { Plugin* plugin; std::shared_ptr<std::atomic<bool>> alive; };
std::vector<Member>& members() { static auto* m = new std::vector<Member>; return *m; }
MIDIPortRef port = 0;
std::map<MIDIEndpointRef, std::string> sources;

MidiMap defaults() {
    MidiMap m;
    for (auto& d : kDefaults) m[{kDefaultDevice, d.kind, d.channel, d.number}] = d.target;
    return m;
}
MidiMap load() {
    NSArray* a = CFBridgingRelease(CFPreferencesCopyAppValue(kKey, kStore));
    if (![a isKindOfClass:NSArray.class]) return defaults();
    MidiMap m;
    for (NSDictionary* d in a) {
        if (![d isKindOfClass:NSDictionary.class] || ![d[@"device"] isKindOfClass:NSString.class]) continue;
        const int target = [d[@"target"] intValue];
        if (target < 0 || target > kMidiTap || (target < P_COUNT && kParams[target].kind == K_LEGACY)) continue;
        m[{[d[@"device"] UTF8String], [d[@"kind"] intValue], [d[@"channel"] intValue], [d[@"number"] intValue]}] = target;
    }
    return m;
}
// Called again whenever something is plugged in or out.
void connectAll() {
    for (auto& s : sources) MIDIPortDisconnectSource(port, s.first);
    sources.clear();
    for (ItemCount i = 0; i < MIDIGetNumberOfSources(); i++) {
        MIDIEndpointRef e = MIDIGetSource(i); CFStringRef name = nullptr;
        MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &name);
        NSString* s = CFBridgingRelease(name);
        if (MIDIPortConnectSource(port, e, (void*)(uintptr_t)e) == noErr) sources[e] = s.length ? s.UTF8String : "MIDI";
    }
}
void start() {
    static bool started = false;
    if (started) return;
    started = true;
    MIDIClientRef client = 0;
    MIDIClientCreateWithBlock(CFSTR("Jota Delay"), &client, ^(const MIDINotification* n) {
        if (n->messageID == kMIDIMsgSetupChanged) dispatch_async(dispatch_get_main_queue(), ^{ connectAll(); });
    });
    mach_timebase_info_data_t tb; mach_timebase_info(&tb); const double tick = 1e-9 * tb.numer / tb.denom;
    MIDIInputPortCreateWithBlock(client, CFSTR("in"), &port, ^(const MIDIPacketList* list, void* from) {
        const MIDIEndpointRef source = (MIDIEndpointRef)(uintptr_t)from;
        const MIDIPacket* p = list->packet;
        for (UInt32 i = 0; i < list->numPackets; i++, p = MIDIPacketNext(p)) {
            const double at = (p->timeStamp ? p->timeStamp : mach_absolute_time()) * tick;
            // Handled in order on the main thread, where the window and the host also change the parameters.
            parseMidi(p->data, p->length, [&](int kind, int channel, int number, double value) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    auto s = sources.find(source);
                    if (s != sources.end()) MidiInput::shared().receive({s->second, kind, channel, number}, value, at);
                });
            });
        }
    });
    connectAll();
}
}  // namespace

MidiInput& MidiInput::shared() { static MidiInput* m = new MidiInput; return *m; }
bool MidiInput::connected() const { return !sources.empty(); }

void MidiInput::add(Plugin* p) {
    for (auto& m : members()) if (m.plugin == p && *m.alive) return;
    if (members().empty()) map = load();
    members().push_back({p, p->alive});
    start();
}
void MidiInput::learn(int target) { learning = target; first.clear(); }
void MidiInput::forget(int target) {
    for (auto i = map.begin(); i != map.end();) i = i->second == target ? map.erase(i) : std::next(i);
    mapChanged(); save();
}
void MidiInput::restoreDefaults() {
    map = defaults(); mapChanged();
    CFPreferencesSetAppValue(kKey, nullptr, kStore); CFPreferencesAppSynchronize(kStore);
}
void MidiInput::mapChanged() { learn(-1); for (auto& m : members()) if (*m.alive) m.plugin->takeovers.clear(); }
void MidiInput::save() {
    NSMutableArray* a = [NSMutableArray array];
    for (auto& x : map) [a addObject:@{@"device": @(x.first.device.c_str()), @"kind": @(x.first.kind), @"channel": @(x.first.channel), @"number": @(x.first.number), @"target": @(x.second)}];
    CFPreferencesSetAppValue(kKey, (__bridge CFArrayRef)a, kStore); CFPreferencesAppSynchronize(kStore);
}

void MidiInput::receive(const MidiControl& c, double value, double seconds) {
    auto& all = members();
    all.erase(std::remove_if(all.begin(), all.end(), [](Member& m) { return !*m.alive; }), all.end());
    if (learning >= 0) {
        // A button counts at once. A fader has to travel a little, so that a loose one does not get picked.
        auto f = first.emplace(c, value).first;
        if (c.kind != 0x90 && value > 0 && value < 1 && fabs(value - f->second) < 0.05) return;
        assignMidi(map, c, learning); mapChanged(); save();
        return;
    }
    auto t = map.find(c);
    if (t == map.end()) return;
    const int target = t->second;
    for (auto& m : all) m.plugin->control(target, value, seconds);
}

// A fader, knob or button assigned to `target` is now at `value`, 0 to 1.
void Plugin::control(int target, double value, double seconds) {
    if (target == kMidiTap) {
        if (value < 0.5) return;
        const double d = seconds - lastMidiTap; lastMidiTap = seconds;
        tap(d > 2 ? 0 : d); return;
    }
    if (kParams[target].kind == K_SWITCH) {
        const bool on = value >= 0.5;
        if (on == (engine.params[target] > 0.5f)) return;
        if (target == P_HOLD) setAutomatic(!on); else set(target, on);
        return;
    }
    const bool list = kParams[target].kind == K_LIST;
    Takeover& k = takeovers[target];
    if (!k.move(value, toUnit(target, engine.params[target]), list ? 0.5 / (kParams[target].max - kParams[target].min) : 0)) return;
    double v = fromUnit(target, value); if (list) v = round(v);
    // One gesture from the first movement until the fader rests, so that hosts record it as one automation.
    const int turn = ++gestures[target].turn;
    if (!gestures[target].open) { gestures[target].open = true; edit('b', target, 0); }
    edit('s', target, (float)v);
    k.sent = toUnit(target, engine.params[target]);
    auto still = alive;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        if (!*still || gestures[target].turn != turn) return;
        gestures[target].open = false; edit('e', target, 0);
    });
}
