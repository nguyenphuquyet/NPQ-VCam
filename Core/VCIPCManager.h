//
//  VCIPCManager.h
//  NPQ VirtualCam — cross-process configuration sync (Darwin notifications + plist)
//
#ifndef VCIPCManager_h
#define VCIPCManager_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VCIPCEvent) {
    VCIPCEventConfigChanged = 0,  // config.plist was modified
    VCIPCEventVideoChanged,       // video file replaced
    VCIPCEventDisabled,           // global off requested (tweak should bypass)
};

typedef void (^VCIPCEventHandler)(VCIPCEvent event, NSDictionary * _Nullable userInfo);

/**
 * VCIPCManager is a singleton that:
 *  - Observes Darwin notifications posted by the control app (or postinst)
 *  - Invalidates the local config cache so VCLoadConfig() re-reads
 *  - Calls the registered handler on the main queue (or a specified queue)
 *
 * Both the injected tweak and the control app instantiate this.
 * In the tweak, the handler typically just calls [VCFrameScheduler reconfigure].
 * In the app, the handler refreshes the UI.
 */
@interface VCIPCManager : NSObject

+ (instancetype)sharedManager __attribute__((visibility("default")));

/// Call once at startup (tweak: in constructor / first hook; app: in AppDelegate)
- (void)startObservingWithHandler:(VCIPCEventHandler _Nonnull)handler
                         onQueue:(dispatch_queue_t _Nonnull)queue
    __attribute__((visibility("default")));

/// Stop observing (app termination, tweak unload - rarely used)
- (void)stopObserving __attribute__((visibility("default")));

/// Manually trigger a config reload + handler invocation (e.g. after local write)
- (void)notifyLocalChange:(VCIPCEvent)event
                 userInfo:(NSDictionary * _Nullable)userInfo
    __attribute__((visibility("default")));

/// Convenience: post a Darwin notification that *other* processes will receive.
/// The local handler is NOT called by this (use notifyLocalChange for that).
- (void)postNotification:(VCIPCEvent)event
               userInfo:(NSDictionary * _Nullable)userInfo
    __attribute__((visibility("default")));

/// Current registration state
@property (nonatomic, readonly, getter=isObserving) BOOL observing;

@end

NS_ASSUME_NONNULL_END

#endif /* VCIPCManager_h */