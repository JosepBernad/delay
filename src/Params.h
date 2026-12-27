#pragma once
// Single source of truth for the parameters: the Audio Unit, the plugin window
// and the phone page all read this table. Ids are saved in sessions: never reorder.
#include <algorithm>
#include <cmath>
enum ParamId { P_FADER, P_FEEDBACK, P_DIVISION, P_OLD_HIGHPASS, P_OLD_LOWPASS, P_OLD_EQ_LOW, P_OLD_EQ_MID, P_OLD_EQ_HIGH,
               P_PREDELAY, P_PINGPONG, P_HOLD, P_DRY, P_TAIL, P_TAP_BPM,
               P_BAND,                      // first band; each band is kBandFields params in BandField order
               P_COUNT = P_BAND + 6 * 6 };

// K_LEGACY: replaced by the band EQ in 0.2.0. Kept so old sessions load, hidden from hosts and windows.
enum ParamKind { K_PERCENT, K_LIST, K_HZ, K_DB, K_MS, K_SWITCH, K_BPM, K_Q, K_LEGACY };

struct ParamInfo { const char* name; float min, max, def; ParamKind kind; };

// The delay's EQ: six bands, each one bell, shelf, cut or notch, inside the feedback loop.
static const int kBands = 6, kBandFields = 6;
enum BandField { F_ON, F_TYPE, F_FREQ, F_GAIN, F_Q, F_SLOPE };
enum BandType { T_BELL, T_LOW_SHELF, T_HIGH_SHELF, T_LOW_CUT, T_HIGH_CUT, T_NOTCH, kBandTypes };
static const char* const kBandTypeNames[kBandTypes] = {"Campana", "Shelf greus", "Shelf aguts", "Talla greus", "Talla aguts", "Notch"};
static const int kSlopes = 3;
static const char* const kSlopeNames[kSlopes] = {"12 dB/oct", "24 dB/oct", "48 dB/oct"};
static const float kMaxGainDb = 18;
inline int bandParam(int band, int field) { return P_BAND + band * kBandFields + field; }
inline bool hasGain(int type) { return type <= T_HIGH_SHELF; }
inline bool isCut(int type) { return type == T_LOW_CUT || type == T_HIGH_CUT; }

#define DJD_BAND(n, on, type, freq) \
    {"Banda " #n " activa", 0, 1, on, K_SWITCH}, {"Banda " #n " tipus", 0, kBandTypes - 1, type, K_LIST}, \
    {"Banda " #n " freq", 20, 20000, freq, K_HZ}, {"Banda " #n " guany", -kMaxGainDb, kMaxGainDb, 0, K_DB}, \
    {"Banda " #n " Q", 0.1f, 18, 0.71f, K_Q}, {"Banda " #n " pendent", 0, kSlopes - 1, 0, K_LIST}

static const ParamInfo kParams[P_COUNT] = {
    {"Delay",       0, 100,   0,     K_PERCENT},
    {"Repeticions", 0, 100,   45,    K_PERCENT},
    {"Divisió",     0, 6,     3,     K_LIST},
    {"High pass",   20, 2000, 180,   K_LEGACY},
    {"Low pass",    500, 20000, 7000, K_LEGACY},
    {"Greus",       -12, 12,  0,     K_LEGACY},
    {"Mitjos",      -12, 12,  0,     K_LEGACY},
    {"Aguts",       -12, 12,  0,     K_LEGACY},
    {"Pre-delay",   0, 250,   0,     K_MS},
    {"Ping-pong",   0, 1,     1,     K_SWITCH},
    {"Fixa tempo",  0, 1,     0,     K_SWITCH},
    {"So original", 0, 1,     0,     K_SWITCH},
    {"Deixa cua",   0, 1,     1,     K_SWITCH},
    {"Tempo tap",   60, 200,  120,   K_BPM},      // used while "Fixa tempo" is on
    DJD_BAND(1, 1, T_LOW_CUT, 180),
    DJD_BAND(2, 0, T_LOW_SHELF, 120),
    DJD_BAND(3, 0, T_BELL, 500),
    DJD_BAND(4, 0, T_BELL, 2000),
    DJD_BAND(5, 0, T_HIGH_SHELF, 6000),
    DJD_BAND(6, 1, T_HIGH_CUT, 7000),
};
#undef DJD_BAND

static const int kDivisionCount = 7;
static const char* const kDivisionNames[kDivisionCount] = {"1/16", "1/8", "1/8.", "1/4", "1/4.", "1/2", "1/1"};
static const double kDivisionBeats[kDivisionCount] = {0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 4.0};

// Value names of a K_LIST parameter, for hosts.
inline const char* const* listNames(int id, int& count) {
    if (id == P_DIVISION) { count = kDivisionCount; return kDivisionNames; }
    if (id >= P_BAND && (id - P_BAND) % kBandFields == F_TYPE) { count = kBandTypes; return kBandTypeNames; }
    if (id >= P_BAND && (id - P_BAND) % kBandFields == F_SLOPE) { count = kSlopes; return kSlopeNames; }
    count = 0; return nullptr;
}

// Position of a value along its control, 0 to 1, and back. Frequencies and Q move in octaves.
inline bool logScale(int id) { return kParams[id].kind == K_HZ || kParams[id].kind == K_Q; }
inline double toUnit(int id, double v) { auto& p = kParams[id]; return logScale(id) ? log(v / p.min) / log(p.max / p.min) : (v - p.min) / (p.max - p.min); }
inline double fromUnit(int id, double n) { auto& p = kParams[id]; n = std::clamp(n, 0., 1.); return logScale(id) ? p.min * pow(p.max / p.min, n) : p.min + n * (p.max - p.min); }
