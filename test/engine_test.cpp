// Offline checks of the engine. No arguments: synthetic techno with known, moving tempo.
// With a raw stereo float file at 48 kHz: prints the detected tempo every few seconds.
#include <cstdio>
#include <cstring>
#include <functional>
#include <chrono>
#include "../src/Engine.h"
static const double SR = 48000;
static int failures = 0;
static void check(bool ok, const char* what) { printf("%s  %s\n", ok ? "ok  " : "FAIL", what); failures += !ok; }

static std::vector<float> techno(double secs, std::function<double(double)> bpm, std::function<bool(double)> kick, bool syncopated) {
    size_t n = secs * SR; std::vector<float> o(n);
    double beat = 0, tk = 9, th = 9, tb = 9; unsigned seed = 1; int last16 = -1;
    for (size_t i = 0; i < n; i++) {
        double t = i / SR; beat += bpm(t) / 60 / SR;
        int s = (int)(beat * 4);
        if (s != last16) { last16 = s;
            if (s % 4 == 0 && kick(t)) tk = 0;
            if (s % 4 == 2) th = 0;
            if (syncopated && (s % 16 == 3 || s % 16 == 6 || s % 16 == 11 || s % 16 == 14)) tb = 0; }
        seed = seed * 1664525 + 1013904223; double nz = (int)seed / 2147483648.0;
        o[i] = 0.7 * exp(-tk * 9) * sin(2 * M_PI * (48 * tk + 4 * (1 - exp(-tk * 40))))
             + 0.12 * exp(-tk * 150) * nz
             + 0.15 * exp(-th * 40) * nz + 0.35 * exp(-tb * 7) * sin(2 * M_PI * 62 * tb) + 0.02 * nz;
        tk += 1 / SR; th += 1 / SR; tb += 1 / SR;
    }
    return o;
}
static void follow(const char* name, double secs, std::function<double(double)> bpm, std::function<bool(double)> kick, double from, double tol) {
    auto x = techno(secs, bpm, kick, true); Engine e; e.prepare(SR); std::vector<float> l(256), r(256);
    double worst = 0, at = 0, first = -1;
    for (size_t i = 0; i + 256 <= x.size(); i += 256) {
        e.process(&x[i], &x[i], l.data(), r.data(), 256); double t = i / SR, b = e.shownBpm;
        if (first < 0 && fabs(b / bpm(t) - 1) < .01) first = t;
        if (t > from) { double err = fabs(b / bpm(t) - 1) * 100; if (err > worst) { worst = err; at = t; } }
    }
    char s[200]; snprintf(s, 200, "%s: first lock %.1fs, worst error %.2f%% at %.0fs (limit %.2f%%)", name, first, worst, at, tol);
    check(worst <= tol, s);
}
int main(int c, char** v) {
    if (c > 1) {
        FILE* f = fopen(v[1], "rb"); if (!f) return 1;
        Engine e; e.prepare(SR); float b[512], l[256], r[256], L[256], R[256]; size_t k = 0; double next = 3;
        while (fread(b, 8, 256, f) == 256) {
            for (int i = 0; i < 256; i++) { l[i] = b[2*i]; r[i] = b[2*i+1]; }
            e.process(l, r, L, R, 256); k += 256;
            if (k / SR >= next) { printf("%.1f%s ", (float)e.shownBpm, e.following ? "" : "*"); next += 5; }
        }
        puts(""); return 0;
    }
    auto always = [](double) { return true; };
    for (double b : {90., 100., 118., 124., 128., 140., 150.}) { char s[40]; snprintf(s, 40, "steady %.0f", b); follow(s, 30, [=](double) { return b; }, always, 10, .1); }
    // Drum and bass at 174 is read as 87: the same grid, one step away on the division buttons.
    follow("steady 87", 30, [](double) { return 87.; }, always, 10, .1);
    follow("pitch ride 122 to 134 in 60 s", 80, [](double t) { return 122 + 12 * std::clamp((t - 10) / 60, 0., 1.); }, always, 10, .8);
    follow("wobbling 125 +/-2", 80, [](double t) { return 125 + 2 * sin(t / 5); }, always, 10, 1.0);
    follow("16 s breakdown without kick", 60, [](double) { return 127.; }, [](double t) { return t < 20 || t > 36; }, 10, .5);
    follow("cut from 124 to 138, settled 7 s later", 40, [](double t) { return t < 20 ? 124. : 138.; }, always, 27, .2);
    {   // Echo timing: after locking, kicks must repeat exactly one beat later.
        auto x = techno(20, [](double) { return 120.; }, always, false); Engine e; e.prepare(SR); std::vector<float> l(x.size()), r(x.size());
        e.params[P_FADER] = 100; auto t0 = std::chrono::steady_clock::now();
        for (size_t i = 0; i + 256 <= x.size(); i += 256) e.process(&x[i], &x[i], &l[i], &r[i], 256);
        double cpu = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count() / 20 * 100;
        char s[99]; snprintf(s, 99, "echo is one beat: %.2f ms (want 500)", e.currentDelaySeconds() * 1000); check(fabs(e.currentDelaySeconds() - .5) < .001, s);
        snprintf(s, 99, "cpu %.2f%% of one core", cpu); check(cpu < 10, s);
    }
    for (double b : {88., 100., 118., 126., 135., 145.}) {   // The visual click must land on the kick.
        auto x = techno(30, [=](double) { return b; }, always, true); Engine e; e.prepare(SR); std::vector<float> l(64), r(64); double worst = 0, beat = 0;
        for (size_t i = 0; i + 64 <= x.size(); i += 64) { e.process(&x[i], &x[i], l.data(), r.data(), 64); double now = (i + 64) / SR * b / 60;
            if (floor(now) > floor(beat) && now > b / 60 * 12) { double off = e.pulse; off -= lround(off); worst = std::max(worst, fabs(off) * 60000 / b); } beat = now; }
        char s[99]; snprintf(s, 99, "click at %.0f BPM lands within %.0f ms of the kick (limit 40)", b, worst); check(worst < 40, s);
    }
    {   // Tap: exact while fixed, and back to following the music from a sloppy tap.
        auto x = techno(30, [](double) { return 128.; }, always, true); Engine e; e.prepare(SR); std::vector<float> l(256), r(256); double held = 0;
        for (size_t i = 0; i + 256 <= x.size(); i += 256) { double t = i / SR; e.params[P_TAP_BPM] = 125.3f; e.params[P_HOLD] = t > 10 && t < 16; e.process(&x[i], &x[i], l.data(), r.data(), 256); if (t > 15 && t < 15.5) held = e.shownBpm; }
        char s[99]; snprintf(s, 99, "tap holds %.1f, automatic returns to %.1f (want 125.3, 128)", held, (float)e.shownBpm); check(fabs(held - 125.3) < .01 && fabs(e.shownBpm - 128) < .1, s);
    }
    {   // Measured on the sound itself: the wet output must line up with the input one beat later.
        auto x = techno(24, [](double) { return 120.; }, always, true); Engine e; e.prepare(SR); std::vector<float> l(x.size()), r(x.size());
        e.params[P_FADER] = 100; e.params[P_FEEDBACK] = 0; e.params[P_PINGPONG] = 0; for (int b = 0; b < kBands; b++) e.params[bandParam(b, F_ON)] = 0;
        for (size_t i = 0; i + 256 <= x.size(); i += 256) e.process(&x[i], &x[i], &l[i], &r[i], 256);
        double best = -1; int at = 0; size_t from = 16 * SR;
        for (int d = 23000; d < 25000; d++) { double c = 0; for (size_t i = from; i < from + 4 * SR; i += 3) c += l[i] * x[i - d]; if (c > best) { best = c; at = d; } }
        char s[99]; snprintf(s, 99, "measured echo: %.2f ms (want 500)", at / SR * 1000); check(abs(at - 24000) < 60, s);
    }
    {   // Everything at maximum must stay bounded, and fader down must be silent without tail.
        auto x = techno(60, [](double) { return 128.; }, always, true); Engine e; e.prepare(SR); std::vector<float> l(256), r(256); float pk = 0;
        for (int p : {P_FADER, P_FEEDBACK}) e.params[p] = kParams[p].max;
        for (int b = 0; b < kBands; b++) { e.params[bandParam(b, F_ON)] = 1; e.params[bandParam(b, F_TYPE)] = T_BELL; e.params[bandParam(b, F_FREQ)] = 40 * pow(4, b); e.params[bandParam(b, F_GAIN)] = kMaxGainDb; }
        e.params[bandParam(2, F_Q)] = 18;     // a narrow, loud peak inside the loop
        for (size_t i = 0; i + 256 <= x.size(); i += 256) { e.params[P_DIVISION] = (i / 48000 / 3) % 7; e.process(&x[i], &x[i], l.data(), r.data(), 256); for (float q : l) pk = std::isfinite(q) ? std::max(pk, fabsf(q)) : 1e9; }
        char s[99]; snprintf(s, 99, "bounded at maximum settings: peak %.1f", pk); check(pk < 30, s);    // +18 dB is 8x; the loop itself must not grow
        e.params[P_TAIL] = 0; e.params[P_FADER] = 0; pk = 0;
        for (int i = 0; i < 400; i++) { e.process(&x[i * 256], &x[i * 256], l.data(), r.data(), 256); if (i > 200) for (float q : l) pk = std::max(pk, fabsf(q)); }
        check(pk < 1e-4, "fader down is silent with tail off");
    }
    {   // The EQ is in the loop: each repeat passes through it once more, and the first echo has exactly its curve.
        Engine e; e.prepare(SR); const int n = 1 << 16; std::vector<float> x(n), l(n), r(n);
        x[100] = 1;
        e.params[P_FADER] = 100; e.params[P_FEEDBACK] = 50; e.params[P_PINGPONG] = 0; e.params[P_HOLD] = 1; e.params[P_TAP_BPM] = 120; e.params[P_DIVISION] = 0;
        for (int b = 0; b < kBands; b++) e.params[bandParam(b, F_ON)] = 0;
        e.params[bandParam(2, F_ON)] = 1; e.params[bandParam(2, F_FREQ)] = 1000; e.params[bandParam(2, F_GAIN)] = 12; e.params[bandParam(2, F_Q)] = 2;
        for (int i = 0; i < n; i += 256) e.process(&x[i], &x[i], &l[i], &r[i], 256);
        const int d = 6000;    // 1/16 at 120 BPM
        auto at = [&](int from, double f) { double re = 0, im = 0; for (int i = from; i < from + d; i++) { double o = 2 * M_PI * f * (i - from) / SR; re += l[i] * cos(o); im -= l[i] * sin(o); } return 20 * log10(hypot(re, im) + 1e-12); };
        double first = at(100 + d - 50, 1000) - at(100 + d - 50, 100), second = at(100 + 2 * d - 50, 1000) - at(100 + 2 * d - 50, 100);
        char s[120]; snprintf(s, 120, "bell +12 dB in the loop: first echo %+.1f dB, second %+.1f dB (want +12, +24)", first, second);
        check(fabs(first - 12) < 0.5 && fabs(second - 24) < 1, s);
    }
    printf("%d failures\n", failures); return failures;
}
