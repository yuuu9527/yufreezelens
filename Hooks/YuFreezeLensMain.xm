#import "YuFreezeLensBroker.h"
#import "YuFreezeLensDiagnostics.h"
#import <Foundation/Foundation.h>

%ctor {
    @autoreleasepool {
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
            yu_freezelens_diagnosticStart(YU_FREEZELENS_CORE_REPLY);
            dispatch_async(dispatch_get_main_queue(), ^{
                [YuFreezeLensBroker yu_freezelens_start];
                // This proves the startup call returned, not screenshot/notification readiness.
                yu_freezelens_diagnosticSet(YU_FREEZELENS_DIAG_STARTED);
            });
        }
    }
}
