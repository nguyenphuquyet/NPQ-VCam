//
//  VCLogger.m
//  NPQ VirtualCam — logging implementation (OSLog + rotating file)
//
#import "VCLogger.h"
#import "VCUtils.h"
#import <os/log.h>
#import <dispatch/dispatch.h>
#import <stdarg.h>
#import <sys/stat.h>
#import <unistd.h>

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------

static const size_t kMaxLogFileSize = 1024 * 1024; // 1 MB
static const NSUInteger kMaxRotatedFiles = 3;      // vc.log, vc.log.1, vc.log.2

static VCLogLevel _vcLogLevel = VCLogLevelInfo;
static dispatch_queue_t _vcLogQueue = NULL;
static os_log_t _vcOSLog = NULL;
static FILE * _Nullable _vcLogFile = NULL;
static NSString * _Nullable _vcLogFilePath = nil;
static dispatch_semaphore_t _vcLogFileSem = NULL;
static dispatch_once_t _vcLogOnce;

// ---------------------------------------------------------------------------
// Private helpers
// ---------------------------------------------------------------------------

static inline const char *vcLogLevelCString(VCLogLevel level) {
    switch (level) {
        case VCLogLevelError:   return "E";
        case VCLogLevelWarn:    return "W";
        case VCLogLevelInfo:    return "I";
        case VCLogLevelDebug:   return "D";
        case VCLogLevelVerbose: return "V";
        default:                return "?";
    }
}

static void vcRotateLogFileIfNeeded(void) {
    if (!_vcLogFilePath) return;
    struct stat st;
    if (stat([_vcLogFilePath fileSystemRepresentation], &st) == 0) {
        if ((size_t)st.st_size >= kMaxLogFileSize) {
            // Close current
            if (_vcLogFile) {
                fclose(_vcLogFile);
                _vcLogFile = NULL;
            }
            // Rotate .2 -> .3 (delete), .1 -> .2, .0 -> .1
            for (NSInteger i = kMaxRotatedFiles; i >= 1; --i) {
                NSString *src = [_vcLogFilePath stringByAppendingFormat:@".%ld", (long)i - 1];
                NSString *dst = [_vcLogFilePath stringByAppendingFormat:@".%ld", (long)i];
                if (i == (NSInteger)kMaxRotatedFiles) {
                    unlink([dst fileSystemRepresentation]); // drop oldest
                } else {
                    rename([src fileSystemRepresentation], [dst fileSystemRepresentation]);
                }
            }
            // Reopen
            _vcLogFile = fopen([_vcLogFilePath fileSystemRepresentation], "a");
            if (!_vcLogFile) {
                _vcLogFilePath = nil; // disable file logging on failure
            }
        }
    }
}

static void vcWriteToFile(const char *msg, size_t len) {
    if (!_vcLogFile) return;
    fwrite(msg, 1, len, _vcLogFile);
    fflush(_vcLogFile);
    vcRotateLogFileIfNeeded();
}

static void vcLogInternal(VCLogLevel level, const char *fmt, va_list ap) {
    if (level > _vcLogLevel) return;

    // Format timestamp
    struct timeval tv;
    gettimeofday(&tv, NULL);
    struct tm tm;
    localtime_r(&tv.tv_sec, &tm);
    char ts[32];
    strftime(ts, sizeof(ts), "%H:%M:%S", &tm);
    char ts_full[40];
    snprintf(ts_full, sizeof(ts_full), "%s.%03ld", ts, tv.tv_usec / 1000);

    // Format message
    char buf[2048];
    int n = vsnprintf(buf, sizeof(buf), fmt, ap);
    if (n < 0) n = 0;
    if (n >= (int)sizeof(buf)) n = (int)sizeof(buf) - 1;

    // Compose final line
    char line[2200];
    int m = snprintf(line, sizeof(line), "[%s] [%s] %.*s\n", ts_full,
                     vcLogLevelCString(level), n, buf);
    if (m < 0) m = 0;

    // 1. os_log (visible in Console.app / idevicesyslog)
    if (_vcOSLog) {
        os_log_type_t oslevel = OS_LOG_TYPE_INFO;
        if (level <= VCLogLevelError) oslevel = OS_LOG_TYPE_ERROR;
        else if (level == VCLogLevelWarn) oslevel = OS_LOG_TYPE_FAULT;
        else if (level == VCLogLevelDebug) oslevel = OS_LOG_TYPE_DEBUG;
        os_log(_vcOSLog, oslevel, "%{public}s", line);
    } else {
        // Fallback to stderr (visible in Xcode console when debugging)
        fputs(line, stderr);
    }

    // 2. File (serialized)
    dispatch_semaphore_wait(_vcLogFileSem, DISPATCH_TIME_FOREVER);
    vcWriteToFile(line, (size_t)m);
    dispatch_semaphore_signal(_vcLogFileSem);
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

FOUNDATION_EXPORT void VCSetLogLevel(VCLogLevel level) {
    _vcLogLevel = level;
}

FOUNDATION_EXPORT VCLogLevel VCGetLogLevel(void) {
    return _vcLogLevel;
}

FOUNDATION_EXPORT void VCLog(VCLogLevel level, NSString * _Nonnull format, ...) {
    va_list ap;
    va_start(ap, format);
    VCLogv(level, format, ap);
    va_end(ap);
}

FOUNDATION_EXPORT void VCLogv(VCLogLevel level, NSString * _Nonnull format, va_list args) {
    dispatch_once(&_vcLogOnce, ^{
        // os_log subsystem
        _vcOSLog = os_log_create("com.npq.virtualcam", "general");
        // Serial queue for file I/O
        _vcLogQueue = dispatch_queue_create("com.npq.virtualcam.log.file",
                                            DISPATCH_QUEUE_SERIAL);
        // Semaphore protecting the FILE*
        _vcLogFileSem = dispatch_semaphore_create(1);
        // Log file path in shared directory
        NSString *dir = VCSharedDirectory();
        if (dir) {
            _vcLogFilePath = [dir stringByAppendingPathComponent:@"vc.log"];
            _vcLogFile = fopen([_vcLogFilePath fileSystemRepresentation], "a");
            if (_vcLogFile) {
                // Ensure mobile can read it
                chmod([_vcLogFilePath fileSystemRepresentation], 0644);
            }
        }
    });

    // Convert NSString format to C string
    const char *cFmt = [format UTF8String];
    if (!cFmt) return;

    // We must copy the va_list because the caller's ap is consumed
    va_list ap_copy;
    va_copy(ap_copy, args);
    vcLogInternal(level, cFmt, ap_copy);
    va_end(ap_copy);
}