//
//  VCIPCManager.m
//  NPQ VirtualCam — Darwin notification observer + local config invalidation
//
#import "VCIPCManager.h"
#import "VCUtils.h"
#import "VCLogger.h"
#import <notify.h>
#import <dispatch/dispatch.h>

@interface VCIPCManager ()

@property (nonatomic, copy, nullable) VCIPCEventHandler handler;
@property (nonatomic, strong, nullable) dispatch_queue_t deliveryQueue;
@property (nonatomic, assign) BOOL observing;
@property (nonatomic, strong) dispatch_source_t signalSource;
@property (nonatomic, strong) NSArray<dispatch_source_t> *notifySources;

@end

@implementation VCIPCManager

+ (instancetype)sharedManager {
    static VCIPCManager *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[VCIPCManager alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _observing = NO;
    }
    return self;
}

// ---------------------------------------------------------------------------
// Notification name mapping
// ---------------------------------------------------------------------------

static const char * _Nonnull kNotifyConfigChanged = "com.npq.virtualcam.config.changed";
static const char * _Nonnull kNotifyDisabled      = "com.npq.virtualcam.disabled";

static VCIPCEvent vcEventForNotifyName(const char *name) {
    if (strcmp(name, kNotifyConfigChanged) == 0) return VCIPCEventConfigChanged;
    if (strcmp(name, kNotifyDisabled) == 0)      return VCIPCEventDisabled;
    // Treat any other npq.* as video changed
    if (strncmp(name, "com.npq.virtualcam.", 19) == 0) return VCIPCEventVideoChanged;
    return VCIPCEventConfigChanged;
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

- (void)startObservingWithHandler:(VCIPCEventHandler)handler onQueue:(dispatch_queue_t)queue {
    NSCParameterAssert(handler);
    NSCParameterAssert(queue);

    if (_observing) {
        VCLogWarn(@"VCIPCManager already observing — replacing handler");
        [self stopObserving];
    }

    _handler = [handler copy];
    _deliveryQueue = queue;
    _observing = YES;

    // Register for each Darwin notification we care about
    NSMutableArray *sources = [NSMutableArray array];
    for (const char *name in @[kNotifyConfigChanged, kNotifyDisabled]) {
        int token = -1;
        int status = notify_register_dispatch(name, &token, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(int t) {
            // This block runs on a global concurrent queue. We forward to our
            // delivery queue so the handler runs in a known context.
            VCIPCEvent ev = vcEventForNotifyName(name);
            dispatch_async(_deliveryQueue, ^{
                if (_handler) {
                    _handler(ev, nil);
                }
            });
        });
        if (status == NOTIFY_STATUS_OK && token >= 0) {
            dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_OR, token, 0, _deliveryQueue);
            // The notify(3) dispatch integration uses a different mechanism:
            // notify_register_dispatch already delivers the block. We don't
            // need a dispatch_source for it. The token is just an identifier.
            // Actually notify_register_dispatch takes a queue and a block; it
            // internally creates a dispatch source. We just keep the token
            // for deregistration.
            [sources addObject:@(token)];
        } else {
            VCLogError(@"notify_register_dispatch failed for %s: %d", name, status);
        }
    }
    _notifySources = [sources copy];

    VCLogInfo(@"VCIPCManager started observing Darwin notifications");
}

- (void)stopObserving {
    if (!_observing) return;
    _observing = NO;

    for (NSNumber *tokenNum in _notifySources) {
        int token = [tokenNum intValue];
        notify_cancel(token);
    }
    _notifySources = nil;
    _handler = nil;
    _deliveryQueue = nil;

    VCLogInfo(@"VCIPCManager stopped observing");
}

- (void)notifyLocalChange:(VCIPCEvent)event userInfo:(NSDictionary *)userInfo {
    if (!_observing) return;
    if (_handler) {
        dispatch_async(_deliveryQueue, ^{
            if (_handler) _handler(event, userInfo);
        });
    }
}

- (void)postNotification:(VCIPCEvent)event userInfo:(NSDictionary *)userInfo {
    const char *name = NULL;
    switch (event) {
        case VCIPCEventConfigChanged: name = kNotifyConfigChanged; break;
        case VCIPCEventVideoChanged:  name = "com.npq.virtualcam.video.changed"; break;
        case VCIPCEventDisabled:      name = kNotifyDisabled; break;
    }
    if (name) {
        int status = notify_post(name);
        if (status != NOTIFY_STATUS_OK) {
            VCLogWarn(@"notify_post(%s) returned %d", name, status);
        }
    }
    // Note: we deliberately do NOT call the local handler here — the local
    // process already knows about the change because it initiated it.
}

@end