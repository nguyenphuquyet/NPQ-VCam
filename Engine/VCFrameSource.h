//
//  VCFrameSource.h
//  NPQ VirtualCam — unified frame provider (decoder + format conversion + config)
//
#ifndef VCFrameSource_h
#define VCFrameSource_h

#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <AVFoundation/AVFoundation.h>
#import "VCVideoDecoder.h"
#import "VCFrameScheduler.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^VCFrameSourceFrameHandler)(CMSampleBufferRef _Nonnull sampleBuffer,
                                           CMTime presentationTime,
                                           CMTime duration,
                                           BOOL isEndOfStream);

/// VCFrameSource wraps a VCVideoDecoder and a VCSampleBufferFactory to
/// deliver ready-to-inject CMSampleBufferRef frames at the correct FPS,
/// with orientation/mirroring applied per the shared config.
///
/// It is the single object the FrameScheduler talks to.
@class VCFrameScheduler;

@interface VCFrameSource : NSObject <VCFrameProvider>

/// Creates a frame source for the given video file.
/// - parameter videoURL: file:// URL to MP4/MOV (must be reachable from sandbox)
/// - parameter targetFPS: desired output frame rate (config override)
/// - parameter pixelFormat: output pixel format (default 420YpCbCr8BiPlanarVideoRange)
/// - parameter outError: set on failure
- (instancetype)initWithVideoURL:(NSURL *)videoURL
                       targetFPS:(NSInteger)targetFPS
                    pixelFormat:(OSType)pixelFormat
                         error:(NSError * _Nullable * _Nullable)outError
    __attribute__((visibility("default")));

/// Current video properties
@property (nonatomic, readonly) CGSize naturalSize;
@property (nonatomic, readonly) double nominalFrameRate;
@property (nonatomic, readonly, nullable) NSString *codecName;
@property (nonatomic, readonly) CMTime duration;
@property (nonatomic, readonly) CMTime currentTime;

/// Dynamic config (read from shared plist on each frame if needed)
@property (nonatomic, assign) NSInteger rotateDegrees;    // 0, 90, 180, 270
@property (nonatomic, assign) BOOL mirror;
@property (nonatomic, assign) NSInteger fillMode;         // 0 = fit, 1 = fill
@property (nonatomic, assign) BOOL loop;
@property (nonatomic, assign) NSInteger targetFPS;

/// Called for each output sample buffer. Return YES to continue, NO to pause.
@property (nonatomic, copy, nullable) VCFrameSourceFrameHandler frameHandler;

/// Called on unrecoverable decoder error.
@property (nonatomic, copy, nullable) void (^errorHandler)(NSError * _Nonnull);

/// Start / pause / seek / reset
- (void)start __attribute__((visibility("default")));
- (void)pause __attribute__((visibility("default")));
- (void)seekToTime:(CMTime)time completion:(void (^ _Nullable)(BOOL))completion __attribute__((visibility("default")));
- (void)reset __attribute__((visibility("default")));

/// Replace the video file on the fly (used when control app picks a new video).
/// Tears down current decoder, creates new one, seeks to zero, and starts.
- (void)replaceVideoURL:(NSURL *)newURL
             completion:(void (^ _Nullable)(BOOL success, NSError * _Nullable error))completion
    __attribute__((visibility("default")));

/// Returns YES if currently producing frames.
@property (nonatomic, readonly, getter=isRunning) BOOL running;

@end

NS_ASSUME_NONNULL_END

#endif /* VCFrameSource_h */