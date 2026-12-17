#pragma once
// Captures everything the Mac plays (except this app) with a Core Audio process tap: no driver needed.
// The sound goes through a small lock-free ring to the app's own audio engine.
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>
#include <unistd.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <vector>

class API_AVAILABLE(macos(14.2)) SystemAudio {
public:
    std::atomic<bool> heard{false};
    std::atomic<int> gaps{0}, jumps{0}, waiting{0};     // dropouts since the start and frames queued, for checks
    double rate = 48000;
    ~SystemAudio() { stop(); }

    // Must be called while the app's audio engine is running, or the system does not know this
    // process yet and it could not be left out of the capture (it would feed back).
    NSString* start() {
        stop(); heard = false; gaps = jumps = 0;
        pid_t pid = getpid(); AudioObjectID self = 0, output = 0; UInt32 size = sizeof self;
        AudioObjectPropertyAddress a = {kAudioHardwarePropertyTranslatePIDToProcessObject, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
        if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof pid, &pid, &size, &self) || !self) return @"el sistema encara no reconeix l'app";
        a.mSelector = kAudioHardwarePropertyDefaultOutputDevice; size = sizeof output;
        if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, nullptr, &size, &output) || !output) return @"no hi ha cap sortida d'àudio";
        CFStringRef uid = nullptr; size = sizeof uid; a.mSelector = kAudioDevicePropertyDeviceUID;
        if (AudioObjectGetPropertyData(output, &a, 0, nullptr, &size, &uid) || !uid) return @"no puc llegir la sortida d'àudio";
        NSString* outUID = CFBridgingRelease(uid);

        desc = [[CATapDescription alloc] initStereoGlobalTapButExcludeProcesses:@[@(self)]];
        desc.name = @"Jota Delay"; desc.privateTap = YES; desc.muteBehavior = CATapUnmuted;
        OSStatus e = AudioHardwareCreateProcessTap(desc, &tap);
        if (e) { tap = 0; return [NSString stringWithFormat:@"macOS no deixa escoltar el so (%d)", (int)e]; }
        AudioStreamBasicDescription f = {}; size = sizeof f; a.mSelector = kAudioTapPropertyFormat;
        if (AudioObjectGetPropertyData(tap, &a, 0, nullptr, &size, &f) || f.mSampleRate <= 0) { stop(); return @"format de so desconegut"; }
        rate = f.mSampleRate;

        // The output device is in the aggregate only as its clock, the same one the app plays with.
        NSDictionary* d = @{@kAudioAggregateDeviceNameKey: @"Jota Delay", @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
            @kAudioAggregateDeviceMainSubDeviceKey: outUID, @kAudioAggregateDeviceIsPrivateKey: @YES, @kAudioAggregateDeviceIsStackedKey: @NO,
            @kAudioAggregateDeviceTapAutoStartKey: @YES, @kAudioAggregateDeviceSubDeviceListKey: @[@{@kAudioSubDeviceUIDKey: outUID}],
            @kAudioAggregateDeviceTapListKey: @[@{@kAudioSubTapUIDKey: desc.UUID.UUIDString, @kAudioSubTapDriftCompensationKey: @YES}]};
        if ((e = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)d, &device))) { device = 0; stop(); return [NSString stringWithFormat:@"no puc crear l'entrada (%d)", (int)e]; }
        w = r = 0; primed = false;
        e = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nullptr, ^(const AudioTimeStamp*, const AudioBufferList* in, const AudioTimeStamp*, AudioBufferList*, const AudioTimeStamp*) { this->write(in); });
        if (!e) e = AudioDeviceStart(device, proc);
        if (e) { stop(); return [NSString stringWithFormat:@"no puc engegar l'entrada (%d)", (int)e]; }
        return nil;
    }
    void stop() {
        if (device && proc) { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc); }
        if (device) AudioHardwareDestroyAggregateDevice(device);
        if (tap) AudioHardwareDestroyProcessTap(tap);          // also gives the other apps their sound back
        device = 0; proc = nullptr; tap = 0; desc = nil;
    }
    // Silence the other apps directly, because this app plays their sound together with the delay.
    bool muteOthers() {
        if (!tap) return false;
        desc.muteBehavior = CATapMutedWhenTapped;
        AudioObjectPropertyAddress a = {kAudioTapPropertyDescription, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
        CFTypeRef v = (__bridge CFTypeRef)desc;
        return AudioObjectSetPropertyData(tap, &a, 0, nullptr, sizeof v, &v) == noErr;
    }
    // Audio thread of the app's engine.
    void read(float* L, float* R, UInt32 n) {
        size_t have = w.load(std::memory_order_acquire) - r.load(std::memory_order_relaxed), want = std::max<size_t>(n, block.load()) + 64;
        if (!primed && have >= want) { primed = true; }
        if (primed && have > want * 2 + 2048) { r += have - want; have = want; jumps++; }     // fell behind: jump forward
        waiting = (int)have;
        if (primed && have < n) gaps++;
        if (!primed || have < n) { primed = false; std::fill(L, L + n, 0.f); std::fill(R, R + n, 0.f); return; }
        size_t k = r.load(std::memory_order_relaxed);
        for (UInt32 i = 0; i < n; i++) { L[i] = ring[((k + i) & kMask) * 2]; R[i] = ring[((k + i) & kMask) * 2 + 1]; }
        r.store(k + n, std::memory_order_release);
    }

private:
    static constexpr size_t kMask = (1 << 16) - 1;
    std::vector<float> ring = std::vector<float>((kMask + 1) * 2);
    std::atomic<size_t> w{0}, r{0}, block{512};
    bool primed = false;
    AudioObjectID tap = 0, device = 0; AudioDeviceIOProcID proc = nullptr; CATapDescription* desc = nil;

    void write(const AudioBufferList* in) {
        if (!in || !in->mNumberBuffers) return;
        // The tap comes after any inputs the output device has of its own (a sound card, for example).
        const AudioBuffer& last = in->mBuffers[in->mNumberBuffers - 1];
        const float *L, *R; UInt32 step, n;
        if (last.mNumberChannels >= 2) { L = (const float*)last.mData; R = L + 1; step = last.mNumberChannels; n = last.mDataByteSize / 4 / step; }
        else if (in->mNumberBuffers >= 2) { L = (const float*)in->mBuffers[in->mNumberBuffers - 2].mData; R = (const float*)last.mData; step = 1; n = last.mDataByteSize / 4; }
        else { L = R = (const float*)last.mData; step = 1; n = last.mDataByteSize / 4; }
        if (!L || !R) return;
        block = n; size_t k = w.load(std::memory_order_relaxed); float peak = 0;
        for (UInt32 i = 0; i < n; i++) {
            float a = L[i * step], b = R[i * step];
            ring[((k + i) & kMask) * 2] = a; ring[((k + i) & kMask) * 2 + 1] = b; peak = std::max(peak, std::max(fabsf(a), fabsf(b)));
        }
        w.store(k + n, std::memory_order_release);
        if (peak > 1e-4f) heard = true;
    }
};
