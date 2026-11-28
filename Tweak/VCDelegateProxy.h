//
//  VCDelegateProxy.h
//  NPQ VirtualCam — proxy for AVCaptureVideoDataOutputSampleBufferDelegate
//
#ifndef VCDelegateProxy_h
#define VCDelegateProxy_h

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

/// VCDelegateProxy wraps the app's original AVCaptureVideoDataOutputSampleBufferDelegate
/// and intercepts captureOutput:didOutputSampleBuffer:fromConnection: to substitute
/// our virtual camera frames.
///
/// The proxy is created per-output when the app calls setSampleBufferDelegate:queue:.
/// It forwards all other delegate methods to the original delegate.
@interface VCDelegateProxy : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>

/// Creates a proxy for the given original delegate.
/// - parameter originalDelegate: The app's delegate (weak reference retained by proxy)
/// - parameter output: The AVCaptureVideoDataOutput this proxy is attached to
- (instancetype)initWithOriginalDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate, NSObject> _Nullable)originalDelegate
                                   output:(AVCaptureVideoDataOutput *)output
    __attribute__((visibility("default")));

/// The original delegate (weak)
@property (nonatomic, weak, nullable) id<AVCaptureVideoDataOutputSampleBufferDelegate, NSObject> originalDelegate;

/// The output this proxy is attached to
@property (nonatomic, weak) AVCaptureVideoDataOutput *output;

/// Called by the tweak hook when a virtual frame is ready.
/// The proxy delivers it to the original delegate as if it came from the camera.
- (void)deliverVirtualSampleBuffer:(CMSampleBufferRef)sampleBuffer
    __attribute__((visibility("default")));

/// Called when the session starts/stops to sync state.
- (void)sessionDidStartRunning __attribute__((visibility("default")));
- (void)sessionDidStopRunning __attribute__((visibility("default")));

/// Current video orientation / device position (updated by hook)
@property (nonatomic, assign) AVCaptureVideoOrientation videoOrientation;
@property (nonatomic, assign) AVCaptureDevicePosition devicePosition;

@end

NS_ASSUME_NONNULL_END

#endif /* VCDelegateProxy_h */