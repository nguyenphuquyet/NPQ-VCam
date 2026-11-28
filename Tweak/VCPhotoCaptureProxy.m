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
    _virtualFrame = currentVirtualFrame ? (CMSampleBufferRef)CFRetain(currentVirtualFrame) : NULL;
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

- (void)photoOutput:(AVCapturePhotoOutput *)output
didFinishProcessingPhoto:(AVCapturePhoto *)photo
             error:(NSError * _Nullable)error {
    [self handleCaptureCompletionWithPhoto:photo error:error];
}

- (void)photoOutput:(AVCapturePhotoOutput *)output
didFinishProcessingPhotoSampleBuffer:(CMSampleBufferRef _Nullable)photoSampleBuffer
                      previewPhotoSampleBuffer:(CMSampleBufferRef _Nullable)previewPhotoSampleBuffer
                      resolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings
                              bracketSettings:(id _Nullable)bracketSettings
                                  error:(NSError * _Nullable)error {
    if (photoSampleBuffer) {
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
        [(id<AVCapturePhotoCaptureDelegate>)_originalDelegate photoOutput:output
                                      willBeginCaptureForResolvedSettings:resolvedSettings];
    }
}

- (void)photoOutput:(AVCapturePhotoOutput *)output
     willCapturePhotoForResolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings {
    if (!VCConfigGlobalEnabled() && _originalDelegate &&
        [_originalDelegate respondsToSelector:@selector(photoOutput:willCapturePhotoForResolvedSettings:)]) {
        [(id<AVCapturePhotoCaptureDelegate>)_originalDelegate photoOutput:output
                                      willCapturePhotoForResolvedSettings:resolvedSettings];
    }
}

- (void)photoOutput:(AVCapturePhotoOutput *)output
     didCapturePhotoForResolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings {
    if (!VCConfigGlobalEnabled() && _originalDelegate &&
        [_originalDelegate respondsToSelector:@selector(photoOutput:didCapturePhotoForResolvedSettings:)]) {
        [(id<AVCapturePhotoCaptureDelegate>)_originalDelegate photoOutput:output
                                       didCapturePhotoForResolvedSettings:resolvedSettings];
    }
}

- (void)handleCaptureCompletionWithPhoto:(AVCapturePhoto * _Nullable)photo
                                    error:(NSError * _Nullable)error {
    if (_completed) return;
    _completed = YES;
    if (VCConfigGlobalEnabled() && _virtualFrame) {
        VCLogInfo(@"VCPhotoCaptureProxy: substituting virtual frame for photo capture");
        CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(_virtualFrame);
        if (pixelBuffer) {
            NSData *jpegData = [self jpegDataFromPixelBuffer:pixelBuffer settings:_settings];
            if (jpegData) {
                SEL legacySel = @selector(photoOutput:didFinishProcessingPhotoSampleBuffer:previewPhotoSampleBuffer:resolvedSettings:bracketSettings:error:);
                if (_originalDelegate && [_originalDelegate respondsToSelector:legacySel]) {
                    CMFormatDescriptionRef fmtDesc = CMSampleBufferGetFormatDescription(_virtualFrame);
                    CMSampleBufferRef newSB = NULL;
                    CMSampleTimingInfo timing = {
                        .duration = CMSampleBufferGetDuration(_virtualFrame),
                        .presentationTimeStamp = CMSampleBufferGetPresentationTimeStamp(_virtualFrame),
                        .decodeTimeStamp = kCMTimeInvalid
                    };
                    CMSampleBufferCreateForImageBuffer(kCFAllocatorDefault, pixelBuffer, true, NULL, NULL, fmtDesc, &timing, &newSB);
                    if (newSB) {
                        id resolved = [_settings respondsToSelector:@selector(resolvedSettingsWithOutput:)]
                            ? [(id)_settings resolvedSettingsWithOutput:_photoOutput] : nil;
                        [(id)_originalDelegate photoOutput:_photoOutput
                      didFinishProcessingPhotoSampleBuffer:newSB
                                  previewPhotoSampleBuffer:newSB
                                          resolvedSettings:resolved
                                           bracketSettings:nil
                                                     error:nil];
                        CFRelease(newSB);
                    }
                }
            }
        }
    }
    if (!VCConfigGlobalEnabled() && _originalDelegate) {
        if (photo && [_originalDelegate respondsToSelector:@selector(photoOutput:didFinishProcessingPhoto:error:)]) {
            [(id<AVCapturePhotoCaptureDelegate>)_originalDelegate photoOutput:_photoOutput
                                                     didFinishProcessingPhoto:photo
                                                                        error:error];
        }
    }
    [self captureCompletedWithError:error];
}

- (void)handleCaptureCompletionWithSampleBuffer:(CMSampleBufferRef)photoSampleBuffer
                             previewSampleBuffer:(CMSampleBufferRef)previewPhotoSampleBuffer
                             resolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings
                                 bracketSettings:(id)bracketSettings
                                         error:(NSError *)error {
    if (_completed) return;
    _completed = YES;
    SEL legacySel = @selector(photoOutput:didFinishProcessingPhotoSampleBuffer:previewPhotoSampleBuffer:resolvedSettings:bracketSettings:error:);
    if (VCConfigGlobalEnabled() && _virtualFrame) {
        VCLogInfo(@"VCPhotoCaptureProxy: substituting virtual frame (deprecated path)");
        if (_originalDelegate && [_originalDelegate respondsToSelector:legacySel]) {
            [(id)_originalDelegate photoOutput:_photoOutput
          didFinishProcessingPhotoSampleBuffer:_virtualFrame
                      previewPhotoSampleBuffer:_virtualFrame
                              resolvedSettings:resolvedSettings
                               bracketSettings:bracketSettings
                                         error:nil];
        }
    } else if (!VCConfigGlobalEnabled() && _originalDelegate && [_originalDelegate respondsToSelector:legacySel]) {
        [(id)_originalDelegate photoOutput:_photoOutput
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
- (NSData *)jpegDataFromPixelBuffer:(CVPixelBufferRef)pixelBuffer
                             settings:(AVCapturePhotoSettings *)settings {
    CVPixelBufferLockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
    size_t width = CVPixelBufferGetWidth(pixelBuffer);
    size_t height = CVPixelBufferGetHeight(pixelBuffer);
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
    NSMutableData *jpegData = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)jpegData, kUTTypeJPEG, 1, NULL);
    CGFloat quality = 0.9;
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