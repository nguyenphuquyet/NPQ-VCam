//
//  VCSampleBufferFactory.m
//  NPQ VirtualCam — CVPixelBuffer -> CMSampleBuffer conversion implementation
//
#import "VCSampleBufferFactory.h"
#import "VCUtils.h"
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <VideoToolbox/VideoToolbox.h>

@interface VCSampleBufferFactory ()

@property (nonatomic, assign) CMVideoFormatDescriptionRef _Nullable fmtDesc;

@end

@implementation VCSampleBufferFactory

- (instancetype)init {
    self = [super init];
    if (self) {
        _fmtDesc = NULL;
    }
    return self;
}

- (void)dealloc {
    if (_fmtDesc) {
        CFRelease(_fmtDesc);
        _fmtDesc = NULL;
    }
}

- (void)prepareWithPixelBuffer:(CVPixelBufferRef)pixelBuffer {
    if (_fmtDesc) return; // already prepared
    CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault,
                                                  pixelBuffer,
                                                  &_fmtDesc);
    // fmtDesc is +1 retained by CreateForImageBuffer
}

- (CMVideoFormatDescriptionRef)formatDescription {
    return _fmtDesc;
}

// ---------------------------------------------------------------------------
// Core creation routine
// ---------------------------------------------------------------------------

static CMSampleBufferRef _Nullable
vcCreateSampleBuffer(CVPixelBufferRef pixelBuffer,
                      CMTime pts, CMTime dur,
                      CMVideoFormatDescriptionRef *fmtDescInOut,
                      CFDictionaryRef attachments) {
    // Ensure format description exists
    CMVideoFormatDescriptionRef fmtDesc = *fmtDescInOut;
    if (!fmtDesc) {
        CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault,
                                                      pixelBuffer,
                                                      &fmtDesc);
        if (!fmtDesc) return NULL;
        *fmtDescInOut = fmtDesc; // +1 retained
    }

    // Validate pixel buffer matches format description
    CMVideoDimensions dims = CMVideoFormatDescriptionGetDimensions(fmtDesc);
    size_t pbW = CVPixelBufferGetWidth(pixelBuffer);
    size_t pbH = CVPixelBufferGetHeight(pixelBuffer);
    if ((size_t)dims.width != pbW || (size_t)dims.height != pbH) {
        // Dimensions changed — recreate format description
        CFRelease(fmtDesc);
        CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault,
                                                      pixelBuffer,
                                                      &fmtDesc);
        if (!fmtDesc) return NULL;
        *fmtDescInOut = fmtDesc;
    }

    // Timing info
    CMSampleTimingInfo timing = {
        .duration = CMTIME_IS_VALID(dur) && dur.value != 0 ? dur : CMTimeMake(1, 30),
        .presentationTimeStamp = CMTIME_IS_VALID(pts) ? pts : CMClockGetTime(CMClockGetHostTimeClock()),
        .decodeTimeStamp = kCMTimeInvalid,
    };

    // Create sample buffer
    CMSampleBufferRef sampleBuffer = NULL;
    CMItemCount numSamples = 1;
    CMSampleBufferCreateForImageBuffer(kCFAllocatorDefault,
                                        pixelBuffer,
                                        fmtDesc,
                                        NULL, // sampleTimingEntries
                                        &timing,
                                        numSamples,
                                        0, NULL, // sizeEntries
                                        0, NULL, // dataOffsets
                                        attachments,
                                        &sampleBuffer);
    return sampleBuffer;
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

- (CMSampleBufferRef)sampleBufferFromPixelBuffer:(CVPixelBufferRef)pixelBuffer
                                presentationTimeStamp:(CMTime)pts
                                        duration:(CMTime)duration
                                videoOrientation:(AVCaptureVideoOrientation)orientation
                                 devicePosition:(AVCaptureDevicePosition)position {
    CFDictionaryRef attachments = VCMakeVideoOrientationAttachments(pixelBuffer, orientation, position);
    CMSampleBufferRef sb = vcCreateSampleBuffer(pixelBuffer, pts, duration,
                                                 &_fmtDesc, attachments);
    if (attachments) CFRelease(attachments);
    return sb;
}

- (CMSampleBufferRef)sampleBufferFromPixelBuffer:(CVPixelBufferRef)pixelBuffer
                                presentationTimeStamp:(CMTime)pts
                                        duration:(CMTime)duration
                                    rotationDegrees:(NSInteger)degrees
                                         mirror:(BOOL)mirrored {
    // Build attachments manually from explicit rotation/mirror
    CFMutableDictionaryRef attachments = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);

    CFNumberRef rotValue = NULL;
    switch (degrees % 360) {
        case 0:   rotValue = kCVImageBufferRotation_0; break;
        case 90:  rotValue = kCVImageBufferRotation_90; break;
        case 180: rotValue = kCVImageBufferRotation_180; break;
        case 270: rotValue = kCVImageBufferRotation_270; break;
        default:  rotValue = kCVImageBufferRotation_0; break;
    }
    CFDictionarySetValue(attachments, kCVImageBufferRotationKey, rotValue);
    CFDictionarySetValue(attachments, kCVImageBufferMirrorKey,
                         mirrored ? kCFBooleanTrue : kCFBooleanFalse);

    CMSampleBufferRef sb = vcCreateSampleBuffer(pixelBuffer, pts, duration,
                                                 &_fmtDesc, attachments);
    CFRelease(attachments);
    return sb;
}

@end