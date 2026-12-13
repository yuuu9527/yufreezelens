#import <UIKit/UIKit.h>

// This application only supplies real LaunchServices URL registration. The caller/SpringBoard
// hook consumes valid requests before launch, keeping the user's target screen in place.
// If injection fails, show an honest diagnostic instead of freezing this application's UI.
@interface YuFreezeLensRegistrationDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation YuFreezeLensRegistrationDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application; (void)options;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *controller = [[UIViewController alloc] init];
    controller.view.backgroundColor = UIColor.systemBackgroundColor;
    UILabel *message = [[UILabel alloc] init];
    message.translatesAutoresizingMaskIntoConstraints = NO;
    message.numberOfLines = 0;
    message.textAlignment = NSTextAlignmentCenter;
    message.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    message.text = @"链接已被系统识别，但放大镜触发钩子没有接住。\n\n请确认已重启桌面，隐根工具允许 SpringBoard 与快捷指令注入，然后退出重开快捷指令。\n\n这里是入口诊断页面，不会截取自身画面。返回目标界面后再触发。";
    [controller.view addSubview:message];
    [NSLayoutConstraint activateConstraints:@[
        [message.centerYAnchor constraintEqualToAnchor:controller.view.centerYAnchor],
        [message.leadingAnchor constraintEqualToAnchor:controller.view.safeAreaLayoutGuide.leadingAnchor constant:24],
        [message.trailingAnchor constraintEqualToAnchor:controller.view.safeAreaLayoutGuide.trailingAnchor constant:-24]
    ]];
    self.window.rootViewController = controller;
    [self.window makeKeyAndVisible];
    return YES;
}
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey,id> *)options {
    (void)application; (void)options;
    return [url.scheme.lowercaseString isEqualToString:@"yufreezelens"];
}
@end
int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(YuFreezeLensRegistrationDelegate.class)); }
}
