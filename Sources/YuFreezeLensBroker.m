#import "YuFreezeLensBroker.h"
#import "YuFreezeLensCommand.h"
#import "YuFreezeLensViewController.h"
#import <notify.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <string.h>

// No new key window, no write to Photos/files. The snapshot belongs only to this short-lived window.
@interface YuFreezeLensWindow : UIWindow
@property (nonatomic) CGSize yu_freezelens_captureSize;
@property (nonatomic, copy) dispatch_block_t yu_freezelens_sizeChanged;
@end
@implementation YuFreezeLensWindow
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize expected = self.yu_freezelens_captureSize;
    if (expected.width > 0 && (fabs(expected.width - self.bounds.size.width) > 1 || fabs(expected.height - self.bounds.size.height) > 1)) {
        dispatch_block_t callback = self.yu_freezelens_sizeChanged;
        self.yu_freezelens_sizeChanged = nil;
        if (callback) dispatch_async(dispatch_get_main_queue(), callback);
    }
}
@end

static const char *yu_freezelens_returnType(Method method, char *buffer, size_t size) {
    method_getReturnType(method, buffer, size);
    const char *type = buffer;
    while (*type && strchr("rnNoORV", *type)) ++type;
    return type;
}

static BOOL yu_freezelens_unlocked(void) {
    // Private API is optional: fail closed rather than display a screenshot above the lock screen.
    Class klass = NSClassFromString(@"SBLockScreenManager");
    SEL shared = NSSelectorFromString(@"sharedInstance"), locked = NSSelectorFromString(@"isUILocked");
    Method factory = klass ? class_getClassMethod(klass, shared) : NULL;
    Method query = klass ? class_getInstanceMethod(klass, locked) : NULL;
    char factoryType[32] = {0}, queryType[32] = {0};
    if (!factory || !query || method_getNumberOfArguments(factory) != 2 || method_getNumberOfArguments(query) != 2 ||
        *yu_freezelens_returnType(factory, factoryType, sizeof(factoryType)) != '@') return NO;
    char result = *yu_freezelens_returnType(query, queryType, sizeof(queryType));
    if (result != 'B' && result != 'c') return NO;
    @try {
        id manager = ((id (*)(id, SEL))objc_msgSend)((id)klass, shared);
        if (!manager || ![manager isKindOfClass:klass]) return NO;
        return !((BOOL (*)(id, SEL))objc_msgSend)(manager, locked);
    } @catch (__unused NSException *exception) { return NO; }
}

@interface YuFreezeLensBroker ()
@property (nonatomic, strong) YuFreezeLensWindow *yu_freezelens_window;
@property (nonatomic) NSUInteger yu_freezelens_generation;
@property (nonatomic) int yu_freezelens_commandToken;
@property (nonatomic) int yu_freezelens_lockToken;
@property (nonatomic) int yu_freezelens_displayToken;
@property (nonatomic) BOOL yu_freezelens_asleep;
- (void)yu_freezelens_dismiss;
- (void)yu_freezelens_receive:(int)token;
@end

@implementation YuFreezeLensBroker
+ (void)yu_freezelens_start {
    static YuFreezeLensBroker *broker;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ broker = [[self alloc] init]; });
    if (!broker) NSLog(@"[YuFreezeLens] Broker initialization failed");
}
- (instancetype)init {
    self = [super init];
    if (self) {
        _yu_freezelens_commandToken = _yu_freezelens_lockToken = _yu_freezelens_displayToken = -1;
        __weak typeof(self) weakSelf = self;
        int token = -1;
        if (notify_register_dispatch(YU_FREEZELENS_NOTIFY, &token, dispatch_get_main_queue(), ^(int received) {
            [weakSelf yu_freezelens_receive:received];
        }) == NOTIFY_STATUS_OK) _yu_freezelens_commandToken = token;
        token = -1;
        if (notify_register_dispatch("com.apple.springboard.lockstate", &token, dispatch_get_main_queue(), ^(__unused int received) {
            // Cancel even a delayed request on any lock transition; never resurrect it on unlock.
            [weakSelf yu_freezelens_dismiss];
        }) == NOTIFY_STATUS_OK) _yu_freezelens_lockToken = token;
        token = -1;
        if (notify_register_dispatch("com.apple.iokit.hid.displayStatus", &token, dispatch_get_main_queue(), ^(int received) {
            uint64_t state = 0;
            if (notify_get_state(received, &state) == NOTIFY_STATUS_OK) {
                weakSelf.yu_freezelens_asleep = (state == 0);
                if (!state) [weakSelf yu_freezelens_dismiss];
            }
        }) == NOTIFY_STATUS_OK) {
            _yu_freezelens_displayToken = token;
            uint64_t state = 0;
            if (notify_get_state(token, &state) == NOTIFY_STATUS_OK) _yu_freezelens_asleep = (state == 0);
        }
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(yu_freezelens_interrupt:) name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
        [center addObserver:self selector:@selector(yu_freezelens_interrupt:) name:UIApplicationDidEnterBackgroundNotification object:nil];
        [center addObserver:self selector:@selector(yu_freezelens_orientation:) name:UIDeviceOrientationDidChangeNotification object:nil];
        [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];
    }
    return self;
}
- (void)yu_freezelens_interrupt:(NSNotification *)notification {
    if ([NSThread isMainThread]) [self yu_freezelens_dismiss];
    else dispatch_async(dispatch_get_main_queue(), ^{ [self yu_freezelens_dismiss]; });
}
- (void)yu_freezelens_orientation:(NSNotification *)notification {
    // Geometry change and rotation close the old snapshot, instead of stretching old private content.
    UIDeviceOrientation orientation = UIDevice.currentDevice.orientation;
    if (UIDeviceOrientationIsPortrait(orientation) || UIDeviceOrientationIsLandscape(orientation)) {
        [self yu_freezelens_interrupt:notification];
    }
}
- (void)yu_freezelens_dismiss {
    self.yu_freezelens_generation++;
    YuFreezeLensWindow *window = self.yu_freezelens_window;
    self.yu_freezelens_window = nil;
    window.yu_freezelens_sizeChanged = nil;
    window.hidden = YES;
    window.rootViewController = nil;
}
- (void)yu_freezelens_receive:(int)token {
    uint64_t word = 0;
    YuFreezeLensCommand command;
    if (notify_get_state(token, &word) != NOTIFY_STATUS_OK || !yu_freezelens_decode(word, &command)) return;
    if (command.action == 2) { [self yu_freezelens_dismiss]; return; }
    // Repeated freeze commands do not recapture our own lens or unexpectedly replace the stored screen.
    if (self.yu_freezelens_window || self.yu_freezelens_lockToken < 0 || self.yu_freezelens_asleep || !yu_freezelens_unlocked()) return;
    NSUInteger generation = ++self.yu_freezelens_generation;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(command.delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) self = weakSelf;
        if (!self || self.yu_freezelens_generation != generation || self.yu_freezelens_window ||
            self.yu_freezelens_asleep || !yu_freezelens_unlocked()) return;
        [self yu_freezelens_capture:command generation:generation];
    });
}
- (void)yu_freezelens_capture:(YuFreezeLensCommand)command generation:(NSUInteger)generation {
    // _UICreateScreenUIImage returns the composed display, not a screenshot of SpringBoard's own views.
    // A hierarchy-render fallback would misleadingly show the home screen, so failure does not create a window.
    UIImage *(*capture)(void) = (UIImage *(*)(void))dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
    if (!capture) { NSLog(@"[YuFreezeLens] Display capture API unavailable"); return; }
    UIImage *image = nil;
    @try { image = capture(); }
    @catch (__unused NSException *exception) { NSLog(@"[YuFreezeLens] Display capture rejected"); return; }
    CGRect screen = UIScreen.mainScreen.bounds;
    if (![image isKindOfClass:[UIImage class]] || !image.CGImage || image.size.width <= 0 || image.size.height <= 0 ||
        !isfinite(screen.size.width) || !isfinite(screen.size.height) || screen.size.width < 40 || screen.size.height < 40 ||
        self.yu_freezelens_generation != generation || self.yu_freezelens_asleep || !yu_freezelens_unlocked()) return;
    // Refuse mismatched orientations/shape rather than freeze a distorted screenshot.
    CGFloat imageRatio = image.size.width / image.size.height;
    CGFloat screenRatio = screen.size.width / screen.size.height;
    if (!isfinite(imageRatio) || fabs(imageRatio - screenRatio) > 0.04) {
        NSLog(@"[YuFreezeLens] Screenshot geometry mismatch; rotate back and retry"); return;
    }
    UIWindowScene *scene = nil;
    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
        if ([candidate isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *windowScene = (UIWindowScene *)candidate;
            if (windowScene.screen == UIScreen.mainScreen && candidate.activationState == UISceneActivationStateForegroundActive) { scene = windowScene; break; }
        }
    }
    YuFreezeLensWindow *window = scene ? [[YuFreezeLensWindow alloc] initWithWindowScene:scene] : [[YuFreezeLensWindow alloc] initWithFrame:screen];
    window.frame = screen;
    window.backgroundColor = UIColor.blackColor;
    // Stay above the host app, but below alert-level gesture/action panels.
    window.windowLevel = UIWindowLevelNormal + 1.0;
    window.userInteractionEnabled = YES;
    window.accessibilityViewIsModal = NO;
    __weak typeof(self) weakSelf = self;
    dispatch_block_t close = ^{
        typeof(self) self = weakSelf;
        if (self.yu_freezelens_generation == generation) [self yu_freezelens_dismiss];
    };
    YuFreezeLensViewController *controller = [[YuFreezeLensViewController alloc] initWithImage:image zoom:command.zoom diameter:command.diameter focus:command.focus onClose:close];
    if (!controller) return;
    window.rootViewController = controller;
    window.yu_freezelens_captureSize = screen.size;
    window.yu_freezelens_sizeChanged = close;
    self.yu_freezelens_window = window;
    window.hidden = NO;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    for (NSNumber *value in @[@(_yu_freezelens_commandToken), @(_yu_freezelens_lockToken), @(_yu_freezelens_displayToken)]) {
        if (value.intValue >= 0) notify_cancel(value.intValue);
    }
}
@end
