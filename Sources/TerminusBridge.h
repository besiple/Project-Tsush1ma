#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^TerminusLogHandler)(NSString *line);
typedef void (^TerminusProbeCompletion)(BOOL success,
                                        NSDictionary<NSString *, id> * _Nullable info,
                                        NSString * _Nullable error);

@interface TerminusBridge : NSObject

/// Exact Terminus profile identifier for machine/build, or nil when unsupported.
+ (nullable NSString *)profileNameForMachine:(NSString *)machine
                                       build:(NSString *)build
    NS_SWIFT_NAME(profileName(forMachine:build:));

/// Runs krw_init (including the two-phase KASLR slide cache flow) and the
/// built-in kernel I/O probe. Log lines arrive on a background queue;
/// completion is delivered on the main queue.
+ (void)runProbeWithLogHandler:(nullable TerminusLogHandler)logHandler
                    completion:(TerminusProbeCompletion)completion
    NS_SWIFT_NAME(runProbe(logHandler:completion:));

@end

NS_ASSUME_NONNULL_END
