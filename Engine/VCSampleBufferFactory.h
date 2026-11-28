//
//  VCSampleBufferFactory.h
//  NPQ VirtualCam — CVPixelBuffer -> CMSampleBuffer conversion
//
#ifndef VCSampleBufferFactory_h
#define VCSampleBufferFactory_h

#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>

NS_ASSUME_NONNULL_BEGIN

/// VCSampleBufferFactory wraps the boilerplate of creating a CMSampleBuffer
/// from a CVPixelBuffer with correct timing info, format description, and
/// CoreVideo attachments (rotation, mirroring, clean aperture).
///
/// The factory is lightweight and stateless — create one per session or
/// reuse a single instance.
@interface VCSampleBufferFactory : NSObject

/// Default initializer. The format description is created lazily on first
/// use from the first pixel buffer's format/dimensions.
- (instancetype)init __attribute__((visibility("default")));

/// Creates a CMSampleBuffer from the given pixel buffer.
/// - parameter pixelBuffer: Source buffer (retained by the returned sample buffer)
/// - parameter presentationTimeStamp: PTS in host-time clock (use VCHostTimeAsCMTime())
/// - parameter duration: Frame duration (e.g. 1/30s). If invalid/zero, uses 1/30.
/// - parameter videoOrientation: Current AVCaptureVideoOrientation for rotation attachment
/// - parameter devicePosition: Front/Back for mirroring attachment
/// - returns: +1 retained CMSampleBufferRef, or NULL on failure
- (CMSampleBufferRef _Nullable)sampleBufferFromPixelBuffer:(CVPixelBufferRef _Nonnull)pixelBuffer
                                        presentationTimeStamp:(CMTime)pts
                                                duration:(CMTime)duration
                                        videoOrientation:(AVCaptureVideoOrientation)orientation
                                         devicePosition:(AVCaptureDevicePosition)position
    __attribute__((visibility("default"), warn_unused_result));

/// Variant that accepts explicit rotation/mirror flags (used by the tweak
/// when it needs to override the app's requested orientation).
- (CMSampleBufferRef _Nullable)sampleBufferFromPixelBuffer:(CVPixelBufferRef _Nonnull)pixelBuffer
                                        presentationTimeStamp:(CMTime)pts
                                                duration:(CMTime)duration
                                            rotationDegrees:(NSInteger)degrees
                                                 mirror:(BOOL)mirrored
    __attribute__((visibility("default"), warn_unused_result));

/// Pre-create the CMVideoFormatDescription for a given pixel buffer format
/// so the first frame doesn't pay the allocation cost.
- (void)prepareWithPixelBuffer:(CVPixelBufferRef _Nonnull)pixelBuffer
    __attribute__((visibility("default")));

/// The cached format description (nil until prepareWithPixelBuffer: or
/// first sampleBufferFromPixelBuffer: call).
@property (nonatomic, readonly, nullable) CMVideoFormatDescriptionRef formatDescription;

@end

NS_ASSUME_NONNULL_END

#endif /* VCSampleBufferFactory_h */