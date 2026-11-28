//
//  VCFrameSource.m
//  NPQ VirtualCam — frame source implementation (decoder + factory + config)
//
#import "VCFrameSource.h"
#import "VCVideoDecoder.h"
#import "VCSampleBufferFactory.h"
#import "VCUtils.h"
#import "VCLogger.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreMedia/CoreMedia.h>
#import <dispatch/dispatch.h>

@interface VCFrameSource ()

@property (nonatomic, strong) NSURL *videoURL;
@property (nonatomic, assign) OSType pixelFormat;

@property (nonatomic, strong) VCVideoDecoder *decoder;
@property (nonatomic, strong) VCSampleBufferFactory *factory;

@property (nonatomic, assign) NSInteger rotateDegrees;
@property (nonatomic, assign) BOOL mirror;
@property (nonatomic, assign) NSInteger fillMode;
@property (nonatomic, assign) BOOL loop;
@property (nonatomic, assign) NSInteger targetFPS;

@property (nonatomic, copy, nullable) VCFrameSourceFrameHandler frameHandler;
@property (nonatomic, copy, nullable) void (^errorHandler)(NSError *);

@property (nonatomic, strong) dispatch_queue_t processingQueue;
@property (nonatomic, assign) BOOL running;
@property (nonatomic, assign) BOOL paused;
@property (nonatomic, assign) CMTime lastFrameTime;

// Frame cache for pull-based VCFrameProvider protocol
@property (nonatomic, strong) NSCondition *frameCacheLock;
@property (nonatomic, assign) CMSampleBufferRef _Nullable cachedFrame;
@property (nonatomic, assign) CMTime cachedFrameTime;
@property (nonatomic, assign) CMTime cachedFrameDuration;
@property (nonatomic, assign) BOOL cachedFrameValid;
@property (nonatomic, assign) BOOL cachedFrameEOS;

@end

@implementation VCFrameSource

- (instancetype)initWithVideoURL:(NSURL *)videoURL
                       targetFPS:(NSInteger)targetFPS
                    pixelFormat:(OSType)pixelFormat
                         error:(NSError * _Nullable * _Nullable)outError {
    self = [super init];
    if (!self) return nil;

    if (!videoURL || ![videoURL isFileURL]) {
        if (outError) *outError = [NSError errorWithDomain:NSCocoaErrorDomain
                                                      code:NSFileReadInvalidFileNameError
                                                  userInfo:@{NSLocalizedDescriptionKey: @"Invalid video URL"}];
        return nil;
    }

    _videoURL = videoURL;
    _pixelFormat = pixelFormat ?: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    _targetFPS = targetFPS > 0 ? targetFPS : 30;
    _rotateDegrees = 0;
    _mirror = NO;
    _fillMode = 0;
    _loop = YES;
    _running = NO;
    _paused = NO;
    _processingQueue = dispatch_queue_create("com.npq.virtualcam.framesource", DISPATCH_QUEUE_SERIAL);
    _frameCacheLock = [NSCondition new];
    _cachedFrame = NULL;
    _cachedFrameValid = NO;
    _cachedFrameEOS = NO;

    // Create decoder
    __block NSError *decoderError = nil;
    dispatch_sync(_processingQueue, ^{
        _decoder = [[VCVideoDecoder alloc] initWithURL:videoURL
                                        outputPixelFormat:_pixelFormat
                                                 error:&decoderError];
        if (!_decoder) return;

        _factory = [[VCSampleBufferFactory alloc] init];
        // factory.prepareWithPixelBuffer is called lazily on first frame

        // Wire decoder frame handler -> cache the latest frame
        _decoder.frameHandler = ^(CVPixelBufferRef pb, CMTime pts, CMTime dur, BOOL eos) {
            [_frameCacheLock lock];
            if (eos) {
                if (_cachedFrame) {
                    CFRelease(_cachedFrame);
                    _cachedFrame = NULL;
                }
                _cachedFrameEOS = YES;
                _cachedFrameValid = YES; // signal EOS availability
                [_frameCacheLock broadcast];
                [_frameCacheLock unlock];
                return _loop ? YES : NO;
            }
            if (!pb) {
                [_frameCacheLock unlock];
                return YES;
            }

            // Build sample buffer with current config
            CMSampleBufferRef sb = [_factory sampleBufferFromPixelBuffer:pb
                                                          presentationTimeStamp:pts
                                                                  duration:dur
                                                              rotationDegrees:_rotateDegrees
                                                                       mirror:_mirror];
            if (sb) {
                if (_cachedFrame) CFRelease(_cachedFrame);
                _cachedFrame = sb; // +1 retained
                _cachedFrameTime = pts;
                _cachedFrameDuration = dur;
                _cachedFrameValid = YES;
                _cachedFrameEOS = NO;
                [_frameCacheLock broadcast];
            }
            [_frameCacheLock unlock];
            return YES; // decoder continues pulling
        };

        _decoder.errorHandler = ^(NSError *err) {
            if (_errorHandler) _errorHandler(err);
        };
    });

    if (decoderError) {
        if (outError) *outError = decoderError;
        return nil;
    }

    // Copy video properties
    _naturalSize = _decoder.naturalSize;
    _nominalFrameRate = _decoder.nominalFrameRate;
    _codecName = _decoder.codecName;
    _duration = _decoder.duration;
    _currentTime = _decoder.currentTime;

    return self;
}

// ---------------------------------------------------------------------------
// Properties (forwarded from decoder)
// ---------------------------------------------------------------------------

- (CGSize)naturalSize { return _decoder ? _decoder.naturalSize : CGSizeZero; }
- (double)nominalFrameRate { return _decoder ? _decoder.nominalFrameRate : 0; }
- (NSString *)codecName { return _decoder ? _decoder.codecName : nil; }
- (CMTime)duration { return _decoder ? _decoder.duration : kCMTimeInvalid; }
- (CMTime)currentTime { return _decoder ? _decoder.currentTime : kCMTimeInvalid; }
- (BOOL)isRunning { return _running; }

// ---------------------------------------------------------------------------
// Control
// ---------------------------------------------------------------------------

- (void)start {
    if (_running) return;
    _paused = NO;
    _running = YES;
    dispatch_async(_processingQueue, ^{
        [_decoder start];
    });
}

- (void)pause {
    if (!_running) return;
    _paused = YES;
    _running = NO;
    dispatch_async(_processingQueue, ^{
        [_decoder pause];
    });
}

- (void)reset {
    _running = NO;
    _paused = NO;
    dispatch_sync(_processingQueue, ^{
        [_decoder reset];
    });
    [_frameCacheLock lock];
    if (_cachedFrame) {
        CFRelease(_cachedFrame);
        _cachedFrame = NULL;
    }
    _cachedFrameValid = NO;
    _cachedFrameEOS = NO;
    [_frameCacheLock unlock];
}

- (void)seekToTime:(CMTime)time completion:(void (^)(BOOL))completion {
    [_frameCacheLock lock];
    if (_cachedFrame) {
        CFRelease(_cachedFrame);
        _cachedFrame = NULL;
    }
    _cachedFrameValid = NO;
    _cachedFrameEOS = NO;
    [_frameCacheLock unlock];

    dispatch_async(_processingQueue, ^{
        [_decoder seekToTime:time completion:^(BOOL ok) {
            if (completion) completion(ok);
        }];
    });
}

- (void)replaceVideoURL:(NSURL *)newURL
             completion:(void (^)(BOOL, NSError *))completion {
    NSCParameterAssert(newURL && [newURL isFileURL]);

    __weak typeof(self) weakSelf = self;
    dispatch_async(_processingQueue, ^{
        // Tear down old decoder
        [_decoder reset];
        _decoder = nil;
        _factory = nil;

        // Clear cache
        [_frameCacheLock lock];
        if (_cachedFrame) {
            CFRelease(_cachedFrame);
            _cachedFrame = NULL;
        }
        _cachedFrameValid = NO;
        _cachedFrameEOS = NO;
        [_frameCacheLock unlock];

        // Create new decoder
        NSError *err = nil;
        VCVideoDecoder *newDecoder = [[VCVideoDecoder alloc] initWithURL:newURL
                                                            outputPixelFormat:_pixelFormat
                                                                 error:&err];
        if (!newDecoder) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(NO, err);
            });
            return;
        }

        _decoder = newDecoder;
        _factory = [[VCSampleBufferFactory alloc] init];
        _videoURL = newURL;

        // Update properties
        _naturalSize = _decoder.naturalSize;
        _nominalFrameRate = _decoder.nominalFrameRate;
        _codecName = _decoder.codecName;
        _duration = _decoder.duration;

        // Rewire frame handler
        __strong typeof(self) strongSelf = weakSelf;
        _decoder.frameHandler = ^(CVPixelBufferRef pb, CMTime pts, CMTime dur, BOOL eos) {
            if (!strongSelf) return NO;
            [strongSelf._frameCacheLock lock];
            if (eos) {
                if (strongSelf->_cachedFrame) {
                    CFRelease(strongSelf->_cachedFrame);
                    strongSelf->_cachedFrame = NULL;
                }
                strongSelf->_cachedFrameEOS = YES;
                strongSelf->_cachedFrameValid = YES;
                [strongSelf._frameCacheLock broadcast];
                [strongSelf._frameCacheLock unlock];
                return strongSelf->_loop ? YES : NO;
            }
            if (!pb) {
                [strongSelf._frameCacheLock unlock];
                return YES;
            }

            CMSampleBufferRef sb = [strongSelf._factory sampleBufferFromPixelBuffer:pb
                                                                 presentationTimeStamp:pts
                                                                         duration:dur
                                                                     rotationDegrees:strongSelf->_rotateDegrees
                                                                          mirror:strongSelf->_mirror];
            if (sb) {
                if (strongSelf->_cachedFrame) CFRelease(strongSelf->_cachedFrame);
                strongSelf->_cachedFrame = sb;
                strongSelf->_cachedFrameTime = pts;
                strongSelf->_cachedFrameDuration = dur;
                strongSelf->_cachedFrameValid = YES;
                strongSelf->_cachedFrameEOS = NO;
                [strongSelf._frameCacheLock broadcast];
            }
            [strongSelf._frameCacheLock unlock];
            return YES;
        };

        _decoder.errorHandler = ^(NSError *err) {
            __strong typeof(self) s = weakSelf;
            if (s && s.errorHandler) s.errorHandler(err);
        };

        // Auto-start from zero
        [_decoder start];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(YES, nil);
        });
    });
}

// ---------------------------------------------------------------------------
// Config setters (called from tweak/app when config changes)
// ---------------------------------------------------------------------------

- (void)setRotateDegrees:(NSInteger)degrees {
    _rotateDegrees = ((degrees % 360) + 360) % 360; // normalize 0-359
}

- (void)setMirror:(BOOL)mirror {
    _mirror = mirror;
}

- (void)setFillMode:(NSInteger)mode {
    _fillMode = (mode == 1) ? 1 : 0;
}

- (void)setLoop:(BOOL)loop {
    _loop = loop;
}

- (void)setTargetFPS:(NSInteger)fps {
    _targetFPS = fps > 0 ? fps : 30;
}

// ---------------------------------------------------------------------------
// VCFrameProvider protocol implementation (pull-based)
// ---------------------------------------------------------------------------

- (void)requestNextFrameWithHandler:(void (^)(CMSampleBufferRef, CMTime, CMTime, BOOL))handler {
    // Called from scheduler's timer queue. Return the latest cached frame.
    // If no frame ready yet, wait briefly (up to 1 frame interval).
    [_frameCacheLock lock];
    uint64_t timeoutNanos = (uint64_t)(1e9 / (_targetFPS > 0 ? _targetFPS : 30));
    struct timespec ts;
    uint64_t nowNanos = mach_absolute_time();
    // Convert mach time to timespec (rough approximation)
    ts.tv_sec = nowNanos / 1000000000ULL;
    ts.tv_nsec = (nowNanos % 1000000000ULL) + (timeoutNanos % 1000000000ULL);
    if (ts.tv_nsec >= 1000000000ULL) {
        ts.tv_sec += 1;
        ts.tv_nsec -= 1000000000ULL;
    }

    // Wait until frame is valid or timeout
    while (!_cachedFrameValid) {
        if (![_frameCacheLock waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.001]]) {
            break; // timeout
        }
    }

    if (_cachedFrameEOS) {
        handler(NULL, kCMTimeInvalid, kCMTimeInvalid, YES);
        _cachedFrameValid = NO; // consume EOS signal
        _cachedFrameEOS = NO;
        [_frameCacheLock unlock];
        return;
    }

    if (_cachedFrameValid && _cachedFrame) {
        // Retain for caller
        CFRetain(_cachedFrame);
        CMTime pts = _cachedFrameTime;
        CMTime dur = _cachedFrameDuration;
        [_frameCacheLock unlock];
        handler(_cachedFrame, pts, dur, NO);
        CFRelease(_cachedFrame);
    } else {
        [_frameCacheLock unlock];
        handler(NULL, kCMTimeInvalid, kCMTimeInvalid, NO);
    }
}

- (void)providerWillStart {
    [self start];
}

- (void)providerDidStop {
    [self pause];
}

- (void)seekToTime:(CMTime)time completion:(void (^)(BOOL))completion {
    [self seekToTime:time completion:completion];
}

@end