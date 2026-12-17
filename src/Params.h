#pragma once
// Single source of truth for the parameters: the Audio Unit, the plugin window
// and the phone page all read this table. Ids are saved in sessions: never reorder.
enum ParamId { P_FADER, P_FEEDBACK, P_DIVISION, P_HIGHPASS, P_LOWPASS, P_EQ_LOW, P_EQ_MID, P_EQ_HIGH,
               P_PREDELAY, P_PINGPONG, P_HOLD, P_DRY, P_TAIL, P_TAP_BPM, P_COUNT };

enum ParamKind { K_PERCENT, K_LIST, K_HZ, K_DB, K_MS, K_SWITCH, K_BPM };

struct ParamInfo { const char* name; float min, max, def; ParamKind kind; };

static const ParamInfo kParams[P_COUNT] = {
    {"Delay",       0, 100,   0,     K_PERCENT},
    {"Repeticions", 0, 100,   45,    K_PERCENT},
    {"Divisió",     0, 6,     3,     K_LIST},
    {"High pass",   20, 2000, 180,   K_HZ},
    {"Low pass",    500, 20000, 7000, K_HZ},
    {"Greus",       -12, 12,  0,     K_DB},
    {"Mitjos",      -12, 12,  0,     K_DB},
    {"Aguts",       -12, 12,  0,     K_DB},
    {"Pre-delay",   0, 250,   0,     K_MS},
    {"Ping-pong",   0, 1,     1,     K_SWITCH},
    {"Fixa tempo",  0, 1,     0,     K_SWITCH},
    {"So original", 0, 1,     0,     K_SWITCH},
    {"Deixa cua",   0, 1,     1,     K_SWITCH},
    {"Tempo tap",   60, 200,  120,   K_BPM},      // used while "Fixa tempo" is on
};

static const int kDivisionCount = 7;
static const char* const kDivisionNames[kDivisionCount] = {"1/16", "1/8", "1/8.", "1/4", "1/4.", "1/2", "1/1"};
static const double kDivisionBeats[kDivisionCount] = {0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 4.0};
