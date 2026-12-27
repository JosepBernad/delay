#pragma once
#include <AudioToolbox/AudioToolbox.h>
#include <memory>
#include <string>
#include "Engine.h"
#include "Midi.h"
#include "Server.h"

enum { kDJDelayInstance = 64001 };   // private property: the plugin window asks for its Plugin*
#define DJD_TYPE kAudioUnitType_Effect
#define DJD_SUBTYPE ((OSType)'DJdl')
#define DJD_MAKER ((OSType)'JoBe')

struct Plugin {
    Engine engine;
    PhoneServer server;
    AudioComponentInstance unit = nullptr;
    std::shared_ptr<std::atomic<bool>> alive = std::make_shared<std::atomic<bool>>(true);

    std::string statusText() const;
    // Starts the phone page and the MIDI input. Called when the audio starts and when the window opens,
    // whichever comes first: a host may show the window long before it plays anything.
    void listen();
    // Sets a parameter from the window or the phone and tells the host, so it can record the automation.
    // Main thread only. action: 's' set, 'b' gesture begins, 'e' gesture ends.
    void edit(char action, int id, float value);
    // Tap tempo. Takes the seconds since the previous tap, measured where the finger is, so
    // network delay does not matter. 0 starts a new count. The third tap sets the tempo.
    void tap(double seconds);
    void set(int id, float value) { edit('b', id, 0); edit('s', id, value); edit('e', id, 0); }
    // Automatic on: follow the music. Off: stay at the tempo of this moment.
    void setAutomatic(bool on) { if (!on && engine.shownBpm > 0) set(P_TAP_BPM, engine.shownBpm); set(P_HOLD, on ? 0 : 1); }
    // MIDI control. Main thread only.
    void control(int target, double value, double seconds);
    std::map<int, Takeover> takeovers;      // by parameter
private:
    struct Gesture { bool open = false; int turn = 0; };
    std::map<int, Gesture> gestures;
    double lastMidiTap = -10;
    std::mutex listenLock;
    std::vector<double> taps;
};
