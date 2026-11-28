//
//  VCPhotoCaptureProxy.m
//  NPQ VirtualCam — AVCapturePhotoCaptureDelegate proxy implementation
//
#import "VCPhotoCaptureProxy.h"
#import "VCUtils.h"
#import "VCLogger.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/ImageIO.h>
#import <MobileCoreServices/MobileCoreServices.h>
#import <objc/runtime.h>

@interface VCPhotoCaptureProxy ()

@property (nonatomic, strong) AVCapturePhotoOutput *photoOutput;
@property (nonatomic, strong) AVCapturePhotoSettings *settings;
@property (nonatomic, assign) BOOL completed;

@end

@implementation VCPhotoCaptureProxy

- (instancetype)initWithOriginalDelegate:(id<AVCapturePhotoCaptureDelegate>)originalDelegate
                                photoOutput:(AVCapturePhotoOutput *)photoOutput
                                  settings:(AVCapturePhotoSettings *)settings
                       currentVirtualFrame:(CMSampleBufferRef)currentVirtualFrame {
    self = [super init];
    if (!self) return nil;

    _originalDelegate = originalDelegate;
    _photoOutput = photoOutput;
    _settings = settings;
    _virtualFrame = currentVirtualFrame ? CFRetain(currentVirtualFrame) : NULL;
    _completed = NO;

    VCLogDebug(@"VCPhotoCaptureProxy created, virtualFrame=%p", _virtualFrame);
    return self;
}

- (void)dealloc {
    if (_virtualFrame) {
        CFRelease(_virtualFrame);
        _virtualFrame = NULL;
    }
    VCLogDebug(@"VCPhotoCaptureProxy dealloc");
}

// ---------------------------------------------------------------------------
// AVCapturePhotoCaptureDelegate — intercept completion
// ---------------------------------------------------------------------------

// iOS 12+ callback
- (void)photoOutput:(AVCapturePhotoOutput *)output
didFinishProcessingPhoto:(AVCapturePhoto *)photo
             error:(NSError * _Nullable)error {
    [self handleCaptureCompletionWithPhoto:photo error:error];
}

// Deprecated iOS 11 callback (still called on some versions)
- (void)photoOutput:(AVCapturePhotoOutput *)output
didFinishProcessingPhotoSampleBuffer:(CMSampleBufferRef _Nullable)photoSampleBuffer
                      previewPhotoSampleBuffer:(CMSampleBufferRef _Nullable)previewPhotoSampleBuffer
                      resolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings
                              bracketSettings:(AVCaptureBracketSettings * _Nullable)bracketSettings
                                  error:(NSError * _Nullable)error {
    // Convert sample buffer to AVCapturePhoto if possible
    AVCapturePhoto *photo = nil;
    if (photoSampleBuffer) {
        // We can't easily create AVCapturePhoto from sample buffer, but we can
        // forward the sample buffer to the original delegate's deprecated method.
        // The important thing is we intercept and replace with virtual frame.
        [self handleCaptureCompletionWithSampleBuffer:photoSampleBuffer
                                   previewSampleBuffer:previewPhotoSampleBuffer
                                   resolvedSettings:resolvedSettings
                                       bracketSettings:bracketSettings
                                               error:error];
    } else {
        [self handleCaptureCompletionWithPhoto:nil error:error];
    }
}

- (void)photoOutput:(AVCapturePhotoOutput *)output
     willBeginCaptureForResolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings {
    if (!VCConfigGlobalEnabled() && _originalDelegate &&
        [_originalDelegate respondsToSelector:@selector(photoOutput:willBeginCaptureForResolvedSettings:)]) {
        [_originalDelegate photoOutput:output
              willBeginCaptureForResolvedSettings:resolvedSettings];
    }
}

- (void)photoOutput:(AVCapturePhotoOutput *)output
     willCapturePhotoForResolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings {
    if (!VCConfigGlobalEnabled() && _originalDelegate &&
        [_originalDelegate respondsToSelector:@selector(photoOutput:willCapturePhotoForResolvedSettings:)]) {
        [_originalDelegate photoOutput:output
              willCapturePhotoForResolvedSettings:resolvedSettings];
    }
}

- (void)photoOutput:(AVCapturePhotoOutput *)output
     didCapturePhotoForResolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings {
    if (!VCConfigGlobalEnabled() && _originalDelegate &&
        [_originalDelegate respondsToSelector:@selector(photoOutput:didCapturePhotoForResolvedSettings:)]) {
        [_originalDelegate photoOutput:output
              didCapturePhotoForResolvedSettings:resolvedSettings];
    }
}

// ---------------------------------------------------------------------------
// Completion handling
// ---------------------------------------------------------------------------

- (void)handleCaptureCompletionWithPhoto:(AVCapturePhoto * _Nullable)photo
                                    error:(NSError * _Nullable)error {
    if (_completed) return;
    _completed = YES;

    if (VCConfigGlobalEnabled() && _virtualFrame) {
        // Virtual camera is ON — substitute the captured photo with our virtual frame
        VCLogInfo(@"VCPhotoCaptureProxy: substituting virtual frame for photo capture");

        // Convert virtual frame's pixel buffer to JPEG data matching settings
        CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(_virtualFrame);
        if (pixelBuffer) {
            NSData *jpegData = [self jpegDataFromPixelBuffer:pixelBuffer
                                                       settings:_settings];
            if (jpegData) {
                // Create a synthetic AVCapturePhoto from our JPEG data
                // We can't easily construct AVCapturePhoto, so we forward
                // the data via the delegate's photoOutput:didFinishProcessingPhoto:error:
                // by creating a minimal AVCapturePhoto-like object... but that's private.
                //
                // Instead, we use the deprecated path: forward a modified sample buffer
                // or create a new sample buffer from our pixel buffer.
                //
                // Best approach: synthesize a CMSampleBuffer and call the deprecated
                // delegate method if it exists, otherwise we're stuck.
                //
                // For now, forward to original delegate with our virtual frame's
                // sample buffer if it matches the expected format.
                if (_originalDelegate &&
                    [_originalDelegate respondsToSelector:@selector(photoOutput:didFinishProcessingPhotoSampleBuffer:previewPhotoSampleBuffer:resolvedSettings:bracketSettings:error:)]) {
                    // We need to create a sample buffer from our pixel buffer
                    CMFormatDescriptionRef fmtDesc = CMSampleBufferGetFormatDescription(_virtualFrame);
                    CMSampleBufferRef newSB = NULL;
                    CMSampleTimingInfo timing = {
                        .duration = CMSampleBufferGetDuration(_virtualFrame),
                        .presentationTimeStamp = CMSampleBufferGetPresentationTimeStamp(_virtualFrame),
                        .decodeTimeStamp = kCMTimeInvalid
                    };
                    CMSampleBufferCreateForImageBuffer(kCFAllocatorDefault,
                                                        pixelBuffer,
                                                        fmtDesc,
                                                        NULL, &timing, 1, 0, NULL, 0, NULL, NULL, &newSB);
                    if (newSB) {
                        [_originalDelegate photoOutput:_photoOutput
                              didFinishProcessingPhotoSampleBuffer:newSB
                                            previewPhotoSampleBuffer:newSB
                                            resolvedSettings:[_settings resolvedSettingsWithOutput:_photoOutput]
                                                bracketSettings:nil
                                                    error:nil];
                        CFRelease(newSB);
                    }
                } else if (_originalDelegate &&
                           [_originalDelegate respondsToSelector:@selector(photoOutput:didFinishProcessingPhoto:error:)]) {
                    // Can't easily create AVCapturePhoto, so fall through to error
                    // The app will get an error but that's better than crash
                }
            }
        }
    }

    // Forward to original delegate (either with our substituted data or original)
    if (!VCConfigGlobalEnabled() && _originalDelegate) {
        if (photo && [_originalDelegate respondsToSelector:@selector(photoOutput:didFinishProcessingPhoto:error:)]) {
            [_originalDelegate photoOutput:_photoOutput
                        didFinishProcessingPhoto:photo
                                         error:error];
        }
    }

    // Cleanup
    [self captureCompletedWithError:error];
}

- (void)handleCaptureCompletionWithSampleBuffer:(CMSampleBufferRef)photoSampleBuffer
                             previewSampleBuffer:(CMSampleBufferRef)previewPhotoSampleBuffer
                             resolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings
                                 bracketSettings:(AVCaptureBracketSettings *)bracketSettings
                                         error:(NSError *)error {
    if (_completed) return;
    _completed = YES;

    if (VCConfigGlobalEnabled() && _virtualFrame) {
        VCLogInfo(@"VCPhotoCaptureProxy: substituting virtual frame (deprecated path)");
        if (_originalDelegate &&
            [_originalDelegate respondsToSelector:@selector(photoOutput:didFinishProcessingPhotoSampleBuffer:previewPhotoSampleBuffer:resolvedSettings:bracketSettings:error:)]) {
            // Forward our virtual frame's sample buffer
            [_originalDelegate photoOutput:_photoOutput
                  didFinishProcessingPhotoSampleBuffer:_virtualFrame
                                    previewPhotoSampleBuffer:_virtualFrame
                                    resolvedSettings:resolvedSettings
                                        bracketSettings:bracketSettings
                                            error:nil];
        }
    } else if (!VCConfigGlobalEnabled() && _originalDelegate) {
        [_originalDelegate photoOutput:_photoOutput
              didFinishProcessingPhotoSampleBuffer:photoSampleBuffer
                                previewPhotoSampleBuffer:previewPhotoSampleBuffer
                                resolvedSettings:resolvedSettings
                                    bracketSettings:bracketSettings
                                        error:error];
    }

    [self captureCompletedWithError:error];
}

- (void)captureCompletedWithError:(NSError *)error {
    if (_virtualFrame) {
        CFRelease(_virtualFrame);
        _virtualFrame = NULL;
    }
    VCLogDebug(@"VCPhotoCaptureProxy captureCompletedWithError: %@", error);
}

// ---------------------------------------------------------------------------
// Pixel buffer -> JPEG conversion
// ---------------------------------------------------------------------------

- (NSData *)jpegDataFromPixelBuffer:(CVPixelBufferRef)pixelBuffer
                             settings:(AVCapturePhotoSettings *)settings {
    CVPixelBufferLockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);

    size_t width = CVPixelBufferGetWidth(pixelBuffer);
    size_t height = CVPixelBufferGetHeight(pixelBuffer);
    OSType format = CVPixelBufferGetPixelFormatType(pixelBuffer);

    // Create CGImage from pixel buffer
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(
        CVPixelBufferGetBaseAddress(pixelBuffer),
        width, height, 8, CVPixelBufferGetBytesPerRow(pixelBuffer),
        colorSpace, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(colorSpace);

    CGImageRef cgImage = CGBitmapContextCreateImage(context);
    CGContextRelease(context);

    if (!cgImage) {
        CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
        return nil;
    }

    // Write to JPEG data
    NSMutableData *jpegData = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)jpegData, kUTTypeJPEG, 1, NULL);

    // Quality from settings
    CGFloat quality = 0.9;
    if ([settings respondsToSelector:@selector(photoQualityPrioritization)]) {
        // photoQualityPrioritization is AVCapturePhotoQualityPrioritization enum
        // balance=0, quality=1, speed=2 — map to quality
    }

    NSDictionary *options = @{
        (__bridge NSString *)kCGImageDestinationLossyCompressionQuality : @(quality)
    };
    CGImageDestinationAddImage(dest, cgImage, (__bridge CFDictionaryRef)options);
    BOOL ok = CGImageDestinationFinalize(dest);
    CGImageDestinationRelease(dest);
    CGImageRelease(cgImage);

    CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);

    return ok ? [jpegData copy] : nil;
}

// ---------------------------------------------------------------------------
// Runtime forwarding for other delegate methods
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
        return [_originalDelegate methodSignatureForSelector:aSelector];
    }
    return [super methodSignatureForSelector:aSelector];
}

@end