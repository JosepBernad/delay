#pragma once
// Audio engine: live tempo tracker plus tempo-synced delay. Plain C++, no platform code,
// no locks and no allocation after prepare(), so it is safe on the audio thread.
#include <algorithm>
#include <atomic>
#include <cmath>
#include <vector>
#include "Params.h"

struct Biquad {
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
    void reset() { z1 = z2 = 0; }
    inline double tick(double x) {
        double y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }
    void set(double B0, double B1, double B2, double A0, double A1, double A2) {
        b0 = B0 / A0; b1 = B1 / A0; b2 = B2 / A0; a1 = A1 / A0; a2 = A2 / A0;
    }
    static double w(double f, double sr) { return 2 * M_PI * std::min(f, sr * 0.45) / sr; }
    void lowpass(double f, double sr, double q = M_SQRT1_2) {
        double o = w(f, sr), c = cos(o), al = sin(o) / (2 * q);
        set((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al);
    }
    void highpass(double f, double sr, double q = M_SQRT1_2) {
        double o = w(f, sr), c = cos(o), al = sin(o) / (2 * q);
        set((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al);
    }
    void peak(double f, double db, double q, double sr) {
        double A = pow(10, db / 40), o = w(f, sr), c = cos(o), al = sin(o) / (2 * q);
        set(1 + al * A, -2 * c, 1 - al * A, 1 + al / A, -2 * c, 1 - al / A);
    }
    void shelf(double f, double db, bool high, double sr, double q = M_SQRT1_2) {
        double A = pow(10, db / 40), o = w(f, sr), al = sin(o) / (2 * q), s = 2 * sqrt(A) * al;
        double c = high ? -cos(o) : cos(o), sg = high ? -1 : 1;
        set(A * ((A + 1) - (A - 1) * c + s), sg * 2 * A * ((A - 1) - (A + 1) * c), A * ((A + 1) - (A - 1) * c - s),
            (A + 1) + (A - 1) * c + s, sg * -2 * ((A - 1) + (A + 1) * c), (A + 1) + (A - 1) * c - s);
    }
    // Notch mixed with the dry signal: depth 1 is a full notch, 0 lets everything through.
    void notch(double f, double q, double depth, double sr) {
        double o = w(f, sr), c = cos(o), al = sin(o) / (2 * q), a0 = 1 + al, a2 = 1 - al;
        set(a0 + (1 - a0) * depth, -2 * c, a2 + (1 - a2) * depth, a0, -2 * c, a2);
    }
    void copyCoefficients(const Biquad& o) { b0 = o.b0; b1 = o.b1; b2 = o.b2; a1 = o.a1; a2 = o.a2; }
    // |H| at the angle whose cos and sin are given, and those of twice that angle.
    double magnitude(double c1, double s1, double c2, double s2) const {
        double nr = b0 + b1 * c1 + b2 * c2, ni = b1 * s1 + b2 * s2, dr = 1 + a1 * c1 + a2 * c2, di = a1 * s1 + a2 * s2;
        return sqrt((nr * nr + ni * ni) / std::max(1e-30, dr * dr + di * di));
    }
    double magnitudeAt(double f, double sr) const { double o = 2 * M_PI * f / sr; return magnitude(cos(o), sin(o), cos(2 * o), sin(2 * o)); }
};

// One EQ band as the filters see it. amount fades a band in and out (0 off, 1 on) without clicks.
struct BandShape { int type = T_BELL, slope = 0; double freq = 1000, gain = 0, q = 0.71, amount = 1; };

// Writes the biquads of one band and returns how many (0: the band changes nothing).
// The plugin window and the phone page draw the curve from these same formulas.
inline int designBand(const BandShape& b, double sr, Biquad* out) {
    if (b.amount <= 0) return 0;
    const double q = std::clamp(b.q, 0.1, 18.0), g = b.gain * b.amount;
    switch (b.type) {
        case T_BELL: if (fabs(g) < 1e-3) return 0; out[0].peak(b.freq, g, q, sr); return 1;
        case T_LOW_SHELF: case T_HIGH_SHELF:
            if (fabs(g) < 1e-3) return 0;
            out[0].shelf(b.freq, g, b.type == T_HIGH_SHELF, sr, std::min(q, 4.0)); return 1;
        case T_NOTCH: out[0].notch(b.freq, q, b.amount, sr); return 1;
        case T_LOW_CUT: case T_HIGH_CUT: {
            // Butterworth stages; Q sets the resonance of the sharpest one, like an analog cut.
            static const double kButter[kSlopes][4] = {{M_SQRT1_2}, {0.5412, 1.3066}, {0.5098, 0.6013, 0.9000, 2.5629}};
            const int s = std::clamp(b.slope, 0, kSlopes - 1), n = 1 << s;
            const bool low = b.type == T_LOW_CUT;
            // Off moves the corner out of the audible range before the band goes away.
            const double edge = low ? 10 : 30000, f = exp(log(edge) + (log(b.freq) - log(edge)) * b.amount);
            for (int i = 0; i < n; i++) {
                double qi = kButter[s][i] * (i == n - 1 ? q / M_SQRT1_2 : 1);
                if (low) out[i].highpass(f, sr, qi); else out[i].lowpass(f, sr, qi);
            }
            return n;
        }
    }
    return 0;
}

// Follows the beat of whatever is playing. Onsets (mostly the low end, so the kick leads)
// feed two running autocorrelations: a slow one that decides which tempo it is, and a fast
// one that follows small pitch-fader moves precisely.
class TempoTracker {
public:
    static constexpr double kMinBpm = 78, kMaxBpm = 180;

    void prepare(double sr) {
        hop = std::max(1, (int)lround(sr / 500));
        fe = sr / hop;
        lagMin = (int)(fe * 60 / kMaxBpm) - 4;
        lagMax = (int)(fe * 60 / kMinBpm * 4) + 8;
        n = lagMax + 8;
        lp1.lowpass(120, sr); lp2.lowpass(120, sr); hp.highpass(5000, sr);
        relL = exp(-1 / (0.050 * sr)); relH = exp(-1 / (0.020 * sr)); relK = exp(-1 / (0.120 * sr));
        c1.highpass(1200, sr); c2.lowpass(4500, sr);
        reset();
    }
    void reset() {
        lp1.reset(); lp2.reset(); hp.reset();
        ring.assign(n * 2, 0.f); slow.assign(lagMax + 1, 0.f); fast.assign(lagMax + 1, 0.f);
        envL = envH = prevL = prevH = mean = slow0 = fast0 = 0;
        avgL = avgH = 1e-4;
        std::fill(smooth, smooth + 5, 0.0);
        count = pos = frames = challenger = 0;
        beats = fixedBpm = run = envK = envC = lastK = lastC = riseL = riseC = lastHit = 0; avgC = 1e-4; c1.reset(); c2.reset(); std::fill(fold, fold + kFold, 0.f);
        period = trusted = 0; conf = 0; locked = false; following = false;
    }

    inline void tick(double x) {
        double l = fabs(lp2.tick(lp1.tick(x))), h = fabs(hp.tick(x));
        envL = l > envL ? l : envL * relL;
        envH = h > envH ? h : envH * relH;
        envK = l > envK ? l : envK * relK;
        const double click = fabs(c2.tick(c1.tick(x)));
        envC = click > envC ? click : envC * relH;
        if (++count >= hop) { count = 0; frame(); }
    }

    // Start again from a tempo the user tapped; the music then refines or corrects it.
    void hint(double bpm) {
        if (bpm < kMinBpm || bpm > kMaxBpm) return;
        period = trusted = 60 * fe / bpm; locked = true; challenger = 0;
    }
    // Beats counted since the start, whole numbers falling on the kick. Only drives the visual click.
    double beats = 0, fixedBpm = 0;
    void syncBeat() { beats = std::ceil(beats); std::fill(fold, fold + kFold, 0.f); }

    double bpm() const { return period > 0 ? 60 * fe / period : 0; }
    bool hasTempo() const { return locked; }
    bool isFollowing() const { return following; }

private:
    int hop = 96, lagMin = 0, lagMax = 0, n = 0, count = 0, pos = 0, frames = 0, challenger = 0;
    double fe = 500, relL = 0, relH = 0, envL = 0, envH = 0, prevL = 0, prevH = 0, avgL = 0, avgH = 0, mean = 0;
    static constexpr int kFold = 48;
    float fold[kFold] = {};
    double run = 0, envK = 0, envC = 0, avgC = 1e-4, lastK = 0, lastC = 0, riseL = 0, riseC = 0, lastHit = 0, relK = 0;
    Biquad c1, c2;
    double slow0 = 0, fast0 = 0, period = 0, trusted = 0, conf = 0, smooth[5] = {};
    bool locked = false, following = false;
    Biquad lp1, lp2, hp;
    std::vector<float> ring, slow, fast;

    void frame() {
        double k = 1 / (3 * fe);
        avgL = std::max(1e-4, avgL + (envL - avgL) * k);
        avgH = std::max(1e-4, avgH + (envH - avgH) * k);
        double l = log1p(4 * envL / avgL), h = log1p(4 * envH / avgH);
        double onset = std::max(0.0, l - prevL) + 0.2 * std::max(0.0, h - prevH);
        // Fold the low onsets over one beat: the strongest spot is the kick, even with a busy bass line.
        const double step = (fixedBpm > 0 ? fixedBpm : period > 0 ? bpm() : 124) / 60 / fe;
        run += step; beats += step;
        // A kick is a low hit with a click on top, both at once. A bass note lacks the click and a hat
        // lacks the low end, so the product of the two rises picks the kick.
        avgC += (envC - avgC) * k;
        riseL = riseL * 0.85 + std::max(0.0, (envK - lastK) / avgL);
        riseC = riseC * 0.85 + std::max(0.0, (envC - lastC) / std::max(1e-4, avgC));
        lastK = envK; lastC = envC;
        const double hit = std::min(riseL, 4.0) * (0.15 + riseC / (riseC + 1));
        fold[(int)((run - floor(run)) * kFold) % kFold] += (float)std::max(0.0, hit - lastHit);
        lastHit = hit;
        if (frames % 25 == 0) alignBeat();
        prevL = l; prevH = h;
        for (int i = 4; i > 0; i--) smooth[i] = smooth[i - 1];
        smooth[0] = onset;
        double s = (smooth[0] + 2 * smooth[1] + 3 * smooth[2] + 2 * smooth[3] + smooth[4]) / 9;
        mean += (s - mean) / (2 * fe);
        float v = (float)(s - mean);

        ring[pos] = ring[pos + n] = v;
        const float* now = &ring[pos + n];
        const float ks = (float)(1 / (4.0 * fe)), kf = (float)(1 / (1.2 * fe));
        slow0 += (v * v - slow0) * ks;
        fast0 += (v * v - fast0) * kf;
        for (int lag = lagMin; lag <= lagMax; lag++) {
            float p = v * now[-lag];
            slow[lag] += (p - slow[lag]) * ks;
            fast[lag] += (p - fast[lag]) * kf;
        }
        pos = (pos + 1) % n;
        frames++;
        if (frames % 25 == 0) estimate();
    }

    void alignBeat() {
        double total = 0, best = 0; int top = -1;
        for (float& f : fold) { f *= (float)exp(-25 / (2.5 * fe)); total += f; }
        if (total < 0.5) return;                       // nothing playing: keep counting
        const double here = run - beats;               // where we think the kick is
        for (int i = 0; i < kFold; i++) {
            double v = fold[(i + kFold - 1) % kFold] + 2 * fold[i] + fold[(i + 1) % kFold];
            double d = (i + 0.5) / kFold - here; d -= round(d);
            if (fabs(d) < 0.08) v *= 1.25;             // only a clearly stronger hit moves the click
            if (v > best) { best = v; top = i; }
        }
        if (best < 0.35 * total) return;
        double w = 0, c = 0;
        for (int k = -2; k <= 2; k++) { double v = fold[(top + k + kFold) % kFold]; w += v; c += v * k; }
        double off = (top + 0.5 + c / w) / kFold - here; off -= round(off);
        if (fixedBpm > 0 && fabs(off) > 0.15) return;   // the user tapped where the beat is: respect it
        beats -= off * 0.2;
    }
    static double at(const std::vector<float>& a, double i) {
        int k = (int)i; double t = i - k;
        if (k < 1 || k + 2 >= (int)a.size()) return 0;
        double p0 = a[k - 1], p1 = a[k], p2 = a[k + 1], p3 = a[k + 2];
        return p1 + 0.5 * t * (p2 - p0 + t * (2 * p0 - 5 * p1 + 4 * p2 - p3 + t * (3 * (p1 - p2) + p3 - p0)));
    }
    static double score(const std::vector<float>& a, double T) {
        return (at(a, T) + at(a, 2 * T) + at(a, 3 * T) + at(a, 4 * T)) / 4;
    }
    double weighted(double T) const {
        double o = log2(60 * fe / T / 126) / 0.7;
        return score(slow, T) * exp(-0.5 * o * o);
    }

    void estimate() {
        following = false;
        if (frames < 2.5 * fe || slow0 < 1e-7) return;

        double best = 0, bestT = 0;
        for (double T = fe * 60 / kMaxBpm; T <= fe * 60 / kMinBpm; T += 0.5) {
            double s = weighted(T);
            if (s > best) { best = s; bestT = T; }
        }
        double strength = best / slow0;
        const double ratio = locked ? bestT / period : 1;
        const bool octave = fabs(ratio - 2) < 0.05 || fabs(ratio - 0.5) < 0.0125;   // never flip to double or half mid-set
        if (!locked) {
            if (strength < 0.22) return;
            period = bestT; locked = true; challenger = 0;
        } else if (!octave && fabs(ratio - 1) > 0.018 && strength > 0.22 && best > 1.12 * weighted(period)) {
            // A clearly better tempo must win for a while before we jump (a new track, not a fill).
            if (++challenger >= 16) { period = bestT; trusted = 0; challenger = 0; }
        } else challenger = 0;

        double fb = -1, fT = period, step = period * 0.0004;
        if (fast0 > slow0 * 0.02)
            for (int i = -50; i <= 50; i++) {
                double T = period + i * step, s = score(fast, T);
                if (s > fb) { fb = s; fT = T; }
            }
        conf = fb / std::max(fast0, 1e-12);
        if (conf < 0.3 || fabs(fT - period) > 49 * step) {
            // Breakdown: the last moments before losing the beat are unreliable, so go back to
            // the last tempo we were sure about and hold it.
            if (trusted > 0) period += (trusted - period) * 0.2;
            return;
        }
        period += (fT - period) * (conf > 0.45 ? 0.35 : 0.06);
        if (conf > 0.45) trusted = trusted > 0 ? trusted + (period - trusted) * 0.25 : period;
        following = true;
    }
};

class Engine {
public:
    std::atomic<float> params[P_COUNT];
    std::atomic<float> shownBpm{0}, meterIn{0}, meterOut{0};
    std::atomic<float> echoSeconds{0.5f};     // delay time, for display
    std::atomic<float> pulse{0};              // 0 at every echo, rising to 1 just before the next
    std::atomic<bool> following{false}, tapped{false};
    // Last kScope samples of the music coming in [0] and of the echoes going out [1], for the analyzer.
    static constexpr int kScope = 8192;
    std::atomic<float> scope[2][kScope];
    std::atomic<uint32_t> scopeAt{0};

    Engine() { for (int i = 0; i < P_COUNT; i++) params[i] = kParams[i].def; }

    void prepare(double sampleRate) {
        sr = sampleRate;
        size = 1; while (size < sr * 4.2) size <<= 1;     // longest echo: 4 beats at 78 BPM is 3.1 s
        for (auto& b : buf) b.assign(size, 0.f);
        preSize = 1; while (preSize < sr * 0.3) preSize <<= 1;
        for (auto& b : pre) b.assign(preSize, 0.f);
        tracker.prepare(sr);
        grid.clear();
        for (int i = 0; i < 160; i++) {
            double o = 2 * M_PI * 15 * pow(22000 / 15., i / 159.) / sr;
            if (o >= M_PI) break;
            grid.insert(grid.end(), {cos(o), sin(o), cos(2 * o), sin(2 * o)});
        }
        reset();
    }
    void reset() {
        for (auto& b : buf) std::fill(b.begin(), b.end(), 0.f);
        for (auto& b : pre) std::fill(b.begin(), b.end(), 0.f);
        for (auto& c : ch) for (auto& band : c.eq) for (Biquad& q : band) q.reset();
        for (auto& v : scope) for (auto& x : v) x.store(0, std::memory_order_relaxed);
        std::fill(stages, stages + kBands, 0);
        fresh = true; loopLimit = 0.97;
        tracker.reset();
        w = 0; fade = 1; delay = oldDelay = 0; gain = -1;
        heldBpm = 0;
    }

    // In-place safe. Mono input is read twice (inL == inR); outR may be null for mono.
    void process(const float* inL, const float* inR, float* outL, float* outR, int frames) {
        if (buf[0].empty()) return;
        const bool ping = params[P_PINGPONG] > 0.5f, dry = params[P_DRY] > 0.5f, tail = params[P_TAIL] > 0.5f;
        const double fader = params[P_FADER] / 100.0, target = fader * fader * 1.41;
        const double fbTarget = params[P_FEEDBACK] / 100.0 * 0.97;
        const double kGain = 1 - exp(-1 / (0.012 * sr));
        if (gain < 0) { gain = target; fb = fbTarget; tailMix = tail; dryMix = dry; pingMix = ping; preNow = params[P_PREDELAY] * sr / 1000; }
        updateFilters();
        float peakIn = 0, peakOut = 0;

        for (int i = 0; i < frames; i++) {
            double l = inL[i], r = inR[i];
            if (!std::isfinite(l)) l = 0;
            if (!std::isfinite(r)) r = 0;
            tracker.tick(0.5 * (l + r));
            if ((i & 31) == 0) updateTime();

            gain += (target - gain) * kGain;
            fb += (fbTarget - fb) * kGain;
            tailMix += ((tail ? 1 : 0) - tailMix) * kGain;
            dryMix += ((dry ? 1 : 0) - dryMix) * kGain;
            pingMix += ((ping ? 1 : 0) - pingMix) * kGain;
            preNow += (params[P_PREDELAY].load(std::memory_order_relaxed) * sr / 1000 - preNow) * kGain * 0.2;

            // "Deixa cua" on: the fader feeds the delay, so echoes ring out when it comes down.
            // Off: the fader is the output level and cuts the echoes at once.
            const double send = 1 + (gain - 1) * tailMix, level = gain + (1 - gain) * tailMix;

            pre[0][w & (preSize - 1)] = (float)(l * send);
            pre[1][w & (preSize - 1)] = (float)(r * send);
            double xl = read(pre[0], preSize, preNow), xr = read(pre[1], preSize, preNow);

            glide();
            double el = read(buf[0], size, delay), er = read(buf[1], size, delay);
            if (fade < 1) {
                double a = read(buf[0], size, oldDelay), b = read(buf[1], size, oldDelay);
                double g = 0.5 - 0.5 * cos(M_PI * fade);
                el = a + (el - a) * g; er = b + (er - b) * g;
                fade = std::min(1.0, fade + 1 / (0.04 * sr));
            }
            el = equalize(ch[0], el);
            er = equalize(ch[1], er);
            const double loop = std::min(fb, loopLimit);

            // Ping-pong: everything enters on the left and each repeat swaps sides.
            double mono = 0.5 * (xl + xr);
            double il = xl + (mono - xl) * pingMix, ir = xr * (1 - pingMix);
            double bl = el + (er - el) * pingMix, br = er + (el - er) * pingMix;
            buf[0][w & (size - 1)] = (float)(il + soft(bl * loop));
            buf[1][w & (size - 1)] = (float)(ir + soft(br * loop));
            w++;

            double ol = el * level, orr = er * level;
            scope[0][scopeNext & (kScope - 1)].store((float)(0.5 * (l + r)), std::memory_order_relaxed);
            scope[1][scopeNext & (kScope - 1)].store((float)(0.5 * (ol + orr)), std::memory_order_relaxed);
            scopeNext++;
            peakIn = std::max(peakIn, (float)std::max(fabs(l), fabs(r)));
            peakOut = std::max(peakOut, (float)std::max(fabs(ol), fabs(orr)));
            ol += l * dryMix; orr += r * dryMix;
            if (outR) { outL[i] = (float)ol; outR[i] = (float)orr; }
            else outL[i] = (float)(0.5 * (ol + orr) * (1 + pingMix));
        }
        const float decay = (float)exp(-frames / (0.25 * sr));
        meterIn = std::max(peakIn, meterIn * decay);
        meterOut = std::max(peakOut, meterOut * decay);
        scopeAt.store(scopeNext, std::memory_order_release);
    }

    double currentDelaySeconds() const { return delay / sr; }
    double sampleRate() const { return sr; }

private:
    struct Channel { Biquad eq[kBands][4]; } ch[2];
    BandShape shape[kBands];
    int stages[kBands] = {};
    bool fresh = true;
    double loopLimit = 0.97;
    uint32_t scopeNext = 0;
    std::vector<double> grid;          // cos and sin of w and 2w at log-spaced frequencies
    TempoTracker tracker;
    std::vector<float> buf[2], pre[2];
    double sr = 48000, delay = 0, oldDelay = 0, goal = 0, fade = 1, gain = -1, fb = 0, heldBpm = 0;
    double tailMix = 0, dryMix = 0, pingMix = 0, preNow = 0;
    size_t size = 0, preSize = 0, w = 0;

    static double soft(double x) { // transparent below 0.8, never above 1.2
        double a = fabs(x);
        if (a <= 0.8) return x;
        return copysign(0.8 + 0.4 * tanh((a - 0.8) / 0.4), x);
    }
    double read(const std::vector<float>& b, size_t n, double d) const {
        d = std::clamp(d, 0.0, (double)n - 4);
        size_t k = (size_t)d, m = n - 1; double t = d - k;
        double p1 = b[(w - k) & m], p2 = b[(w - k - 1) & m];
        if (k < 1) return p1 + (p2 - p1) * t;
        double p0 = b[(w - k + 1) & m], p3 = b[(w - k - 2) & m];
        return p1 + 0.5 * t * (p2 - p0 + t * (2 * p0 - 5 * p1 + 4 * p2 - p3 + t * (3 * (p1 - p2) + p3 - p0)));
    }
    void updateTime() {
        double bpm = tracker.hasTempo() ? tracker.bpm() : 0;
        if (params[P_HOLD] > 0.5f) bpm = heldBpm = params[P_TAP_BPM];
        else if (heldBpm > 0) { tracker.hint(heldBpm); heldBpm = 0; if (tracker.hasTempo()) bpm = tracker.bpm(); }
        shownBpm = (float)bpm;
        following = tracker.isFollowing();
        if (bpm <= 0) bpm = 124;
        int d = std::clamp((int)lround(params[P_DIVISION]), 0, kDivisionCount - 1);
        goal = kDivisionBeats[d] * 60 / bpm * sr;
        echoSeconds = (float)(goal / sr);
        tracker.fixedBpm = heldBpm;
        if (tapped.exchange(false)) tracker.syncBeat();
        const double echoes = tracker.beats / kDivisionBeats[d];
        pulse = (float)(echoes - floor(echoes));
        if (delay <= 0) delay = goal;
        // Small drift glides inaudibly; a real change crossfades, so it never sounds like a tape.
        if (fade >= 1 && fabs(goal - delay) > 0.012 * sr) { oldDelay = delay; delay = goal; fade = 0; }
    }
    inline void glide() {
        double d = goal - delay;
        if (fade >= 1 && fabs(d) < 0.012 * sr) delay += std::clamp(d * 0.0002, -0.003, 0.003);
    }
    inline double equalize(Channel& c, double x) {
        for (int b = 0; b < kBands; b++) for (int k = 0; k < stages[b]; k++) x = c.eq[b][k].tick(x);
        return x;
    }
    // Moves every band a step toward its parameters (once per block, so knobs never zip),
    // then rebuilds the filters and the feedback limit if anything moved.
    void updateFilters() {
        bool changed = fresh;
        auto approach = [&](double& v, double to, bool logScale, double close) {
            if (fresh || v == to) { changed |= v != to; v = to; return; }
            double next = logScale ? v * pow(to / v, 0.3) : v + (to - v) * 0.3;
            v = fabs(next - to) < close ? to : next; changed = true;
        };
        for (int b = 0; b < kBands; b++) {
            auto p = [&](int f) { return (double)params[bandParam(b, f)].load(std::memory_order_relaxed); };
            BandShape& s = shape[b];
            int type = std::clamp((int)lround(p(F_TYPE)), 0, kBandTypes - 1), slope = std::clamp((int)lround(p(F_SLOPE)), 0, kSlopes - 1);
            if (type != s.type || slope != s.slope) { s.type = type; s.slope = slope; changed = true; }
            approach(s.amount, p(F_ON) > 0.5 ? 1 : 0, false, 0.01);
            approach(s.freq, std::clamp(p(F_FREQ), 20.0, 20000.0), true, 0.002 * s.freq);
            approach(s.gain, std::clamp(p(F_GAIN), -40.0, 40.0), false, 0.01);
            approach(s.q, std::clamp(p(F_Q), 0.1, 18.0), true, 0.002 * s.q);
        }
        fresh = false;
        if (!changed) return;
        for (int b = 0; b < kBands; b++) {
            Biquad made[4];
            int n = designBand(shape[b], sr, made);
            for (auto& c : ch) for (int k = 0; k < n; k++) {
                if (k >= stages[b]) c.eq[b][k].reset();
                c.eq[b][k].copyCoefficients(made[k]);
            }
            stages[b] = n;
        }
        // A boost inside the loop must never make the echoes grow: the loudest frequency of the
        // curve, times the feedback, stays below 0.97. Only very high feedback is ever held back.
        auto gainAt = [&](double c1, double s1, double c2, double s2) {
            double m = 1;
            for (int b = 0; b < kBands; b++) for (int k = 0; k < stages[b]; k++) m *= ch[0].eq[b][k].magnitude(c1, s1, c2, s2);
            return m;
        };
        double most = 1;
        for (size_t i = 0; i + 3 < grid.size(); i += 4) most = std::max(most, gainAt(grid[i], grid[i + 1], grid[i + 2], grid[i + 3]));
        for (auto& s : shape) {
            double o = 2 * M_PI * std::min(s.freq, sr * 0.45) / sr;
            most = std::max(most, gainAt(cos(o), sin(o), cos(2 * o), sin(2 * o)));
        }
        loopLimit = 0.97 / most;
    }
};
