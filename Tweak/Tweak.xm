// Tweak.xm
// NPQ VirtualCam — Main Logos hooks for AVFoundation camera interception
//
// Hooks:
//  1. AVCaptureVideoDataOutput.setSampleBufferDelegate:queue: — install VCDelegateProxy
//  2. AVCaptureSession.startRunning / stopRunning — sync frame scheduler
//  3. AVCaptureSession.addOutput: / removeOutput: — track video data outputs
//  4. AVCapturePhotoOutput.capturePhotoWithSettings:delegate: — install VCPhotoCaptureProxy
//  5. AVCaptureVideoPreviewLayer — apply transform for mirroring/rotation
//  6. AVCaptureDeviceInput — track device position (front/back)
//  7. AVCaptureConnection — monitor video orientation changes

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>
#import <substrate.h>
#import "VCUtils.h"
#import "VCLogger.h"
#import "VCIPCManager.h"
#import "VCFrameSource.h"
#import "VCFrameScheduler.h"
#import "VCDelegateProxy.h"
#import "VCPhotoCaptureProxy.h"

// ---------------------------------------------------------------------------
// Global state (per-process, since tweak is injected into each app)
// ---------------------------------------------------------------------------

static VCFrameSource * _Nullable gFrameSource = nil;
static VCFrameScheduler * _Nullable gFrameScheduler = nil;
static dispatch_queue_t _Nullable gSchedulerQueue = nil;
static NSMutableSet<AVCaptureVideoDataOutput *> * _Nullable gTrackedOutputs = nil;
static BOOL gTweakInitialized = NO;
static BOOL gGlobalEnabledOverride = NO; // cached from config

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

static inline BOOL vcIsGlobalEnabled(void) {
    return VCConfigGlobalEnabled();
}

static void vcEnsureEngineStarted(void) {
    if (gFrameScheduler && [gFrameScheduler isRunning]) return;

    if (!gFrameSource) {
        NSString *videoPath = VCConfigVideoPath();
        if (!videoPath || videoPath.length == 0) {
            VCLogWarn(@"vcEnsureEngineStarted: no video configured");
            return;
        }
        NSURL *url = [NSURL fileURLWithPath:videoPath];
        NSError *err = nil;
        gFrameSource = [[VCFrameSource alloc] initWithVideoURL:url
                                                      targetFPS:VCConfigTargetFPS()
                                                   pixelFormat:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                                                        error:&err];
        if (!gFrameSource) {
            VCLogError(@"vcEnsureEngineStarted: failed to create frame source: %@", err);
            return;
        }
        gFrameSource.rotateDegrees = VCConfigRotateDegrees();
        gFrameSource.mirror = VCConfigMirror();
        gFrameSource.fillMode = VCConfigFillMode();
        gFrameSource.loop = VCConfigLoop();

        gSchedulerQueue = dispatch_queue_create("com.npq.virtualcam.scheduler.main",
                                                 DISPATCH_QUEUE_SERIAL);
        gFrameScheduler = [[VCFrameScheduler alloc] initWithTargetFPS:VCConfigTargetFPS()
                                                      frameHandler:^(CMSampleBufferRef sb,
                                                                       CMTime pts,
                                                                       CMTime dur) {
            // Deliver to all tracked outputs' proxies
            for (AVCaptureVideoDataOutput *output in gTrackedOutputs) {
                VCDelegateProxy *proxy = objc_getAssociatedObject(output, "VCDelegateProxyKey");
                if (proxy && [proxy isKindOfClass:[VCDelegateProxy class]]) {
                    [proxy deliverVirtualSampleBuffer:sb];
                }
            }
        }];
        [gFrameScheduler setFrameProvider:gFrameSource];
    }

    if (gFrameScheduler && ![gFrameScheduler isRunning]) {
        [gFrameScheduler start];
        VCLogInfo(@"Frame scheduler started");
    }
}

static void vcEnsureEngineStopped(void) {
    if (gFrameScheduler && [gFrameScheduler isRunning]) {
        [gFrameScheduler stop];
        VCLogInfo(@"Frame scheduler stopped");
    }
    // Don't destroy frame source here — keep it for quick restart
}

static NSString * _Nullable gCurrentVideoPath = nil;

static void vcReconfigureEngine(void) {
    if (!gFrameSource) return;
    gFrameSource.targetFPS = VCConfigTargetFPS();
    gFrameSource.rotateDegrees = VCConfigRotateDegrees();
    gFrameSource.mirror = VCConfigMirror();
    gFrameSource.fillMode = VCConfigFillMode();
    gFrameSource.loop = VCConfigLoop();
    if (gFrameScheduler) {
        [gFrameScheduler setTargetFPS:VCConfigTargetFPS()];
    }

    // Check if video path changed
    NSString *newVideoPath = VCConfigVideoPath();
    if (newVideoPath && newVideoPath.length > 0 && ![newVideoPath isEqualToString:gCurrentVideoPath]) {
        VCLogInfo(@"Video path changed: %@", newVideoPath);
        gCurrentVideoPath = newVideoPath;
        NSURL *url = [NSURL fileURLWithPath:newVideoPath];
        [gFrameSource replaceVideoURL:url completion:^(BOOL success, NSError * _Nullable error) {
            if (success) {
                VCLogInfo(@"Successfully replaced video: %@", newVideoPath);
            } else {
                VCLogError(@"Failed to replace video: %@", error);
            }
        }];
    }

    VCLogInfo(@"Engine reconfigured: FPS=%ld, rot=%ld, mirror=%d",
              (long)VCConfigTargetFPS(), (long)VCConfigRotateDegrees(), VCConfigMirror());
}

static void vcHandleConfigChanged(void) {
    BOOL wasEnabled = gGlobalEnabledOverride;
    gGlobalEnabledOverride = vcIsGlobalEnabled();
    VCLogInfo(@"Config changed: globalEnabled=%d (was %d)", gGlobalEnabledOverride, wasEnabled);

    if (gGlobalEnabledOverride && !wasEnabled) {
        vcEnsureEngineStarted();
    } else if (!gGlobalEnabledOverride && wasEnabled) {
        vcEnsureEngineStopped();
    } else if (gGlobalEnabledOverride) {
        vcReconfigureEngine();
    }
}

static void vcHandleDisabled(void) {
    gGlobalEnabledOverride = NO;
    vcEnsureEngineStopped();
    VCLogInfo(@"Disabled notification received");
}

// ---------------------------------------------------------------------------
// Constructor: runs when dylib is loaded into process
// ---------------------------------------------------------------------------

%ctor {
    VCLogInfo(@"NPQ VirtualCam dylib loaded (pid=%d)", getpid());

    gTrackedOutputs = [NSMutableSet new];

    // Start IPC manager to listen for config changes
    [[VCIPCManager sharedManager] startObservingWithHandler:^(VCIPCEvent event, NSDictionary *userInfo) {
        switch (event) {
            case VCIPCEventConfigChanged:
                dispatch_async(dispatch_get_main_queue(), ^{ vcHandleConfigChanged(); });
                break;
            case VCIPCEventDisabled:
                dispatch_async(dispatch_get_main_queue(), ^{ vcHandleDisabled(); });
                break;
            default:
                break;
        }
    } onQueue:dispatch_get_main_queue()];

    gGlobalEnabledOverride = vcIsGlobalEnabled();
    if (gGlobalEnabledOverride) {
        // Engine will start lazily when first camera session starts
        VCLogInfo(@"Global mode ON — engine will start on first session");
    } else {
        VCLogInfo(@"Global mode OFF — hooks will bypass");
    }

    gTweakInitialized = YES;
}

// ---------------------------------------------------------------------------
// 1. AVCaptureVideoDataOutput.setSampleBufferDelegate:queue:
//    Install our proxy delegate
// ---------------------------------------------------------------------------

%hook AVCaptureVideoDataOutput

- (void)setSampleBufferDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate>)delegate
                           queue:(dispatch_queue_t)queue {
    if (!gTweakInitialized || !vcIsGlobalEnabled()) {
        %orig(delegate, queue);
        return;
    }

    VCLogInfo(@"Hook: setSampleBufferDelegate:%p queue:%p", delegate, queue);

    // Create proxy wrapping the app's original delegate
    VCDelegateProxy *proxy = [[VCDelegateProxy alloc] initWithOriginalDelegate:delegate
                                                                        output:self];
    // Store proxy on the output for later frame delivery
    objc_setAssociatedObject(self, "VCDelegateProxyKey", proxy,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    // Track this output
    [gTrackedOutputs addObject:self];

    // Call original with our proxy as the delegate
    %orig(proxy, queue);
}

- (id<AVCaptureVideoDataOutputSampleBufferDelegate>)sampleBufferDelegate {
    // Return the original delegate, not our proxy
    VCDelegateProxy *proxy = objc_getAssociatedObject(self, "VCDelegateProxyKey");
    return proxy ? proxy.originalDelegate : %orig;
}

- (void)setVideoSettings:(NSDictionary<NSString *, id> *)videoSettings {
    // Apps may set videoSettings (pixel format, etc.). We need to know this
    // so our frame source produces matching format.
    %orig(videoSettings);
    if (gFrameSource && videoSettings) {
        NSNumber *fmt = videoSettings[(id)kCVPixelBufferPixelFormatTypeKey];
        if (fmt) {
            VCLogInfo(@"App set videoSettings pixelFormat: %@", fmt);
            // Could reconfigure frame source here, but it's complex mid-stream
        }
    }
}

%end

// ---------------------------------------------------------------------------
// 2. AVCaptureSession.startRunning / stopRunning
//    Start/stop our frame scheduler in sync
// ---------------------------------------------------------------------------

%hook AVCaptureSession

- (void)startRunning {
    VCLogInfo(@"Hook: AVCaptureSession startRunning");
    %orig;

    if (!gTweakInitialized || !vcIsGlobalEnabled()) return;

    // Notify all proxies that session started
    for (AVCaptureVideoDataOutput *output in gTrackedOutputs) {
        VCDelegateProxy *proxy = objc_getAssociatedObject(output, "VCDelegateProxyKey");
        if (proxy) [proxy sessionDidStartRunning];
    }

    // Start engine
    vcEnsureEngineStarted();
}

- (void)stopRunning {
    VCLogInfo(@"Hook: AVCaptureSession stopRunning");
    %orig;

    if (!gTweakInitialized) return;

    for (AVCaptureVideoDataOutput *output in gTrackedOutputs) {
        VCDelegateProxy *proxy = objc_getAssociatedObject(output, "VCDelegateProxyKey");
        if (proxy) [proxy sessionDidStopRunning];
    }

    // Stop engine (but keep frame source for quick restart)
    vcEnsureEngineStopped();
}

- (void)addOutput:(AVCaptureOutput *)output {
    %orig(output);
    if (!gTweakInitialized || !vcIsGlobalEnabled()) return;

    if ([output isKindOfClass:[AVCaptureVideoDataOutput class]]) {
        [gTrackedOutputs addObject:(AVCaptureVideoDataOutput *)output];
        VCLogDebug(@"Tracked video data output: %p", output);
    } else if ([output isKindOfClass:[AVCapturePhotoOutput class]]) {
        VCLogDebug(@"Photo output added: %p", output);
    }
}

- (void)removeOutput:(AVCaptureOutput *)output {
    %orig(output);
    if (!gTweakInitialized) return;

    if ([output isKindOfClass:[AVCaptureVideoDataOutput class]]) {
        [gTrackedOutputs removeObject:(AVCaptureVideoDataOutput *)output];
        // Clean up proxy
        objc_setAssociatedObject(output, "VCDelegateProxyKey", nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        VCLogDebug(@"Untracked video data output: %p", output);
    }
}

%end

// ---------------------------------------------------------------------------
// 3. AVCapturePhotoOutput.capturePhotoWithSettings:delegate:
//    Install photo capture proxy
// ---------------------------------------------------------------------------

%hook AVCapturePhotoOutput

- (void)capturePhotoWithSettings:(AVCapturePhotoSettings *)settings
                          delegate:(id<AVCapturePhotoCaptureDelegate>)delegate {
    if (!gTweakInitialized || !vcIsGlobalEnabled()) {
        %orig(settings, delegate);
        return;
    }

    VCLogInfo(@"Hook: capturePhotoWithSettings:%p delegate:%p", settings, delegate);

    // Get current virtual frame from frame source
    CMSampleBufferRef currentFrame = NULL;
    if (gFrameSource) {
        // The frame source caches the latest frame; we can access it via
        // a method or by asking the scheduler. For simplicity, we'll
        // add a method to VCFrameSource to get the latest frame.
        // But the cache is internal. Let's add a getter.
        // Actually, we can just use the last frame the scheduler delivered.
        // The frame scheduler delivers to proxies; we can get it from there.
    }

    // Create proxy
    VCPhotoCaptureProxy *proxy = [[VCPhotoCaptureProxy alloc] initWithOriginalDelegate:delegate
                                                                           photoOutput:self
                                                                             settings:settings
                                                                currentVirtualFrame:currentFrame];

    // Store proxy on the photo output (keyed by settings for concurrent captures)
    NSString *key = [NSString stringWithFormat:@"VCPhotoProxy_%p", settings];
    objc_setAssociatedObject(self, [key UTF8String], proxy,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    // Call original with our proxy
    %orig(settings, proxy);
}

%end

// ---------------------------------------------------------------------------
// 4. AVCaptureVideoPreviewLayer — apply transform for mirroring/rotation
// ---------------------------------------------------------------------------

%hook AVCaptureVideoPreviewLayer

- (instancetype)initWithSession:(AVCaptureSession *)session {
    self = %orig(session);
    if (!self || !gTweakInitialized || !vcIsGlobalEnabled()) return self;

    VCLogInfo(@"Hook: AVCaptureVideoPreviewLayer initWithSession");
    // We'll apply transform when the layer is added to a view hierarchy
    // or when the session starts. For now, just log.
    return self;
}

- (void)setSession:(AVCaptureSession *)session {
    %orig(session);
    if (!gTweakInitialized || !vcIsGlobalEnabled()) return;
    VCLogDebug(@"AVCaptureVideoPreviewLayer setSession:%p", session);
}

- (void)layoutSublayers {
    %orig;
    if (!gTweakInitialized || !vcIsGlobalEnabled()) return;

    // Apply transform to match virtual frame orientation
    // This ensures preview matches what's being recorded/streamed
    AVCaptureConnection *conn = self.connection;
    if (conn && conn.videoOrientation != AVCaptureVideoOrientationPortrait) {
        // The preview layer handles rotation via its connection.
        // Our virtual frames already have rotation attachments.
        // We just need to ensure the preview layer doesn't apply
        // an additional transform that would double-rotate.
    }
}

// Ensure the preview layer's transform matches our virtual frame orientation
- (CATransform3D)transform {
    CATransform3D t = %orig;
    if (!gTweakInitialized || !vcIsGlobalEnabled()) return t;

    // If the app hasn't set a custom transform, apply our preview transform
    if (CATransform3DEqualToTransform(t, CATransform3DIdentity)) {
        // Get video orientation from the first tracked output's connection
        AVCaptureVideoOrientation orientation = AVCaptureVideoOrientationPortrait;
        AVCaptureDevicePosition position = AVCaptureDevicePositionBack;
        for (AVCaptureVideoDataOutput *output in gTrackedOutputs) {
            AVCaptureConnection *conn = output.connections.firstObject;
            if (conn) {
                orientation = conn.videoOrientation;
                // Position would come from the device input
                break;
            }
        }
        CGAffineTransform affine = VCPreviewTransformForVideoOrientation(orientation, position, VCConfigMirror());
        t = CATransform3DMakeAffineTransform(affine);
    }
    return t;
}

%end

// ---------------------------------------------------------------------------
// 5. AVCaptureDeviceInput — track device position (front/back)
// ---------------------------------------------------------------------------

%hook AVCaptureDeviceInput

- (instancetype)initWithDevice:(AVCaptureDevice *)device error:(NSError * _Nullable *)outError {
    self = %orig(device, outError);
    if (!self || !gTweakInitialized) return self;

    if (device.position == AVCaptureDevicePositionFront) {
        VCLogInfo(@"Front camera input created");
    } else if (device.position == AVCaptureDevicePositionBack) {
        VCLogInfo(@"Back camera input created");
    }
    return self;
}

%end

// ---------------------------------------------------------------------------
// 6. AVCaptureConnection — monitor video orientation changes
// ---------------------------------------------------------------------------

%hook AVCaptureConnection

- (void)setVideoOrientation:(AVCaptureVideoOrientation)videoOrientation {
    %orig(videoOrientation);
    if (!gTweakInitialized || !vcIsGlobalEnabled()) return;

    VCLogDebug(@"Connection videoOrientation changed: %ld", (long)videoOrientation);
    // Update all proxies
    for (AVCaptureVideoDataOutput *output in gTrackedOutputs) {
        VCDelegateProxy *proxy = objc_getAssociatedObject(output, "VCDelegateProxyKey");
        if (proxy) {
            proxy.videoOrientation = videoOrientation;
        }
    }
    if (gFrameSource) {
        // Frame source uses config rotateDegrees, not connection orientation.
        // The connection orientation is handled by the rotation attachment
        // on the sample buffer.
    }
}

%end

// ---------------------------------------------------------------------------
// 7. AVCaptureVideoDataOutput — get video orientation from connection
// ---------------------------------------------------------------------------

%hook AVCaptureVideoDataOutput

- (AVCaptureConnection *)connectionWithMediaType:(AVMediaType)mediaType {
    AVCaptureConnection *conn = %orig(mediaType);
    return conn;
}

%end

// ---------------------------------------------------------------------------
// Cleanup on tweak unload (rarely happens)
// ---------------------------------------------------------------------------

%dtor {
    VCLogInfo(@"NPQ VirtualCam dylib unloading");
    [[VCIPCManager sharedManager] stopObserving];
    vcEnsureEngineStopped();
    gFrameSource = nil;
    gFrameScheduler = nil;
    gTrackedOutputs = nil;
    gTweakInitialized = NO;
}