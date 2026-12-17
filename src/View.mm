// Plugin window. One custom-drawn view: every control is a rectangle with a parameter id.
#import <AudioUnit/AUCocoaUIView.h>
#import <Cocoa/Cocoa.h>
#import <CoreImage/CoreImage.h>
#include "Plugin.h"

// Objective-C classes are global to the host process, so the names must be unique to this plugin.
@interface JoBeDJDelayView_1 : NSView
- (instancetype)initWithUnit:(AudioUnit)unit plugin:(Plugin*)plugin;
@end
@interface JoBeDJDelayFactory_1 : NSObject <AUCocoaUIBase>
@end
extern "C" const char* const kDJDelayViewFactory = "JoBeDJDelayFactory_1";

static NSColor* rgb(int h) { return [NSColor colorWithSRGBRed:(h >> 16 & 255) / 255. green:(h >> 8 & 255) / 255. blue:(h & 255) / 255. alpha:1]; }
enum Shape { FADER, KNOB, BUTTON, STEP, TAP, AUTO };
struct Control { Shape shape; int id; NSRect box; int step; };

static double toUnit(int id, double v) { auto& p = kParams[id]; return p.kind == K_HZ ? log(v / p.min) / log(p.max / p.min) : (v - p.min) / (p.max - p.min); }
static double fromUnit(int id, double n) { auto& p = kParams[id]; n = std::clamp(n, 0., 1.); return p.kind == K_HZ ? p.min * pow(p.max / p.min, n) : p.min + n * (p.max - p.min); }
static NSString* text(int id, double v) {
    switch (kParams[id].kind) {
        case K_PERCENT: return [NSString stringWithFormat:@"%.0f %%", v];
        case K_HZ: return v >= 1000 ? [NSString stringWithFormat:@"%.1f kHz", v / 1000] : [NSString stringWithFormat:@"%.0f Hz", v];
        case K_DB: return [NSString stringWithFormat:@"%+.1f dB", v];
        case K_MS: return [NSString stringWithFormat:@"%.0f ms", v];
        default: return @"";
    }
}

@implementation JoBeDJDelayView_1 {
    AudioUnit _unit; Plugin* _p; std::shared_ptr<std::atomic<bool>> _alive;
    std::vector<Control> _controls; int _active; double _start, _startValue;
    double _lastTap; NSTimer* _timer; NSImage* _qr; NSString* _url; int _ticks;
}
- (instancetype)initWithUnit:(AudioUnit)unit plugin:(Plugin*)plugin {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 780, 400)])) return nil;
    _unit = unit; _p = plugin; _alive = plugin->alive; _active = -1;
    _controls.push_back({FADER, P_FADER, NSMakeRect(24, 118, 84, 258), 0});
    _controls.push_back({FADER, P_FEEDBACK, NSMakeRect(124, 118, 60, 258), 0});
    for (int i = 0; i < kDivisionCount; i++) _controls.push_back({STEP, P_DIVISION, NSMakeRect(212 + i * 51, 118, 47, 32), i});
    int knobs[] = {P_HIGHPASS, P_LOWPASS, P_PREDELAY, P_EQ_LOW, P_EQ_MID, P_EQ_HIGH};
    for (int i = 0; i < 6; i++) _controls.push_back({KNOB, knobs[i], NSMakeRect(212 + (i % 3) * 119, 166 + (i / 3) * 86, 115, 80), 0});
    int sw[] = {P_TAIL, P_PINGPONG, P_DRY};
    for (int i = 0; i < 3; i++) _controls.push_back({BUTTON, sw[i], NSMakeRect(212 + i * 119, 344, 115, 32), 0});
    _controls.push_back({TAP, P_HOLD, NSMakeRect(392, 26, 96, 44), 0});
    _controls.push_back({AUTO, P_HOLD, NSMakeRect(494, 26, 71, 44), 0});
    [self refreshAddress];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)e { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)viewDidMoveToWindow {
    [_timer invalidate]; _timer = nil;
    if (!self.window) return;
    __weak JoBeDJDelayView_1* me = self;
    _timer = [NSTimer timerWithTimeInterval:1 / 30. repeats:YES block:^(NSTimer* t) { JoBeDJDelayView_1* s = me; if (!s) { [t invalidate]; return; } [s tick]; }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)dealloc { [_timer invalidate]; }
- (void)tick {
    if (!*_alive) { [_timer invalidate]; _timer = nil; return; }
    if (++_ticks % 60 == 0) [self refreshAddress];
    self.needsDisplay = YES;
}
- (void)refreshAddress {
    NSString* url = @(_p->server.url().c_str());
    if ([url isEqual:_url]) return;
    _url = url; _qr = nil;
    if (!url.length) return;
    CIFilter* f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [f setValue:[url dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
    [f setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage* im = [f.outputImage imageByApplyingTransform:CGAffineTransformMakeScale(8, 8)];
    if (!im) return;
    CGImageRef cg = [[CIContext context] createCGImage:im fromRect:im.extent];
    if (cg) { _qr = [[NSImage alloc] initWithCGImage:cg size:im.extent.size]; CGImageRelease(cg); }
}
- (void)text:(NSString*)s in:(NSRect)r size:(double)size weight:(NSFontWeight)w color:(NSColor*)c align:(NSTextAlignment)a {
    NSMutableParagraphStyle* p = [NSMutableParagraphStyle new]; p.alignment = a; p.lineBreakMode = NSLineBreakByTruncatingTail;
    [s drawInRect:r withAttributes:@{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:size weight:w], NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: p}];
}
- (void)fill:(NSRect)r radius:(double)k color:(NSColor*)c { [c setFill]; [[NSBezierPath bezierPathWithRoundedRect:r xRadius:k yRadius:k] fill]; }

- (void)drawRect:(NSRect)dirty {
    NSColor *bg = rgb(0x1b1a20), *panel = rgb(0x2d2b35), *ink = rgb(0xeeeae2), *dim = rgb(0xa7a2b0), *hot = rgb(0xf2c14e), *cool = rgb(0x8d86a0);
    [bg setFill]; NSRectFill(self.bounds);
    if (!*_alive) return;
    Engine& e = _p->engine;
    double bpm = e.shownBpm;
    [self text:bpm > 0 ? [NSString stringWithFormat:@"%.1f", bpm] : @"--" in:NSMakeRect(22, 18, 170, 64) size:50 weight:NSFontWeightBold color:ink align:NSTextAlignmentLeft];
    // Visual click: flashes on every echo and fades before the next.
    double glow = bpm > 0 ? exp(-4 * e.pulse) : 0;
    [[panel blendedColorWithFraction:glow ofColor:hot] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(NSMakeRect(172, 35, 28, 28), 4 - 4 * glow, 4 - 4 * glow)] fill];
    [self text:@"BPM" in:NSMakeRect(212, 26, 60, 18) size:13 weight:NSFontWeightSemibold color:dim align:NSTextAlignmentLeft];
    [self text:@(_p->statusText().c_str()) in:NSMakeRect(212, 46, 174, 22) size:16 weight:NSFontWeightSemibold color:e.following ? hot : dim align:NSTextAlignmentLeft];
    // Input and output level, so it is obvious whether the DJ reaches the plugin.
    float levels[2] = {e.meterIn, e.meterOut};
    for (int i = 0; i < 2; i++) {
        double n = std::clamp((20 * log10(levels[i] + 1e-6) + 48) / 48, 0., 1.);
        [self fill:NSMakeRect(212, 82 + i * 10, 353, 4) radius:2 color:panel];
        if (n > 0.01) [self fill:NSMakeRect(212, 82 + i * 10, 353 * n, 4) radius:2 color:i ? hot : cool];
    }
    for (auto& c : _controls) {
        double v = e.params[c.id], n = toUnit(c.id, v); NSRect b = c.box; NSString* name = @(kParams[c.id].name);
        if (c.shape == FADER) {
            [self text:name in:NSMakeRect(b.origin.x - 10, b.origin.y - 20, b.size.width + 20, 16) size:12 weight:NSFontWeightSemibold color:ink align:NSTextAlignmentCenter];
            [self fill:b radius:10 color:rgb(0x26242d)];
            [NSGraphicsContext saveGraphicsState];
            [[NSBezierPath bezierPathWithRoundedRect:b xRadius:10 yRadius:10] addClip];
            double y = NSMaxY(b) - n * b.size.height;
            [(c.id == P_FADER ? hot : cool) setFill]; NSRectFill(NSMakeRect(b.origin.x, y, b.size.width, n * b.size.height));
            [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(b.origin.x, std::clamp(y - 3, b.origin.y, NSMaxY(b) - 6), b.size.width, 6));
            [NSGraphicsContext restoreGraphicsState];
            [self text:text(c.id, v) in:NSMakeRect(b.origin.x, NSMaxY(b) - 26, b.size.width, 18) size:13 weight:NSFontWeightSemibold color:n > 0.1 ? bg : ink align:NSTextAlignmentCenter];
        } else if (c.shape == KNOB) {
            NSPoint o = NSMakePoint(NSMidX(b), b.origin.y + 26);
            for (int pass = 0; pass < 2; pass++) {
                double from = 0, to = pass ? n : 1;
                if (pass && kParams[c.id].min < 0) { from = std::min(n, .5); to = std::max(n, .5); }
                if (pass && c.id == P_LOWPASS) { from = n; to = 1; }
                if (to - from < 0.002) continue;
                NSBezierPath* a = [NSBezierPath bezierPath]; a.lineWidth = 5; a.lineCapStyle = NSLineCapStyleRound;
                [a appendBezierPathWithArcWithCenter:o radius:20 startAngle:135 + 270 * from endAngle:135 + 270 * to clockwise:NO];
                [(pass ? hot : panel) setStroke]; [a stroke];
            }
            double t = (135 + 270 * n) * M_PI / 180; NSBezierPath* l = [NSBezierPath bezierPath]; l.lineWidth = 3; l.lineCapStyle = NSLineCapStyleRound;
            [l moveToPoint:NSMakePoint(o.x + cos(t) * 5, o.y + sin(t) * 5)]; [l lineToPoint:NSMakePoint(o.x + cos(t) * 13, o.y + sin(t) * 13)]; [ink setStroke]; [l stroke];
            [self text:name in:NSMakeRect(b.origin.x, b.origin.y + 48, b.size.width, 16) size:12 weight:NSFontWeightSemibold color:ink align:NSTextAlignmentCenter];
            [self text:text(c.id, v) in:NSMakeRect(b.origin.x, b.origin.y + 63, b.size.width, 16) size:12 weight:NSFontWeightRegular color:dim align:NSTextAlignmentCenter];
        } else {
            bool on = c.shape == STEP ? lround(v) == c.step : c.shape == TAP ? NSProcessInfo.processInfo.systemUptime - _lastTap < 0.1 : c.shape == AUTO ? v < 0.5 : v > 0.5;
            if (c.shape == TAP) name = @"Tap"; else if (c.shape == AUTO) name = @"Auto";
            [self fill:b radius:7 color:on ? hot : panel];
            [self text:c.shape == STEP ? @(kDivisionNames[c.step]) : name in:NSMakeRect(b.origin.x, b.origin.y + b.size.height / 2 - 8, b.size.width, 18) size:13 weight:NSFontWeightSemibold color:on ? bg : ink align:NSTextAlignmentCenter];
        }
    }
    NSRect q = NSMakeRect(596, 118, 160, 160);
    int phones = _p->server.phones;
    [self text:phones ? @"Mòbil connectat" : @"Control amb el mòbil" in:NSMakeRect(590, 98, 172, 16) size:12 weight:NSFontWeightSemibold color:phones ? hot : ink align:NSTextAlignmentCenter];
    [self fill:q radius:10 color:_qr ? NSColor.whiteColor : panel];
    if (_qr) {
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationNone;
        [_qr drawInRect:NSInsetRect(q, 6, 6) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        [NSGraphicsContext restoreGraphicsState];
        [self text:[_url substringFromIndex:7] in:NSMakeRect(586, 286, 180, 16) size:10.5 weight:NSFontWeightRegular color:dim align:NSTextAlignmentCenter];
        [self text:@"La mateixa wifi" in:NSMakeRect(586, 302, 180, 16) size:12 weight:NSFontWeightRegular color:dim align:NSTextAlignmentCenter];
    } else [self text:@"Sense wifi" in:NSMakeRect(596, 188, 160, 20) size:13 weight:NSFontWeightRegular color:dim align:NSTextAlignmentCenter];
}

- (void)send:(char)a id:(int)i value:(double)v { if (*_alive) _p->edit(a, i, (float)v); self.needsDisplay = YES; }
- (void)mouseDown:(NSEvent*)ev {
    if (!*_alive) return;
    NSPoint m = [self convertPoint:ev.locationInWindow fromView:nil];
    for (size_t k = 0; k < _controls.size(); k++) {
        Control& c = _controls[k];
        if (!NSPointInRect(m, c.box)) continue;
        double v = _p->engine.params[c.id];
        if (c.shape == TAP) { double d = ev.timestamp - _lastTap; _lastTap = ev.timestamp; _p->tap(d > 2 ? 0 : d); self.needsDisplay = YES; return; }
        if (c.shape == AUTO) { _p->setAutomatic(v > 0.5); self.needsDisplay = YES; return; }
        if (c.shape == STEP || c.shape == BUTTON || ev.clickCount == 2) {
            double to = ev.clickCount == 2 && c.shape != STEP && c.shape != BUTTON ? kParams[c.id].def : c.shape == STEP ? c.step : v > 0.5 ? 0 : 1;
            [self send:'b' id:c.id value:0]; [self send:'s' id:c.id value:to]; [self send:'e' id:c.id value:0];
        } else { _active = (int)k; _start = m.y; _startValue = toUnit(c.id, v); [self send:'b' id:c.id value:0]; }
        return;
    }
}
- (void)mouseDragged:(NSEvent*)ev {
    if (_active < 0) return;
    Control& c = _controls[_active];
    double range = (c.shape == FADER ? c.box.size.height : 160) * (ev.modifierFlags & NSEventModifierFlagShift ? 5 : 1);
    double y = [self convertPoint:ev.locationInWindow fromView:nil].y;
    _startValue = std::clamp(_startValue + (_start - y) / range, -0.2, 1.2); _start = y;
    [self send:'s' id:c.id value:fromUnit(c.id, _startValue)];
}
- (void)mouseUp:(NSEvent*)ev { if (_active >= 0) [self send:'e' id:_controls[_active].id value:0]; _active = -1; }
@end

@implementation JoBeDJDelayFactory_1
- (unsigned)interfaceVersion { return 0; }
- (NSString*)description { return @"Jota Delay"; }
- (NSView*)uiViewForAudioUnit:(AudioUnit)unit withSize:(NSSize)size {
    Plugin* p = nullptr; UInt32 s = sizeof p;
    if (AudioUnitGetProperty(unit, kDJDelayInstance, kAudioUnitScope_Global, 0, &p, &s) || !p) return nil;
    return [[JoBeDJDelayView_1 alloc] initWithUnit:unit plugin:p];
}
@end
