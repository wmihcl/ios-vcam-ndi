#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#include <math.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>
#import <mach/mach.h>
#import "AVAssetStreamAdapter.h"
#import "NDIVCam.h"
#import "NDIVPaths.h"

// ======================== OBFUSCATION & ENCRYPTION ========================

// XOR encryption for strings - ACTIVE
static inline NSString *_xdec(const char *str, char key) {
    size_t len = strlen(str);
    char *dec = malloc(len + 1);
    for (size_t i = 0; i < len; i++) dec[i] = str[i] ^ key;
    dec[len] = 0;  // null terminator
    NSString *result = [NSString stringWithUTF8String:dec];
    free(dec);
    return result;
}

// Obfuscated variable names
static BOOL _a9x = YES;  // ALWAYS ENABLED by default
static NSString *_b7k = nil;
static id _c5m = nil;
static CVPixelBufferRef _d3n = NULL;
static id _e1p = nil;
static NSMutableDictionary *_f8q = nil;
static BOOL _initialized = NO;

// Anti-jailbreak-detection hooks switch (prefs key "antiDetect", default YES).
// They make NSFileManager lie about /var/jb etc. — safe for user apps, fatal for
// system processes, so _antiDetect is only applied in user app processes.
static BOOL _antiDetect = YES;

// NDI frame source (ndivcamrecv daemon -> shared-memory bridge). When _ndiMode is
// YES the frames come from NDIVBridge instead of the HTTP/HLS stream adapter.
static BOOL _ndiMode = NO;
static BOOL _ndiPrefKeySeen = NO;

static CVPixelBufferRef _current_frame(BOOL forPhoto);

// ======================== ANTI-DEBUGGING ========================

static void _check_debugger(void) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    struct kinfo_proc info = {0};
    size_t size = sizeof(info);
    
    if (sysctl(mib, 4, &info, &size, NULL, 0) == 0) {
        if (info.kp_proc.p_flag & P_TRACED) {
            exit(0);
        }
    }
    
    // REMOVED: task_get_exception_ports crash on iOS 16.7.15
}

static void _anti_hook_check(void) {
    Dl_info info;
    if (dladdr(dlsym(RTLD_DEFAULT, "ptrace"), &info)) {
        if (strstr(info.dli_fname, "substrate") || strstr(info.dli_fname, "substitute")) {
            // Detected substrate/substitute
        }
    }
}

// ======================== ANTI-JAILBREAK DETECTION BYPASS ========================

%hook NSFileManager

- (BOOL)fileExistsAtPath:(NSString *)path {
    if (!_antiDetect) return %orig;
    static NSArray *blockedPaths = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        blockedPaths = @[
            @"/Applications/Cydia.app",
            @"/Applications/Sileo.app",
            @"/Library/MobileSubstrate",
            @"/usr/sbin/sshd",
            @"/bin/bash",
            @"/usr/bin/ssh",
            @"/private/var/lib/apt",
            @"/private/var/lib/cydia",
            @"/private/var/stash",
            @"/private/var/tmp/cydia.log",
            @"/var/cache/apt",
            @"/var/lib/cydia",
            @"/etc/apt",
            @"/bin/sh",
            @"/usr/libexec/sftp-server",
            @"/usr/libexec/ssh-keysign",
            @"/Library/PreferenceBundles",
            @"/Library/PreferenceLoader",
            @"/.installed_unc0ver",
            @"/.bootstrapped_electra",
            @"/usr/share/jailbreak",
            @"/etc/apt/sources.list.d",
            @"/var/jb"
        ];
    });
    
    for (NSString *blocked in blockedPaths) {
        if ([path hasPrefix:blocked] || [path containsString:blocked]) {
            return NO;
        }
    }
    
    return %orig;
}

- (BOOL)isReadableFileAtPath:(NSString *)path {
    if (!_antiDetect) return %orig;
    static NSArray *blockedPaths = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        blockedPaths = @[
            @"/Applications/Cydia.app",
            @"/Applications/Sileo.app",
            @"/Library/MobileSubstrate",
            @"/private/var/lib/cydia",
            @"/var/jb"
        ];
    });
    
    for (NSString *blocked in blockedPaths) {
        if ([path containsString:blocked]) {
            return NO;
        }
    }
    return %orig;
}

%end

%hook UIApplication

- (BOOL)canOpenURL:(NSURL *)url {
    if (!_antiDetect) return %orig;
    NSString *scheme = url.scheme.lowercaseString;
    static NSArray *blockedSchemes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        blockedSchemes = @[@"cydia", @"sileo", @"zbra", @"installer", @"undecimus", @"filza"];
    });
    
    if ([blockedSchemes containsObject:scheme]) {
        return NO;
    }
    return %orig;
}

%end

// ======================== CAMERA DEVICE EMULATION ========================

@interface AVCaptureDevice (Private)
@property (nonatomic, readonly) NSString *uniqueID;
@property (nonatomic, readonly) NSString *modelID;
@property (nonatomic, readonly) NSString *manufacturer;
@property (nonatomic, readonly) NSString *localizedName;
@end

static NSDictionary *_get_device_specs(void) {
    static NSDictionary *specs = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        struct utsname systemInfo;
        uname(&systemInfo);
        NSString *deviceModel = [NSString stringWithCString:systemInfo.machine encoding:NSUTF8StringEncoding];
        
        NSDictionary *cameraSpecs = @{
            @"iPhone15,2": @{@"name": @"Back Camera", @"manufacturer": @"Apple", @"modelID": @"com.apple.avfoundation.avcapturedevice.built-in_video:0"},
            @"iPhone15,3": @{@"name": @"Back Camera", @"manufacturer": @"Apple", @"modelID": @"com.apple.avfoundation.avcapturedevice.built-in_video:0"},
            @"iPhone14,7": @{@"name": @"Back Camera", @"manufacturer": @"Apple", @"modelID": @"com.apple.avfoundation.avcapturedevice.built-in_video:0"},
            @"iPhone14,8": @{@"name": @"Back Camera", @"manufacturer": @"Apple", @"modelID": @"com.apple.avfoundation.avcapturedevice.built-in_video:0"},
            @"iPhone14,2": @{@"name": @"Back Camera", @"manufacturer": @"Apple", @"modelID": @"com.apple.avfoundation.avcapturedevice.built-in_video:0"},
            @"iPhone14,3": @{@"name": @"Back Camera", @"manufacturer": @"Apple", @"modelID": @"com.apple.avfoundation.avcapturedevice.built-in_video:0"},
        };
        
        specs = cameraSpecs[deviceModel] ?: @{@"name": @"Back Camera", @"manufacturer": @"Apple", @"modelID": @"com.apple.avfoundation.avcapturedevice.built-in_video:0"};
    });
    return specs;
}

%hook AVCaptureDevice

- (NSString *)uniqueID {
    if (_a9x) {
        NSString *original = %orig;
        return original ?: _get_device_specs()[@"modelID"];
    }
    return %orig;
}

- (NSString *)modelID {
    if (_a9x) {
        return _get_device_specs()[@"modelID"];
    }
    return %orig;
}

- (NSString *)manufacturer {
    if (_a9x) {
        return _get_device_specs()[@"manufacturer"];
    }
    return %orig;
}

- (NSString *)localizedName {
    if (_a9x) {
        return _get_device_specs()[@"name"];
    }
    return %orig;
}

- (AVCaptureDeviceType)deviceType {
    if (_a9x) {
        return AVCaptureDeviceTypeBuiltInWideAngleCamera;
    }
    return %orig;
}

- (AVCaptureDevicePosition)position {
    if (_a9x) {
        return AVCaptureDevicePositionBack;
    }
    return %orig;
}

- (BOOL)hasFlash {
    if (_a9x) return YES;
    return %orig;
}

- (BOOL)hasTorch {
    if (_a9x) return YES;
    return %orig;
}

- (BOOL)isFocusModeSupported:(AVCaptureFocusMode)focusMode {
    if (_a9x) return YES;
    return %orig;
}

- (BOOL)isExposureModeSupported:(AVCaptureExposureMode)exposureMode {
    if (_a9x) return YES;
    return %orig;
}

- (BOOL)isWhiteBalanceModeSupported:(AVCaptureWhiteBalanceMode)whiteBalanceMode {
    if (_a9x) return YES;
    return %orig;
}

%end

// ======================== STREAM INJECTION ========================

@interface _AVDisplayTarget : NSObject
@property (nonatomic, weak) AVCaptureVideoPreviewLayer *layer;
- (void)updateDisplay:(CADisplayLink *)link;
@end

@implementation _AVDisplayTarget
- (void)updateDisplay:(CADisplayLink *)link {
    AVCaptureVideoPreviewLayer *layer = self.layer;
    if (!layer) { [link invalidate]; return; }
    
    CALayer *overlay = objc_getAssociatedObject(layer, @selector(updateDisplay:));
    if (!overlay) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    overlay.frame = layer.bounds;

    CVPixelBufferRef frame = _current_frame(YES);

    if (frame) {
        IOSurfaceRef surface = CVPixelBufferGetIOSurface(frame);
        if (surface) {
            overlay.contents = (__bridge id)surface;
            overlay.hidden = NO;
            for (CALayer *sub in layer.sublayers) {
                if (sub != overlay) sub.hidden = YES;
            }
        }
        CVPixelBufferRelease(frame);
    } else {
        overlay.hidden = YES;
        for (CALayer *sub in layer.sublayers) {
            if (sub != overlay) sub.hidden = NO;
        }
    }
    [CATransaction commit];
}
@end

// ======================== NDI FRAME SOURCE ========================

static NSLock *g_ndiLock = nil;
static dispatch_once_t g_ndiOnce;
static CVPixelBufferRef g_ndiCopy = NULL;   // idle copy of the newest slot, reused
static int32_t g_ndiCopyW = 0;
static int32_t g_ndiCopyH = 0;
static int32_t g_ndiStaleSeq = -1;
static CFAbsoluteTime g_ndiStaleSince = 0;
static CFAbsoluteTime g_ndiNextAttach = 0;

static void _ndi_setup(void) {
    dispatch_once(&g_ndiOnce, ^{ g_ndiLock = [[NSLock alloc] init]; });
}

static NDIVBridgeHeader *_ndi_header_unlocked(void) {
    NDIVBridge *bridge = [NDIVBridge shared];
    NDIVBridgeHeader *header = bridge.mapped ? bridge.header : NULL;
    if (header && header->magic == NDIVMagic && header->version == NDIVVersion) return header;
    return NULL;
}

static NDIVBridgeHeader *_ndi_header(void) {
    _ndi_setup();
    [g_ndiLock lock];
    NDIVBridgeHeader *header = _ndi_header_unlocked();
    [g_ndiLock unlock];
    return header;
}

/// Attaches to the receiver daemon's bridge. Retries at most once a second while the
/// daemon is not up yet, and drops a live mapping whose producer went quiet for 5 s
/// (the daemon restarted and recreated the bridge file under a new inode).
static NDIVBridgeHeader *_ndi_attach_header(void) {
    _ndi_setup();
    [g_ndiLock lock];
    NDIVBridge *bridge = [NDIVBridge shared];
    NDIVBridgeHeader *header = _ndi_header_unlocked();
    const CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();

    if (header) {
        const int32_t seq = __atomic_load_n(&header->seq, __ATOMIC_ACQUIRE);
        if (seq != g_ndiStaleSeq) {
            g_ndiStaleSeq = seq;
            g_ndiStaleSince = now;
        } else if (now - g_ndiStaleSince > 5.0) {
            [bridge detach];
            header = NULL;
            g_ndiStaleSince = now;
            g_ndiStaleSeq = -1;
        }
        if (header) {
            [g_ndiLock unlock];
            return header;
        }
    }

    if (now >= g_ndiNextAttach) {
        g_ndiNextAttach = now + 1.0;
        if ([bridge attachExisting]) {
            header = _ndi_header_unlocked();
            if (header) {
                g_ndiStaleSeq = __atomic_load_n(&header->seq, __ATOMIC_ACQUIRE);
                g_ndiStaleSince = now;
                [g_ndiLock unlock];
                return header;
            }
            [bridge detach];
        }
    }
    [g_ndiLock unlock];
    return NULL;
}

/// Copies the newest NDI slot into a 32BGRA CVPixelBuffer and returns it +1 retained.
/// `largest` picks the biggest valid slot (still photos), otherwise the newest
/// published slot (readyIndex) is used. The slot is validated against the producer's
/// sequence counter so a frame the daemon was still writing is never handed on torn.
static CVPixelBufferRef _ndi_latest_frame(BOOL largest) {
    NDIVBridgeHeader *header = _ndi_attach_header();
    if (!header) return NULL;

    [g_ndiLock lock];
    CVPixelBufferRef out = NULL;
    for (int attempt = 0; attempt < 3 && !out; attempt++) {
        const int32_t seq0 = __atomic_load_n(&header->seq, __ATOMIC_ACQUIRE);
        int32_t idx = __atomic_load_n(&header->readyIndex, __ATOMIC_ACQUIRE);

        if (largest) {
            int64_t bestPixels = 0;
            for (int i = 0; i < NDIVSlotCount; i++) {
                const int32_t sw = header->slotWidth[i], sh = header->slotHeight[i], ss = header->slotStride[i];
                if (sw <= 0 || sh <= 0 || ss < sw * 4) continue;
                const int64_t pixels = (int64_t)sw * (int64_t)sh;
                if (pixels > bestPixels || (pixels == bestPixels && i == idx)) {
                    bestPixels = pixels;
                    idx = i;
                }
            }
        }

        if (idx < 0 || idx >= NDIVSlotCount) break;
        const int32_t w = header->slotWidth[idx];
        const int32_t h = header->slotHeight[idx];
        const int32_t stride = header->slotStride[idx];
        if (w <= 0 || h <= 0 || stride < w * 4 || w > NDIVMaxWidth || h > NDIVMaxHeight) break;

        const uint8_t *src = (const uint8_t *)header + NDIVPayloadOffset() + (size_t)idx * NDIVSlotBytes;

        CVPixelBufferRef buf = NULL;
        if (g_ndiCopy && g_ndiCopyW == w && g_ndiCopyH == h && CFGetRetainCount(g_ndiCopy) == 1) {
            buf = (CVPixelBufferRef)CFRetain(g_ndiCopy);
        } else if (CVPixelBufferCreate(kCFAllocatorDefault, (size_t)w, (size_t)h,
                                       kCVPixelFormatType_32BGRA,
                                       (__bridge CFDictionaryRef)@{
                                           (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
                                           (id)kCVPixelBufferCGImageCompatibilityKey: @YES,
                                           (id)kCVPixelBufferCGBitmapContextCompatibilityKey: @YES,
                                       }, &buf) == kCVReturnSuccess && buf) {
            // fresh buffer
        } else {
            buf = NULL;
        }
        if (!buf) break;

        CVPixelBufferLockBaseAddress(buf, 0);
        uint8_t *dst = CVPixelBufferGetBaseAddress(buf);
        const size_t dstStride = CVPixelBufferGetBytesPerRow(buf);
        if (dst && dstStride >= (size_t)w * 4) {
            for (int32_t y = 0; y < h; y++) {
                memcpy(dst + (size_t)y * dstStride,
                       src + (size_t)y * (size_t)stride,
                       (size_t)w * 4);
            }
        }
        CVPixelBufferUnlockBaseAddress(buf, 0);

        if (__atomic_load_n(&header->seq, __ATOMIC_ACQUIRE) != seq0) {
            // The producer committed another frame while we copied: retry.
            CFRelease(buf);
            continue;
        }

        if (g_ndiCopy != buf) {
            if (g_ndiCopy) CFRelease(g_ndiCopy);
            g_ndiCopy = (CVPixelBufferRef)CFRetain(buf);
        }
        g_ndiCopyW = w;
        g_ndiCopyH = h;
        out = buf;
    }
    [g_ndiLock unlock];
    return out;
}

/// +1 retained newest frame for this process: NDI bridge in NDI mode, the HTTP/HLS
/// stream buffer otherwise. Returns NULL while no source frame is available yet.
static CVPixelBufferRef _current_frame(BOOL forPhoto) {
    if (_ndiMode) {
        CVPixelBufferRef frame = _ndi_latest_frame(forPhoto);
        if (frame) return frame;
    }
    @synchronized(_e1p) {
        if (_d3n) return CVPixelBufferRetain(_d3n);
    }
    return NULL;
}

static void _init_stream(void) {
    if (_initialized) return;
    
    static dispatch_once_t token;
    dispatch_once(&token, ^{
        _check_debugger();
        _anti_hook_check();
        
        if (!_e1p) _e1p = [NSObject new];
        if (!_f8q) _f8q = [NSMutableDictionary new];

        // Obfuscated preference path
        NSString *prefPath = _xdec("\x6d\x34\x23\x30\x6d\x2f\x2d\x20\x2b\x2e\x27\x6d\x0e\x2b\x20\x30\x23\x30\x3b\x6d\x12\x30\x27\x24\x27\x30\x27\x2c\x21\x27\x31\x6d\x21\x2d\x2f\x6c\x23\x32\x32\x2e\x27\x6c\x23\x34\x24\x2d\x37\x2c\x26\x23\x36\x2b\x2d\x2c\x6c\x21\x31\x6c\x32\x2e\x2b\x31\x36", 0x42);
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:prefPath];
        
        // Check if explicitly disabled
        if (prefs && prefs[_xdec("\x27\x2c\x23\x20\x2e\x27\x26", 0x42)]) {
            BOOL enabled = [prefs[_xdec("\x27\x2c\x23\x20\x2e\x27\x26", 0x42)] boolValue];
            if (!enabled) {
                _a9x = NO;
                return;
            }
        }
        
        // Always enabled unless explicitly disabled
        _a9x = YES;
        
        if (prefs && prefs[_xdec("\x31\x36\x30\x27\x23\x2f\x17\x10\x0e", 0x42)]) {
            _b7k = [prefs[_xdec("\x31\x36\x30\x27\x23\x2f\x17\x10\x0e", 0x42)] copy];
        } else {
            // Obfuscated default stream URL - localhost for testing
            _b7k = @"http://127.0.0.1:8888/live/stream/index.m3u8";
        }

        // NDI source selection: the "ndiEnabled" switch in the same plist, or a
        // streamURL with the ndi: scheme. Without an explicit switch a bridge that
        // already publishes (NDI receiver enabled) also selects the NDI source.
        if (prefs && prefs[@"ndiEnabled"] != nil) {
            _ndiPrefKeySeen = YES;
            _ndiMode = [prefs[@"ndiEnabled"] boolValue];
        }
        if (_b7k.length > 0 && [[_b7k lowercaseString] hasPrefix:@"ndi:"]) {
            _ndiMode = YES;
        }
        if (!_ndiPrefKeySeen && !_ndiMode) {
            NDIVBridgeHeader *bridgeHeader = _ndi_attach_header();
            if (bridgeHeader &&
                __atomic_load_n(&bridgeHeader->enabled, __ATOMIC_ACQUIRE) &&
                __atomic_load_n(&bridgeHeader->connected, __ATOMIC_ACQUIRE)) {
                _ndiMode = YES;
            }
        }
        if (_ndiMode) {
            // Frames arrive through NDIVBridge from the ndivcamrecv daemon; no URL
            // based stream adapter is started (the URL may be "ndi:" or a placeholder).
            _initialized = YES;
            return;
        }

        NSURL *url = [NSURL URLWithString:_b7k];
        if (!url) return;

        AVAssetStreamAdapter *adapter = [[AVAssetStreamAdapter alloc] initWithURL:url];
        adapter.pixelBufferCallback = ^(CVPixelBufferRef buffer) {
            if (!buffer) return;
            @synchronized(_e1p) {
                if (_d3n) CVPixelBufferRelease(_d3n);
                _d3n = CVPixelBufferRetain(buffer);
            }
        };
        [adapter startStreaming];
        _c5m = adapter;
        _initialized = YES;
    });
}

static CMSampleBufferRef _sample_buffer_with_pixel_buffer(CVPixelBufferRef pixelBuffer, CMSampleBufferRef timingSource) {
    if (!pixelBuffer) return NULL;

    CMVideoFormatDescriptionRef formatDesc = NULL;
    if (CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, pixelBuffer, &formatDesc) != noErr || !formatDesc) {
        return NULL;
    }

    CMSampleTimingInfo timing;
    if (timingSource) {
        if (CMSampleBufferGetSampleTimingInfo(timingSource, 0, &timing) != noErr) {
            timing.duration = CMTimeMake(1, 30);
            timing.presentationTimeStamp = CMTimeMakeWithSeconds(CACurrentMediaTime(), 1000000);
            timing.decodeTimeStamp = kCMTimeInvalid;
        }
    } else {
        timing.duration = CMTimeMake(1, 30);
        timing.presentationTimeStamp = CMTimeMakeWithSeconds(CACurrentMediaTime(), 1000000);
        timing.decodeTimeStamp = kCMTimeInvalid;
    }

    CMSampleBufferRef sampleBuffer = NULL;
    OSStatus status = CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, pixelBuffer, formatDesc, &timing, &sampleBuffer);
    CFRelease(formatDesc);
    return (status == noErr) ? sampleBuffer : NULL;
}

static CMSampleBufferRef _create_buffer(CMSampleBufferRef original) {
    CVPixelBufferRef pixelBuffer = _current_frame(NO);
    if (!pixelBuffer) return NULL;
    CMSampleBufferRef sampleBuffer = _sample_buffer_with_pixel_buffer(pixelBuffer, original);
    CVPixelBufferRelease(pixelBuffer);
    return sampleBuffer;
}

%hook AVCaptureVideoDataOutput

- (void)setSampleBufferDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate>)delegate
                          queue:(dispatch_queue_t)queue {
    if (!_a9x || !delegate) {
        %orig;
        return;
    }
    _init_stream();

    Class delegateClass = object_getClass(delegate);
    NSString *className = NSStringFromClass(delegateClass);
    SEL selector = @selector(captureOutput:didOutputSampleBuffer:fromConnection:);

    @synchronized(_f8q) {
        if (!_f8q[className]) {
            Method method = class_getInstanceMethod(delegateClass, selector);
            if (method) {
                const char *typeEncoding = method_getTypeEncoding(method);
                IMP originalIMP = method_getImplementation(method);
                _f8q[className] = [NSValue valueWithPointer:originalIMP];

                __block NSString *cachedClassName = className;
                IMP replacementIMP = imp_implementationWithBlock(^(id target,
                                                                   AVCaptureOutput *output,
                                                                   CMSampleBufferRef sampleBuffer,
                                                                   AVCaptureConnection *connection) {
                    CMSampleBufferRef modifiedBuffer = NULL;
                    if (_a9x) modifiedBuffer = _create_buffer(sampleBuffer);
                    CMSampleBufferRef finalBuffer = modifiedBuffer ? modifiedBuffer : sampleBuffer;

                    IMP cachedIMP = NULL;
                    @synchronized(_f8q) {
                        NSValue *impValue = _f8q[cachedClassName];
                        if (impValue) cachedIMP = (IMP)[impValue pointerValue];
                    }
                    if (cachedIMP) {
                        ((void(*)(id, SEL, AVCaptureOutput *, CMSampleBufferRef, AVCaptureConnection *))cachedIMP)
                            (target, selector, output, finalBuffer, connection);
                    }
                    if (modifiedBuffer) CFRelease(modifiedBuffer);
                });

                BOOL methodAdded = class_addMethod(delegateClass, selector, replacementIMP, typeEncoding);
                if (!methodAdded) {
                    method_setImplementation(method, replacementIMP);
                }
            }
        }
    }
    %orig;
}

%end

%hook AVSampleBufferDisplayLayer

- (void)enqueueSampleBuffer:(CMSampleBufferRef)sampleBuffer {
    if (!_a9x) { %orig; return; }
    _init_stream();

    CMSampleBufferRef modifiedBuffer = _create_buffer(sampleBuffer);
    if (modifiedBuffer) {
        %orig(modifiedBuffer);
        CFRelease(modifiedBuffer);
        return;
    }
    %orig(sampleBuffer);
}

%end

// ======================== STILL PHOTO QUALITY ========================
//
// The still path used to hand the raw stream frame back to the app, which then
// stretched it to the requested photo size with a bilinear scaler: the picture came
// out soft. Stills are now rendered at the capture buffer's own geometry from the
// largest available NDI slot (up to 2560x1920) with a Lanczos-3 aspect-fill and a
// light sharpen, so the app gets exactly the buffer size it asked for without a
// stretch, and the orientation pre-transform matches the stock camera's EXIF flow.

static CGColorSpaceRef _still_colorspace(void) {
    static CGColorSpaceRef space = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB) ?: CGColorSpaceCreateDeviceRGB();
    });
    return space;
}

static CIContext *_still_context(void) {
    static CIContext *context = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        context = [CIContext contextWithOptions:@{
            kCIContextUseSoftwareRenderer: @YES,
            kCIContextHighQualityDownsample: @YES,
            kCIContextWorkingColorSpace: (__bridge id)_still_colorspace(),
            kCIContextOutputColorSpace: (__bridge id)_still_colorspace(),
        }];
    });
    return context;
}

static int _exif_orientation_from(NSDictionary *metadata) {
    if (![metadata isKindOfClass:[NSDictionary class]]) return 0;
    id top = metadata[(id)kCGImagePropertyOrientation];
    if ([top respondsToSelector:@selector(intValue)]) {
        int value = [top intValue];
        if (value >= 1 && value <= 8) return value;
    }
    NSDictionary *tiff = metadata[(id)kCGImagePropertyTIFFDictionary];
    if ([tiff isKindOfClass:[NSDictionary class]]) {
        id tiffValue = tiff[(id)kCGImagePropertyTIFFOrientation];
        if ([tiffValue respondsToSelector:@selector(intValue)]) {
            int value = [tiffValue intValue];
            if (value >= 1 && value <= 8) return value;
        }
    }
    return 0;
}

static int _inverse_exif(int orientation) {
    switch (orientation) {
        case kCGImagePropertyOrientationRight: return kCGImagePropertyOrientationLeft;
        case kCGImagePropertyOrientationLeft:  return kCGImagePropertyOrientationRight;
        case kCGImagePropertyOrientationUp:
        case kCGImagePropertyOrientationUpMirrored:
        case kCGImagePropertyOrientationDown:
        case kCGImagePropertyOrientationDownMirrored:
        case kCGImagePropertyOrientationLeftMirrored:
        case kCGImagePropertyOrientationRightMirrored:
            return orientation;
        default:
            return kCGImagePropertyOrientationUp;
    }
}

static int _compose_exif(int first, int second) {
    static const uint8_t table[9][9] = {
        {0, 0, 0, 0, 0, 0, 0, 0, 0},
        {0, 1, 2, 3, 4, 5, 6, 7, 8},
        {0, 2, 1, 4, 3, 8, 7, 6, 5},
        {0, 3, 4, 1, 2, 7, 8, 5, 6},
        {0, 4, 3, 2, 1, 6, 5, 8, 7},
        {0, 5, 6, 7, 8, 1, 2, 3, 4},
        {0, 6, 5, 8, 7, 4, 3, 2, 1},
        {0, 7, 8, 5, 6, 3, 4, 1, 2},
        {0, 8, 7, 6, 5, 2, 1, 4, 3},
    };
    if (first < 1 || first > 8 || second < 1 || second > 8) return kCGImagePropertyOrientationUp;
    return (int)table[first][second];
}

static int _display_exif_for_output(int outOri) {
    switch (outOri) {
        case 1: return kCGImagePropertyOrientationUp;
        case 2: return kCGImagePropertyOrientationDown;
        case 3: return kCGImagePropertyOrientationRight;
        case 4: return kCGImagePropertyOrientationLeft;
        default: return kCGImagePropertyOrientationUp;
    }
}

/// Pre-rotation applied to the capture buffer so the picture is upright once the app
/// applies the photo's EXIF orientation tag (same D4 mapping NDIVCam uses for stills).
static int _photo_pretransform(int exifOri, size_t width, size_t height) {
    if (exifOri < 1 || exifOri > 8) exifOri = kCGImagePropertyOrientationRight;
    if (width == 0 || height == 0) return exifOri;
    if (width < height) return _inverse_exif(exifOri); // buffer already portrait
    int outOri = 1;
    switch (exifOri) {
        case kCGImagePropertyOrientationRight: outOri = 1; break;
        case kCGImagePropertyOrientationLeft:  outOri = 2; break;
        case kCGImagePropertyOrientationUp:    outOri = 3; break;
        case kCGImagePropertyOrientationDown:  outOri = 4; break;
        default: outOri = 1; break;
    }
    return _compose_exif(_display_exif_for_output(outOri), _inverse_exif(exifOri));
}

/// Aspect-fill scale to (targetWidth, targetHeight): Lanczos-3 whenever the scale
/// differs from 1 plus a light luminance sharpen. Never downscales the content below
/// the source when the target is larger.
static CIImage *_aspect_fill_lanczos(CIImage *image, size_t targetWidth, size_t targetHeight) {
    if (!image || targetWidth == 0 || targetHeight == 0) return image;
    if (image.extent.origin.x != 0.0 || image.extent.origin.y != 0.0) {
        image = [image imageByApplyingTransform:
                 CGAffineTransformMakeTranslation(-image.extent.origin.x, -image.extent.origin.y)];
    }
    const CGFloat sourceWidth = image.extent.size.width;
    const CGFloat sourceHeight = image.extent.size.height;
    if (sourceWidth <= 0.0 || sourceHeight <= 0.0) return nil;

    const CGFloat scale = MAX((CGFloat)targetWidth / sourceWidth, (CGFloat)targetHeight / sourceHeight);
    if (fabs(scale - 1.0) <= 0.03) return image;

    const CGFloat scaledWidth = sourceWidth * scale;
    const CGFloat scaledHeight = sourceHeight * scale;
    const CGFloat dx = (scaledWidth - (CGFloat)targetWidth) / 2.0;
    const CGFloat dy = (scaledHeight - (CGFloat)targetHeight) / 2.0;

    CIImage *lanczos = [image imageByApplyingFilter:@"CILanczosScaleTransform"
                                withInputParameters:@{
                                    @"inputScale": @(scale),
                                    @"inputAspectRatio": @(1.0),
                                }];
    image = (lanczos && !CGRectIsEmpty(lanczos.extent))
        ? lanczos
        : [image imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];

    image = [image imageByCroppingToRect:CGRectMake(dx, dy, (CGFloat)targetWidth, (CGFloat)targetHeight)];
    image = [image imageByApplyingTransform:CGAffineTransformMakeTranslation(-dx, -dy)];

    CIImage *sharpened = [[image imageByClampingToExtent] imageByApplyingFilter:@"CISharpenLuminance"
                                                           withInputParameters:@{
                                                               @"inputSharpness": @(0.25),
                                                               @"inputRadius": @(1.0),
                                                           }];
    if (sharpened) {
        image = [sharpened imageByCroppingToRect:CGRectMake(0.0, 0.0, (CGFloat)targetWidth, (CGFloat)targetHeight)];
    }
    return image;
}

/// Source frame as a CIImage, normalized to portrait viewfinder space in NDI mode
/// (landscape streams rotated, mirror applied) like the NDIVCam still pipeline.
static CIImage *_photo_source_image(CVPixelBufferRef src) {
    if (!src) return nil;
    CIImage *image = [CIImage imageWithCVPixelBuffer:src];
    if (!image) return nil;
    if (_ndiMode) {
        if (image.extent.size.width > image.extent.size.height) {
            image = [image imageByApplyingOrientation:kCGImagePropertyOrientationRight];
        }
        NDIVBridgeHeader *header = _ndi_header();
        if (header && __atomic_load_n(&header->mirror, __ATOMIC_RELAXED)) {
            image = [image imageByApplyingOrientation:kCGImagePropertyOrientationUpMirrored];
        }
    }
    return image;
}

static BOOL _render_format_is_renderable(OSType format) {
    switch (format) {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
        case kCVPixelFormatType_420YpCbCr8Planar:
        case kCVPixelFormatType_420YpCbCr8PlanarFullRange:
        case kCVPixelFormatType_422YpCbCr8:
        case kCVPixelFormatType_422YpCbCr8_yuvs:
        case kCVPixelFormatType_32BGRA:
        case kCVPixelFormatType_32RGBA:
            return YES;
        default:
            return NO;
    }
}

/// Renders `src` into `target` (the capture buffer with the geometry the app asked
/// for) with aspect-fill Lanczos, keeping the buffer format and attachments intact.
static BOOL _render_photo_into_buffer(CVPixelBufferRef target, CVPixelBufferRef src, NSDictionary *metadata) {
    if (!target || !src) return NO;
    if (!_render_format_is_renderable(CVPixelBufferGetPixelFormatType(target))) return NO;
    const size_t width = CVPixelBufferGetWidth(target);
    const size_t height = CVPixelBufferGetHeight(target);
    if (width == 0 || height == 0) return NO;

    CIImage *base = _photo_source_image(src);
    if (!base) return NO;

    int exifOri = _exif_orientation_from(metadata);
    if (exifOri == 0) exifOri = kCGImagePropertyOrientationRight;
    const int preTransform = _photo_pretransform(exifOri, width, height);
    CIImage *image = base;
    if (preTransform >= 2 && preTransform <= 8) {
        image = [image imageByApplyingOrientation:(CGImagePropertyOrientation)preTransform];
    }
    image = _aspect_fill_lanczos(image, width, height);
    if (!image) return NO;

    @try {
        [_still_context() render:image
                toCVPixelBuffer:target
                         bounds:CGRectMake(0.0, 0.0, (CGFloat)width, (CGFloat)height)
                     colorSpace:_still_colorspace()];
    } @catch (NSException *exception) {
        return NO;
    }
    return YES;
}

/// Rewrites the JPEG pixel data of `original` with the current source frame rendered
/// at the JPEG's own pixel dimensions (Lanczos aspect-fill), keeping the EXIF/TIFF
/// orientation tag and pixel size metadata consistent with the new pixels.
static NSData *_still_jpeg_replacing_pixels(NSData *original, NSDictionary *metadata) {
    CVPixelBufferRef src = _current_frame(YES);
    if (!src) return nil;

    NSMutableDictionary *properties = [NSMutableDictionary dictionary];
    if ([metadata isKindOfClass:[NSDictionary class]]) {
        [properties addEntriesFromDictionary:metadata];
    }
    if (original.length > 0) {
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)original, NULL);
        if (source) {
            CFDictionaryRef copied = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
            if (copied) {
                [properties addEntriesFromDictionary:(__bridge_transfer NSDictionary *)copied];
            }
            CFRelease(source);
        }
    }

    size_t width = 0, height = 0;
    NSNumber *widthNumber = properties[(id)kCGImagePropertyPixelWidth];
    NSNumber *heightNumber = properties[(id)kCGImagePropertyPixelHeight];
    if ([widthNumber isKindOfClass:[NSNumber class]] && [heightNumber isKindOfClass:[NSNumber class]]) {
        width = (size_t)widthNumber.longLongValue;
        height = (size_t)heightNumber.longLongValue;
    }

    int exifOri = _exif_orientation_from(properties);
    if (exifOri == 0) exifOri = kCGImagePropertyOrientationRight;
    CIImage *image = _photo_source_image(src);
    if (!image) {
        CVPixelBufferRelease(src);
        return nil;
    }
    if (width == 0 || height == 0) {
        width = (size_t)image.extent.size.width;
        height = (size_t)image.extent.size.height;
    }
    const int preTransform = _photo_pretransform(exifOri, width, height);
    if (preTransform >= 2 && preTransform <= 8) {
        image = [image imageByApplyingOrientation:(CGImagePropertyOrientation)preTransform];
    }
    image = _aspect_fill_lanczos(image, width, height);
    CVPixelBufferRelease(src);
    if (!image || width == 0 || height == 0) return nil;

    CGImageRef rendered = NULL;
    @try {
        rendered = [_still_context() createCGImage:image
                                         fromRect:CGRectMake(0.0, 0.0, (CGFloat)width, (CGFloat)height)];
    } @catch (NSException *exception) {
        rendered = NULL;
    }
    if (!rendered) return nil;

    properties[(id)kCGImagePropertyPixelWidth] = @(width);
    properties[(id)kCGImagePropertyPixelHeight] = @(height);
    properties[(id)kCGImagePropertyOrientation] = @(exifOri);
    NSDictionary *tiff = properties[(id)kCGImagePropertyTIFFDictionary];
    if ([tiff isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *fixedTIFF = [tiff mutableCopy];
        fixedTIFF[(id)kCGImagePropertyTIFFOrientation] = @(exifOri);
        properties[(id)kCGImagePropertyTIFFDictionary] = fixedTIFF;
    }
    NSDictionary *exif = properties[(id)kCGImagePropertyExifDictionary];
    if ([exif isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *fixedEXIF = [exif mutableCopy];
        fixedEXIF[(id)kCGImagePropertyExifPixelXDimension] = @(width);
        fixedEXIF[(id)kCGImagePropertyExifPixelYDimension] = @(height);
        properties[(id)kCGImagePropertyExifDictionary] = fixedEXIF;
    }
    properties[(id)kCGImageDestinationLossyCompressionQuality] = @(0.95);

    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
                                                                        CFSTR("public.jpeg"), 1, NULL);
    if (!destination) {
        CGImageRelease(rendered);
        return nil;
    }
    CGImageDestinationAddImage(destination, rendered, (__bridge CFDictionaryRef)properties);
    const BOOL finished = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(rendered);
    return (finished && data.length > 0) ? data : nil;
}

/// Still sample buffer (old didFinishProcessingPhotoSampleBuffer path): renders at the
/// geometry of the sample buffer the app asked for instead of the raw stream size.
static CMSampleBufferRef _create_photo_buffer(CMSampleBufferRef original) {
    CVPixelBufferRef src = _current_frame(YES);
    if (!src) return _create_buffer(original);

    CVPixelBufferRef origPB = original ? CMSampleBufferGetImageBuffer(original) : NULL;
    CVPixelBufferRef rendered = NULL;
    if (origPB) {
        const size_t width = CVPixelBufferGetWidth(origPB);
        const size_t height = CVPixelBufferGetHeight(origPB);
        NSDictionary *metadata = nil;
        id ori = original ? (__bridge id)CMGetAttachment(original, kCGImagePropertyOrientation, NULL) : nil;
        if ([ori respondsToSelector:@selector(intValue)]) {
            metadata = @{ (id)kCGImagePropertyOrientation: ori };
        }
        if (width > 0 && height > 0 &&
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{} },
                                &rendered) == kCVReturnSuccess && rendered) {
            if (!_render_photo_into_buffer(rendered, src, metadata)) {
                CVPixelBufferRelease(rendered);
                rendered = NULL;
            }
        }
    }
    CVPixelBufferRelease(src);

    if (rendered) {
        CMSampleBufferRef sampleBuffer = _sample_buffer_with_pixel_buffer(rendered, original);
        CVPixelBufferRelease(rendered);
        if (sampleBuffer) return sampleBuffer;
    }
    return _create_buffer(original);
}

%hook NSObject

- (void)captureOutput:(AVCapturePhotoOutput *)output
        didFinishProcessingPhotoSampleBuffer:(CMSampleBufferRef)photoSampleBuffer
        previewPhotoSampleBuffer:(CMSampleBufferRef)previewSampleBuffer
        resolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings
        bracketSettings:(AVCaptureBracketedStillImageSettings *)bracketSettings
        error:(NSError *)error {
    if (!_a9x || error) { %orig; return; }

    CMSampleBufferRef modifiedPhoto = _create_photo_buffer(photoSampleBuffer);
    CMSampleBufferRef modifiedPreview = _create_photo_buffer(previewSampleBuffer);

    if (modifiedPhoto || modifiedPreview) {
        %orig(output,
              modifiedPhoto ? modifiedPhoto : photoSampleBuffer,
              modifiedPreview ? modifiedPreview : previewSampleBuffer,
              resolvedSettings,
              bracketSettings,
              error);
        if (modifiedPhoto) CFRelease(modifiedPhoto);
        if (modifiedPreview) CFRelease(modifiedPreview);
        return;
    }
    %orig;
}

%end

%hook AVCapturePhoto

- (CVPixelBufferRef)pixelBuffer {
    if (!_a9x) return %orig;
    CVPixelBufferRef src = _current_frame(YES);
    if (!src) return %orig;

    CVPixelBufferRef original = %orig;
    NSDictionary *metadata = [self respondsToSelector:@selector(metadata)] ? self.metadata : nil;
    if (original) {
        BOOL rendered = NO;
        @try {
            rendered = _render_photo_into_buffer(original, src, metadata);
        } @catch (NSException *exception) {
            rendered = NO;
        }
        CVPixelBufferRelease(src);
        if (rendered) return original;
        return original;
    }

    // Processed stills have no ISP pixel buffer: synthesize one at the requested size.
    size_t width = 0, height = 0;
    @try {
        if ([self respondsToSelector:@selector(resolvedSettings)]) {
            AVCaptureResolvedPhotoSettings *settings = [self resolvedSettings];
            if ([settings respondsToSelector:@selector(photoDimensions)]) {
                CMVideoDimensions dimensions = [settings photoDimensions];
                width = (size_t)dimensions.width;
                height = (size_t)dimensions.height;
            }
        }
    } @catch (NSException *exception) {
        width = 0; height = 0;
    }
    if (width == 0 || height == 0) {
        width = CVPixelBufferGetWidth(src);
        height = CVPixelBufferGetHeight(src);
    }

    CVPixelBufferRef out = NULL;
    if (width == 0 || height == 0 ||
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{} },
                            &out) != kCVReturnSuccess || !out) {
        CVPixelBufferRelease(src);
        return original;
    }
    BOOL rendered = NO;
    @try {
        rendered = _render_photo_into_buffer(out, src, metadata);
    } @catch (NSException *exception) {
        rendered = NO;
    }
    CVPixelBufferRelease(src);
    if (!rendered) {
        CVPixelBufferRelease(out);
        return original;
    }
    return (CVPixelBufferRef)CFAutorelease(out);
}

- (CVPixelBufferRef)previewPixelBuffer {
    if (!_a9x) return %orig;
    CVPixelBufferRef src = _current_frame(YES);
    if (!src) return %orig;

    CVPixelBufferRef original = %orig;
    NSDictionary *metadata = [self respondsToSelector:@selector(metadata)] ? self.metadata : nil;
    if (original) {
        @try {
            _render_photo_into_buffer(original, src, metadata);
        } @catch (NSException *exception) {
        }
    }
    CVPixelBufferRelease(src);
    return original;
}

- (CGImageRef)CGImageRepresentation {
    if (!_a9x) return %orig;
    CGImageRef original = %orig;
    CVPixelBufferRef src = _current_frame(YES);
    if (!src) return original;

    size_t width = original ? CGImageGetWidth(original) : 0;
    size_t height = original ? CGImageGetHeight(original) : 0;
    if (width == 0 || height == 0) {
        width = CVPixelBufferGetWidth(src);
        height = CVPixelBufferGetHeight(src);
    }

    CIImage *image = _photo_source_image(src);
    CVPixelBufferRelease(src);
    if (!image || width == 0 || height == 0) return original;

    NSDictionary *metadata = [self respondsToSelector:@selector(metadata)] ? self.metadata : nil;
    int exifOri = _exif_orientation_from(metadata);
    if (exifOri == 0) exifOri = kCGImagePropertyOrientationRight;
    const int preTransform = _photo_pretransform(exifOri, width, height);
    if (preTransform >= 2 && preTransform <= 8) {
        image = [image imageByApplyingOrientation:(CGImagePropertyOrientation)preTransform];
    }
    image = _aspect_fill_lanczos(image, width, height);
    if (!image) return original;

    CGImageRef rendered = NULL;
    @try {
        rendered = [_still_context() createCGImage:image
                                         fromRect:CGRectMake(0.0, 0.0, (CGFloat)width, (CGFloat)height)];
    } @catch (NSException *exception) {
        rendered = NULL;
    }
    if (!rendered) return original;
    return (CGImageRef)CFAutorelease(rendered);
}

- (NSData *)fileDataRepresentation {
    if (!_a9x) return %orig;
    NSData *original = %orig;
    NSDictionary *metadata = [self respondsToSelector:@selector(metadata)] ? self.metadata : nil;
    NSData *replaced = _still_jpeg_replacing_pixels(original, metadata);
    return replaced ?: original;
}

- (NSData *)fileDataRepresentationWithCustomizer:(id)customizer {
    if (!_a9x) return %orig;
    NSData *original = %orig;
    NSDictionary *metadata = [self respondsToSelector:@selector(metadata)] ? self.metadata : nil;
    NSData *replaced = _still_jpeg_replacing_pixels(original, metadata);
    return replaced ?: original;
}

%end

%hook AVCaptureVideoPreviewLayer

- (void)layoutSublayers {
    %orig;
    if (!_a9x) return;
    _init_stream();

    CALayer *overlay = objc_getAssociatedObject(self, @selector(updateDisplay:));
    if (!overlay) {
        overlay = [CALayer layer];
        overlay.contentsGravity = kCAGravityResizeAspectFill;
        overlay.zPosition = 999999;
        overlay.backgroundColor = [UIColor clearColor].CGColor;
        overlay.opaque = NO;
        overlay.hidden = YES;
        [self addSublayer:overlay];
        objc_setAssociatedObject(self, @selector(updateDisplay:), overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        _AVDisplayTarget *target = [_AVDisplayTarget new];
        target.layer = self;
        CADisplayLink *displayLink = [CADisplayLink displayLinkWithTarget:target selector:@selector(updateDisplay:)];
        displayLink.preferredFramesPerSecond = 30;
        [displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        
        objc_setAssociatedObject(self, @selector(layer), target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(self, @selector(displayLink), displayLink, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

%end

%hook AVCaptureDevice

+ (AVCaptureDevice *)defaultDeviceWithMediaType:(AVMediaType)mediaType {
    if (_a9x && [mediaType isEqualToString:AVMediaTypeVideo]) {
        _init_stream();
    }
    return %orig;
}

+ (AVCaptureDevice *)defaultDeviceWithDeviceType:(AVCaptureDeviceType)deviceType
                                       mediaType:(AVMediaType)mediaType
                                        position:(AVCaptureDevicePosition)position {
    if (_a9x && [mediaType isEqualToString:AVMediaTypeVideo]) {
        _init_stream();
    }
    return %orig;
}

%end

%ctor {
    @autoreleasepool {
        NSString *bundleID   = [[NSBundle mainBundle] bundleIdentifier];
        NSString *proc       = NSProcessInfo.processInfo.processName ?: @"";
        NSFileManager *fm    = [NSFileManager defaultManager];

        // ---- kill switches: no hooks at all if any of these files exist ----
        if ([fm fileExistsAtPath:@"/var/mobile/Library/Preferences/com.apple.avfoundation.cs.disabled"] ||
            [fm fileExistsAtPath:@"/var/mobile/Library/Preferences/com.apple.avfoundation.cs.off"]) {
            NSLog(@"[VirtualCamPro] kill switch present — skip init in %@", bundleID ?: proc);
            return;
        }

        // ---- only the three processes from AVFCameraSupport.plist ----
        // This is exactly the filter of the known-good NDIVCam build:
        //   Bundles:     com.apple.camera
        //   Executables: mediaserverd, applecamerad
        // The previous class-based filter injected the dylib into almost every
        // process (SpringBoard, backboardd, ...) and the anti-jailbreak
        // NSFileManager hook (hides /var/jb) then broke the jailbreak →
        // device hung at the Dopamine logo.
        // Known-good NDIVCam only had a narrow frame hook (BWNodeOutput) inside the
        // camera daemons. Our fork's hooks are app-process hooks: in mediaserverd /
        // applecamerad they call _init_stream() (AVAssetStreamAdapter / NDI bridge)
        // at boot and the media daemon stalls → device hangs at the Apple logo.
        // So: install hooks ONLY in the Camera app; daemons just load the dylib.
        BOOL isCameraApp  = [bundleID isEqualToString:@"com.apple.camera"];
        if (!isCameraApp) {
            NSLog(@"[VirtualCamPro] no init in %@ (proc=%@)", bundleID ?: @"(nil)", proc);
            return;
        }
        BOOL isDaemon = NO;

        _check_debugger();

        // Obfuscated preference path
        NSString *prefPath = _xdec("\x6d\x34\x23\x30\x6d\x2f\x2d\x20\x2b\x2e\x27\x6d\x0e\x2b\x20\x30\x23\x30\x3b\x6d\x12\x30\x27\x24\x27\x30\x27\x2c\x21\x27\x31\x6d\x21\x2d\x2f\x6c\x23\x32\x32\x2e\x27\x6c\x23\x34\x24\x2d\x37\x2c\x26\x23\x36\x2b\x2d\x2c\x6c\x21\x31\x6c\x32\x2e\x2b\x31\x36", 0x42);
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:prefPath];

        // Default OFF like the working NDIVCam: without a prefs file the camera
        // must behave normally (previously _a9x defaulted to YES with a dead
        // default stream URL -> black camera preview).
        BOOL prefEnabledSet = NO;
        _a9x = NO;
        if (prefs) {
            NSString *enabledKey = _xdec("\x27\x2c\x23\x20\x2e\x27\x26", 0x42);
            prefEnabledSet = (prefs[enabledKey] != nil);
            NSString *streamKey  = _xdec("\x31\x36\x30\x27\x23\x2f\x17\x10\x0e", 0x42);

            if (prefs[enabledKey]) {
                _a9x = [prefs[enabledKey] boolValue];
            }
            NSString *sourceURL = prefs[streamKey];
            if (sourceURL.length > 0) _b7k = [sourceURL copy];

            if (prefs[@"antiDetect"] != nil) {
                _antiDetect = [prefs[@"antiDetect"] boolValue];
            }

            // NDI source: explicit ndiEnabled switch or an ndi: streamURL.
            if (prefs[@"ndiEnabled"] != nil) {
                _ndiPrefKeySeen = YES;
                _ndiMode = [prefs[@"ndiEnabled"] boolValue];
            }
            if ([[_b7k lowercaseString] hasPrefix:@"ndi:"]) _ndiMode = YES;
            if (_ndiMode && !prefEnabledSet) _a9x = YES;
        }

        // In the system camera daemons the anti-jailbreak NSFileManager hook is
        // dangerous (it hides /var/jb) — the known-good build never had it there.
        if (isDaemon) _antiDetect = NO;

        NSLog(@"[VirtualCamPro] init in %@/%@ (enabled=%d antiDetect=%d ndi=%d daemon=%d)",
              bundleID ?: @"(nil)", proc, (int)_a9x, (int)_antiDetect, (int)_ndiMode, (int)isDaemon);
        %init;
    }
}
