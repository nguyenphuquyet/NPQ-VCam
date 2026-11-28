//
//  VCUtils.h
//  NPQ VirtualCam — shared utilities (tweak + app)
//
#ifndef VCUtils_h
#define VCUtils_h

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreMedia/CoreMedia.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * _Nullable VCSharedDirectory(void)
    __attribute__((warn_unused_result, visibility("default")));

FOUNDATION_EXPORT NSString * _Nullable VCConfigFilePath(void)
    __attribute__((warn_unused_result, visibility("default")));

FOUNDATION_EXPORT NSString * _Nullable VCVideoDirectoryPath(void)
    __attribute__((warn_unused_result, visibility("default")));

extern NSString * const VCConfigKeyGlobalEnabled;
extern NSString * const VCConfigKeyVideoPath;
extern NSString * const VCConfigKeyRotateDegrees;
extern NSString * const VCConfigKeyMirror;
extern NSString * const VCConfigKeyFillMode;
extern NSString * const VCConfigKeyTargetFPS;
extern NSString * const VCConfigKeyLoop;
extern NSString * const VCConfigKeyAudioEnabled;

FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nonnull VCLoadConfig(void)
    __attribute__((warn_unused_result, visibility("default")));

FOUNDATION_EXPORT BOOL VCWriteConfig(NSDictionary<NSString *, id> * _Nonnull dict)
    __attribute__((warn_unused_result, visibility("default")));

FOUNDATION_EXPORT BOOL VCUpdateConfigValue(id _Nonnull value, NSString * _Nonnull key)
    __attribute__((warn_unused_result, visibility("default")));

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

extern NSString * const VCNotifyConfigChanged;
extern NSString * const VCNotifyDisabled;

FOUNDATION_EXPORT CFDictionaryRef _Nullable
VCMakeVideoOrientationAttachments(CVImageBufferRef _Nonnull pixelBuffer,
                                   AVCaptureVideoOrientation videoOrientation,
                                   AVCaptureDevicePosition devicePosition)
    __attribute__((warn_unused_result, visibility("default")));

FOUNDATION_EXPORT CGAffineTransform
VCPreviewTransformForVideoOrientation(AVCaptureVideoOrientation orientation,
                                       AVCaptureDevicePosition position,
                                       BOOL mirror)
    __attribute__((warn_unused_result, visibility("default")));

FOUNDATION_EXPORT CVPixelBufferPoolRef _Nullable
VCCreatePixelBufferPool(CMVideoFormatDescriptionRef _Nonnull fmtDesc,
                         size_t width, size_t height)
    __attribute__((warn_unused_result, visibility("default")));

FOUNDATION_EXPORT CVPixelBufferRef _Nullable
VCAllocatePixelBuffer(CVPixelBufferPoolRef _Nullable pool,
                       CMVideoFormatDescriptionRef _Nonnull fmtDesc)
    __attribute__((warn_unused_result, visibility("default")));

FOUNDATION_EXPORT NSString * _Nonnull VCSampleBufferDescription(CMSampleBufferRef _Nonnull sb)
    __attribute__((warn_unused_result, visibility("default")));

FOUNDATION_EXPORT CMTime VCHostTimeAsCMTime(void)
    __attribute__((warn_unused_result, visibility("default")));

FOUNDATION_EXPORT NSString * _Nullable
VCCopyVideoToSharedDirectory(NSURL * _Nonnull sourceURL)
    __attribute__((warn_unused_result, visibility("default")));

NS_ASSUME_NONNULL_END

#endif /* VCUtils_h */