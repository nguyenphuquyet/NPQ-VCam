//
//  VCUtils.m
//  NPQ VirtualCam — shared utilities implementation
//

#import "VCUtils.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreServices/CoreServices.h>
#import <dispatch/dispatch.h>

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

NSString * const VCConfigKeyGlobalEnabled       = @"GlobalEnabled";
NSString * const VCConfigKeyVideoPath           = @"VideoPath";
NSString * const VCConfigKeyRotateDegrees       = @"RotateDegrees";
NSString * const VCConfigKeyMirror              = @"Mirror";
NSString * const VCConfigKeyFillMode            = @"FillMode";
NSString * const VCConfigKeyTargetFPS           = @"TargetFPS";
NSString * const VCConfigKeyLoop                = @"Loop";
NSString * const VCConfigKeyAudioEnabled        = @"AudioEnabled";

NSString * const VCNotifyConfigChanged          = @"com.npq.virtualcam.config.changed";
NSString * const VCNotifyDisabled               = @"com.npq.virtualcam.disabled";

// ---------------------------------------------------------------------------
// Shared directory resolution (cached)
// ---------------------------------------------------------------------------

static NSString * _Nullable _vcSharedDirectoryCache = nil;
static dispatch_once_t _vcSharedDirectoryOnce;

static NSString * _Nullable _vcFirstReachableDirectory(void) {
    // 1. Canonical rootless path
    NSString *candidate1 = @"/var/jb/var/mobile/Library/NPQVirtualCam";
    // 2. Fallback mirrored by postinst (world-writable, no jb root traversal)
    NSString *candidate2 = @"/var/tmp/NPQVirtualCam";

    for (NSString *cand in @[candidate1, candidate2]) {
        struct stat st;
        if (stat([cand fileSystemRepresentation], &st) == 0 && S_ISDIR(st.st_mode)) {
            // Verify we can actually read a file inside (some sandboxes allow
            // directory stat but not openat). Try opening config.plist for read.
            NSString *probe = [cand stringByAppendingPathComponent:@"config.plist"];
            int fd = open([probe fileSystemRepresentation], O_RDONLY | O_CLOEXEC);
            if (fd >= 0) {
                close(fd);
                return cand;
            }
            // Even if config doesn't exist yet, the directory itself being
            // reachable is sufficient — postinst will create config.
            // We just need to ensure the sandbox doesn't block the path.
            // A quick lstat on the directory is enough.
            return cand;
        }
    }
    return nil;
}

FOUNDATION_EXPORT NSString * _Nullable VCSharedDirectory(void) {
    dispatch_once(&_vcSharedDirectoryOnce, ^{
        _vcSharedDirectoryCache = _vcFirstReachableDirectory();
        if (_vcSharedDirectoryCache) {
            // ensure trailing slash not present for clean path append
        } else {
            NSLog(@"[NPQVirtualCam] FATAL: neither /var/jb/... nor /var/tmp fallback is reachable from this sandbox");
        }
    });
    return _vcSharedDirectoryCache;
}

FOUNDATION_EXPORT NSString * _Nullable VCConfigFilePath(void) {
    NSString *dir = VCSharedDirectory();
    return dir ? [dir stringByAppendingPathComponent:@"config.plist"] : nil;
}

FOUNDATION_EXPORT NSString * _Nullable VCVideoDirectoryPath(void) {
    NSString *dir = VCSharedDirectory();
    return dir ? [dir stringByAppendingPathComponent:@"Videos"] : nil;
}

// ---------------------------------------------------------------------------
// Config dictionary loading (thread-safe, cached with mtime check)
// ---------------------------------------------------------------------------

static dispatch_queue_t _vcConfigQueue;
static NSDictionary * _Nullable _vcConfigCache = nil;
static time_t _vcConfigCacheMtime = 0;
static dispatch_once_t _vcConfigQueueOnce;

static inline dispatch_queue_t vcConfigQueue(void) {
    dispatch_once(&_vcConfigQueueOnce, ^{
        _vcConfigQueue = dispatch_queue_create("com.npq.virtualcam.config",
                                               DISPATCH_QUEUE_SERIAL);
    });
    return _vcConfigQueue;
}

// Default values returned when config file is missing / unreadable
static NSDictionary * _Nonnull vcDefaultConfig(void) {
    return @{
        VCConfigKeyGlobalEnabled : @NO,
        VCConfigKeyVideoPath     : @"",
        VCConfigKeyRotateDegrees : @0,
        VCConfigKeyMirror        : @NO,
        VCConfigKeyFillMode      : @0,
        VCConfigKeyTargetFPS     : @30,
        VCConfigKeyLoop          : @YES,
        VCConfigKeyAudioEnabled  : @NO,
    };
}

FOUNDATION_EXPORT NSDictionary * _Nonnull VCLoadConfig(void) {
    __block NSDictionary *result = nil;
    dispatch_sync(vcConfigQueue(), ^{
        NSString *path = VCConfigFilePath();
        if (!path) {
            result = vcDefaultConfig();
            return;
        }

        struct stat st;
        if (stat([path fileSystemRepresentation], &st) != 0) {
            result = vcDefaultConfig();
            return;
        }

        // If mtime unchanged, return cached
        if (_vcConfigCache && _vcConfigCacheMtime == st.st_mtime) {
            result = _vcConfigCache;
            return;
        }

        NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
        NSDictionary *dict = nil;
        if (data) {
            NSError *err = nil;
            dict = [NSPropertyListSerialization propertyListWithData:data
                                                             options:NSPropertyListMutableContainersAndLeaves
                                                              format:NULL
                                                               error:&err];
            if (err) {
                NSLog(@"[NPQVirtualCam] config parse error: %@", err);
            }
        }

        if (!dict) {
            result = vcDefaultConfig();
        } else {
            // Merge with defaults so missing keys are never nil
            NSMutableDictionary *merged = [vcDefaultConfig() mutableCopy];
            [merged addEntriesFromDictionary:dict];
            _vcConfigCache = [merged copy];
            _vcConfigCacheMtime = st.st_mtime;
            result = _vcConfigCache;
        }
    });
    return result ?: vcDefaultConfig();
}

// Invalidate cache so next VCLoadConfig re-reads from disk.
static void vcInvalidateConfigCache(void) {
    dispatch_sync(vcConfigQueue(), ^{
        _vcConfigCache = nil;
        _vcConfigCacheMtime = 0;
    });
}

FOUNDATION_EXPORT BOOL VCWriteConfig(NSDictionary * _Nonnull dict) {
    NSString *path = VCConfigFilePath();
    if (!path) return NO;

    NSError *err = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:dict
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                              error:&err];
    if (!data) {
        NSLog(@"[NPQVirtualCam] config serialize error: %@", err);
        return NO;
    }

    // Atomic write: temp file + rename
    NSString *tmp = [path stringByAppendingString:@".tmp"];
    if (![data writeToFile:tmp options:NSDataWritingAtomic error:&err]) {
        NSLog(@"[NPQVirtualCam] config write error: %@", err);
        return NO;
    }
    if (rename([tmp fileSystemRepresentation], [path fileSystemRepresentation]) != 0) {
        NSLog(@"[NPQVirtualCam] config rename error: %s", strerror(errno));
        unlink([tmp fileSystemRepresentation]);
        return NO;
    }

    // Mirror to fallback so processes stuck in strict sandbox see it
    NSString *fallback = @"/var/tmp/NPQVirtualCam/config.plist";
    [data writeToFile:fallback options:NSDataWritingAtomic error:NULL];

    // Invalidate local cache and notify other processes
    vcInvalidateConfigCache();

    // Post Darwin notification (cross-process, cross-sandbox)
    notify_post("com.npq.virtualcam.config.changed");
    return YES;
}

FOUNDATION_EXPORT BOOL VCUpdateConfigValue(id _Nonnull value, NSString * _Nonnull key) {
    NSMutableDictionary *dict = [VCLoadConfig() mutableCopy];
    dict[key] = value;
    return VCWriteConfig(dict);
}

// ---------------------------------------------------------------------------
// Boolean / integer accessors
// ---------------------------------------------------------------------------

FOUNDATION_EXPORT BOOL VCConfigGlobalEnabled(void) {
    return [VCLoadConfig()[VCConfigKeyGlobalEnabled] boolValue];
}

FOUNDATION_EXPORT BOOL VCConfigMirror(void) {
    return [VCLoadConfig()[VCConfigKeyMirror] boolValue];
}

FOUNDATION_EXPORT NSInteger VCConfigRotateDegrees(void) {
    return [VCLoadConfig()[VCConfigKeyRotateDegrees] integerValue];
}

FOUNDATION_EXPORT NSInteger VCConfigFillMode(void) {
    return [VCLoadConfig()[VCConfigKeyFillMode] integerValue];
}

FOUNDATION_EXPORT NSInteger VCConfigTargetFPS(void) {
    return [VCLoadConfig()[VCConfigKeyTargetFPS] integerValue];
}

FOUNDATION_EXPORT BOOL VCConfigLoop(void) {
    return [VCLoadConfig()[VCConfigKeyLoop] boolValue];
}

FOUNDATION_EXPORT BOOL VCConfigAudioEnabled(void) {
    return [VCLoadConfig()[VCConfigKeyAudioEnabled] boolValue];
}

FOUNDATION_EXPORT NSString * _Nullable VCConfigVideoPath(void) {
    NSString *p = VCLoadConfig()[VCConfigKeyVideoPath];
    return (p && p.length > 0) ? p : nil;
}

// ---------------------------------------------------------------------------
// Video orientation / mirroring attachments
// ---------------------------------------------------------------------------

FOUNDATION_EXPORT CFDictionaryRef _Nullable
VCMakeVideoOrientationAttachments(CVImageBufferRef _Nonnull pixelBuffer,
                                   AVCaptureVideoOrientation videoOrientation,
                                   AVCaptureDevicePosition devicePosition) {
    // The rotation + mirroring must be expressed as CoreVideo attachments so
    // the consumer (the app's AVCaptureVideoDataOutput delegate) receives
    // correctly oriented frames without having to re-rotate on the GPU.
    CFMutableDictionaryRef attachments = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);

    // kCVImageBufferCleanApertureKey describes the clean pixel rectangle
    // For simplicity we skip it — most apps ignore it.

    // Rotation: expressed via kCVImageBufferRotationKey (CFNumber with
    // kCVImageBufferRotation_0 / 90 / 180 / 270 degrees clockwise).
    CFNumberRef rotationValue = NULL;
    switch (videoOrientation) {
        case AVCaptureVideoOrientationPortrait:
            rotationValue = kCVImageBufferRotation_0;
            break;
        case AVCaptureVideoOrientationLandscapeRight:
            rotationValue = kCVImageBufferRotation_90;
            break;
        case AVCaptureVideoOrientationPortraitUpsideDown:
            rotationValue = kCVImageBufferRotation_180;
            break;
        case AVCaptureVideoOrientationLandscapeLeft:
            rotationValue = kCVImageBufferRotation_270;
            break;
        default:
            rotationValue = kCVImageBufferRotation_0;
            break;
    }
    CFDictionarySetValue(attachments, kCVImageBufferRotationKey, rotationValue);

    // Mirroring for front camera: kCVImageBufferMirrorKey (CFBoolean)
    // Apps expect front-camera frames to be mirrored horizontally.
    // Our config has a Mirror toggle; when ON we force mirror regardless
    // of position, when OFF we follow the device position convention.
    BOOL shouldMirror = VCConfigMirror();
    if (!shouldMirror && devicePosition == AVCaptureDevicePositionFront) {
        shouldMirror = YES; // default front-camera behavior
    }
    CFDictionarySetValue(attachments, kCVImageBufferMirrorKey,
                         shouldMirror ? kCFBooleanTrue : kCFBooleanFalse);

    return attachments;
}

FOUNDATION_EXPORT CGAffineTransform
VCPreviewTransformForVideoOrientation(AVCaptureVideoOrientation orientation,
                                       AVCaptureDevicePosition position,
                                       BOOL mirror) {
    // The preview layer's transform must match the frame orientation so
    // what the user sees == what gets recorded / streamed.
    CGAffineTransform t = CGAffineTransformIdentity;
    CGFloat angle = 0;
    switch (orientation) {
        case AVCaptureVideoOrientationPortrait:           angle = 0;          break;
        case AVCaptureVideoOrientationLandscapeRight:     angle = M_PI_2;     break;
        case AVCaptureVideoOrientationPortraitUpsideDown: angle = M_PI;       break;
        case AVCaptureVideoOrientationLandscapeLeft:      angle = -M_PI_2;    break;
    }
    if (angle != 0) {
        t = CGAffineTransformRotate(t, angle);
    }
    if (mirror || (position == AVCaptureDevicePositionFront && !VCConfigMirror())) {
        // Horizontal flip around center
        t = CGAffineTransformScale(t, -1, 1);
        // If we also rotated, the flip axis changes; keep it simple:
        // AVCaptureVideoPreviewLayer handles its own gravity; we just apply
        // the additional mirror on top. Most apps don't touch the preview
        // layer transform, so this is a no-op in practice unless we hook
        // the preview layer creation (see Tweak.xm).
    }
    return t;
}

// ---------------------------------------------------------------------------
// Pixel buffer pool / allocation
// ---------------------------------------------------------------------------

FOUNDATION_EXPORT CVPixelBufferPoolRef _Nullable
VCCreatePixelBufferPool(CMVideoFormatDescriptionRef _Nonnull fmtDesc,
                         size_t width, size_t height) {
    NSDictionary *attrs = @{
        (__bridge NSString *)kCVPixelBufferPoolAllocationThresholdKey : @4,
        (__bridge NSString *)kCVPixelBufferWidthKey : @(width),
        (__bridge NSString *)kCVPixelBufferHeightKey : @(height),
        (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey :
            @(CMVideoFormatDescriptionGetCodecType(fmtDesc)),
        // The IOSurface-backed buffers are fastest for Camera capture path
        (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{},
    };
    CVPixelBufferPoolRef pool = NULL;
    CVReturn err = CVPixelBufferPoolCreate(kCFAllocatorDefault,
                                           (__bridge CFDictionaryRef)attrs,
                                           NULL, &pool);
    if (err != kCVReturnSuccess) {
        NSLog(@"[NPQVirtualCam] CVPixelBufferPoolCreate failed: %d", err);
        return NULL;
    }
    return pool;
}

FOUNDATION_EXPORT CVPixelBufferRef _Nullable
VCAllocatePixelBuffer(CVPixelBufferPoolRef _Nullable pool,
                       CMVideoFormatDescriptionRef _Nonnull fmtDesc) {
    CVPixelBufferRef pb = NULL;
    if (pool) {
        CVReturn err = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault,
                                                           pool, &pb);
        if (err == kCVReturnSuccess && pb) return pb;
        // Fall through to ad-hoc if pool exhausted
    }
    // Ad-hoc allocation matching the format description
    NSDictionary *attrs = @{
        (__bridge NSString *)kCVPixelBufferWidthKey :
            @(CMVideoFormatDescriptionGetDimensions(fmtDesc).width),
        (__bridge NSString *)kCVPixelBufferHeightKey :
            @(CMVideoFormatDescriptionGetDimensions(fmtDesc).height),
        (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey :
            @(CMVideoFormatDescriptionGetCodecType(fmtDesc)),
        (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{},
    };
    CVReturn err = CVPixelBufferCreate(kCFAllocatorDefault,
                                        CMVideoFormatDescriptionGetDimensions(fmtDesc).width,
                                        CMVideoFormatDescriptionGetDimensions(fmtDesc).height,
                                        CMVideoFormatDescriptionGetCodecType(fmtDesc),
                                        (__bridge CFDictionaryRef)attrs,
                                        &pb);
    if (err != kCVReturnSuccess) {
        NSLog(@"[NPQVirtualCam] CVPixelBufferCreate failed: %d", err);
        return NULL;
    }
    return pb;
}

// ---------------------------------------------------------------------------
// Misc
// ---------------------------------------------------------------------------

FOUNDATION_EXPORT NSString * _Nonnull VCSampleBufferDescription(CMSampleBufferRef _Nonnull sb) {
    CMTime pts = CMSampleBufferGetPresentationTimeStamp(sb);
    CMFormatDescriptionRef fmt = CMSampleBufferGetFormatDescription(sb);
    CMVideoDimensions dims = {0,0};
    if (fmt) dims = CMVideoFormatDescriptionGetDimensions(fmt);
    return [NSString stringWithFormat:@"SB pts=%.3f/%.3f dims=%ldx%ld fmt=%@",
            CMTimeGetSeconds(pts), CMTimeGetSeconds(CMSampleBufferGetDuration(sb)),
            (long)dims.width, (long)dims.height,
            fmt ? [NSString stringWithFormat:@"%u", CMVideoFormatDescriptionGetCodecType(fmt)] : @"nil"];
}

FOUNDATION_EXPORT CMTime VCHostTimeAsCMTime(void) {
    // CMClockGetTime(CMClockGetHostTimeClock()) returns host time as CMTime
    // with timescale = 1e9 (nanoseconds). Use that directly.
    return CMClockGetTime(CMClockGetHostTimeClock());
}

FOUNDATION_EXPORT NSString * _Nullable
VCCopyVideoToSharedDirectory(NSURL * _Nonnull sourceURL) {
    NSString *videoDir = VCVideoDirectoryPath();
    if (!videoDir) {
        NSLog(@"[NPQVirtualCam] VCCopyVideoToSharedDirectory: no video directory");
        return nil;
    }

    // Ensure Videos directory exists
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:videoDir isDirectory:&isDir] || !isDir) {
        NSError *err = nil;
        if (![fm createDirectoryAtPath:videoDir
                      withIntermediateDirectories:YES
                                       attributes:nil
                                            error:&err]) {
            NSLog(@"[NPQVirtualCam] Failed to create Videos dir: %@", err);
            return nil;
        }
    }

    // Generate unique destination filename
    NSString *baseName = [sourceURL lastPathComponent];
    NSString *ext = [baseName pathExtension];
    NSString *name = [baseName stringByDeletingPathExtension];
    if (ext.length == 0) ext = @"mp4";

    NSString *destPath = nil;
    for (int i = 0; i < 100; i++) {
        NSString *suffix = (i == 0) ? @"" : [NSString stringWithFormat:@"-%d", i];
        NSString *candidate = [NSString stringWithFormat:@"%@%@.%@", name, suffix, ext];
        destPath = [videoDir stringByAppendingPathComponent:candidate];
        if (![fm fileExistsAtPath:destPath]) break;
        destPath = nil;
    }

    if (!destPath) {
        // Fallback with UUID
        destPath = [videoDir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@-%@.%@", name, [[NSUUID UUID] UUIDString], ext]];
    }

    // Copy file (handles security-scoped URLs if needed)
    NSError *err = nil;
    BOOL ok = NO;
    if ([sourceURL isFileURL]) {
        // For file URLs, we can copy directly
        ok = [fm copyItemAtPath:sourceURL.path toPath:destPath error:&err];
    } else {
        // For other URLs, try to get file representation
        ok = [fm copyItemAtURL:sourceURL toURL:[NSURL fileURLWithPath:destPath] error:&err];
    }

    if (!ok) {
        NSLog(@"[NPQVirtualCam] Copy video failed: %@", err);
        return nil;
    }

    // Verify the copy
    struct stat st;
    if (stat([destPath fileSystemRepresentation], &st) != 0 || st.st_size == 0) {
        NSLog(@"[NPQVirtualCam] Copied video is empty or invalid");
        [fm removeItemAtPath:destPath error:nil];
        return nil;
    }

    NSLog(@"[NPQVirtualCam] Copied video to: %@", destPath);
    return destPath;
}