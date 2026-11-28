//
//  VCPhotoCaptureProxy.h
//  NPQ VirtualCam — proxy for AVCapturePhotoCaptureDelegate
//
#ifndef VCPhotoCaptureProxy_h
#define VCPhotoCaptureProxy_h

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

/// VCPhotoCaptureProxy wraps the app's AVCapturePhotoCaptureDelegate to
/// substitute the captured photo with the current virtual camera frame.
///
/// Created when the app calls capturePhotoWithSettings:delegate:.
@interface VCPhotoCaptureProxy : NSObject <AVCapturePhotoCaptureDelegate>

/// Creates a proxy for the original photo capture delegate.
/// - parameter originalDelegate: The app's photo capture delegate
/// - parameter photoOutput: The AVCapturePhotoOutput
/// - parameter settings: The AVCapturePhotoSettings used for this capture
/// - parameter currentVirtualFrame: The latest virtual camera CMSampleBuffer (retained)
- (instancetype)initWithOriginalDelegate:(id<AVCapturePhotoCaptureDelegate> _Nullable)originalDelegate
                                photoOutput:(AVCapturePhotoOutput *)photoOutput
                                  settings:(AVCapturePhotoSettings *)settings
                       currentVirtualFrame:(CMSampleBufferRef _Nullable)currentVirtualFrame
    __attribute__((visibility("default")));

/// The original delegate (weak)
@property (nonatomic, weak, nullable) id<AVCapturePhotoCaptureDelegate> originalDelegate;

/// The virtual frame that was current when capture was initiated (retained)
@property (nonatomic, assign) CMSampleBufferRef _Nullable virtualFrame;

/// Called when the tweak's photo capture hook completes (success or failure)
/// Allows the proxy to clean up.
- (void)captureCompletedWithError:(NSError * _Nullable)error
    __attribute__((visibility("default")));

@end

NS_ASSUME_NONNULL_END

#endif /* VCPhotoCaptureProxy_h */