//
//  VCDelegateProxy.m
//  NPQ VirtualCam — AVCaptureVideoDataOutput delegate proxy implementation
//
#import "VCDelegateProxy.h"
#import "VCUtils.h"
#import "VCLogger.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>

@interface VCDelegateProxy ()

@property (nonatomic, assign) BOOL sessionRunning;
@property (nonatomic, strong) dispatch_queue_t deliveryQueue;

@end

@implementation VCDelegateProxy

- (instancetype)initWithOriginalDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate, NSObject>)originalDelegate
                                   output:(AVCaptureVideoDataOutput *)output {
    self = [super init];
    if (!self) return nil;

    _originalDelegate = originalDelegate;
    _output = output;
    _videoOrientation = AVCaptureVideoOrientationPortrait;
    _devicePosition = AVCaptureDevicePositionBack;
    _sessionRunning = NO;
    _deliveryQueue = dispatch_queue_create("com.npq.virtualcam.delegate.delivery",
                                            DISPATCH_QUEUE_SERIAL);

    VCLogDebug(@"VCDelegateProxy created for output %p, originalDelegate=%p", output, originalDelegate);
    return self;
}

- (void)dealloc {
    VCLogDebug(@"VCDelegateProxy dealloc for output %p", _output);
}

// ---------------------------------------------------------------------------
// AVCaptureVideoDataOutputSampleBufferDelegate — intercept the main callback
// ---------------------------------------------------------------------------

- (void)captureOutput:(AVCaptureOutput *)output
didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
       fromConnection:(AVCaptureConnection *)connection {
    // If virtual camera is enabled globally, we drop the real frame and
    // wait for our virtual frame to be delivered via deliverVirtualSampleBuffer.
    // If disabled, we forward the real frame.
    if (VCConfigGlobalEnabled()) {
        // Drop real frame — our virtual frame will be delivered separately
        VCLogVerbose(@"Dropping real frame (virtual cam enabled)");
        return;
    }

    // Forward real frame to original delegate
    if (_originalDelegate && [_originalDelegate respondsToSelector:@selector(captureOutput:didOutputSampleBuffer:fromConnection:)]) {
        [_originalDelegate captureOutput:output
                      didOutputSampleBuffer:sampleBuffer
                             fromConnection:connection];
    }
}

// Forward other delegate methods
- (void)captureOutput:(AVCaptureOutput *)output
didDropSampleBuffer:(CMSampleBufferRef)sampleBuffer
       fromConnection:(AVCaptureConnection *)connection {
    if (!VCConfigGlobalEnabled() && _originalDelegate &&
        [_originalDelegate respondsToSelector:@selector(captureOutput:didDropSampleBuffer:fromConnection:)]) {
        [_originalDelegate captureOutput:output
                      didDropSampleBuffer:sampleBuffer
                             fromConnection:connection];
    }
}

// ---------------------------------------------------------------------------
// Virtual frame delivery
// ---------------------------------------------------------------------------

- (void)deliverVirtualSampleBuffer:(CMSampleBufferRef)sampleBuffer {
    if (!_originalDelegate) {
        VCLogWarn(@"deliverVirtualSampleBuffer: no original delegate");
        return;
    }
    if (![_originalDelegate respondsToSelector:@selector(captureOutput:didOutputSampleBuffer:fromConnection:)]) {
        VCLogWarn(@"originalDelegate doesn't implement captureOutput:didOutputSampleBuffer:fromConnection:");
        return;
    }

    // The sampleBuffer already has correct timing, format, and attachments
    // (rotation/mirror) applied by VCSampleBufferFactory.
    // We just need to ensure the connection is correct.
    AVCaptureConnection *connection = _output.connections.firstObject;

    // Deliver on the same queue the app originally set (or our serial queue)
    dispatch_async(_deliveryQueue, ^{
        if (_originalDelegate) {
            [_originalDelegate captureOutput:_output
                          didOutputSampleBuffer:sampleBuffer
                                 fromConnection:connection];
        }
    });
}

- (void)sessionDidStartRunning {
    _sessionRunning = YES;
    VCLogInfo(@"VCDelegateProxy sessionDidStartRunning");
}

- (void)sessionDidStopRunning {
    _sessionRunning = NO;
    VCLogInfo(@"VCDelegateProxy sessionDidStopRunning");
}

// ---------------------------------------------------------------------------
// Runtime forwarding for any other delegate methods
// ---------------------------------------------------------------------------

- (BOOL)respondsToSelector:(SEL)aSelector {
    if ([super respondsToSelector:aSelector]) return YES;
    return _originalDelegate && [_originalDelegate respondsToSelector:aSelector];
}

- (id)forwardingTargetForSelector:(SEL)aSelector {
    return _originalDelegate;
}

- (void)forwardInvocation:(NSInvocation *)invocation {
    if (_originalDelegate && [_originalDelegate respondsToSelector:invocation.selector]) {
        [invocation invokeWithTarget:_originalDelegate];
    } else {
        [self doesNotRecognizeSelector:invocation.selector];
    }
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    if (_originalDelegate) {
        return [(NSObject *)_originalDelegate methodSignatureForSelector:aSelector];
    }
    return [super methodSignatureForSelector:aSelector];
}

@end