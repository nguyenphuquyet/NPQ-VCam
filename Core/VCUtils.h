//
//  VCUtils.h
//  NPQ VirtualCam — shared utilities (tweak + app)
//
//  Pure C / Foundation helpers, no ObjC++ or Logos. Compiles in both targets.
//
#ifndef VCUtils_h
#define VCUtils_h

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreMedia/CoreMedia.h>

NS_ASSUME_NONNULL_BEGIN

// ---------------------------------------------------------------------------
// Sandbox-friendly shared directory resolution
// ---------------------------------------------------------------------------

/*
 The tweak (running inside another app's sandbox) and the control app
 (running in /var/jb/Applications/NPQVirtualCamApp.app) both need to read
 and write the same config.plist and video file. On a rootless jailbreak
 the standard location is /var/jb/var/mobile/Library/NPQVirtualCam/ but a
 sandboxed process may not be able to *traverse* /var/jb.  The postinst
 script therefore mirrors the config into a world-writable fallback under
 /var/tmp/NPQVirtualCam/ which every sandboxed process can reach.

 This function probes both candidates in order and caches the first one
 that is actually reachable (stat succeeds + readable). The result is
 cached for the lifetime of the process — calling it again is O(1).
 
 Returns an NSString* that is safe to use with NSFileManager / fopen etc.,
 or nil if *neither* candidate is reachable (should not happen post-install).
 */
FOUNDATION_EXPORT NSString * _Nullable VCSharedDirectory(void)
    __attribute__((warn_unused_result, visibility("default")));

// Convenience: absolute path to the active config.plist
FOUNDATION_EXPORT NSString * _Nullable VCConfigFilePath(void)
    __attribute__((warn_unused_result, visibility("default")));

// Convenience: absolute path to the Videos directory
FOUNDATION_EXPORT NSString * _Nullable VCVideoDirectoryPath(void)
    __attribute__((warn_unused_result, visibility("default")));

// ---------------------------------------------------------------------------
// Config plist helpers
// ---------------------------------------------------------------------------

/* Keys exactly as used by the control app and the tweak. */
extern NSString * const VCConfigKeyGlobalEnabled;
extern NSString * const VCConfigKeyVideoPath;
extern NSString * const VCConfigKeyRotateDegrees;
extern NSString * const VCConfigKeyMirror;
extern NSString * const VCConfigKeyFillMode;        // 0 = fit, 1 = fill
extern NSString * const VCConfigKeyTargetFPS;
extern NSString * const VCConfigKeyLoop;
extern NSString * const VCConfigKeyAudioEnabled;

/* Thread-safe, lazy-loads the config plist into an NSDictionary.
   The tweak calls this *once* on first hook fire; the control app calls
   it on launch and then re-reads on Darwin notification.
   Returns an immutable dictionary (never nil — missing file yields defaults). */
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nonnull VCLoadConfig(void)
    __attribute__((warn_unused_result, visibility("default")));

/* Writes the supplied dictionary to the active config file atomically
   (write-to-temp + rename). Returns YES on success.
   Post-write, posts the Darwin notification so live tweaks pick it up. */
FOUNDATION_EXPORT BOOL VCWriteConfig(NSDictionary<NSString *, id> * _Nonnull dict)
    __attribute__((warn_unused_result, visibility("default")));

/* High-level: update a single key, write, notify. */
FOUNDATION_EXPORT BOOL VCUpdateConfigValue(id _Nonnull value, NSString * _Nonnull key)
    __attribute__((warn_unused_result, visibility("default")));

/* Boolean helpers. */
FOUNDATION_EXPORT BOOL VCConfigGlobalEnabled(void)
    __attribute__((warn_unused_result, visibility("default")));
FOUNDATION_EXPORT BOOL VCConfigMirror(void)
    __attribute__((warn_unused_result, visibility("default")));
FOUNDATION_EXPORT NSInteger VCConfigRotateDegrees(void)
    __attribute__((warn_unused_result, visibility("default")));
FOUNDATION_EXPORT NSInteger VCConfigFillMode(void)
    __attribute__((warn_unused_result, visibility("default")));
FOUNDATION_EXPORT NSInteger VCConfigTargetFPS(void)
    __attribute__((warn_unused_result, visibility("default")));
FOUNDATION_EXPORT BOOL VCConfigLoop(void)
    __attribute__((warn_unused_result, visibility("default")));
FOUNDATION_EXPORT BOOL VCConfigAudioEnabled(void)
    __attribute__((warn_unused_result, visibility("default")));
FOUNDATION_EXPORT NSString * _Nullable VCConfigVideoPath(void)
    __attribute__((warn_unused_result, visibility("default")));

// ---------------------------------------------------------------------------
// Darwin notification names (cross-sandbox, cross-process)
// ---------------------------------------------------------------------------

extern NSString * const VCNotifyConfigChanged;
extern NSString * const VCNotifyDisabled;

// ---------------------------------------------------------------------------
// Video orientation / mirroring math (shared with Engine & Tweak)
// ---------------------------------------------------------------------------

/* Converts the current device orientation (UIDeviceOrientation) plus the
   configured rotate/mirror settings into the CoreVideo attachment keys
   that must be present on every CMSampleBuffer we hand back. */
FOUNDATION_EXPORT CFDictionaryRef _Nullable
VCMakeVideoOrientationAttachments(CVImageBufferRef _Nonnull pixelBuffer,
                                   AVCaptureVideoOrientation videoOrientation,
                                   AVCaptureDevicePosition devicePosition)
    __attribute__((warn_unused_result, visibility("default")));

/* Returns the transform (CGAffineTransform) that the preview layer should
   apply to match the substituted frames. The tweak sets this on the
   preview layer's `transform` property when it is first created. */
FOUNDATION_EXPORT CGAffineTransform
VCPreviewTransformForVideoOrientation(AVCaptureVideoOrientation orientation,
                                       AVCaptureDevicePosition position,
                                       BOOL mirror)
    __attribute__((warn_unused_result, visibility("default")));

// ---------------------------------------------------------------------------
// Pixel buffer helpers (used by Engine to satisfy AVCaptureSession presets)
// ---------------------------------------------------------------------------

/* Creates a CVPixelBufferPool matching the given format / size / attributes
   that is reusable across frames (reduces alloc churn). */
FOUNDATION_EXPORT CVPixelBufferPoolRef _Nullable
VCCreatePixelBufferPool(CMVideoFormatDescriptionRef _Nonnull fmtDesc,
                         size_t width, size_t height)
    __attribute__((warn_unused_result, visibility("default")));

/* Allocates a pixel buffer from pool (or ad-hoc if pool is NULL) with the
   same format as fmtDesc. Returns +1 retained buffer (caller releases). */
FOUNDATION_EXPORT CVPixelBufferRef _Nullable
VCAllocatePixelBuffer(CVPixelBufferPoolRef _Nullable pool,
                       CMVideoFormatDescriptionRef _Nonnull fmtDesc)
    __attribute__((warn_unused_result, visibility("default")));

// ---------------------------------------------------------------------------
// Misc
// ---------------------------------------------------------------------------

/* Human-readable description of a CMSampleBuffer for logging. */
FOUNDATION_EXPORT NSString * _Nonnull VCSampleBufferDescription(CMSampleBufferRef _Nonnull sb)
    __attribute__((warn_unused_result, visibility("default")));

/* Current monotonic host time as CMTime (for CMSampleTimingInfo). */
FOUNDATION_EXPORT CMTime VCHostTimeAsCMTime(void)
    __attribute__((warn_unused_result, visibility("default")));

/* Copies a video file from a source URL (e.g. picked via PHPicker/document picker)
   to the shared Videos directory. Returns the destination path, or nil on failure.
   The destination filename is based on the source URL's last path component,
   with a UUID suffix if a file already exists. */
FOUNDATION_EXPORT NSString * _Nullable
VCCopyVideoToSharedDirectory(NSURL * _Nonnull sourceURL)
    __attribute__((warn_unused_result, visibility("default")));

NS_ASSUME_NONNULL_END

#endif /* VCUtils_h */