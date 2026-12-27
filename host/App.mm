// Jota Delay app: the plugin without a music program. It puts the delay on everything the Mac plays,
// or on a music file. "--shot out.png file.wav" (or --mac instead of a file) renders the window to an image, for checks.
#import <AVFoundation/AVFoundation.h>
#include <memory>
#import <AudioUnit/AUCocoaUIView.h>
#import <Cocoa/Cocoa.h>
#include "SystemAudio.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface App : NSObject <NSApplicationDelegate>
@end
@implementation App { NSWindow* _win; AVAudioEngine* _engine; AVAudioPlayerNode* _player; AVAudioUnit* _fx; NSButton* _play; NSTextField* _name; AVAudioFile* _file; NSView* _ui;
    NSButton* _mac; AVAudioSourceNode* _source; std::unique_ptr<SystemAudio> _system API_AVAILABLE(macos(14.2)); NSTimer* _watch; BOOL _muted; id _change; }
- (void)applicationDidFinishLaunching:(NSNotification*)n {
    NSMenu* bar = [NSMenu new]; NSMenuItem* item = [NSMenuItem new]; [bar addItem:item]; item.submenu = [NSMenu new];
    [item.submenu addItemWithTitle:@"Surt" action:@selector(terminate:) keyEquivalent:@"q"]; NSApp.mainMenu = bar;
    _engine = [AVAudioEngine new]; _player = [AVAudioPlayerNode new];
    AudioComponentDescription d = {'aufx', 'DJdl', 'JoBe', 0, 0};
    [AVAudioUnit instantiateWithComponentDescription:d options:0 completionHandler:^(AVAudioUnit* u, NSError* e) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (u) [self ready:u]; else { NSLog(@"no plugin: %@", e); [NSApp terminate:nil]; } });
    }];
}
- (void)ready:(AVAudioUnit*)u {
    _fx = u; [_engine attachNode:_player]; [_engine attachNode:u];
    AudioUnitSetParameter(u.audioUnit, 11, kAudioUnitScope_Global, 0, 1, 0);      // here we also want to hear the music
    AudioUnitCocoaViewInfo v; UInt32 s = sizeof v;
    AudioUnitGetProperty(u.audioUnit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, &v, &s);
    NSBundle* b = [NSBundle bundleWithURL:CFBridgingRelease(v.mCocoaAUViewBundleLocation)];
    Class c = [b classNamed:CFBridgingRelease(v.mCocoaAUViewClass[0])];
    _ui = [(id<AUCocoaUIBase>)[c new] uiViewForAudioUnit:u.audioUnit withSize:NSZeroSize];
    NSRect r = _ui.frame; r.size.height += 48;
    _win = [[NSWindow alloc] initWithContentRect:r styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    _win.title = @"Jota Delay"; _win.releasedWhenClosed = NO;
    // The same light grey as the plugin's window, also in dark mode.
    _win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua]; _win.titlebarAppearsTransparent = YES;
    _win.backgroundColor = [NSColor colorWithSRGBRed:0xf3 / 255. green:0xf3 / 255. blue:0xf5 / 255. alpha:1]; [_win.contentView addSubview:_ui];
    _mac = [NSButton buttonWithTitle:@"So del Mac" target:self action:@selector(toggleMac)]; _mac.frame = NSMakeRect(16, r.size.height - 40, 120, 32);
    NSButton* open = [NSButton buttonWithTitle:@"Obre música…" target:self action:@selector(choose)]; open.frame = NSMakeRect(140, r.size.height - 40, 130, 32);
    _play = [NSButton buttonWithTitle:@"Pausa" target:self action:@selector(toggle)]; _play.frame = NSMakeRect(274, r.size.height - 40, 90, 32); _play.enabled = NO;
    _name = [NSTextField labelWithString:@""]; _name.frame = NSMakeRect(372, r.size.height - 33, 392, 18); _name.lineBreakMode = NSLineBreakByTruncatingTail;
    for (NSView* x in @[_mac, open, _play, _name]) [_win.contentView addSubview:x];
    NSArray* a = NSProcessInfo.processInfo.arguments; NSUInteger shot = [a indexOfObject:@"--shot"];
    if (shot != NSNotFound) {
        if ([a[shot + 2] isEqual:@"--mac"]) { _muted = YES; [self startMac]; }       // only listens: never touches the other apps' sound
        else {
            _engine.mainMixerNode.outputVolume = 0;
            AudioUnitSetParameter(u.audioUnit, 0, kAudioUnitScope_Global, 0, 70, 0);
            [self load:[NSURL fileURLWithPath:a[shot + 2]]];
        }
        [_win orderBack:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ([a containsObject:@"--long"] ? 60 : 12) * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            NSBitmapImageRep* i = [self->_win.contentView bitmapImageRepForCachingDisplayInRect:self->_win.contentView.bounds]; [self->_win.contentView cacheDisplayInRect:self->_win.contentView.bounds toBitmapImageRep:i];
            [[i representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:a[shot + 1] atomically:YES];
            if (@available(macOS 14.2, *)) if (self->_system)
                [[NSString stringWithFormat:@"heard %d gaps %d jumps %d queued %d rate %.0f", self->_system->heard.load(), self->_system->gaps.load(), self->_system->jumps.load(), self->_system->waiting.load(), self->_system->rate]
                    writeToFile:[a[shot + 1] stringByAppendingString:@".txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            NSUInteger stay = [a indexOfObject:@"--stay"];
            if (stay == NSNotFound) [NSApp terminate:nil];
        });
        return;
    }
    _change = [NSNotificationCenter.defaultCenter addObserverForName:AVAudioEngineConfigurationChangeNotification object:_engine queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* x) {
        if (self->_source) { [self stopMac]; [self startMac]; }      // headphones plugged in, another output chosen
    }];
    [_win center]; [_win makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
}
- (void)choose {
    NSOpenPanel* p = [NSOpenPanel openPanel]; p.allowedContentTypes = @[UTTypeAudio];
    [p beginSheetModalForWindow:_win completionHandler:^(NSModalResponse r) { if (r == NSModalResponseOK) [self load:p.URL]; }];
}
- (void)load:(NSURL*)url {
    NSError* e; AVAudioFile* f = [[AVAudioFile alloc] initForReading:url error:&e];
    if (!f) { _name.stringValue = @"No puc obrir aquest fitxer"; return; }
    [self stopMac]; [_player stop]; [_engine stop]; _file = f;
    AudioUnitSetParameter(_fx.audioUnit, 11, kAudioUnitScope_Global, 0, 1, 0);
    AVAudioFormat* stereo = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:f.processingFormat.sampleRate channels:2];
    [_engine connect:_player to:_fx format:f.processingFormat.channelCount <= 2 ? f.processingFormat : stereo];
    [_engine connect:_fx to:_engine.mainMixerNode format:stereo];
    if (![_engine startAndReturnError:&e]) { _name.stringValue = e.localizedDescription; return; }
    [_player scheduleFile:f atTime:nil completionHandler:nil]; [_player play];
    _name.stringValue = url.lastPathComponent; _play.enabled = YES; _play.title = @"Pausa";
}
- (void)toggleMac { if (_source) { [self stopMac]; _name.stringValue = @""; } else [self startMac]; }
- (void)stopMac {
    if (!_source) return;
    [_watch invalidate]; _watch = nil;
    if (@available(macOS 14.2, *)) _system->stop();
    [_engine stop]; [_engine detachNode:_source]; _source = nil; _muted = NO; _mac.title = @"So del Mac";
}
- (void)startMac {
    if (@available(macOS 14.2, *)) {
        [_player stop]; [_engine stop]; _play.enabled = NO;
        if (!_system) _system = std::make_unique<SystemAudio>();
        SystemAudio* sys = _system.get();
        double rate = [_engine.outputNode outputFormatForBus:0].sampleRate; if (rate <= 0) rate = 48000;
        AVAudioFormat* f = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate channels:2];
        _source = [[AVAudioSourceNode alloc] initWithFormat:f renderBlock:^OSStatus(BOOL* silence, const AudioTimeStamp* t, AVAudioFrameCount n, AudioBufferList* out) {
            sys->read((float*)out->mBuffers[0].mData, (float*)out->mBuffers[1].mData, n); return noErr;
        }];
        // Until the capture is proven to work the other apps keep playing by themselves, so nothing can go silent.
        AudioUnitSetParameter(_fx.audioUnit, 11, kAudioUnitScope_Global, 0, 0, 0);
        [_engine attachNode:_source]; [_engine connect:_source to:_fx format:f]; [_engine connect:_fx to:_engine.mainMixerNode format:f];
        NSError* e; NSString* problem = nil;
        if (![_engine startAndReturnError:&e]) problem = e.localizedDescription;
        if (!problem) problem = sys->start();
        if (!problem && fabs(sys->rate - rate) > 1) problem = @"la sortida i la captura van a velocitats diferents";
        if (problem) { [self stopMac]; _name.stringValue = [@"No puc: " stringByAppendingString:problem]; return; }
        _mac.title = @"Atura"; _name.stringValue = @"Esperant so. Si macOS ho demana, permet-ho";
        _watch = [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer* t) {
            if (@available(macOS 14.2, *)) {
                if (self->_muted || !self->_system || !self->_system->heard) return;
                self->_muted = YES; [t invalidate];
                if (self->_system->muteOthers()) AudioUnitSetParameter(self->_fx.audioUnit, 11, kAudioUnitScope_Global, 0, 1, 0);
                self->_name.stringValue = @"Delay sobre tot el que sona al Mac";
            }
        }];
    } else _name.stringValue = @"Cal macOS 14.2 o posterior";
}
// Coming back from the permission question: listen again, now allowed.
- (void)applicationDidBecomeActive:(NSNotification*)n { if (_source && !_muted) { [self stopMac]; [self startMac]; } }
- (void)applicationWillTerminate:(NSNotification*)n { [self stopMac]; }
- (void)toggle { if (_player.playing) { [_player pause]; _play.title = @"Play"; } else { [_player play]; _play.title = @"Pausa"; } }
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)a { return YES; }
@end
int main() { @autoreleasepool { NSApplication* a = NSApplication.sharedApplication; a.activationPolicy = NSApplicationActivationPolicyRegular; App* d = [App new]; a.delegate = d; [a run]; } }
