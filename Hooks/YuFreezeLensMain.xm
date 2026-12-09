#import "YuFreezeLensBroker.h"
#import <Foundation/Foundation.h>

%ctor {
    @autoreleasepool {
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
            dispatch_async(dispatch_get_main_queue(), ^{ [YuFreezeLensBroker yu_freezelens_start]; });
        }
    }
}
