//
//  VCLogger.h
//  NPQ VirtualCam — lightweight logging (tweak + app)
//
#ifndef VCLogger_h
#define VCLogger_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VCLogLevel) {
    VCLogLevelError   = 0,
    VCLogLevelWarn    = 1,
    VCLogLevelInfo    = 2,
    VCLogLevelDebug   = 3,
    VCLogLevelVerbose = 4,
};

FOUNDATION_EXPORT void VCLog(VCLogLevel level, NSString * _Nonnull format, ...)
    __attribute__((format(NSString, 2, 3), visibility("default")));

FOUNDATION_EXPORT void VCLogv(VCLogLevel level, NSString * _Nonnull format, va_list args)
    __attribute__((visibility("default")));

FOUNDATION_EXPORT void VCSetLogLevel(VCLogLevel level)
    __attribute__((visibility("default")));

FOUNDATION_EXPORT VCLogLevel VCGetLogLevel(void)
    __attribute__((visibility("default")));

// Convenience macros
#define VCLogError(...)   VCLog(VCLogLevelError,   __VA_ARGS__)
#define VCLogWarn(...)    VCLog(VCLogLevelWarn,    __VA_ARGS__)
#define VCLogInfo(...)    VCLog(VCLogLevelInfo,    __VA_ARGS__)
#define VCLogDebug(...)   VCLog(VCLogLevelDebug,   __VA_ARGS__)
#define VCLogVerbose(...) VCLog(VCLogLevelVerbose, __VA_ARGS__)

NS_ASSUME_NONNULL_END

#endif /* VCLogger_h */