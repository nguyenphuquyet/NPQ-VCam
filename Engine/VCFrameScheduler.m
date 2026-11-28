//
//  VCFrameScheduler.m
//  NPQ VirtualCam — precision FPS timer implementation
//
#import "VCFrameScheduler.h"
#import "VCLogger.h"
#import <dispatch/dispatch.h>
#import <mach/mach_time.h>

@interface VCFrameScheduler ()

@property (nonatomic, assign) NSInteger targetFPS;
@property (nonatomic, copy, nullable) VCFrameSchedulerFrameHandler frameHandler;
@property (nonatomic, copy, nullable) void (^errorHandler)(NSError *);

@property (nonatomic, strong) dispatch_queue_t timerQueue;
@property (nonatomic, strong) dispatch_source_t timerSource;
@property (nonatomic, assign) BOOL running;
@property (nonatomic, weak) id<VCFrameProvider> provider;

@property (nonatomic, assign) uint64_t framesDelivered;
@property (nonatomic, assign) uint64_t framesDropped;
@property (nonatomic, assign) double actualFPS;

@property (nonatomic, assign) uint64_t lastTickMachTime;
@property (nonatomic, assign) uint64_t tickIntervalNanos;
@property (nonatomic, assign) uint64_t frameCountWindow;
@property (nonatomic, assign) uint64_t windowStartMachTime;

@end

@implementation VCFrameScheduler

- (instancetype)initWithTargetFPS:(NSInteger)targetFPS
                    frameHandler:(VCFrameSchedulerFrameHandler)frameHandler {
    self = [super init];
    if (!self) return nil;

    _targetFPS = targetFPS > 0 ? targetFPS : 30;
    _frameHandler = [frameHandler copy];
    _timerQueue = dispatch_queue_create("com.npq.virtualcam.scheduler",
                                         DISPATCH_QUEUE_SERIAL);
    _running = NO;
    _framesDelivered = 0;
    _framesDropped = 0;
    _actualFPS = 0;
    _tickIntervalNanos = (uint64_t)(1e9 / _targetFPS);
    return self;
}

- (void)dealloc {
    [self stop];
}

- (void)setTargetFPS:(NSInteger)fps {
    fps = fps > 0 ? fps : 30;
    if (fps == _targetFPS) return;
    _targetFPS = fps;
    _tickIntervalNanos = (uint64_t)(1e9 / fps);

    if (_running && _timerSource) {
        // Update timer interval on the fly
        dispatch_source_set_timer(_timerSource,
                                   DISPATCH_TIME_NOW,
                                   _tickIntervalNanos,
                                   _tickIntervalNanos / 10); // leeway 10%
    }
}

- (void)setFrameProvider:(id<VCFrameProvider>)provider {
    _provider = provider;
}

- (void)start {
    if (_running) return;
    _running = YES;
    _framesDelivered = 0;
    _framesDropped = 0;
    _actualFPS = 0;
    _frameCountWindow = 0;
    _windowStartMachTime = mach_absolute_time();

    if (!_timerSource) {
        _timerSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _timerQueue);
        dispatch_source_set_event_handler(_timerSource, ^{
            [self _timerFired];
        });
    }

    if (_provider) {
        [_provider providerWillStart];
    }

    dispatch_source_set_timer(_timerSource,
                               DISPATCH_TIME_NOW,
                               _tickIntervalNanos,
                               _tickIntervalNanos / 10); // 10% leeway
    dispatch_resume(_timerSource);

    VCLogInfo(@"VCFrameScheduler started at %ld FPS (interval %llu ns)", (long)_targetFPS, _tickIntervalNanos);
}

- (void)pause {
    if (!_running) return;
    _running = NO;
    if (_timerSource) {
        dispatch_source_cancel(_timerSource);
        _timerSource = nil;
    }
    if (_provider) {
        [_provider providerDidStop];
    }
    VCLogInfo(@"VCFrameScheduler paused");
}

- (void)stop {
    [self pause];
    _provider = nil;
    VCLogInfo(@"VCFrameScheduler stopped (delivered: %llu, dropped: %llu, avg FPS: %.2f)",
              _framesDelivered, _framesDropped, _actualFPS);
}

- (BOOL)isRunning {
    return _running;
}

// ---------------------------------------------------------------------------
// Timer callback
// ---------------------------------------------------------------------------

- (void)_timerFired {
    if (!_running) return;
    if (!_provider) return;

    uint64_t now = mach_absolute_time();
    if (_lastTickMachTime != 0) {
        // Track actual FPS over rolling 1-second window
        _frameCountWindow++;
        if (now - _windowStartMachTime >= 1000000000ULL) { // ~1 second
            _actualFPS = (double)_frameCountWindow * 1e9 / (double)(now - _windowStartMachTime);
            _frameCountWindow = 0;
            _windowStartMachTime = now;
        }
    }
    _lastTickMachTime = now;

    // Request frame from provider
    __weak typeof(self) weakSelf = self;
    [_provider requestNextFrameWithHandler:^(CMSampleBufferRef sampleBuffer,
                                             CMTime pts,
                                             CMTime dur,
                                             BOOL eos) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_running) return;

        if (eos || !sampleBuffer) {
            if (!sampleBuffer) {
                strongSelf->_framesDropped++;
            }
            return;
        }

        if (strongSelf->_frameHandler) {
            strongSelf->_frameHandler(sampleBuffer, pts, dur);
        }
        strongSelf->_framesDelivered++;
    }];
}

@end