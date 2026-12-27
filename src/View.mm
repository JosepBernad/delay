// Plugin window. One custom-drawn view: every control is a rectangle with a parameter id,
// plus the EQ graph, where the bands are points to drag over a live analyzer.
#import <AudioUnit/AUCocoaUIView.h>
#import <Cocoa/Cocoa.h>
#import <CoreImage/CoreImage.h>
#include "Plugin.h"

// Objective-C classes are global to the host process, so the names must be unique to this plugin.
// The number changes whenever the window changes, so an old copy loaded in the same host cannot clash.
@interface JoBeDJDelayView_3 : NSView
- (instancetype)initWithUnit:(AudioUnit)unit plugin:(Plugin*)plugin;
@end
@interface JoBeDJDelayFactory_3 : NSObject <AUCocoaUIBase>
@end
extern "C" const char* const kDJDelayViewFactory = "JoBeDJDelayFactory_3";

static NSColor* rgb(int h, double a = 1) { return [NSColor colorWithSRGBRed:(h >> 16 & 255) / 255. green:(h >> 8 & 255) / 255. blue:(h & 255) / 255. alpha:a]; }
static const int kBandColor[kBands] = {0xe8735a, 0xf2c14e, 0x8fd16a, 0x4fc3c9, 0x7a9cf5, 0xc58af0};

// FADER, SWITCH...: a parameter with a fixed id. CHIP picks a band; TYPE, SLOPE, BAND_ON and BAND_VALUE
// act on the band picked, with the field in `step`.
// MIDI opens the assignment mode, where a click picks what the next MIDI control moved will drive.
enum Shape { FADER, SWITCH, STEP, TAP, VALUE, MIDI, MIDI_RESET, CHIP, TYPE, SLOPE, BAND_ON, BAND_VALUE };
struct Control { Shape shape; int id; NSRect box; int step; };

// The left column has the order of the controller: four switches, and a fader below each one.
static const int kStrips = 4;
static const int kStripFader[kStrips] = {P_BAND + 0 * kBandFields + F_FREQ, P_BAND + 5 * kBandFields + F_FREQ, P_FEEDBACK, P_FADER};
static const int kStripSwitch[kStrips] = {P_HOLD, P_PINGPONG, P_TAIL, P_DRY};
static const double kTravelEdge = 15, kTravel = 394;       // room at each end of a fader, and how far its handle goes
static const int kInk = 0x1b1a20, kPaper = 0xf3f3f5, kHot = 0xf2c14e, kCall = 0xd2491f;     // kCall: asks for attention
static const double kRight = 318;           // where the rest of the window begins
static const NSRect kGraph = {{kRight, 176}, {644, 250}};
static const NSRect kTempo = {{kRight, 15}, {246, 96}};
static const double kRangeDb = 20, kLowHz = 20, kHighHz = 20000;
static const int kFft = 4096;

static NSString* hz(double v) { return v >= 1000 ? [NSString stringWithFormat:v >= 10000 ? @"%.1f kHz" : @"%.2f kHz", v / 1000] : [NSString stringWithFormat:@"%.0f Hz", v]; }
static NSString* text(int id, double v) {
    switch (kParams[id].kind) {
        case K_PERCENT: return [NSString stringWithFormat:@"%.0f %%", v];
        case K_HZ: return hz(v);
        case K_DB: return [NSString stringWithFormat:@"%+.1f dB", v];
        case K_MS: return [NSString stringWithFormat:@"%.0f ms", v];
        case K_Q: return [NSString stringWithFormat:@"%.2f", v];
        default: return @"";
    }
}
static double xOf(double f) { return kGraph.origin.x + log(f / kLowHz) / log(kHighHz / kLowHz) * kGraph.size.width; }
static double freqAt(double x) { return kLowHz * pow(kHighHz / kLowHz, (x - kGraph.origin.x) / kGraph.size.width); }
static double yOf(double db) { return NSMidY(kGraph) - db / kRangeDb * kGraph.size.height / 2; }
static double dbAt(double y) { return (NSMidY(kGraph) - y) / (kGraph.size.height / 2) * kRangeDb; }

// Radix-2 FFT in place, n a power of two; tw holds cos and sin of -2 pi k / n for k < n / 2.
static void fft(float* re, float* im, int n, const float* tw) {
    for (int i = 1, j = 0; i < n; i++) {
        int bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) { std::swap(re[i], re[j]); std::swap(im[i], im[j]); }
    }
    for (int len = 2; len <= n; len <<= 1) {
        const int step = n / len;
        for (int i = 0; i < n; i += len)
            for (int k = 0; k < len / 2; k++) {
                const float cr = tw[2 * k * step], ci = tw[2 * k * step + 1];
                float* r2 = &re[i + k + len / 2]; float* i2 = &im[i + k + len / 2];
                const float vr = *r2 * cr - *i2 * ci, vi = *r2 * ci + *i2 * cr;
                *r2 = re[i + k] - vr; *i2 = im[i + k] - vi; re[i + k] += vr; im[i + k] += vi;
            }
    }
}

@implementation JoBeDJDelayView_3 {
    AudioUnit _unit; Plugin* _p; std::shared_ptr<std::atomic<bool>> _alive;
    std::vector<Control> _controls; int _active; double _start, _startValue;
    double _lastTap; NSTimer* _timer; NSImage* _qr; NSString* _url; int _ticks;
    int _sel, _hover, _drag, _menuBand; NSPoint _dragFrom; double _dragFreq, _dragGain, _dragQ; bool _dragQOnly;
    bool _assign; std::vector<double> _shown;
    std::vector<float> _spec[2], _window, _re, _im, _twiddle; uint32_t _lastScope;
}
- (instancetype)initWithUnit:(AudioUnit)unit plugin:(Plugin*)plugin {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 986, 560)])) return nil;
    _unit = unit; _p = plugin; _alive = plugin->alive; _active = -1; _sel = 0; _hover = -1; _drag = -1;
    for (int i = 0; i < kStrips; i++) {
        _controls.push_back({FADER, kStripFader[i], NSMakeRect(24 + i * 68, 76, 58, kTravel + 2 * kTravelEdge), 0});
        _controls.push_back({SWITCH, kStripSwitch[i], NSMakeRect(24 + i * 68, 15, 58, 28), 0});
    }
    for (int i = 0; i < kDivisionCount; i++) _controls.push_back({STEP, P_DIVISION, NSMakeRect(kRight + i * 93, 128, 86, 32), i});
    for (int i = 0; i < kBands; i++) _controls.push_back({CHIP, P_BAND, NSMakeRect(kRight + i * 42, 438, 36, 36), i});
    for (int t = 0; t < kBandTypes; t++) _controls.push_back({TYPE, P_BAND, NSMakeRect(kRight + 264 + t * 40, 438, 36, 36), t});
    _controls.push_back({SLOPE, P_BAND, NSMakeRect(kRight + 510, 438, 62, 36), F_SLOPE});
    _controls.push_back({BAND_ON, P_BAND, NSMakeRect(kRight + 578, 438, 66, 36), F_ON});
    int fields[] = {F_FREQ, F_GAIN, F_Q};
    for (int i = 0; i < 3; i++) _controls.push_back({BAND_VALUE, P_BAND, NSMakeRect(kRight + i * 164, 486, 152, 50), fields[i]});
    _controls.push_back({VALUE, P_PREDELAY, NSMakeRect(kRight + 492, 486, 152, 50), 0});
    _controls.push_back({TAP, P_HOLD, NSMakeRect(kRight + 256, 15, 84, 96), 0});
    _controls.push_back({MIDI, P_HOLD, NSMakeRect(kRight + 458, 84, 78, 27), 0});
    _controls.push_back({MIDI_RESET, P_HOLD, NSMakeRect(kRight + 358, 84, 92, 27), 0});
    for (auto& s : _spec) s.assign((size_t)kGraph.size.width, -200.f);
    _window.resize(kFft); _re.resize(kFft); _im.resize(kFft);
    for (int i = 0; i < kFft; i++) _window[i] = (float)(0.5 - 0.5 * cos(2 * M_PI * i / (kFft - 1)));
    for (int k = 0; k < kFft / 2; k++) { _twiddle.push_back((float)cos(-2 * M_PI * k / kFft)); _twiddle.push_back((float)sin(-2 * M_PI * k / kFft)); }
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
    [self refreshAddress];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)e { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)viewDidMoveToWindow {
    [_timer invalidate]; _timer = nil;
    if (!self.window) { [self setAssign:false]; return; }
    __weak JoBeDJDelayView_3* me = self;
    _timer = [NSTimer timerWithTimeInterval:1 / 30. repeats:YES block:^(NSTimer* t) { JoBeDJDelayView_3* s = me; if (!s) { [t invalidate]; return; } [s tick]; }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)dealloc { [_timer invalidate]; }
- (void)tick {
    if (!*_alive) { [_timer invalidate]; _timer = nil; return; }
    if (++_ticks % 60 == 0) [self refreshAddress];
    [self analyze];
    // The displays move all the time; the panel is drawn again only when something on it changed.
    std::vector<double> now = [self panelState];
    if (now != _shown) { _shown = std::move(now); self.needsDisplay = YES; return; }
    [self setNeedsDisplayInRect:kTempo];
    bool lit = false;
    for (auto& s : _spec) for (float v : s) lit |= v > -100;
    if (lit) [self setNeedsDisplayInRect:kGraph];
}
- (std::vector<double>)panelState {
    MidiInput& midi = MidiInput::shared();
    std::vector<double> s = {(double)_p->server.phones, (double)midi.learning, (double)midi.connected(), (double)[self tapLit], _p->engine.sampleRate()};
    for (auto& v : _p->engine.params) s.push_back(v);
    for (auto& k : _p->takeovers) { s.push_back(k.first); s.push_back(k.second.pos); s.push_back(k.second.sent); }
    for (auto& m : midi.map) { s.push_back(m.first.kind * 65536 + m.first.channel * 256 + m.first.number); s.push_back(m.second); }
    return s;
}
- (bool)tapLit { return NSProcessInfo.processInfo.systemUptime - _lastTap < 0.1; }
- (void)setAssign:(bool)on { if (_assign && *_alive) MidiInput::shared().learn(-1); _assign = on; self.needsDisplay = YES; }
- (void)refreshAddress {
    NSString* url = @(_p->server.url().c_str());
    if ([url isEqual:_url]) return;
    _url = url; _qr = nil; self.needsDisplay = YES;
    if (!url.length) return;
    CIFilter* f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [f setValue:[url dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
    [f setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage* im = [f.outputImage imageByApplyingTransform:CGAffineTransformMakeScale(8, 8)];
    if (!im) return;
    CGImageRef cg = [[CIContext context] createCGImage:im fromRect:im.extent];
    if (cg) { _qr = [[NSImage alloc] initWithCGImage:cg size:im.extent.size]; CGImageRelease(cg); }
}

// Spectrum of the music coming in and of the echoes, one value per pixel column, in dB with
// a 4.5 dB/octave tilt so that music reads roughly flat.
- (void)analyze {
    Engine& e = _p->engine;
    const uint32_t at = e.scopeAt.load(std::memory_order_acquire);
    const double sr = e.sampleRate() > 0 ? e.sampleRate() : 48000;
    const bool flowing = at != _lastScope; _lastScope = at;
    const int cols = (int)_spec[0].size();
    for (int s = 0; s < 2; s++) {
        if (!flowing) { for (float& v : _spec[s]) v -= 2.5f; continue; }
        for (int i = 0; i < kFft; i++) { _re[i] = e.scope[s][(at - kFft + i) & (Engine::kScope - 1)].load(std::memory_order_relaxed) * _window[i]; _im[i] = 0; }
        fft(_re.data(), _im.data(), kFft, _twiddle.data());
        auto power = [&](double bin) {
            int k = std::clamp((int)bin, 1, kFft / 2 - 2); double t = std::clamp(bin - k, 0., 1.);
            double a = _re[k] * _re[k] + _im[k] * _im[k], b = _re[k + 1] * _re[k + 1] + _im[k + 1] * _im[k + 1];
            return a + (b - a) * t;
        };
        const double norm = 16.0 / ((double)kFft * kFft);       // a full-scale sine reads 0 dB
        for (int x = 0; x < cols; x++) {
            double gx = kGraph.origin.x + x, f = freqAt(gx), k0 = freqAt(gx - 0.5) * kFft / sr, k1 = freqAt(gx + 0.5) * kFft / sr, p = 0;
            if (k1 - k0 < 1) p = power(f * kFft / sr);
            else for (int k = (int)k0; k <= (int)k1 && k < kFft / 2; k++) p = std::max(p, (double)(_re[k] * _re[k] + _im[k] * _im[k]));
            float db = (float)(10 * log10(p * norm + 1e-14) + 4.5 * log2(f / 1000));
            float& v = _spec[s][x];
            v += (db - v) * (db > v ? 0.6f : 0.15f);
        }
    }
}

- (void)text:(NSString*)s in:(NSRect)r size:(double)size weight:(NSFontWeight)w color:(NSColor*)c align:(NSTextAlignment)a {
    NSMutableParagraphStyle* p = [NSMutableParagraphStyle new]; p.alignment = a; p.lineBreakMode = NSLineBreakByTruncatingTail;
    [s drawInRect:r withAttributes:@{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:size weight:w], NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: p}];
}
- (void)fill:(NSRect)r radius:(double)k color:(NSColor*)c { [c setFill]; [[NSBezierPath bezierPathWithRoundedRect:r xRadius:k yRadius:k] fill]; }

- (double)param:(int)band field:(int)f { return _p->engine.params[bandParam(band, f)]; }
- (BandShape)shapeOf:(int)b {
    BandShape s;
    s.type = (int)lround([self param:b field:F_TYPE]); s.slope = (int)lround([self param:b field:F_SLOPE]);
    s.freq = [self param:b field:F_FREQ]; s.gain = [self param:b field:F_GAIN]; s.q = [self param:b field:F_Q];
    s.amount = [self param:b field:F_ON] > 0.5 ? 1 : 0;
    return s;
}
- (bool)isOn:(int)b { return [self param:b field:F_ON] > 0.5; }
- (NSPoint)nodeOf:(int)b {
    BandShape s = [self shapeOf:b];
    return NSMakePoint(xOf(s.freq), yOf(hasGain(s.type) ? s.gain : 0));
}
- (int)nodeAt:(NSPoint)m {
    if (!NSPointInRect(m, NSInsetRect(kGraph, -8, -8))) return -1;
    int best = -1; double near = 12;
    for (int i = 0; i < kBands; i++) {
        int b = (_sel + 1 + i) % kBands;     // the band picked is drawn on top, so it wins a tie
        if (![self isOn:b]) continue;
        NSPoint n = [self nodeOf:b]; double d = hypot(n.x - m.x, n.y - m.y);
        if (d <= near) { near = d; best = b; }
    }
    return best;
}

// Response in dB of one band (or of all, band -1) at every pixel column of the graph.
- (std::vector<double>)curve:(int)band {
    const double sr = _p->engine.sampleRate() > 0 ? _p->engine.sampleRate() : 48000;
    std::vector<double> db((size_t)kGraph.size.width, 0);
    for (int b = 0; b < kBands; b++) {
        if (band >= 0 && b != band) continue;
        Biquad q[4]; int n = designBand([self shapeOf:b], sr, q);
        for (size_t x = 0; x < db.size(); x++) {
            double f = std::min(freqAt(kGraph.origin.x + x), sr * 0.499), m = 1;
            double o = 2 * M_PI * f / sr, c1 = cos(o), s1 = sin(o), c2 = cos(2 * o), s2 = sin(2 * o);
            for (int k = 0; k < n; k++) m *= q[k].magnitude(c1, s1, c2, s2);
            db[x] += 20 * log10(std::max(m, 1e-9));
        }
    }
    return db;
}
// skipFlat leaves out the stretches at 0 dB, so a band's own line shows only where it acts.
- (NSBezierPath*)line:(const std::vector<double>&)db skipFlat:(bool)skipFlat {
    NSBezierPath* p = [NSBezierPath bezierPath]; bool pen = false;
    for (size_t x = 0; x < db.size(); x++) {
        bool flat = skipFlat && fabs(db[x]) < 0.05 && (x == 0 || fabs(db[x - 1]) < 0.05) && (x + 1 == db.size() || fabs(db[x + 1]) < 0.05);
        NSPoint pt = NSMakePoint(kGraph.origin.x + x, std::clamp(yOf(db[x]), kGraph.origin.y - 4, NSMaxY(kGraph) + 4));
        if (flat) pen = false;
        else if (pen) [p lineToPoint:pt];
        else { [p moveToPoint:pt]; pen = true; }
    }
    return p;
}
- (NSBezierPath*)closed:(NSBezierPath*)p to:(double)y {
    NSBezierPath* c = [p copy];
    [c lineToPoint:NSMakePoint(NSMaxX(kGraph), y)]; [c lineToPoint:NSMakePoint(kGraph.origin.x, y)]; [c closePath];
    return c;
}
// The shape of a band type, drawn from its real response, as the icon on its button.
- (void)icon:(int)type in:(NSRect)r color:(NSColor*)c {
    BandShape s; s.type = type; s.gain = 12; s.q = type == T_NOTCH ? 2 : 1; s.freq = 632; s.slope = 1;
    Biquad q[4]; int n = designBand(s, 48000, q);
    NSBezierPath* p = [NSBezierPath bezierPath]; p.lineWidth = 1.8; p.lineJoinStyle = NSLineJoinStyleRound; p.lineCapStyle = NSLineCapStyleRound;
    for (int i = 0; i <= 24; i++) {
        double f = 20 * pow(1000, i / 24.), m = 1;
        for (int k = 0; k < n; k++) m *= q[k].magnitudeAt(f, 48000);
        double db = std::clamp(20 * log10(std::max(m, 1e-6)), -16., 16.);
        NSPoint pt = NSMakePoint(r.origin.x + r.size.width * i / 24, NSMidY(r) - db / 16 * r.size.height / 2);
        if (i) [p lineToPoint:pt]; else [p moveToPoint:pt];
    }
    [c setStroke]; [p stroke];
}

- (void)drawGraph {
    NSColor *ink = rgb(kInk), *dim = rgb(kInk, 0.5), *grid = rgb(0xededf1);
    [self fill:kGraph radius:12 color:NSColor.whiteColor];
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:kGraph xRadius:12 yRadius:12] addClip];
    const double top = kGraph.origin.y, bottom = NSMaxY(kGraph);
    for (double f : {30., 40., 50., 60., 70., 80., 90., 100., 200., 300., 400., 500., 600., 700., 800., 900., 1000., 2000., 3000., 4000., 5000., 6000., 7000., 8000., 9000., 10000.}) {
        bool major = f == 100 || f == 1000 || f == 10000;
        [(major ? rgb(0xdadae0) : grid) setFill]; NSRectFill(NSMakeRect(round(xOf(f)), top, 1, kGraph.size.height));
    }
    for (int db = -18; db <= 18; db += 6) {
        [(db ? grid : rgb(0xc6c6ce)) setFill]; NSRectFill(NSMakeRect(kGraph.origin.x, round(yOf(db)), kGraph.size.width, 1));
        if (db) [self text:[NSString stringWithFormat:@"%+d", db] in:NSMakeRect(NSMaxX(kGraph) - 34, yOf(db) - 14, 28, 13) size:9.5 weight:NSFontWeightRegular color:dim align:NSTextAlignmentRight];
    }
    for (double f : {50., 100., 200., 500., 1000., 2000., 5000., 10000.})
        [self text:f >= 1000 ? [NSString stringWithFormat:@"%.0fk", f / 1000] : [NSString stringWithFormat:@"%.0f", f] in:NSMakeRect(xOf(f) + 3, bottom - 16, 40, 13) size:9.5 weight:NSFontWeightRegular color:dim align:NSTextAlignmentLeft];

    // Analyzer: 0 dB at the top, -90 dB at the bottom. Music in (grey) and echoes out (yellow).
    for (int s = 0; s < 2; s++) {
        std::vector<double> y(_spec[s].size());
        NSBezierPath* p = [NSBezierPath bezierPath];
        for (size_t x = 0; x < y.size(); x++) {
            NSPoint pt = NSMakePoint(kGraph.origin.x + x, std::clamp(top + (-_spec[s][x] - 6) / 90 * kGraph.size.height, top, bottom + 2));
            if (x) [p lineToPoint:pt]; else [p moveToPoint:pt];
        }
        [(s ? rgb(kHot, 0.3) : rgb(0x8d86a0, 0.16)) setFill]; [[self closed:p to:bottom + 2] fill];
        if (s) { p.lineWidth = 1; [rgb(0xd79c1c, 0.8) setStroke]; [p stroke]; }
    }

    // Each band on its own, the one picked filled, and the whole curve on top.
    for (int b = 0; b < kBands; b++) {
        if (![self isOn:b]) continue;
        std::vector<double> db = [self curve:b];
        if (b == _sel) { [rgb(kBandColor[b], 0.2) setFill]; [[self closed:[self line:db skipFlat:false] to:yOf(0)] fill]; }
        NSBezierPath* p = [self line:db skipFlat:true];
        p.lineWidth = b == _sel ? 1.8 : 1.2; [[rgb(kBandColor[b]) blendedColorWithFraction:0.15 ofColor:ink] setStroke]; [p stroke];
    }
    NSBezierPath* all = [self line:[self curve:-1] skipFlat:false];
    [rgb(kInk, 0.03) setFill]; [[self closed:all to:yOf(0)] fill];
    all.lineWidth = 2.4; all.lineJoinStyle = NSLineJoinStyleRound; [ink setStroke]; [all stroke];

    for (int i = 0; i < kBands; i++) {
        int b = (_sel + 1 + i) % kBands;
        if (![self isOn:b]) continue;
        NSPoint n = [self nodeOf:b];
        if (b == _sel || b == _hover || b == _drag) {
            [rgb(kInk, b == _sel ? 1 : 0.35) setStroke];
            NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(n.x - 11, n.y - 11, 22, 22)]; ring.lineWidth = 2; [ring stroke];
        }
        [rgb(kBandColor[b]) setFill]; [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(n.x - 8, n.y - 8, 16, 16)] fill];
        [self text:[NSString stringWithFormat:@"%d", b + 1] in:NSMakeRect(n.x - 8, n.y - 7, 16, 14) size:10 weight:NSFontWeightBold color:rgb(0x1b1a20) align:NSTextAlignmentCenter];
    }
    // A hardware fader that has not reached its band's frequency yet.
    for (int b = 0; b < kBands; b++) {
        const double w = [self isOn:b] ? [self waiting:bandParam(b, F_FREQ)] : -1;
        if (w < 0) continue;
        NSBezierPath* p = [NSBezierPath bezierPath]; const double x = xOf(fromUnit(bandParam(b, F_FREQ), w)), dash[] = {4, 4};
        [p moveToPoint:NSMakePoint(x, top)]; [p lineToPoint:NSMakePoint(x, bottom)]; [p setLineDash:dash count:2 phase:0];
        p.lineWidth = 1.5; [rgb(kCall) setStroke]; [p stroke];
    }
    int shown = _drag >= 0 ? _drag : _hover;
    if (shown >= 0 && [self isOn:shown]) {
        BandShape s = [self shapeOf:shown]; NSPoint n = [self nodeOf:shown];
        NSString* t = hasGain(s.type) ? [NSString stringWithFormat:@"%@   %+.1f dB   Q %.2f", hz(s.freq), s.gain, s.q] : [NSString stringWithFormat:@"%@   Q %.2f", hz(s.freq), s.q];
        NSRect r = NSMakeRect(std::clamp(n.x - 90, kGraph.origin.x + 6, NSMaxX(kGraph) - 186), n.y > top + 50 ? n.y - 42 : n.y + 20, 180, 22);
        [self fill:r radius:8 color:ink];
        [self text:t in:NSInsetRect(r, 4, 3) size:11.5 weight:NSFontWeightSemibold color:NSColor.whiteColor align:NSTextAlignmentCenter];
    }
    int on = 0; for (int b = 0; b < kBands; b++) on += [self isOn:b];
    [self text:on < kBands ? @"Doble clic: afegeix una banda.  Arrossega: freqüència i guany.  Roda: Q." : @"Arrossega: freqüència i guany.  Roda o Opció: Q.  Clic dret: tipus."
            in:NSMakeRect(kGraph.origin.x + 12, top + 8, 460, 14) size:10.5 weight:NSFontWeightRegular color:dim align:NSTextAlignmentLeft];
    [NSGraphicsContext restoreGraphicsState];
    [self frame:kGraph radius:12 width:1 color:rgb(kInk, 0.1)];
}

// What a MIDI control assigned here would move, or -1.
- (int)targetOf:(const Control&)c {
    if (c.shape == TAP) return kMidiTap;
    if (c.shape == MIDI || c.shape == MIDI_RESET || c.shape == CHIP) return -1;
    return c.shape >= TYPE ? bandParam(_sel, c.shape == TYPE ? F_TYPE : c.step) : c.id;
}
// Where the hardware fader is while it has not reached the value yet, 0 to 1, or -1.
- (double)waiting:(int)id {
    auto k = _p->takeovers.find(id);
    if (k == _p->takeovers.end() || k->second.pos < 0) return -1;
    const double now = toUnit(id, _p->engine.params[id]);
    return k->second.holds(now) || fabs(k->second.pos - now) <= 0.01 ? -1 : k->second.pos;
}
- (void)drawAssign {
    MidiInput& midi = MidiInput::shared(); NSColor *ink = rgb(kInk), *dim = rgb(kInk, 0.6), *tie = rgb(0x0a7f88), *call = rgb(kCall);
    [self card:kGraph radius:12 color:NSColor.whiteColor];
    const double x = kGraph.origin.x + 20, y = kGraph.origin.y + 16;
    [self text:midi.learning >= 0 ? @"Ara mou el fader o l'interruptor que vulguis fer servir" : @"Clica un control i després mou un fader o un interruptor"
            in:NSMakeRect(x, y, 600, 20) size:15 weight:NSFontWeightSemibold color:midi.learning >= 0 ? call : ink align:NSTextAlignmentLeft];
    [self text:midi.connected() ? @"Clic dret: treu l'assignació.  Amb els números 1 a 6 tries la banda de l'EQ." : @"No hi ha cap controlador MIDI connectat."
            in:NSMakeRect(x, y + 24, 600, 16) size:11.5 weight:NSFontWeightRegular color:dim align:NSTextAlignmentLeft];
    int i = 0;
    for (auto& m : midi.map) {
        if (i >= 16) break;
        NSRect r = NSMakeRect(x + i / 8 * 305, y + 58 + i % 8 * 21, 295, 17); i++;
        [self text:@(m.first.label().c_str()) in:NSMakeRect(r.origin.x, r.origin.y, 56, 17) size:12 weight:NSFontWeightSemibold color:tie align:NSTextAlignmentLeft];
        [self text:m.second == kMidiTap ? @"Tap" : @(kParams[m.second].name) in:NSMakeRect(r.origin.x + 60, r.origin.y, 110, 17) size:12 weight:NSFontWeightRegular color:ink align:NSTextAlignmentLeft];
        [self text:@(m.first.device.c_str()) in:NSMakeRect(r.origin.x + 174, r.origin.y, 118, 17) size:11 weight:NSFontWeightRegular color:dim align:NSTextAlignmentLeft];
    }
    for (auto& c : _controls) {
        const int target = [self targetOf:c];
        if (target < 0 || ((c.shape == STEP || c.shape == TYPE) && c.step)) continue;
        NSRect b = c.box;
        if (c.shape == STEP || c.shape == TYPE) for (auto& o : _controls) if (o.shape == c.shape) b = NSUnionRect(b, o.box);     // one list, one frame
        const bool picked = midi.learning == target;
        NSBezierPath* p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, -1, -1) xRadius:c.shape == FADER ? 13 : c.shape == SWITCH ? 15 : 9 yRadius:c.shape == FADER ? 13 : c.shape == SWITCH ? 15 : 9];
        p.lineWidth = picked ? 3.5 : 2; [(picked ? call : tie) setStroke]; [p stroke];
        const MidiControl* m = controlOf(midi.map, target);
        if (!picked && !m) continue;
        NSString* t = picked ? @"Mou-lo" : @(m->label().c_str());
        NSRect tag = NSMakeRect(NSMidX(b) - 24, b.origin.y + (c.shape == FADER ? 8 : c.shape == SWITCH ? 6 : -8), 48, 15);
        [self fill:tag radius:7 color:picked ? call : tie];
        [self text:t in:NSOffsetRect(tag, 0, 1) size:10 weight:NSFontWeightBold color:NSColor.whiteColor align:NSTextAlignmentCenter];
    }
}

// The look: white cards on a very light grey, dark ink, and yellow for whatever is on.
- (void)frame:(NSRect)r radius:(double)k width:(double)w color:(NSColor*)c {
    NSBezierPath* p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, w / 2, w / 2) xRadius:k yRadius:k]; p.lineWidth = w; [c setStroke]; [p stroke];
}
- (void)card:(NSRect)r radius:(double)k color:(NSColor*)c { [self fill:r radius:k color:c]; [self frame:r radius:k width:1 color:rgb(kInk, 0.1)]; }
- (void)key:(NSRect)b on:(bool)on enabled:(bool)use { [self card:b radius:8 color:on ? rgb(kHot, use ? 1 : 0.4) : rgb(0xffffff, use ? 1 : 0.4)]; }
- (void)drawFader:(const Control&)c {
    const int id = c.id, band = id >= P_BAND ? (id - P_BAND) / kBandFields : -1;
    const double v = _p->engine.params[id], n = std::clamp(toUnit(id, v), 0., 1.);
    const NSRect b = c.box; const double low = NSMaxY(b) - kTravelEdge, y = low - n * kTravel;
    // A band's fader is named after what the band does now, and dims when the band is off.
    const bool live = band < 0 || [self isOn:band];
    NSString* name = band >= 0 ? @(kBandTypeNames[[self shapeOf:band].type]) : @(kParams[id].name);
    // The Delay is the one played live, so it alone gets a solid colour.
    NSColor* tint = band >= 0 ? rgb(kBandColor[band], live ? 0.45 : 0.15) : id == P_FADER ? rgb(kHot) : rgb(0x8d86a0, 0.4);
    [self fill:b radius:12 color:NSColor.whiteColor];
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:12 yRadius:12] addClip];
    [tint setFill]; if (n > 0) NSRectFillUsingOperation(NSMakeRect(b.origin.x, y, b.size.width, NSMaxY(b) - y), NSCompositingOperationSourceOver);
    [NSGraphicsContext restoreGraphicsState];
    [self frame:b radius:12 width:1 color:rgb(kInk, 0.1)];
    auto handle = [&](double at) { return NSMakeRect(b.origin.x + 6, at - 8, b.size.width - 12, 16); };
    [self fill:handle(y) radius:8 color:rgb(kInk, live ? 1 : 0.45)];
    [self fill:NSMakeRect(NSMidX(b) - 10, y - 1, 20, 2) radius:1 color:NSColor.whiteColor];
    // Dashed: where the hardware fader is, until it reaches the value.
    const double w = [self waiting:id];
    if (w >= 0) {
        NSBezierPath* p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(handle(low - w * kTravel), 1, 1) xRadius:7 yRadius:7]; const double dash[] = {4, 3};
        [p setLineDash:dash count:2 phase:0]; p.lineWidth = 2; [rgb(kCall) setStroke]; [p stroke];
    }
    [self text:text(id, v) in:NSMakeRect(b.origin.x - 5, NSMaxY(b) + 4, b.size.width + 10, 16) size:12.5 weight:NSFontWeightBold color:rgb(kInk, live ? 1 : 0.5) align:NSTextAlignmentCenter];
    [self text:name in:NSMakeRect(b.origin.x - 5, NSMaxY(b) + 20, b.size.width + 10, 15) size:11 weight:NSFontWeightMedium color:rgb(kInk, 0.6) align:NSTextAlignmentCenter];
}
- (void)drawSwitch:(const Control&)c {
    const NSRect b = c.box; const bool on = _p->engine.params[c.id] > 0.5; const double k = b.size.height - 8;
    [self fill:b radius:b.size.height / 2 color:on ? rgb(kHot) : rgb(0xdcdce1)];
    [self fill:NSMakeRect(on ? NSMaxX(b) - k - 4 : b.origin.x + 4, b.origin.y + 4, k, k) radius:k / 2 color:on ? rgb(kInk) : NSColor.whiteColor];
    [self text:@(kParams[c.id].name) in:NSMakeRect(b.origin.x - 5, NSMaxY(b) + 4, b.size.width + 10, 15) size:11 weight:NSFontWeightMedium color:rgb(kInk, on ? 1 : 0.6) align:NSTextAlignmentCenter];
}

- (void)drawRect:(NSRect)dirty {
    NSColor *ink = rgb(kInk), *dim = rgb(kInk, 0.6), *hot = rgb(kHot), *white = NSColor.whiteColor;
    [rgb(kPaper) setFill]; NSRectFill(self.bounds);
    if (!*_alive) return;
    Engine& e = _p->engine;
    // Tempo, with the visual click: it flashes on every echo and fades before the next.
    [self card:kTempo radius:12 color:white];
    const double bpm = e.shownBpm, glow = bpm > 0 ? exp(-4 * e.pulse) : 0, lx = kTempo.origin.x + 14;
    [self text:bpm > 0 ? [NSString stringWithFormat:@"%.1f", bpm] : @"--" in:NSMakeRect(lx - 2, 16, 160, 54) size:44 weight:NSFontWeightBold color:ink align:NSTextAlignmentLeft];
    [self text:@"BPM" in:NSMakeRect(lx + 142, 46, 40, 16) size:12 weight:NSFontWeightSemibold color:dim align:NSTextAlignmentLeft];
    [[rgb(0xe6e6ea) blendedColorWithFraction:glow ofColor:hot] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(NSMakeRect(NSMaxX(kTempo) - 40, 27, 28, 28), 4 - 4 * glow, 4 - 4 * glow)] fill];
    [self text:@(_p->statusText().c_str()) in:NSMakeRect(lx, 70, 218, 17) size:13 weight:NSFontWeightSemibold color:e.following ? ink : dim align:NSTextAlignmentLeft];
    // Input and output level, so it is obvious whether the DJ reaches the plugin.
    float levels[2] = {e.meterIn, e.meterOut};
    for (int i = 0; i < 2; i++) {
        double n = std::clamp((20 * log10(levels[i] + 1e-6) + 48) / 48, 0., 1.);
        [self fill:NSMakeRect(lx, 91 + i * 8, 218, 4) radius:2 color:rgb(0xe6e6ea)];
        if (n > 0.01) [self fill:NSMakeRect(lx, 91 + i * 8, 218 * n, 4) radius:2 color:i ? hot : rgb(0x9794a6)];
    }
    if (!_assign && [self needsToDrawRect:kGraph]) [self drawGraph];

    const BandShape sel = [self shapeOf:_sel];
    const bool selOn = [self isOn:_sel];
    for (auto& c : _controls) {
        const int id = c.shape >= TYPE ? bandParam(_sel, c.shape == TYPE ? F_TYPE : c.step) : c.shape == CHIP ? bandParam(c.step, F_ON) : c.id;
        double v = e.params[id]; NSRect b = c.box; NSString* name = @(kParams[id].name);
        if (![self needsToDrawRect:NSInsetRect(b, -6, c.shape == FADER || c.shape == SWITCH ? -40 : -3)]) continue;
        const NSRect line = NSMakeRect(b.origin.x, NSMidY(b) - 8, b.size.width, 18);
        if (c.shape == FADER) [self drawFader:c];
        else if (c.shape == SWITCH) [self drawSwitch:c];
        else if (c.shape == MIDI || c.shape == MIDI_RESET) {
            if (c.shape == MIDI_RESET && !_assign) continue;
            [self key:b on:c.shape == MIDI && _assign enabled:true];
            if (!_assign) [self fill:NSMakeRect(b.origin.x + 12, NSMidY(b) - 3.5, 7, 7) radius:3.5 color:MidiInput::shared().connected() ? hot : rgb(0xc9c9d0)];
            [self text:c.shape == MIDI_RESET ? @"Mapa inicial" : _assign ? @"Fet" : @"MIDI" in:NSMakeRect(b.origin.x + (_assign ? 0 : 10), b.origin.y + 5, b.size.width - (_assign ? 0 : 10), 16) size:12 weight:NSFontWeightSemibold color:ink align:NSTextAlignmentCenter];
        } else if (c.shape == CHIP) {
            const bool on = v > 0.5;
            [self card:b radius:8 color:on ? rgb(kBandColor[c.step]) : white];
            if (!on) [self fill:NSMakeRect(NSMidX(b) - 7, NSMaxY(b) - 9, 14, 3) radius:1.5 color:rgb(kBandColor[c.step])];
            if (c.step == _sel) [self frame:b radius:8 width:2 color:ink];
            [self text:[NSString stringWithFormat:@"%d", c.step + 1] in:NSOffsetRect(line, 0, on ? 0 : -2) size:14 weight:NSFontWeightBold color:rgb(kInk, on || c.step == _sel ? 1 : 0.6) align:NSTextAlignmentCenter];
        } else if (c.shape == TYPE) {
            const bool cur = sel.type == c.step;
            [self card:b radius:8 color:cur ? rgb(kBandColor[_sel], selOn ? 1 : 0.35) : white];
            [self icon:c.step in:NSInsetRect(b, 7, 10) color:rgb(kInk, cur ? 1 : 0.6)];
        } else if (c.shape == SLOPE) {
            const bool use = isCut(sel.type);
            [self key:b on:false enabled:use];
            [self text:[NSString stringWithFormat:@"%d dB", 12 << (int)lround(v)] in:line size:13 weight:NSFontWeightSemibold color:rgb(kInk, use ? 1 : 0.3) align:NSTextAlignmentCenter];
        } else if (c.shape == BAND_ON) {
            [self key:b on:selOn enabled:true];
            [self text:selOn ? @"Activa" : @"Apagada" in:line size:13 weight:NSFontWeightSemibold color:ink align:NSTextAlignmentCenter];
        } else if (c.shape == VALUE || c.shape == BAND_VALUE) {
            const bool use = c.shape == VALUE || c.step != F_GAIN || hasGain(sel.type), held = _active >= 0 && &_controls[_active] == &c;
            [self key:b on:false enabled:use];
            if (held) [self frame:b radius:8 width:2 color:ink];
            const double x = b.origin.x + 12;
            NSString* label = c.shape == VALUE ? name : c.step == F_FREQ ? @"Freqüència" : c.step == F_GAIN ? @"Guany" : @"Q";
            [self text:label in:NSMakeRect(x, b.origin.y + 7, 120, 14) size:11 weight:NSFontWeightMedium color:rgb(kInk, use ? 0.6 : 0.3) align:NSTextAlignmentLeft];
            [self text:use ? text(id, v) : @"-" in:NSMakeRect(x, b.origin.y + 23, 120, 20) size:15 weight:NSFontWeightBold color:rgb(kInk, !use ? 0.3 : selOn || c.shape == VALUE ? 1 : 0.5) align:NSTextAlignmentLeft];
        } else {
            [self key:b on:c.shape == STEP ? lround(v) == c.step : [self tapLit] enabled:true];
            [self text:c.shape == STEP ? @(kDivisionNames[c.step]) : @"Tap" in:line size:c.shape == TAP ? 15 : 13 weight:NSFontWeightSemibold color:ink align:NSTextAlignmentCenter];
        }
    }
    if (_assign) [self drawAssign];
    const NSRect q = NSMakeRect(kRight + 548, 15, 96, 96);
    if (![self needsToDrawRect:NSUnionRect(q, NSMakeRect(kRight + 344, 15, 180, 60))]) return;
    const int phones = _p->server.phones; const double px = kRight + 354, pw = 182;
    [self text:phones ? @"Mòbil connectat" : @"Control amb el mòbil" in:NSMakeRect(px, 18, pw, 16) size:12 weight:NSFontWeightSemibold color:ink align:NSTextAlignmentRight];
    [self card:q radius:12 color:white];
    if (_qr) {
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationNone;
        [_qr drawInRect:NSInsetRect(q, 7, 7) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        [NSGraphicsContext restoreGraphicsState];
        [self text:[_url substringFromIndex:7] in:NSMakeRect(px, 36, pw, 16) size:10.5 weight:NSFontWeightRegular color:dim align:NSTextAlignmentRight];
        [self text:@"La mateixa wifi" in:NSMakeRect(px, 53, pw, 16) size:11 weight:NSFontWeightRegular color:dim align:NSTextAlignmentRight];
    } else [self text:@"Sense wifi" in:NSMakeRect(q.origin.x, NSMidY(q) - 8, q.size.width, 18) size:12 weight:NSFontWeightRegular color:dim align:NSTextAlignmentCenter];
}

- (void)send:(char)a id:(int)i value:(double)v { if (*_alive) _p->edit(a, i, (float)v); self.needsDisplay = YES; }
- (void)set:(int)i to:(double)v { [self send:'b' id:i value:0]; [self send:'s' id:i value:v]; [self send:'e' id:i value:0]; }
- (void)dragIds:(char)a {
    for (int f : {F_FREQ, F_GAIN, F_Q})
        if (_dragQOnly == (f == F_Q)) [self send:a id:bandParam(_drag, f) value:0];
}
- (void)assignAt:(NSPoint)m remove:(bool)remove {
    MidiInput& midi = MidiInput::shared(); self.needsDisplay = YES;
    for (auto& c : _controls) {
        if (!NSPointInRect(m, c.box)) continue;
        if (c.shape == MIDI) { [self setAssign:false]; return; }
        if (c.shape == MIDI_RESET) { midi.restoreDefaults(); return; }
        if (c.shape == CHIP) { _sel = c.step; midi.learn(-1); return; }
        const int target = [self targetOf:c];
        if (remove) midi.forget(target); else midi.learn(midi.learning == target ? -1 : target);
        return;
    }
    midi.learn(-1);
}
- (void)mouseDown:(NSEvent*)ev {
    if (!*_alive) return;
    NSPoint m = [self convertPoint:ev.locationInWindow fromView:nil];
    if (_assign) { [self assignAt:m remove:false]; return; }
    if (NSPointInRect(m, NSInsetRect(kGraph, -8, -8))) {
        int hit = [self nodeAt:m];
        if (hit >= 0) {
            _sel = hit;
            if (ev.clickCount == 2) { [self set:bandParam(hit, F_ON) to:0]; return; }
            _drag = hit; _dragFrom = m; _dragQOnly = ev.modifierFlags & NSEventModifierFlagOption;
            _dragFreq = [self param:hit field:F_FREQ]; _dragGain = [self param:hit field:F_GAIN]; _dragQ = [self param:hit field:F_Q];
            [self dragIds:'b'];
        } else if (ev.clickCount == 2 && NSPointInRect(m, kGraph)) {
            // A new bell where the click is, in the first band that is off.
            for (int b = 0; b < kBands; b++) {
                if ([self isOn:b]) continue;
                [self set:bandParam(b, F_TYPE) to:T_BELL];
                [self set:bandParam(b, F_FREQ) to:std::clamp(freqAt(m.x), 20., 20000.)];
                [self set:bandParam(b, F_GAIN) to:std::clamp(dbAt(m.y), (double)-kMaxGainDb, (double)kMaxGainDb)];
                [self set:bandParam(b, F_Q) to:1];
                [self set:bandParam(b, F_ON) to:1];
                _sel = b; break;
            }
        }
        self.needsDisplay = YES;
        return;
    }
    for (size_t k = 0; k < _controls.size(); k++) {
        Control& c = _controls[k];
        if (!NSPointInRect(m, c.box)) continue;
        if (c.shape == MIDI) { [self setAssign:true]; return; }
        if (c.shape == MIDI_RESET) return;
        if (c.shape == CHIP) { if (_sel == c.step || ev.clickCount == 2) [self set:bandParam(c.step, F_ON) to:[self isOn:c.step] ? 0 : 1]; _sel = c.step; self.needsDisplay = YES; return; }
        if (c.shape == TYPE) { [self set:bandParam(_sel, F_TYPE) to:c.step]; if (![self isOn:_sel]) [self set:bandParam(_sel, F_ON) to:1]; return; }
        if (c.shape == SLOPE) { if (isCut([self shapeOf:_sel].type)) [self set:bandParam(_sel, F_SLOPE) to:((int)lround([self param:_sel field:F_SLOPE]) + 1) % kSlopes]; return; }
        if (c.shape == BAND_ON) { [self set:bandParam(_sel, F_ON) to:[self isOn:_sel] ? 0 : 1]; return; }
        const int id = c.shape == BAND_VALUE ? bandParam(_sel, c.step) : c.id;
        if (c.shape == BAND_VALUE && c.step == F_GAIN && !hasGain([self shapeOf:_sel].type)) return;
        double v = _p->engine.params[id];
        if (c.shape == TAP) { double d = ev.timestamp - _lastTap; _lastTap = ev.timestamp; _p->tap(d > 2 ? 0 : d); self.needsDisplay = YES; return; }
        if (c.shape == SWITCH) { if (id == P_HOLD) _p->setAutomatic(v > 0.5); else [self set:id to:v > 0.5 ? 0 : 1]; self.needsDisplay = YES; return; }
        if (c.shape == FADER && id >= P_BAND) _sel = (id - P_BAND) / kBandFields;
        if (c.shape == STEP || ev.clickCount == 2) {
            double to = c.shape == STEP ? c.step : kParams[id].def;
            if (ev.clickCount == 2 && c.shape == BAND_VALUE && c.step == F_GAIN) to = 0;
            [self set:id to:to];
        } else { _active = (int)k; _start = m.y; _startValue = toUnit(id, v); [self send:'b' id:id value:0]; }
        return;
    }
}
- (int)activeId { Control& c = _controls[_active]; return c.shape == BAND_VALUE ? bandParam(_sel, c.step) : c.id; }
- (void)mouseDragged:(NSEvent*)ev {
    NSPoint m = [self convertPoint:ev.locationInWindow fromView:nil];
    const double fine = ev.modifierFlags & NSEventModifierFlagShift ? 0.2 : 1;
    if (_drag >= 0) {
        double dx = (m.x - _dragFrom.x) * fine, dy = (m.y - _dragFrom.y) * fine;
        if (_dragQOnly) { [self send:'s' id:bandParam(_drag, F_Q) value:std::clamp(_dragQ * exp(-dy * 0.02), 0.1, 18.)]; return; }
        [self send:'s' id:bandParam(_drag, F_FREQ) value:std::clamp(freqAt(xOf(_dragFreq) + dx), 20., 20000.)];
        if (hasGain([self shapeOf:_drag].type)) [self send:'s' id:bandParam(_drag, F_GAIN) value:std::clamp(dbAt(yOf(_dragGain) + dy), (double)-kMaxGainDb, (double)kMaxGainDb)];
        return;
    }
    if (_active < 0) return;
    Control& c = _controls[_active];
    double range = (c.shape == FADER ? kTravel : 160) / fine;
    _startValue = std::clamp(_startValue + (_start - m.y) / range, -0.2, 1.2); _start = m.y;
    [self send:'s' id:[self activeId] value:fromUnit([self activeId], _startValue)];
}
- (void)mouseUp:(NSEvent*)ev {
    if (_drag >= 0) { [self dragIds:'e']; _drag = -1; }
    if (_active >= 0) [self send:'e' id:[self activeId] value:0];
    _active = -1; self.needsDisplay = YES;
}
- (void)mouseMoved:(NSEvent*)ev { int h = [self nodeAt:[self convertPoint:ev.locationInWindow fromView:nil]]; if (h != _hover) { _hover = h; self.needsDisplay = YES; } }
- (void)mouseExited:(NSEvent*)ev { _hover = -1; self.needsDisplay = YES; }
- (void)scrollWheel:(NSEvent*)ev {
    NSPoint m = [self convertPoint:ev.locationInWindow fromView:nil];
    if (_assign || !NSPointInRect(m, kGraph)) return;
    int b = [self nodeAt:m]; if (b < 0) b = _sel;
    if (![self isOn:b]) return;
    _sel = b;
    double d = ev.hasPreciseScrollingDeltas ? ev.scrollingDeltaY * 0.01 : ev.scrollingDeltaY * 0.08;
    [self set:bandParam(b, F_Q) to:std::clamp([self param:b field:F_Q] * exp(d), 0.1, 18.)];
}
- (void)rightMouseDown:(NSEvent*)ev {
    if (!*_alive) return;
    if (_assign) { [self assignAt:[self convertPoint:ev.locationInWindow fromView:nil] remove:true]; return; }
    int b = [self nodeAt:[self convertPoint:ev.locationInWindow fromView:nil]];
    if (b < 0) return;
    _sel = _menuBand = b;
    NSMenu* menu = [NSMenu new]; menu.autoenablesItems = NO;
    BandShape s = [self shapeOf:b];
    for (int t = 0; t < kBandTypes; t++) {
        NSMenuItem* i = [menu addItemWithTitle:@(kBandTypeNames[t]) action:@selector(pick:) keyEquivalent:@""];
        i.target = self; i.tag = 100 + t; i.state = s.type == t ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (isCut(s.type)) {
        [menu addItem:NSMenuItem.separatorItem];
        for (int k = 0; k < kSlopes; k++) {
            NSMenuItem* i = [menu addItemWithTitle:@(kSlopeNames[k]) action:@selector(pick:) keyEquivalent:@""];
            i.target = self; i.tag = 200 + k; i.state = s.slope == k ? NSControlStateValueOn : NSControlStateValueOff;
        }
    }
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem* off = [menu addItemWithTitle:@"Treu la banda" action:@selector(pick:) keyEquivalent:@""]; off.target = self; off.tag = 300;
    [NSMenu popUpContextMenu:menu withEvent:ev forView:self];
}
- (void)pick:(NSMenuItem*)i {
    if (!*_alive) return;
    if (i.tag >= 300) [self set:bandParam(_menuBand, F_ON) to:0];
    else if (i.tag >= 200) [self set:bandParam(_menuBand, F_SLOPE) to:i.tag - 200];
    else [self set:bandParam(_menuBand, F_TYPE) to:i.tag - 100];
}
@end

@implementation JoBeDJDelayFactory_3
- (unsigned)interfaceVersion { return 0; }
- (NSString*)description { return @"Jota Delay"; }
- (NSView*)uiViewForAudioUnit:(AudioUnit)unit withSize:(NSSize)size {
    Plugin* p = nullptr; UInt32 s = sizeof p;
    if (AudioUnitGetProperty(unit, kDJDelayInstance, kAudioUnitScope_Global, 0, &p, &s) || !p) return nil;
    p->listen();
    return [[JoBeDJDelayView_3 alloc] initWithUnit:unit plugin:p];
}
@end
