#import "TerminusBridge.h"

#import "krw.h"
#import "target_profile.h"

@implementation TerminusBridge

+ (nullable NSString *)profileNameForMachine:(NSString *)machine
                                       build:(NSString *)build {
    const KRWTargetProfile *profile = KRWTargetProfileFind(machine ?: @"",
                                                           build ?: @"");
    return profile ? @(profile->identifier) : nil;
}

+ (void)runProbeWithLogHandler:(nullable TerminusLogHandler)logHandler
                    completion:(TerminusProbeCompletion)completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        void (^finish)(BOOL, NSDictionary<NSString *, id> *, NSString *) =
            ^(BOOL success, NSDictionary<NSString *, id> *info, NSString *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion(success, info, error);
                });
            };

        krw_log_block_t logger = nil;
        if (logHandler) {
            logger = ^(NSString *line) {
                logHandler(line ?: @"");
            };
        }

        int status = krw_init(logger);
        if (status == KRWStatusSlideStaged) {
            if (logHandler) {
                logHandler(@"KASLR slide cached for this boot. Continuing initialization.");
            }
            status = krw_init(logger);
        }
        if (status != KRWStatusOK) {
            finish(NO, nil, krw_last_error() ?: @"Terminus initialization failed");
            return;
        }

        KRWInfo sessionInfo = krw_info();
        BOOL stableSocket = sessionInfo.primitiveReadSize == sizeof(uint64_t) &&
                            sessionInfo.sourceGuardSize == 0;

        int probeStatus = krw_run_probe();
        if (probeStatus != KRWStatusOK) {
            NSString *probeError = [krw_last_error() copy];
            if (stableSocket && krw_deinit() != KRWStatusOK && logHandler) {
                logHandler([NSString stringWithFormat:@"Cleanup failed: %@",
                    krw_last_error()]);
            }
            finish(NO, nil, probeError ?: @"Terminus kernel I/O probe failed");
            return;
        }

        KRWInfo info = krw_info();
        NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
        result[@"kernelSlide"] = @(info.kernelSlide);
        result[@"kernelBase"] = @(info.kernelBase);
        result[@"readableBase"] = @(info.readableBase);
        result[@"readableSize"] = @(info.readableSize);
        result[@"capabilities"] = @(info.capabilities);
        result[@"primitiveReadSize"] = @(info.primitiveReadSize);
        result[@"sourceGuardSize"] = @(info.sourceGuardSize);
        result[@"bulkReadWindowSize"] = @(info.bulkReadWindowSize);
        result[@"reversibleScratchBase"] = @(info.reversibleScratchBase);
        result[@"reversibleScratchSize"] = @(info.reversibleScratchSize);
        result[@"stableSocket"] = @(stableSocket);

        if (stableSocket) {
            int closeStatus = krw_deinit();
            if (closeStatus != KRWStatusOK) {
                NSString *message = [NSString stringWithFormat:
                    @"Socket cleanup failed: %@", krw_last_error()];
                finish(NO, result, message);
                return;
            }
        }
        finish(YES, result, nil);
    });
}

@end
