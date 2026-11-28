//
//  VCVideoDecoder.m
//  NPQ VirtualCam — AVAssetReader streaming decoder implementation
//
#import "VCVideoDecoder.h"
#import "VCLogger.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <dispatch/dispatch.h>

@interface VCVideoDecoder ()

@property (nonatomic, strong) NSURL *fileURL;
@property (nonatomic, assign) OSType outputPixelFormat;

@property (nonatomic, strong) AVAsset *asset;
@property (nonatomic, strong) AVAssetTrack *videoTrack;
@property (nonatomic, strong) AVAssetReader *reader;
@property (nonatomic, strong) AVAssetReaderTrackOutput *trackOutput;

@property (nonatomic, assign) VCVideoDecoderStatus status;
@property (nonatomic, assign) CGSize naturalSize;
@property (nonatomic, assign) double nominalFrameRate;
@property (nonatomic, copy, nullable) NSString *codecName;
@property (nonatomic, assign) CMTime duration;
@property (nonatomic, assign) CMTime currentTime;

@property (nonatomic, copy, nullable) VCVideoDecoderFrameHandler frameHandler;
@property (nonatomic, copy, nullable) void (^errorHandler)(NSError *);

@property (nonatomic, strong) dispatch_queue_t readerQueue;
@property (nonatomic, strong) dispatch_semaphore_t readSemaphore;
@property (nonatomic, assign) BOOL cancelled;
@property (nonatomic, assign) BOOL looping;

@end

@implementation VCVideoDecoder

- (instancetype)initWithURL:(NSURL *)fileURL
            outputPixelFormat:(OSType)pixelFormatType
                 error:(NSError * _Nullable * _Nullable)outError {
    self = [super init];
    if (!self) return nil;

    if (!fileURL || ![fileURL isFileURL]) {
        if (outError) *outError = [NSError errorWithDomain:NSCocoaErrorDomain
                                                      code:NSFileReadInvalidFileNameError
                                                  userInfo:@{NSLocalizedDescriptionKey: @"Invalid file URL"}];
        return nil;
    }

    _fileURL = fileURL;
    _outputPixelFormat = pixelFormatType;
    _readerQueue = dispatch_queue_create("com.npq.virtualcam.decoder", DISPATCH_QUEUE_SERIAL);
    _readSemaphore = dispatch_semaphore_create(1);
    _status = VCVideoDecoderStatusIdle;
    _looping = YES;
    _currentTime = kCMTimeZero;

    // Synchronously open asset & track to validate early
    __block NSError *syncError = nil;
    dispatch_sync(_readerQueue, ^{
        _asset = [AVAsset assetWithURL:fileURL];
        NSArray<AVAssetTrack *> *tracks = [_asset tracksWithMediaType:AVMediaTypeVideo];
        if (tracks.count == 0) {
            syncError = [NSError errorWithDomain:AVFoundationErrorDomain
                                            code:AVErrorFileFormatNotRecognized
                                        userInfo:@{NSLocalizedDescriptionKey: @"No video track found"}];
            return;
        }
        _videoTrack = tracks.firstObject;
        _naturalSize = _videoTrack.naturalSize;
        _nominalFrameRate = _videoTrack.nominalFrameRate;
        _duration = _asset.duration;
        // Codec name from format descriptions
        for (CMFormatDescriptionRef fmt in _videoTrack.formatDescriptions) {
            if (CMFormatDescriptionGetMediaType(fmt) == kCMMediaType_Video) {
                FourCharCode codec = CMVideoFormatDescriptionGetCodecType(fmt);
                _codecName = [NSString stringWithFormat:@"%c%c%c%c",
                              (char)(codec >> 24), (char)(codec >> 16),
                              (char)(codec >> 8), (char)codec];
                break;
            }
        }

        // Create the reader & output now so start() is fast
        NSError *readerErr = nil;
        _reader = [AVAssetReader assetReaderWithAsset:_asset error:&readerErr];
        if (readerErr) {
            syncError = readerErr;
            return;
        }

        NSDictionary *outputSettings = @{
            (id)kCVPixelBufferPixelFormatTypeKey : @(_outputPixelFormat),
            // AVAssetReader does the colorspace conversion for us
        };
        _trackOutput = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:_videoTrack
                                                                     outputSettings:outputSettings];
        _trackOutput.alwaysCopiesSampleData = NO; // zero-copy where possible
        if ([_reader canAddOutput:_trackOutput]) {
            [_reader addOutput:_trackOutput];
        } else {
            syncError = [NSError errorWithDomain:AVFoundationErrorDomain
                                            code:AVErrorDecoderNotFound
                                        userInfo:@{NSLocalizedDescriptionKey: @"Cannot add track output"}];
        }
    });

    if (syncError) {
        if (outError) *outError = syncError;
        return nil;
    }

    return self;
}

+ (BOOL)validateVideoFileAtURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)outError {
    if (!url || ![url isFileURL]) {
        if (outError) *outError = [NSError errorWithDomain:NSCocoaErrorDomain
                                                      code:NSFileReadInvalidFileNameError
                                                  userInfo:@{NSLocalizedDescriptionKey: @"Invalid URL"}];
        return NO;
    }
    AVAsset *asset = [AVAsset assetWithURL:url];
    NSArray<AVAssetTrack *> *tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
    if (tracks.count == 0) {
        if (outError) *outError = [NSError errorWithDomain:AVFoundationErrorDomain
                                                      code:AVErrorFileFormatNotRecognized
                                                  userInfo:@{NSLocalizedDescriptionKey: @"No video track"}];
        return NO;
    }
    return YES;
}

// ---------------------------------------------------------------------------
// Public control
// ---------------------------------------------------------------------------

- (void)start {
    if (_status == VCVideoDecoderStatusReading) return;
    _cancelled = NO;
    _status = VCVideoDecoderStatusReading;

    dispatch_async(_readerQueue, ^{
        if (![_reader startReading]) {
            VCLogError(@"AVAssetReader startReading failed: %@", _reader.error);
            _status = VCVideoDecoderStatusFailed;
            if (_errorHandler) _errorHandler(_reader.error);
            return;
        }
        [self _readLoop];
    });
}

- (void)pause {
    _cancelled = YES;
    if (_status == VCVideoDecoderStatusReading) {
        _status = VCVideoDecoderStatusIdle;
    }
}

- (void)reset {
    _cancelled = YES;
    dispatch_sync(_readerQueue, ^{
        [_reader cancelReading];
        _reader = nil;
        _trackOutput = nil;
        _asset = nil;
        _videoTrack = nil;
        _status = VCVideoDecoderStatusIdle;
        _currentTime = kCMTimeZero;
    });
}

- (void)seekToTime:(CMTime)time completion:(void (^)(BOOL))completion {
    _cancelled = YES;
    dispatch_async(_readerQueue, ^{
        [_reader cancelReading];

        // Recreate reader at the new time
        NSError *err = nil;
        _reader = [AVAssetReader assetReaderWithAsset:_asset error:&err];
        if (err) {
            VCLogError(@"seekToTime recreate reader failed: %@", err);
            dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); });
            return;
        }

        NSDictionary *outputSettings = @{
            (id)kCVPixelBufferPixelFormatTypeKey : @(_outputPixelFormat),
        };
        _trackOutput = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:_videoTrack
                                                                     outputSettings:outputSettings];
        _trackOutput.alwaysCopiesSampleData = NO;
        if (![_reader canAddOutput:_trackOutput] || ![_reader addOutput:_trackOutput]) {
            VCLogError(@"seekToTime cannot add output");
            dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); });
            return;
        }

        _currentTime = time;
        _cancelled = NO;
        _status = VCVideoDecoderStatusReading;

        if (![_reader startReading]) {
            VCLogError(@"seekToTime startReading failed: %@", _reader.error);
            _status = VCVideoDecoderStatusFailed;
            dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); });
            return;
        }

        [self _readLoop];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(YES); });
    });
}

// ---------------------------------------------------------------------------
// Internal read loop
// ---------------------------------------------------------------------------

- (void)_readLoop {
    while (!_cancelled) {
        // Wait for semaphore to ensure we don't flood the queue
        dispatch_semaphore_wait(_readSemaphore, DISPATCH_TIME_FOREVER);

        CMSampleBufferRef sampleBuffer = [_trackOutput copyNextSampleBuffer];
        if (!sampleBuffer) {
            // End of stream or error
            if (_reader.status == AVAssetReaderStatusCompleted) {
                VCLogInfo(@"VCVideoDecoder reached end of stream (duration %.3f)",
                          CMTimeGetSeconds(_duration));
                _status = VCVideoDecoderStatusEnded;
                if (_looping) {
                    // Loop: seek to zero and restart
                    dispatch_async(_readerQueue, ^{
                        [self seekToTime:kCMTimeZero completion:^(BOOL ok) {
                            if (ok) VCLogInfo(@"VCVideoDecoder looped to start");
                        }];
                    });
                } else {
                    // Signal EOS to handler
                    if (_frameHandler) {
                        _frameHandler(NULL, _duration, kCMTimeZero, YES);
                    }
                }
            } else if (_reader.status == AVAssetReaderStatusFailed) {
                VCLogError(@"VCVideoDecoder reader failed: %@", _reader.error);
                _status = VCVideoDecoderStatusFailed;
                if (_errorHandler) _errorHandler(_reader.error);
            } else if (_reader.status == AVAssetReaderStatusCancelled) {
                VCLogInfo(@"VCVideoDecoder cancelled");
            }
            dispatch_semaphore_signal(_readSemaphore);
            return;
        }

        // Extract pixel buffer and timing
        CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer);
        if (!pixelBuffer) {
            CFRelease(sampleBuffer);
            dispatch_semaphore_signal(_readSemaphore);
            continue;
        }

        CMTime pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer);
        CMTime dur = CMSampleBufferGetDuration(sampleBuffer);
        if (CMTIME_IS_INVALID(dur) || dur.value == 0) {
            // Approximate from nominal frame rate
            if (_nominalFrameRate > 0) {
                dur = CMTimeMake(1, (int32_t)_nominalFrameRate);
            } else {
                dur = CMTimeMake(1, 30);
            }
        }

        _currentTime = pts;

        // Retain the pixel buffer for the handler (it stays valid until next
        // sampleBuffer is released; we'll release after handler returns).
        CVBufferRetain(pixelBuffer);
        CFRelease(sampleBuffer);

        BOOL continueReading = YES;
        if (_frameHandler) {
            continueReading = _frameHandler(pixelBuffer, pts, dur, NO);
        }
        CVBufferRelease(pixelBuffer);

        if (!continueReading) {
            _cancelled = YES;
            _status = VCVideoDecoderStatusIdle;
            dispatch_semaphore_signal(_readSemaphore);
            return;
        }

        dispatch_semaphore_signal(_readSemaphore);
    }
}

// ---------------------------------------------------------------------------
// KVO compliance for status property
// ---------------------------------------------------------------------------

- (void)setStatus:(VCVideoDecoderStatus)status {
    _status = status;
}

@end