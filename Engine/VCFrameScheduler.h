//
//  VCFrameScheduler.h
//  NPQ VirtualCam — precision FPS timer driving frame delivery
//
#ifndef VCFrameScheduler_h
#define VCFrameScheduler_h

#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^VCFrameSchedulerFrameHandler)(CMSampleBufferRef _Nonnull sampleBuffer,
                                               CMTime presentationTime,
                                               CMTime duration);

// ---------------------------------------------------------------------------
// Frame provider protocol (implemented by VCFrameSource)
// ---------------------------------------------------------------------------
// Must be declared BEFORE VCFrameScheduler interface since it's used in
// setFrameProvider: method signature.
@protocol VCFrameProvider <NSObject>

/// Request the next frame. This is called from the scheduler's timer queue.
/// The implementation should return immediately with a frame (or nil if
/// not ready yet — the scheduler will retry on next tick).
/// If isEndOfStream is YES, the provider has no more frames.
- (void)requestNextFrameWithHandler:(void (^ _Nonnull)(CMSampleBufferRef _Nullable sampleBuffer,
                                                         CMTime presentationTime,
                                                         CMTime duration,
                                                         BOOL isEndOfStream))handler;

/// Called when scheduler starts (provider can resume decoder, etc.)
- (void)providerWillStart;

/// Called when scheduler stops/pauses
- (void)providerDidStop;

/// Current playback time
@property (nonatomic, readonly) CMTime currentTime;

/// Total duration
@property (nonatomic, readonly) CMTime duration;

/// Seek to time (for looping)
- (void)seekToTime:(CMTime)time completion:(void (^ _Nullable)(BOOL))completion;

@end

/// VCFrameScheduler uses a dispatch_source_t timer to fire at a precise
/// interval (1/targetFPS). On each tick it requests the next frame from
/// the VCFrameSource (or any frame provider conforming to the simple
/// callback protocol) and delivers the CMSampleBuffer to the handler.
///
/// The scheduler runs on a high-priority serial queue to minimize jitter.
/// It handles:
///   - Frame pacing (compensates for processing time)
///   - Pause/Resume
///   - Dynamic FPS change
///   - Graceful shutdown
@interface VCFrameScheduler : NSObject

/// Creates a scheduler with the given target FPS.
/// - parameter targetFPS: 24, 25, 30, 60, etc.
/// - parameter frameHandler: Called on each tick with the next sample buffer
- (instancetype)initWithTargetFPS:(NSInteger)targetFPS
                    frameHandler:(VCFrameSchedulerFrameHandler _Nonnull)frameHandler
    __attribute__((visibility("default")));

/// Current target FPS (can be changed dynamically)
@property (nonatomic, assign) NSInteger targetFPS;

/// Called when the scheduler encounters an error (e.g. frame source failed)
@property (nonatomic, copy, nullable) void (^errorHandler)(NSError * _Nonnull);

/// Start the timer. Frames will begin flowing after ~1 frame interval.
- (void)start __attribute__((visibility("default")));

/// Pause the timer (keeps state, resumes from same position).
- (void)pause __attribute__((visibility("default")));

/// Stop and invalidate the timer.
- (void)stop __attribute__((visibility("default")));

/// Whether the timer is currently armed.
@property (nonatomic, readonly, getter=isRunning) BOOL running;

/// Set the frame provider (conforms to VCFrameProvider protocol)
- (void)setFrameProvider:(id<VCFrameProvider> _Nullable)provider
    __attribute__((visibility("default")));

/// Statistics for debugging / UI
@property (nonatomic, readonly) uint64_t framesDelivered;
@property (nonatomic, readonly) uint64_t framesDropped;
@property (nonatomic, readonly) double actualFPS;  // rolling average over last 1s

@end

NS_ASSUME_NONNULL_END

#endif /* VCFrameScheduler_h */