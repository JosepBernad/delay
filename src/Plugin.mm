// Audio Unit (v2) shell around Engine, written straight against the system headers so the
// project needs no SDK or third-party code. Loads in Logic Pro and in Ableton Live for Mac.
#import <AudioUnit/AUCocoaUIView.h>
#import <Cocoa/Cocoa.h>
#include <CoreAudio/CoreAudio.h>
#include <mach/mach_time.h>
#if defined(__x86_64__)
#include <xmmintrin.h>
#endif
#include "Plugin.h"
#include "phone_html.h"

extern "C" const char* const kDJDelayViewFactory;

namespace {
// Parameters hosts see: every one except the ones the band EQ replaced.
int visibleCount() { int n = 0; for (auto& p : kParams) n += p.kind != K_LEGACY; return n; }

struct Listener { AudioUnitPropertyID id; AudioUnitPropertyListenerProc proc; void* ref; };
struct Notify { AURenderCallback proc; void* ref; };

struct Unit {
    AudioComponentPlugInInterface iface;     // must stay first: the host calls through it
    Plugin plug;
    AudioStreamBasicDescription in, out;
    AURenderCallbackStruct callback = {};
    AudioUnitConnection connection = {};
    UInt32 maxFrames = 1156, bypass = 0;
    bool initialized = false;
    AUPreset preset = {-1, CFSTR("Sense títol")};
    std::vector<Listener> listeners;
    std::vector<Notify> notifies;
    std::mutex notifyLock;
    std::vector<float> scratch[2], spare[2];
    OSStatus lastError = noErr;
    HostCallbackInfo host = {};
    CFStringRef context = nullptr;
};

AudioStreamBasicDescription format(double rate, UInt32 channels) {
    AudioStreamBasicDescription f = {};
    f.mSampleRate = rate; f.mFormatID = kAudioFormatLinearPCM;
    f.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
    f.mBytesPerPacket = f.mBytesPerFrame = 4; f.mFramesPerPacket = 1; f.mBitsPerChannel = 32; f.mChannelsPerFrame = channels;
    return f;
}
bool supported(const AudioStreamBasicDescription& f) {
    return f.mFormatID == kAudioFormatLinearPCM && (f.mFormatFlags & kAudioFormatFlagIsFloat) && (f.mFormatFlags & kAudioFormatFlagIsNonInterleaved)
        && f.mBitsPerChannel == 32 && f.mChannelsPerFrame >= 1 && f.mChannelsPerFrame <= 2 && f.mSampleRate >= 8000 && f.mSampleRate <= 400000;
}
void changed(Unit* u, AudioUnitPropertyID id, AudioUnitScope s, AudioUnitElement e) {
    auto copy = u->listeners;
    for (auto& l : copy) if (l.id == id) l.proc(l.ref, u->plug.unit, id, s, e);
}

OSStatus initialize(void* self) {
    Unit* u = (Unit*)self;
    UInt32 i = u->in.mChannelsPerFrame, o = u->out.mChannelsPerFrame;
    if (!(i == o || (i == 1 && o == 2)) || u->in.mSampleRate != u->out.mSampleRate) return kAudioUnitErr_FormatNotSupported;
    u->plug.engine.prepare(u->out.mSampleRate);
    for (auto& b : u->scratch) b.assign(u->maxFrames, 0.f);
    for (auto& b : u->spare) b.assign(u->maxFrames, 0.f);
    u->plug.listen();
    u->initialized = true;
    return noErr;
}
OSStatus uninitialize(void* self) { ((Unit*)self)->initialized = false; return noErr; }

CFDictionaryRef copyState(Unit* u) {
    NSMutableArray* values = [NSMutableArray array];
    for (auto& p : u->plug.engine.params) [values addObject:@(p.load())];
    NSDictionary* d = @{@kAUPresetVersionKey: @0, @kAUPresetTypeKey: @(DJD_TYPE), @kAUPresetSubtypeKey: @(DJD_SUBTYPE),
                        @kAUPresetManufacturerKey: @(DJD_MAKER), @kAUPresetNameKey: (__bridge NSString*)u->preset.presetName,
                        @kAUPresetDataKey: [NSData data], @"params": values, @"eq": @1, @"token": @(u->plug.server.token.c_str())};
    return (CFDictionaryRef)CFBridgingRetain(d);
}
OSStatus restoreState(Unit* u, CFTypeRef ref) {
    NSDictionary* d = (__bridge NSDictionary*)ref;
    if (![d isKindOfClass:NSDictionary.class]) return kAudioUnitErr_InvalidPropertyValue;
    if ([d[@kAUPresetSubtypeKey] unsignedIntValue] != DJD_SUBTYPE || [d[@kAUPresetManufacturerKey] unsignedIntValue] != DJD_MAKER) return kAudioUnitErr_InvalidPropertyValue;
    NSArray* values = d[@"params"];
    if ([values isKindOfClass:NSArray.class])
        for (NSUInteger i = 0; i < values.count && i < P_COUNT; i++) {
            float v = [values[i] floatValue];
            if (std::isfinite(v)) u->plug.engine.params[i] = std::clamp(v, kParams[i].min, kParams[i].max);
        }
    // Sessions from before the band EQ: rebuild their filters and tone controls as bands.
    if ([values isKindOfClass:NSArray.class] && values.count > P_OLD_EQ_HIGH && !d[@"eq"]) {
        auto& p = u->plug.engine.params;
        auto band = [&](int b, bool on, int type, float freq, float gain) {
            float v[kBandFields] = {on ? 1.f : 0.f, (float)type, freq, gain, 0.71f, 0};
            for (int f = 0; f < kBandFields; f++) p[bandParam(b, f)] = std::clamp(v[f], kParams[bandParam(b, f)].min, kParams[bandParam(b, f)].max);
        };
        band(0, true, T_LOW_CUT, p[P_OLD_HIGHPASS], 0);
        band(1, fabsf(p[P_OLD_EQ_LOW]) > 0.05f, T_LOW_SHELF, 200, p[P_OLD_EQ_LOW]);
        band(2, fabsf(p[P_OLD_EQ_MID]) > 0.05f, T_BELL, 1000, p[P_OLD_EQ_MID]);
        band(3, false, T_BELL, 2000, 0);
        band(4, fabsf(p[P_OLD_EQ_HIGH]) > 0.05f, T_HIGH_SHELF, 4500, p[P_OLD_EQ_HIGH]);
        band(5, true, T_HIGH_CUT, p[P_OLD_LOWPASS], 0);
    }
    // Keep the phone address of the session, but never change it under a running server.
    NSString* token = d[@"token"];
    if ([token isKindOfClass:NSString.class] && !u->plug.server.running()) {
        NSCharacterSet* bad = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789"].invertedSet;
        if (token.length == 8 && [token rangeOfCharacterFromSet:bad].location == NSNotFound) u->plug.server.token = token.UTF8String;
    }
    NSString* name = d[@kAUPresetNameKey];
    if ([name isKindOfClass:NSString.class]) { CFRelease(u->preset.presetName); u->preset = {-1, (CFStringRef)CFBridgingRetain([name copy])}; }
    AudioUnitParameter all = {u->plug.unit, kAUParameterListener_AnyParameter, kAudioUnitScope_Global, 0};
    AUParameterListenerNotify(nullptr, nullptr, &all);
    return noErr;
}

// Size and access of every supported property; the single place that says what exists.
OSStatus info(Unit* u, AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement el, UInt32* size, Boolean* write) {
    UInt32 s = 0; Boolean w = false;
    const bool global = scope == kAudioUnitScope_Global, io = scope == kAudioUnitScope_Input || scope == kAudioUnitScope_Output;
    if (!global && !io) return kAudioUnitErr_InvalidScope;
    if (el != 0) return kAudioUnitErr_InvalidElement;
    switch (id) {
        case kAudioUnitProperty_StreamFormat: s = sizeof(AudioStreamBasicDescription); w = true; break;
        case kAudioUnitProperty_SampleRate: s = 8; w = true; break;
        case kAudioUnitProperty_ElementCount: s = 4; break;
        case kAudioUnitProperty_MakeConnection: if (scope != kAudioUnitScope_Input) return kAudioUnitErr_InvalidScope; s = sizeof(AudioUnitConnection); w = true; break;
        case kAudioUnitProperty_SetRenderCallback: if (scope == kAudioUnitScope_Output) return kAudioUnitErr_InvalidScope; s = sizeof(AURenderCallbackStruct); w = true; break;
        default:
            if (!global) {
                if (id == kAudioUnitProperty_ParameterList) { s = 0; break; }
                return kAudioUnitErr_InvalidProperty;
            }
            switch (id) {
                case kAudioUnitProperty_ParameterList: s = visibleCount() * sizeof(AudioUnitParameterID); break;
                case kAudioUnitProperty_Latency: case kAudioUnitProperty_TailTime: s = 8; break;
                case kAudioUnitProperty_SupportedNumChannels: s = 3 * sizeof(AUChannelInfo); break;
                case kAudioUnitProperty_MaximumFramesPerSlice: case kAudioUnitProperty_BypassEffect: s = 4; w = true; break;
                case kAudioUnitProperty_LastRenderError: s = 4; break;
                case kAudioUnitProperty_ClassInfo: s = sizeof(CFPropertyListRef); w = true; break;
                case kAudioUnitProperty_PresentPreset: s = sizeof(AUPreset); w = true; break;
                case kAudioUnitProperty_HostCallbacks: s = sizeof(HostCallbackInfo); w = true; break;
                case kAudioUnitProperty_ContextName: s = sizeof(CFStringRef); w = true; break;
                case kAudioUnitProperty_CocoaUI: s = sizeof(AudioUnitCocoaViewInfo); break;
                case kDJDelayInstance: s = sizeof(void*); break;
                default: return kAudioUnitErr_InvalidProperty;
            }
    }
    if (size) *size = s;
    if (write) *write = w;
    return noErr;
}
OSStatus getInfo(void* self, AudioUnitPropertyID id, AudioUnitScope s, AudioUnitElement e, UInt32* size, Boolean* write) {
    Unit* u = (Unit*)self;
    if (id == kAudioUnitProperty_ParameterInfo || id == kAudioUnitProperty_ParameterValueStrings) {
        if (s != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (e >= P_COUNT) return kAudioUnitErr_InvalidParameter;
        int n = 0;
        if (id == kAudioUnitProperty_ParameterValueStrings && !listNames(e, n)) return kAudioUnitErr_InvalidProperty;
        if (size) *size = id == kAudioUnitProperty_ParameterInfo ? sizeof(AudioUnitParameterInfo) : sizeof(CFArrayRef);
        if (write) *write = false;
        return noErr;
    }
    return info(u, id, s, e, size, write);
}

AudioUnitParameterInfo parameterInfo(int i) {
    const ParamInfo& p = kParams[i];
    AudioUnitParameterInfo r = {};
    strlcpy(r.name, p.name, sizeof r.name);
    r.cfNameString = CFStringCreateWithCString(nullptr, p.name, kCFStringEncodingUTF8);
    r.minValue = p.min; r.maxValue = p.max; r.defaultValue = p.def;
    r.flags = kAudioUnitParameterFlag_IsReadable | kAudioUnitParameterFlag_IsWritable | kAudioUnitParameterFlag_HasCFNameString | kAudioUnitParameterFlag_CFNameRelease;
    switch (p.kind) {
        case K_PERCENT: r.unit = kAudioUnitParameterUnit_Percent; break;
        case K_LIST: r.unit = kAudioUnitParameterUnit_Indexed; break;
        case K_HZ: r.unit = kAudioUnitParameterUnit_Hertz; r.flags |= kAudioUnitParameterFlag_DisplayLogarithmic; break;
        case K_DB: r.unit = kAudioUnitParameterUnit_Decibels; break;
        case K_MS: r.unit = kAudioUnitParameterUnit_Milliseconds; break;
        case K_BPM: r.unit = kAudioUnitParameterUnit_BPM; break;
        case K_SWITCH: r.unit = kAudioUnitParameterUnit_Boolean; break;
        case K_Q: r.unit = kAudioUnitParameterUnit_Generic; r.flags |= kAudioUnitParameterFlag_DisplayLogarithmic; break;
        case K_LEGACY: r.unit = kAudioUnitParameterUnit_Generic; r.flags = (r.flags & ~kAudioUnitParameterFlag_IsWritable) | kAudioUnitParameterFlag_NonRealTime; break;
    }
    return r;
}

OSStatus getProperty(void* self, AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement el, void* data, UInt32* size) {
    Unit* u = (Unit*)self; UInt32 need = 0;
    OSStatus e = getInfo(self, id, scope, el, &need, nullptr);
    if (e) return e;
    if (!size) return kAudio_ParamError;
    if (!data) { *size = need; return noErr; }
    if (*size < need) return kAudioUnitErr_InvalidPropertyValue;
    *size = need;
    const bool input = scope == kAudioUnitScope_Input;
    switch (id) {
        case kAudioUnitProperty_StreamFormat: *(AudioStreamBasicDescription*)data = input ? u->in : u->out; break;
        case kAudioUnitProperty_SampleRate: *(Float64*)data = input ? u->in.mSampleRate : u->out.mSampleRate; break;
        case kAudioUnitProperty_ElementCount: *(UInt32*)data = 1; break;
        case kAudioUnitProperty_ParameterList: { int k = 0; for (int i = 0; i < P_COUNT; i++) if (kParams[i].kind != K_LEGACY) ((AudioUnitParameterID*)data)[k++] = i; break; }
        case kAudioUnitProperty_ParameterInfo: *(AudioUnitParameterInfo*)data = parameterInfo(el); break;
        case kAudioUnitProperty_ParameterValueStrings: {
            NSMutableArray* a = [NSMutableArray array]; int n = 0;
            const char* const* names = listNames(el, n);
            for (int i = 0; i < n; i++) [a addObject:@(names[i])];
            *(CFArrayRef*)data = (CFArrayRef)CFBridgingRetain(a); break;
        }
        case kAudioUnitProperty_Latency: *(Float64*)data = 0; break;
        case kAudioUnitProperty_TailTime: *(Float64*)data = 15; break;
        case kAudioUnitProperty_SupportedNumChannels: { AUChannelInfo c[3] = {{2, 2}, {1, 2}, {1, 1}}; memcpy(data, c, sizeof c); break; }
        case kAudioUnitProperty_MaximumFramesPerSlice: *(UInt32*)data = u->maxFrames; break;
        case kAudioUnitProperty_BypassEffect: *(UInt32*)data = u->bypass; break;
        case kAudioUnitProperty_LastRenderError: *(OSStatus*)data = u->lastError; u->lastError = noErr; break;
        case kAudioUnitProperty_ClassInfo: *(CFDictionaryRef*)data = copyState(u); break;
        case kAudioUnitProperty_PresentPreset: *(AUPreset*)data = u->preset; CFRetain(u->preset.presetName); break;
        case kAudioUnitProperty_HostCallbacks: *(HostCallbackInfo*)data = u->host; break;
        case kAudioUnitProperty_ContextName: if (u->context) CFRetain(u->context); *(CFStringRef*)data = u->context; break;
        case kAudioUnitProperty_SetRenderCallback: *(AURenderCallbackStruct*)data = u->callback; break;
        case kAudioUnitProperty_MakeConnection: *(AudioUnitConnection*)data = u->connection; break;
        case kDJDelayInstance: *(Plugin**)data = &u->plug; break;
        case kAudioUnitProperty_CocoaUI: {
            NSBundle* b = [NSBundle bundleForClass:NSClassFromString(@(kDJDelayViewFactory))];
            AudioUnitCocoaViewInfo* v = (AudioUnitCocoaViewInfo*)data;
            v->mCocoaAUViewBundleLocation = (CFURLRef)CFBridgingRetain(b.bundleURL);
            v->mCocoaAUViewClass[0] = CFStringCreateWithCString(nullptr, kDJDelayViewFactory, kCFStringEncodingUTF8);
            break;
        }
    }
    return noErr;
}

OSStatus setProperty(void* self, AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement el, const void* data, UInt32 size) {
    Unit* u = (Unit*)self; UInt32 need = 0; Boolean write = false;
    OSStatus e = getInfo(self, id, scope, el, &need, &write);
    if (e) return e;
    if (!write) return kAudioUnitErr_PropertyNotWritable;
    if (!data) {
        // A null value removes the connection or callback.
        if (id == kAudioUnitProperty_SetRenderCallback) u->callback = {};
        else if (id == kAudioUnitProperty_MakeConnection) u->connection = {};
        else return kAudioUnitErr_InvalidPropertyValue;
        return noErr;
    }
    if (size < need && id != kAudioUnitProperty_HostCallbacks) return kAudioUnitErr_InvalidPropertyValue;
    const bool input = scope == kAudioUnitScope_Input;
    switch (id) {
        case kAudioUnitProperty_StreamFormat: case kAudioUnitProperty_SampleRate: {
            AudioStreamBasicDescription f = input ? u->in : u->out;
            if (id == kAudioUnitProperty_SampleRate) f.mSampleRate = *(const Float64*)data; else f = *(const AudioStreamBasicDescription*)data;
            if (!supported(f)) return kAudioUnitErr_FormatNotSupported;
            if (u->initialized) return kAudioUnitErr_Initialized;
            (input ? u->in : u->out) = format(f.mSampleRate, f.mChannelsPerFrame);
            break;
        }
        case kAudioUnitProperty_MaximumFramesPerSlice: if (u->initialized) return kAudioUnitErr_Initialized; u->maxFrames = *(const UInt32*)data; break;
        case kAudioUnitProperty_BypassEffect: u->bypass = *(const UInt32*)data != 0; break;
        case kAudioUnitProperty_SetRenderCallback: u->callback = *(const AURenderCallbackStruct*)data; u->connection = {}; break;
        case kAudioUnitProperty_MakeConnection: u->connection = *(const AudioUnitConnection*)data; u->callback = {}; break;
        case kAudioUnitProperty_HostCallbacks: u->host = {}; memcpy(&u->host, data, std::min((size_t)size, sizeof u->host)); break;
        case kAudioUnitProperty_ContextName: { CFStringRef s = *(const CFStringRef*)data; if (s) CFRetain(s); if (u->context) CFRelease(u->context); u->context = s; break; }
        case kAudioUnitProperty_PresentPreset: {
            const AUPreset* p = (const AUPreset*)data;
            if (p->presetNumber >= 0 || !p->presetName) return kAudioUnitErr_InvalidPropertyValue;
            CFRetain(p->presetName); CFRelease(u->preset.presetName); u->preset = *p; break;
        }
        case kAudioUnitProperty_ClassInfo: if ((e = restoreState(u, *(const CFTypeRef*)data))) return e; changed(u, kAudioUnitProperty_PresentPreset, kAudioUnitScope_Global, 0); break;
    }
    changed(u, id, scope, el);
    return noErr;
}

OSStatus addListener(void* self, AudioUnitPropertyID id, AudioUnitPropertyListenerProc p, void* ref) { ((Unit*)self)->listeners.push_back({id, p, ref}); return noErr; }
OSStatus removeListener(void* self, AudioUnitPropertyID id, AudioUnitPropertyListenerProc p) {
    auto& l = ((Unit*)self)->listeners;
    l.erase(std::remove_if(l.begin(), l.end(), [&](Listener& x) { return x.id == id && x.proc == p; }), l.end()); return noErr;
}
OSStatus removeListenerData(void* self, AudioUnitPropertyID id, AudioUnitPropertyListenerProc p, void* ref) {
    auto& l = ((Unit*)self)->listeners;
    l.erase(std::remove_if(l.begin(), l.end(), [&](Listener& x) { return x.id == id && x.proc == p && x.ref == ref; }), l.end()); return noErr;
}
OSStatus addNotify(void* self, AURenderCallback p, void* ref) { Unit* u = (Unit*)self; std::lock_guard<std::mutex> g(u->notifyLock); u->notifies.push_back({p, ref}); return noErr; }
OSStatus removeNotify(void* self, AURenderCallback p, void* ref) {
    Unit* u = (Unit*)self; std::lock_guard<std::mutex> g(u->notifyLock); auto& l = u->notifies;
    l.erase(std::remove_if(l.begin(), l.end(), [&](Notify& x) { return x.proc == p && x.ref == ref; }), l.end()); return noErr;
}
OSStatus getParameter(void* self, AudioUnitParameterID id, AudioUnitScope s, AudioUnitElement e, AudioUnitParameterValue* v) {
    if (s != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
    if (e) return kAudioUnitErr_InvalidElement;
    if (id >= P_COUNT) return kAudioUnitErr_InvalidParameter;
    *v = ((Unit*)self)->plug.engine.params[id]; return noErr;
}
OSStatus setParameter(void* self, AudioUnitParameterID id, AudioUnitScope s, AudioUnitElement e, AudioUnitParameterValue v, UInt32) {
    if (s != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
    if (e) return kAudioUnitErr_InvalidElement;
    if (id >= P_COUNT || !std::isfinite(v)) return kAudioUnitErr_InvalidParameter;
    ((Unit*)self)->plug.engine.params[id] = std::clamp(v, kParams[id].min, kParams[id].max); return noErr;
}
OSStatus schedule(void* self, const AudioUnitParameterEvent* ev, UInt32 n) {
    // Ramps land on their end value; the engine smooths every parameter anyway.
    for (UInt32 i = 0; i < n; i++)
        setParameter(self, ev[i].parameter, ev[i].scope, ev[i].element, ev[i].eventType == kParameterEvent_Ramped ? ev[i].eventValues.ramp.endValue : ev[i].eventValues.immediate.value, 0);
    return noErr;
}
OSStatus reset(void* self, AudioUnitScope, AudioUnitElement) { Unit* u = (Unit*)self; if (u->initialized) u->plug.engine.reset(); return noErr; }

OSStatus renderCore(Unit* u, AudioUnitRenderActionFlags* flags, const AudioTimeStamp* ts, UInt32 frames, AudioBufferList* io) {
    const UInt32 ci = u->in.mChannelsPerFrame, co = u->out.mChannelsPerFrame;
    if (io->mNumberBuffers != co) return kAudio_ParamError;
    struct { UInt32 n; AudioBuffer b[2]; } own;
    own.n = ci;
    for (UInt32 c = 0; c < ci; c++) own.b[c] = {1, frames * 4, u->scratch[c].data()};
    AudioBufferList* in = (AudioBufferList*)&own;
    AudioUnitRenderActionFlags f = 0; OSStatus e;
    if (u->connection.sourceAudioUnit) e = AudioUnitRender(u->connection.sourceAudioUnit, &f, ts, u->connection.sourceOutputNumber, frames, in);
    else if (u->callback.inputProc) e = u->callback.inputProc(u->callback.inputProcRefCon, &f, ts, 0, frames, in);
    else return kAudioUnitErr_NoConnection;
    if (e) return e;
    const float* l = (const float*)own.b[0].mData; const float* r = ci > 1 ? (const float*)own.b[1].mData : l;
    for (UInt32 c = 0; c < co; c++) {
        if (!io->mBuffers[c].mData) io->mBuffers[c].mData = u->spare[c].data();
        io->mBuffers[c].mDataByteSize = frames * 4; io->mBuffers[c].mNumberChannels = 1;
    }
    float* ol = (float*)io->mBuffers[0].mData; float* orr = co > 1 ? (float*)io->mBuffers[1].mData : nullptr;
    if (u->bypass) { memmove(ol, l, frames * 4); if (orr) memmove(orr, r, frames * 4); }
    else u->plug.engine.process(l, r, ol, orr, frames);
    *flags &= ~kAudioUnitRenderAction_OutputIsSilence;
    return noErr;
}
OSStatus render(void* self, AudioUnitRenderActionFlags* flags, const AudioTimeStamp* ts, UInt32 bus, UInt32 frames, AudioBufferList* io) {
    Unit* u = (Unit*)self; AudioUnitRenderActionFlags none = 0; if (!flags) flags = &none;
    if (!u->initialized) return kAudioUnitErr_Uninitialized;
    if (!ts || !io) return kAudio_ParamError;
    if (bus) return kAudioUnitErr_InvalidElement;
    if (frames > u->maxFrames) return u->lastError = kAudioUnitErr_TooManyFramesToProcess;
#if defined(__x86_64__)
    unsigned csr = _mm_getcsr(); _mm_setcsr(csr | 0x8040);
#endif
    Notify list[16]; int n = 0;
    if (u->notifyLock.try_lock()) { for (auto& x : u->notifies) if (n < 16) list[n++] = x; u->notifyLock.unlock(); }
    for (int i = 0; i < n; i++) { AudioUnitRenderActionFlags f = *flags | kAudioUnitRenderAction_PreRender; list[i].proc(list[i].ref, &f, ts, bus, frames, io); }
    OSStatus e = renderCore(u, flags, ts, frames, io);
    for (int i = 0; i < n; i++) { AudioUnitRenderActionFlags f = *flags | kAudioUnitRenderAction_PostRender | (e ? kAudioUnitRenderAction_PostRenderError : 0); list[i].proc(list[i].ref, &f, ts, bus, frames, io); }
#if defined(__x86_64__)
    _mm_setcsr(csr);
#endif
    if (e) u->lastError = e;
    return e;
}

std::string number(double v) { char b[32]; snprintf(b, sizeof b, "%.3f", v); return b; }
std::string makePage() {
    std::string s((const char*)phone_html, phone_html_len), p = "[", d = "[";
    for (auto& i : kParams) p += std::string(p.size() > 1 ? "," : "") + "{\"name\":\"" + i.name + "\",\"min\":" + number(i.min) + ",\"max\":" + number(i.max) + ",\"def\":" + number(i.def) + ",\"kind\":" + std::to_string(i.kind) + "}";
    for (auto n : kDivisionNames) d += std::string(d.size() > 1 ? "," : "") + "\"" + n + "\"";
    s.replace(s.find("__PARAMS__"), 10, p + "]");
    s.replace(s.find("__DIVISIONS__"), 13, d + "]");
    return s;
}

OSStatus openUnit(void* self, AudioComponentInstance instance) {
    Unit* u = (Unit*)self; Plugin* p = &u->plug;
    p->unit = instance;
    for (int i = 0; i < 8; i++) p->server.token += "abcdefghijkmnpqrstuvwxyz23456789"[arc4random_uniform(32)];
    p->server.page = makePage();
    p->server.state = [p] {
        std::string s = "{\"bpm\":" + number(p->engine.shownBpm) + ",\"on\":" + (p->engine.following ? "true" : "false") + ",\"st\":\"" + p->statusText() + "\",\"ph\":" + number(p->engine.pulse) + ",\"dl\":" + number(p->engine.echoSeconds) + ",\"sr\":" + number(p->engine.sampleRate()) + ",\"p\":[";
        for (int i = 0; i < P_COUNT; i++) s += (i ? "," : "") + number(p->engine.params[i]);
        return s + "]}";
    };
    auto alive = p->alive;
    p->server.onMessage = [p, alive](char a, int id, float v) {
        if (id >= P_COUNT || !std::isfinite(v)) return;
        if (a == 't') { dispatch_async(dispatch_get_main_queue(), ^{ if (*alive) p->tap(v / 1000); }); return; }
        if (a == 'a') { dispatch_async(dispatch_get_main_queue(), ^{ if (*alive) p->setAutomatic(v > 0.5f); }); return; }
        // The sound reacts right away; the host hears about it on the main thread.
        if (a == 's') p->engine.params[id] = std::clamp(v, kParams[id].min, kParams[id].max);
        dispatch_async(dispatch_get_main_queue(), ^{ if (*alive) p->edit(a, id, v); });
    };
    return noErr;
}
OSStatus closeUnit(void* self) {
    Unit* u = (Unit*)self;
    *u->plug.alive = false;
    u->plug.server.stop();
    if (u->context) CFRelease(u->context);
    CFRelease(u->preset.presetName);
    delete u; return noErr;
}

AudioComponentMethod lookup(SInt16 s) {
    switch (s) {
        case kAudioUnitInitializeSelect: return (AudioComponentMethod)initialize;
        case kAudioUnitUninitializeSelect: return (AudioComponentMethod)uninitialize;
        case kAudioUnitGetPropertyInfoSelect: return (AudioComponentMethod)getInfo;
        case kAudioUnitGetPropertySelect: return (AudioComponentMethod)getProperty;
        case kAudioUnitSetPropertySelect: return (AudioComponentMethod)setProperty;
        case kAudioUnitAddPropertyListenerSelect: return (AudioComponentMethod)addListener;
        case kAudioUnitRemovePropertyListenerSelect: return (AudioComponentMethod)removeListener;
        case kAudioUnitRemovePropertyListenerWithUserDataSelect: return (AudioComponentMethod)removeListenerData;
        case kAudioUnitAddRenderNotifySelect: return (AudioComponentMethod)addNotify;
        case kAudioUnitRemoveRenderNotifySelect: return (AudioComponentMethod)removeNotify;
        case kAudioUnitGetParameterSelect: return (AudioComponentMethod)getParameter;
        case kAudioUnitSetParameterSelect: return (AudioComponentMethod)setParameter;
        case kAudioUnitScheduleParametersSelect: return (AudioComponentMethod)schedule;
        case kAudioUnitRenderSelect: return (AudioComponentMethod)render;
        case kAudioUnitResetSelect: return (AudioComponentMethod)reset;
    }
    return nullptr;
}
}  // namespace

std::string Plugin::statusText() const {
    if (engine.params[P_HOLD] > 0.5f) return "Tempo fixat";
    if (engine.meterIn < 0.002f) return "Sense música";
    if (engine.shownBpm <= 0) return "Buscant tempo";
    return engine.following ? "Seguint" : "Mantenint";
}

void Plugin::listen() {
    { std::lock_guard<std::mutex> g(listenLock); server.start(); }
    auto still = alive;
    dispatch_async(dispatch_get_main_queue(), ^{ if (*still) MidiInput::shared().add(this); });
}

void Plugin::tap(double seconds) {
    if (seconds <= 0.15 || seconds > 2) { taps.clear(); return; }
    double mean = 0;
    for (double t : taps) mean += t / taps.size();
    if (!taps.empty() && fabs(seconds / mean - 1) > 0.25) taps.clear();      // a new tempo, not a sloppy tap
    taps.push_back(seconds);
    if (taps.size() > 8) taps.erase(taps.begin());
    if (taps.size() < 2) return;
    mean = 0;
    for (double t : taps) mean += t / taps.size();
    double bpm = 60 / mean;
    while (bpm > 200) bpm /= 2;
    while (bpm < 60) bpm *= 2;
    set(P_TAP_BPM, (float)bpm);
    engine.tapped = true;
    if (engine.params[P_HOLD] < 0.5f) set(P_HOLD, 1);
}

void Plugin::edit(char action, int id, float value) {
    AudioUnitEvent e = {};
    e.mArgument.mParameter = {unit, (AudioUnitParameterID)id, kAudioUnitScope_Global, 0};
    if (action == 's') { AUParameterSet(nullptr, nullptr, &e.mArgument.mParameter, std::clamp(value, kParams[id].min, kParams[id].max), 0); return; }
    e.mEventType = action == 'b' ? kAudioUnitEvent_BeginParameterChangeGesture : kAudioUnitEvent_EndParameterChangeGesture;
    AUEventListenerNotify(nullptr, nullptr, &e);
}

extern "C" __attribute__((visibility("default"))) void* DJDelayFactory(const AudioComponentDescription*) {
    Unit* u = new Unit;
    u->iface = {openUnit, closeUnit, lookup, nullptr};
    u->in = u->out = format(44100, 2);
    CFRetain(u->preset.presetName);
    return u;
}
