#import <UIKit/UIKit.h>
#import "YuFreezeLensDiagnostics.h"
#include <stdlib.h>

// Only URL registration and nonce-bound liveness diagnostics; never issue a freeze.
@interface YuFreezeLensRegistrationDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UILabel *yu_freezelens_message;
@property (nonatomic) uint32_t yu_freezelens_nonce;
@property (nonatomic) int yu_freezelens_probeToken;
@property (nonatomic) int yu_freezelens_coreToken;
@property (nonatomic) int yu_freezelens_sbToken;
@property (nonatomic) int yu_freezelens_shortcutToken;
- (void)yu_freezelens_updateDiagnostics;
@end
@implementation YuFreezeLensRegistrationDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application; (void)options;
    _yu_freezelens_probeToken = _yu_freezelens_coreToken = _yu_freezelens_sbToken = _yu_freezelens_shortcutToken = -1;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *controller = [[UIViewController alloc] init];
    controller.view.backgroundColor = UIColor.systemBackgroundColor;
    UILabel *message = [[UILabel alloc] init];
    self.yu_freezelens_message = message;
    message.translatesAutoresizingMaskIntoConstraints = NO;
    message.numberOfLines = 0;
    message.textAlignment = NSTextAlignmentCenter;
    message.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    message.text = @"放大镜 5.3.5 · 正在检测实际模块回应…\n\n此页面不会触发截图。";
    [controller.view addSubview:message];
    [NSLayoutConstraint activateConstraints:@[
        [message.centerYAnchor constraintEqualToAnchor:controller.view.centerYAnchor],
        [message.leadingAnchor constraintEqualToAnchor:controller.view.safeAreaLayoutGuide.leadingAnchor constant:24],
        [message.trailingAnchor constraintEqualToAnchor:controller.view.safeAreaLayoutGuide.trailingAnchor constant:-24]
    ]];
    self.window.rootViewController = controller;
    [self.window makeKeyAndVisible];
    [self yu_freezelens_beginProbe];
    return YES;
}
- (void)yu_freezelens_beginProbe {
    for (NSNumber *value in @[@(_yu_freezelens_probeToken), @(_yu_freezelens_coreToken), @(_yu_freezelens_sbToken), @(_yu_freezelens_shortcutToken)])
        if (value.intValue >= 0) notify_cancel(value.intValue);
    _yu_freezelens_probeToken = _yu_freezelens_coreToken = _yu_freezelens_sbToken = _yu_freezelens_shortcutToken = -1;
    self.yu_freezelens_nonce = arc4random_uniform(UINT32_MAX - 1) + 1;
    (void)notify_register_check(YU_FREEZELENS_CORE_REPLY, &_yu_freezelens_coreToken);
    (void)notify_register_check(YU_FREEZELENS_SB_REPLY, &_yu_freezelens_sbToken);
    (void)notify_register_check(YU_FREEZELENS_SHORTCUT_REPLY, &_yu_freezelens_shortcutToken);
    if (notify_register_check(YU_FREEZELENS_PROBE, &_yu_freezelens_probeToken) != NOTIFY_STATUS_OK ||
        notify_set_state(_yu_freezelens_probeToken, self.yu_freezelens_nonce) != NOTIFY_STATUS_OK ||
        notify_post(YU_FREEZELENS_PROBE) != NOTIFY_STATUS_OK) {
        self.yu_freezelens_message.text = @"放大镜 5.3.5\n\n系统已识别链接，但诊断通知发送失败。\n不能据此判断注入开关。\n\n请把本页截图发来；这里不会截图自身。";
        return;
    }
    uint32_t nonce = self.yu_freezelens_nonce;
    __weak typeof(self) weakSelf = self;
    for (NSNumber *delay in @[@0.5, @1.5]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakSelf.yu_freezelens_nonce == nonce) [weakSelf yu_freezelens_updateDiagnostics];
        });
    }
}
- (uint32_t)yu_freezelens_statusForToken:(int)token {
    uint64_t reply = 0;
    return token >= 0 && notify_get_state(token, &reply) == NOTIFY_STATUS_OK &&
        yu_freezelens_probeMatches(reply, self.yu_freezelens_nonce) ? (uint32_t)reply : 0;
}
- (NSString *)yu_freezelens_bridgeText:(uint32_t)status name:(NSString *)name {
    if (!status) return [name stringByAppendingString:@"：未收到回应"];
    unsigned count = __builtin_popcount(status & 0x3ffu);
    return [NSString stringWithFormat:@"%@：已回应，入口 %u/10\n类 SB/UIKit/LS：%d/%d/%d", name, count,
        !!(status & YU_FREEZELENS_DIAG_SB_CLASS), !!(status & YU_FREEZELENS_DIAG_UI_CLASS), !!(status & YU_FREEZELENS_DIAG_LS_CLASS)];
}
- (void)yu_freezelens_updateDiagnostics {
    uint32_t core = [self yu_freezelens_statusForToken:self.yu_freezelens_coreToken];
    uint32_t sb = [self yu_freezelens_statusForToken:self.yu_freezelens_sbToken];
    uint32_t shortcut = [self yu_freezelens_statusForToken:self.yu_freezelens_shortcutToken];
    NSString *coreText = !core ? @"SpringBoard 核心：未收到回应" :
        ((core & YU_FREEZELENS_DIAG_STARTED) ? @"SpringBoard 核心：已回应，启动调用已返回" : @"SpringBoard 核心：已回应，启动调用未确认");
    self.yu_freezelens_message.text = [NSString stringWithFormat:@"放大镜 5.3.5 · 实际回应检测\n\n%@\n\n%@\n\n%@\n\n未回应不等于开关未开启，也可能是通知域隔离或进程未运行。入口数量只证明安装，不证明本次调用经过。\n\n链接仍打开本页：请把截图发来。这里不会触发截图，也不会自动截取自身。", coreText,
        [self yu_freezelens_bridgeText:sb name:@"SpringBoard URL"],
        [self yu_freezelens_bridgeText:shortcut name:@"快捷指令 URL"]];
}
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey,id> *)options {
    (void)application; (void)options;
    BOOL ours = [url.scheme.lowercaseString isEqualToString:@"yufreezelens"];
    if (ours) [self yu_freezelens_beginProbe];
    return ours;
}
- (void)dealloc {
    for (NSNumber *value in @[@(_yu_freezelens_probeToken), @(_yu_freezelens_coreToken), @(_yu_freezelens_sbToken), @(_yu_freezelens_shortcutToken)])
        if (value.intValue >= 0) notify_cancel(value.intValue);
}
@end
int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(YuFreezeLensRegistrationDelegate.class)); }
}
