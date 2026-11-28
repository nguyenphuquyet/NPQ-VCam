//
//  VCVideoDecoder.h
//  NPQ VirtualCam — streaming MP4/MOV decoder (H.264 / HEVC) via AVAssetReader
//
#ifndef VCVideoDecoder_h
#define VCVideoDecoder_h

#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VCVideoDecoderStatus) {
    VCVideoDecoderStatusIdle = 0,
    VCVideoDecoderStatusReading,
    VCVideoDecoderStatusEnded,
    VCVideoDecoderStatusFailed,
};

typedef void (^VCVideoDecoderFrameHandler)(CVPixelBufferRef _Nonnull pixelBuffer,
                                           CMTime presentationTime,
                                           CMTime duration,
                                           BOOL isEndOfStream);

/// VCVideoDecoder streams a single video track from an MP4/MOV file using
/// AVAssetReader + AVAssetReaderTrackOutput. It does NOT load the whole
/// file into memory; it pulls one CMSampleBuffer at a time, converts to a
/// CVPixelBuffer (NV12 or 32BGRA depending on requested output format), and
/// calls the frame handler.
///
/// Usage:
///   decoder = [[VCVideoDecoder alloc] initWithURL:fileURL];
///   decoder.frameHandler = ^(CVPixelBufferRef pb, CMTime pts, CMTime dur, BOOL eos) { ... };
///   [decoder start];
///   // later: [decoder seekToTime:kCMTimeZero completion:^{ [decoder start]; }] for loop
///
/// Thread safety: all public methods are safe to call from any thread.
/// The frame handler is invoked on the internal serial reader queue.
@interface VCVideoDecoder : NSObject

/// Designated initializer. The URL must be a file:// URL accessible by the
/// current sandbox (the tweak and app both have access via the shared dir).
- (instancetype)initWithURL:(NSURL *)fileURL
            outputPixelFormat:(OSType)pixelFormatType  // kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange or 32BGRA
                 error:(NSError * _Nullable * _Nullable)outError
    __attribute__((visibility("default")));

/// Current decoding status (read-only, KVO compliant)
@property (nonatomic, readonly) VCVideoDecoderStatus status;

/// Natural size of the video track (clean aperture)
@property (nonatomic, readonly) CGSize naturalSize;

/// Frame rate of the video track (may be 0 if unknown)
@property (nonatomic, readonly) double nominalFrameRate;

/// Codec four-char code as string (e.g. "avc1", "hvc1")
@property (nonatomic, readonly, nullable) NSString *codecName;

/// Total duration of the asset
@property (nonatomic, readonly) CMTime duration;

/// Current playback position (updated on each frame)
@property (nonatomic, readonly) CMTime currentTime;

/// Called for each decoded frame. Return YES to continue, NO to pause.
/// The pixel buffer is owned by the decoder (valid until next frame or
/// until the decoder is stopped/reset). If you need to keep it longer,
/// CVBufferRetain it.
@property (nonatomic, copy, nullable) VCVideoDecoderFrameHandler frameHandler;

/// Called when an unrecoverable error occurs.
@property (nonatomic, copy, nullable) void (^errorHandler)(NSError * _Nonnull error);

/// Starts / resumes reading from currentTime.
- (void)start __attribute__((visibility("default")));

/// Pauses reading (keeps currentTime).
- (void)pause __attribute__((visibility("default")));

/// Seeks to the given time. The completion block runs on the main queue
/// after the reader has been torn down and recreated at the new position.
- (void)seekToTime:(CMTime)time
       completion:(void (^ _Nullable)(BOOL finished))completion
    __attribute__((visibility("default")));

/// Resets the decoder to idle state, releases the reader.
- (void)reset __attribute__((visibility("default")));

/// Returns YES if the file exists and has a decodable video track.
+ (BOOL)validateVideoFileAtURL:(NSURL *)url
                       error:(NSError * _Nullable * _Nullable)outError
    __attribute__((visibility("default")));

@end

NS_ASSUME_NONNULL_END

#endif /* VCVideoDecoder_h */