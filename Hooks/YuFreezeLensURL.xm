#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <string.h>
#import "YuFreezeLensCommand.h"
#import "YuFreezeLensDiagnostics.h"
#import <mach-o/dyld.h>

static BOOL (*yu_freezelens_originalCanOpen)(id, SEL, NSURL *);
static void (*yu_freezelens_originalSBOpenVoid)(id, SEL, NSURL *);
static BOOL (*yu_freezelens_originalSBOpenBool)(id, SEL, NSURL *);
static BOOL (*yu_freezelens_originalUIOpen)(id, SEL, NSURL *);
static void (*yu_freezelens_originalUIAsync)(id, SEL, NSURL *, NSDictionary *, void (^)(BOOL));
static void (*yu_freezelens_originalLSAsync)(id, SEL, NSURL *, id, void (^)(NSDictionary *, NSError *));
static BOOL (*yu_freezelens_originalLSOpen)(id, SEL, NSURL *);
static BOOL (*yu_freezelens_originalLSOptions)(id, SEL, NSURL *, NSDictionary *);
static BOOL (*yu_freezelens_originalLSError)(id, SEL, NSURL *, NSDictionary *, NSError **);
static BOOL (*yu_freezelens_originalSensitive)(id, SEL, NSURL *, NSDictionary *);
static BOOL (*yu_freezelens_originalSensitiveError)(id, SEL, NSURL *, NSDictionary *, NSError **);

static void yu_freezelens_sbOpenVoid(id self, SEL selector, NSURL *url) {
    if (yu_freezelens_isURL(url)) { (void)yu_freezelens_sendURL(url); return; }
    yu_freezelens_originalSBOpenVoid(self, selector, url);
}
static BOOL yu_freezelens_sbOpenBool(id self, SEL selector, NSURL *url) {
    if (yu_freezelens_isURL(url)) return yu_freezelens_sendURL(url);
    return yu_freezelens_originalSBOpenBool(self, selector, url);
}

static BOOL yu_freezelens_canOpen(id self, SEL selector, NSURL *url) {
    if (yu_freezelens_isURL(url)) return YES;
    return yu_freezelens_originalCanOpen(self, selector, url);
}
static BOOL yu_freezelens_uiOpen(id self, SEL selector, NSURL *url) {
    if (yu_freezelens_isURL(url)) return yu_freezelens_sendURL(url);
    return yu_freezelens_originalUIOpen(self, selector, url);
}
static void yu_freezelens_uiAsync(id self, SEL selector, NSURL *url, NSDictionary *options, void (^completion)(BOOL)) {
    if (yu_freezelens_isURL(url)) {
        BOOL accepted = yu_freezelens_sendURL(url);
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(accepted); });
        return;
    }
    yu_freezelens_originalUIAsync(self, selector, url, options, completion);
}
static BOOL yu_freezelens_lsOpen(id self, SEL selector, NSURL *url) {
    if (yu_freezelens_isURL(url)) return yu_freezelens_sendURL(url);
    return yu_freezelens_originalLSOpen(self, selector, url);
}
static BOOL yu_freezelens_lsOptions(id self, SEL selector, NSURL *url, NSDictionary *options) {
    if (yu_freezelens_isURL(url)) return yu_freezelens_sendURL(url);
    return yu_freezelens_originalLSOptions(self, selector, url, options);
}
static BOOL yu_freezelens_finishError(NSURL *url, NSError **error) {
    BOOL accepted = yu_freezelens_sendURL(url);
    if (error) *error = accepted ? nil : [NSError errorWithDomain:@"com.yu.freezelens.url" code:1
        userInfo:@{NSLocalizedDescriptionKey: @"放大镜 URL 无效或触发通知未送达"}];
    return accepted;
}
static void yu_freezelens_lsAsync(id self, SEL selector, NSURL *url, id configuration, void (^completion)(NSDictionary *, NSError *)) {
    if (yu_freezelens_isURL(url)) {
        NSError *error = nil;
        BOOL accepted = yu_freezelens_finishError(url, &error);
        // Evidence: OpenSwiftUI's typed LSApplicationWorkspace header, NSDictionary*/NSError* (not BOOL).
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(accepted ? @{} : nil, error); });
        return;
    }
    yu_freezelens_originalLSAsync(self, selector, url, configuration, completion);
}
static BOOL yu_freezelens_lsError(id self, SEL selector, NSURL *url, NSDictionary *options, NSError **error) {
    if (yu_freezelens_isURL(url)) return yu_freezelens_finishError(url, error);
    return yu_freezelens_originalLSError(self, selector, url, options, error);
}
static BOOL yu_freezelens_sensitive(id self, SEL selector, NSURL *url, NSDictionary *options) {
    if (yu_freezelens_isURL(url)) return yu_freezelens_sendURL(url);
    return yu_freezelens_originalSensitive(self, selector, url, options);
}
static BOOL yu_freezelens_sensitiveError(id self, SEL selector, NSURL *url, NSDictionary *options, NSError **error) {
    if (yu_freezelens_isURL(url)) return yu_freezelens_finishError(url, error);
    return yu_freezelens_originalSensitiveError(self, selector, url, options, error);
}

static const char *yu_freezelens_skipQualifiers(const char *type) {
    while (*type && strchr("rnNoORV", *type)) type++;
    return type;
}
static void yu_freezelens_install(Class klass, NSString *name, const char *expected, NSUInteger count, IMP replacement, IMP *original) {
    // Repeat after class/image loading without wrapping our own replacement again.
    if (*original) return;
    SEL selector = NSSelectorFromString(name);
    Method method = klass ? class_getInstanceMethod(klass, selector) : NULL;
    if (!method || method_getNumberOfArguments(method) != count) return;
    char type[32] = {0};
    method_getReturnType(method, type, sizeof(type));
    const char *result = yu_freezelens_skipQualifiers(type);
    if (!strchr(expected, *result)) return;
    for (NSUInteger index = 2; index < count; index++) {
        method_getArgumentType(method, (unsigned int)index, type, sizeof(type));
        const char *argument = yu_freezelens_skipQualifiers(type);
        BOOL errorArgument = index == count - 1 && [name hasSuffix:@"error:"];
        if (errorArgument ? (argument[0] != '^' || argument[1] != '@') : (argument[0] != '@')) return;
    }
    MSHookMessageEx(klass, selector, replacement, original);
}

static void yu_freezelens_installProductionHooks(void) {
    @autoreleasepool {
        // OneStepX 1.2-3 OSXOpenURL first uses this SpringBoard override, not UIApplication openURL:.
        Class springboard = NSClassFromString(@"SpringBoard");
        Method sbOpen = springboard ? class_getInstanceMethod(springboard, NSSelectorFromString(@"applicationOpenURL:")) : NULL;
        char sbReturn[32] = {0};
        if (sbOpen) method_getReturnType(sbOpen, sbReturn, sizeof(sbReturn));
        const char *sbType = yu_freezelens_skipQualifiers(sbReturn);
        if (sbType[0] == 'v')
            yu_freezelens_install(springboard, @"applicationOpenURL:", "v", 3, (IMP)yu_freezelens_sbOpenVoid, (IMP *)&yu_freezelens_originalSBOpenVoid);
        else if (sbType[0] == 'B' || sbType[0] == 'c')
            yu_freezelens_install(springboard, @"applicationOpenURL:", "Bc", 3, (IMP)yu_freezelens_sbOpenBool, (IMP *)&yu_freezelens_originalSBOpenBool);
        Class application = NSClassFromString(@"UIApplication");
        yu_freezelens_install(application, @"canOpenURL:", "Bc", 3, (IMP)yu_freezelens_canOpen, (IMP *)&yu_freezelens_originalCanOpen);
        yu_freezelens_install(application, @"openURL:", "Bc", 3, (IMP)yu_freezelens_uiOpen, (IMP *)&yu_freezelens_originalUIOpen);
        yu_freezelens_install(application, @"openURL:options:completionHandler:", "v", 5, (IMP)yu_freezelens_uiAsync, (IMP *)&yu_freezelens_originalUIAsync);
        Class workspace = NSClassFromString(@"LSApplicationWorkspace");
        yu_freezelens_install(workspace, @"openURL:configuration:completionHandler:", "v", 5, (IMP)yu_freezelens_lsAsync, (IMP *)&yu_freezelens_originalLSAsync);
        yu_freezelens_install(workspace, @"openURL:", "Bc", 3, (IMP)yu_freezelens_lsOpen, (IMP *)&yu_freezelens_originalLSOpen);
        yu_freezelens_install(workspace, @"openURL:withOptions:", "Bc", 4, (IMP)yu_freezelens_lsOptions, (IMP *)&yu_freezelens_originalLSOptions);
        yu_freezelens_install(workspace, @"openURL:withOptions:error:", "Bc", 5, (IMP)yu_freezelens_lsError, (IMP *)&yu_freezelens_originalLSError);
        yu_freezelens_install(workspace, @"openSensitiveURL:withOptions:", "Bc", 4, (IMP)yu_freezelens_sensitive, (IMP *)&yu_freezelens_originalSensitive);
        yu_freezelens_install(workspace, @"openSensitiveURL:withOptions:error:", "Bc", 5, (IMP)yu_freezelens_sensitiveError, (IMP *)&yu_freezelens_originalSensitiveError);
        uint32_t status = (springboard ? YU_FREEZELENS_DIAG_SB_CLASS : 0) |
            (application ? YU_FREEZELENS_DIAG_UI_CLASS : 0) | (workspace ? YU_FREEZELENS_DIAG_LS_CLASS : 0);
        if (yu_freezelens_originalSBOpenVoid || yu_freezelens_originalSBOpenBool) status |= 1u << 0;
        if (yu_freezelens_originalCanOpen) status |= 1u << 1;
        if (yu_freezelens_originalUIOpen) status |= 1u << 2;
        if (yu_freezelens_originalUIAsync) status |= 1u << 3;
        if (yu_freezelens_originalLSAsync) status |= 1u << 4;
        if (yu_freezelens_originalLSOpen) status |= 1u << 5;
        if (yu_freezelens_originalLSOptions) status |= 1u << 6;
        if (yu_freezelens_originalLSError) status |= 1u << 7;
        if (yu_freezelens_originalSensitive) status |= 1u << 8;
        if (yu_freezelens_originalSensitiveError) status |= 1u << 9;
        yu_freezelens_diagnosticSet(status);
    }
}

// Lifecycle: late framework/class loading must not permanently skip installation.
static bool yu_freezelens_scanPending;
static void yu_freezelens_scheduleHookScan(void) {
    if (__atomic_exchange_n(&yu_freezelens_scanPending, true, __ATOMIC_RELAXED)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        __atomic_store_n(&yu_freezelens_scanPending, false, __ATOMIC_RELAXED);
        yu_freezelens_installProductionHooks();
    });
}
static void yu_freezelens_imageAdded(__unused const struct mach_header *header, __unused intptr_t slide) {
    // dyld callbacks can hold loader locks: no Objective-C work or hooking here.
    yu_freezelens_scheduleHookScan();
}
%ctor {
    @autoreleasepool {
        NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
        if ([bundle isEqualToString:@"com.apple.springboard"])
            yu_freezelens_diagnosticStart(YU_FREEZELENS_SB_REPLY);
        else if ([bundle isEqualToString:@"com.apple.shortcuts"])
            yu_freezelens_diagnosticStart(YU_FREEZELENS_SHORTCUT_REPLY);
        yu_freezelens_installProductionHooks();
        _dyld_register_func_for_add_image(yu_freezelens_imageAdded);
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *notification) {
                yu_freezelens_scheduleHookScan();
            }];
    }
}
