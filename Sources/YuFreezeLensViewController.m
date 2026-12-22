#import "YuFreezeLensViewController.h"
#import "YuFreezeLensGlassView.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <dlfcn.h>

static CGFloat yu_freezelens_Clamp(CGFloat value, CGFloat low, CGFloat high) {
    return MIN(MAX(value, low), high);
}

static CGFloat yu_freezelens_Number(CGFloat value, CGFloat fallback) {
    return isfinite(value) ? value : fallback;
}

static BOOL yu_freezelens_ValidBounds(CGRect bounds) {
    return isfinite(bounds.origin.x) && isfinite(bounds.origin.y) &&
        isfinite(bounds.size.width * 6.0) && isfinite(bounds.size.height * 6.0) &&
        bounds.size.width > 0.0 && bounds.size.height > 0.0 &&
        isfinite(CGRectGetMaxX(bounds)) && isfinite(CGRectGetMaxY(bounds));
}

static UIImage *yu_freezelens_copyComposedImage(void) {
    // One explicit capture on copy: the composed display already contains the magnifier window.
    UIImage *(*capture)(void) = (UIImage *(*)(void))dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
    if (!capture) return nil;
    UIImage *image = nil;
    @try { image = capture(); }
    @catch (__unused NSException *exception) { return nil; }
    if (![image isKindOfClass:[UIImage class]] || !image.CGImage ||
        image.size.width <= 0.0 || image.size.height <= 0.0) return nil;
    return image;
}

@interface YuFreezeLensViewController () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIImage *frozenImage;
@property (nonatomic, copy) dispatch_block_t closeHandler;
@property (nonatomic, strong) UIImageView *backgroundImageView;
@property (nonatomic, strong) UIView *lens;
@property (nonatomic, strong) UIView *lensContent;
@property (nonatomic, strong) UIImageView *lensImageView;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIButton *yu_freezelens_copyButton;
@property (nonatomic, strong) YuFreezeLensGlassView *yu_freezelens_glassView;
@property (nonatomic, strong) CAGradientLayer *yu_freezelens_glassBevel;
@property (nonatomic, strong) CAShapeLayer *yu_freezelens_glassBevelMask;
@property (nonatomic, strong) CAGradientLayer *yu_freezelens_glassRim;
@property (nonatomic, strong) CAShapeLayer *yu_freezelens_glassRimMask;
@property (nonatomic, strong) CAShapeLayer *yu_freezelens_glassOutline;
@property (nonatomic) CGFloat zoom;
@property (nonatomic) CGFloat requestedDiameter;
@property (nonatomic) CGFloat effectiveDiameter;
@property (nonatomic) CGPoint normalizedFocus;
@property (nonatomic) CGPoint sampleCenter;
@property (nonatomic) CGRect lastBounds;
@property (nonatomic) BOOL hasLayout;
@property (nonatomic) BOOL closed;
@property (nonatomic) BOOL copying;
@end

@implementation YuFreezeLensViewController

- (instancetype)initWithImage:(UIImage *)image
                         zoom:(CGFloat)zoom
                     diameter:(CGFloat)diameter
                        focus:(CGPoint)normalizedFocus
                      onClose:(dispatch_block_t)onClose {
    // UIKit and the caller's capture/window lifecycle must run on the main thread.
    if (![NSThread isMainThread]) return nil;
    UIImage *still = image.images.firstObject ?: image;
    CGSize size = still.size;
    if (!still || !isfinite(size.width) || !isfinite(size.height) ||
        size.width <= 0.0 || size.height <= 0.0) return nil;
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _frozenImage = [still copy]; // Both image views share this immutable snapshot.
        _closeHandler = [onClose copy];
        _zoom = yu_freezelens_Clamp(yu_freezelens_Number(zoom, 2.0), 1.0, 6.0);
        CGFloat requested = yu_freezelens_Number(diameter, 190.0);
        _requestedDiameter = requested > 0.0 ? yu_freezelens_Clamp(requested, 140.0, 420.0) : 190.0;
        _normalizedFocus = CGPointMake(yu_freezelens_Clamp(yu_freezelens_Number(normalizedFocus.x, 0.5), 0.0, 1.0),
                                       yu_freezelens_Clamp(yu_freezelens_Number(normalizedFocus.y, 0.5), 0.0, 1.0));
        self.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.view.opaque = YES;
    self.view.userInteractionEnabled = YES; // Outside-lens touches stop here, never pass through.
    self.view.accessibilityViewIsModal = YES;

    self.backgroundImageView = [[UIImageView alloc] initWithImage:self.frozenImage];
    self.backgroundImageView.contentMode = UIViewContentModeScaleToFill;
    self.backgroundImageView.userInteractionEnabled = NO;
    self.backgroundImageView.isAccessibilityElement = NO;
    [self.view addSubview:self.backgroundImageView];

    self.lens = [[UIView alloc] initWithFrame:CGRectZero];
    self.lens.backgroundColor = UIColor.clearColor;
    self.lens.layer.shadowColor = UIColor.blackColor.CGColor;
    self.lens.layer.shadowOpacity = 0.20f;
    self.lens.layer.shadowRadius = 15.0;
    self.lens.layer.shadowOffset = CGSizeMake(0.0, 7.0);
    self.lens.isAccessibilityElement = YES;
    self.lens.accessibilityLabel = @"冻结画面放大镜";
    self.lens.accessibilityHint = @"使用自定操作调整倍率，使用关闭按钮退出";
    self.lens.accessibilityCustomActions = @[
        [[UIAccessibilityCustomAction alloc] initWithName:@"放大" target:self selector:@selector(yu_freezelens_accessibilityZoomIn:)],
        [[UIAccessibilityCustomAction alloc] initWithName:@"缩小" target:self selector:@selector(yu_freezelens_accessibilityZoomOut:)]
    ];
    [self.view addSubview:self.lens];

    self.lensContent = [[UIView alloc] initWithFrame:CGRectZero];
    self.lensContent.clipsToBounds = YES;
    self.lensContent.userInteractionEnabled = NO;
    [self.lens addSubview:self.lensContent];
    self.lensImageView = [[UIImageView alloc] initWithImage:self.frozenImage];
    self.lensImageView.contentMode = UIViewContentModeScaleToFill;
    self.lensImageView.userInteractionEnabled = NO;
    self.lensImageView.isAccessibilityElement = NO;
    [self.lensContent addSubview:self.lensImageView];

    // Metal only samples the already frozen image. The original image view stays underneath
    // as a functional fallback if Metal/texture creation is unavailable.
    self.yu_freezelens_glassView = [[YuFreezeLensGlassView alloc] initWithImage:self.frozenImage];
    self.yu_freezelens_glassView.userInteractionEnabled = NO;
    self.yu_freezelens_glassView.isAccessibilityElement = NO;
    if (self.yu_freezelens_glassView) [self.lensContent addSubview:self.yu_freezelens_glassView];

    self.yu_freezelens_glassOutline = [CAShapeLayer layer];
    self.yu_freezelens_glassOutline.fillColor = UIColor.clearColor.CGColor;
    self.yu_freezelens_glassOutline.strokeColor = [UIColor colorWithWhite:0.02 alpha:0.22].CGColor;
    self.yu_freezelens_glassOutline.lineWidth = 0.65;
    [self.lens.layer addSublayer:self.yu_freezelens_glassOutline];

    // A restrained narrow bevel; colored highlights come from image dispersion, not paint.
    self.yu_freezelens_glassBevel = [CAGradientLayer layer];
    self.yu_freezelens_glassBevel.type = kCAGradientLayerConic;
    self.yu_freezelens_glassBevel.startPoint = CGPointMake(0.5, 0.5);
    self.yu_freezelens_glassBevel.endPoint = CGPointMake(0.5, 0.0);
    self.yu_freezelens_glassBevel.colors = @[
        (id)[UIColor colorWithWhite:1 alpha:0.06].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.008].CGColor,
        (id)[UIColor colorWithWhite:0.05 alpha:0.06].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.045].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.008].CGColor,
        (id)[UIColor colorWithWhite:0.03 alpha:0.05].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.075].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.06].CGColor
    ];
    self.yu_freezelens_glassBevelMask = [CAShapeLayer layer];
    self.yu_freezelens_glassBevelMask.fillColor = UIColor.clearColor.CGColor;
    self.yu_freezelens_glassBevelMask.strokeColor = UIColor.whiteColor.CGColor;
    self.yu_freezelens_glassBevel.mask = self.yu_freezelens_glassBevelMask;
    [self.lens.layer addSublayer:self.yu_freezelens_glassBevel];

    self.yu_freezelens_glassRim = [CAGradientLayer layer];
    self.yu_freezelens_glassRim.type = kCAGradientLayerConic;
    self.yu_freezelens_glassRim.startPoint = CGPointMake(0.5, 0.5);
    self.yu_freezelens_glassRim.endPoint = CGPointMake(0.5, 0.0);
    self.yu_freezelens_glassRim.colors = @[
        (id)[UIColor colorWithWhite:1 alpha:0.24].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.045].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.20].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.18].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.04].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.16].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.28].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.24].CGColor
    ];
    self.yu_freezelens_glassRimMask = [CAShapeLayer layer];
    self.yu_freezelens_glassRimMask.fillColor = UIColor.clearColor.CGColor;
    self.yu_freezelens_glassRimMask.strokeColor = UIColor.whiteColor.CGColor;
    self.yu_freezelens_glassRimMask.lineWidth = 1.1;
    self.yu_freezelens_glassRim.mask = self.yu_freezelens_glassRimMask;
    [self.lens.layer addSublayer:self.yu_freezelens_glassRim];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(yu_freezelens_panLens:)];
    pan.maximumNumberOfTouches = 2;
    pan.delegate = self;
    [self.lens addGestureRecognizer:pan];
    UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(yu_freezelens_pinchLens:)];
    pinch.delegate = self;
    [self.lens addGestureRecognizer:pinch];
    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(yu_freezelens_doubleTapLens:)];
    doubleTap.numberOfTapsRequired = 2;
    doubleTap.delegate = self;
    [self.lens addGestureRecognizer:doubleTap];

    self.closeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.closeButton.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.45];
    self.closeButton.layer.shadowColor = UIColor.blackColor.CGColor;
    self.closeButton.layer.shadowOpacity = 0.16f;
    self.closeButton.layer.shadowRadius = 7.0;
    self.closeButton.layer.shadowOffset = CGSizeMake(0, 3);
    self.closeButton.tintColor = UIColor.whiteColor;
    self.closeButton.layer.cornerRadius = 22.0;
    self.closeButton.layer.borderWidth = 0.5;
    self.closeButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.4].CGColor;
    UIImageSymbolConfiguration *symbol = [UIImageSymbolConfiguration configurationWithPointSize:17.0 weight:UIImageSymbolWeightSemibold];
    [self.closeButton setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:symbol] forState:UIControlStateNormal];
    self.closeButton.accessibilityLabel = @"关闭放大镜";
    self.closeButton.accessibilityHint = @"退出冻结画面，返回原界面";
    [self.closeButton addTarget:self action:@selector(yu_freezelens_closeExplicitly) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.closeButton];

    // Bottom "仅复制" action: copies the composed screen including the lens to the pasteboard,
    // never to Photos or files. The button only reacts to an explicit tap.
    self.yu_freezelens_copyButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *copyConfiguration = [UIButtonConfiguration filledButtonConfiguration];
    copyConfiguration.title = @"仅复制";
    copyConfiguration.image = [UIImage systemImageNamed:@"doc.on.doc"];
    copyConfiguration.imagePadding = 6.0;
    copyConfiguration.baseForegroundColor = UIColor.whiteColor;
    copyConfiguration.baseBackgroundColor = [UIColor colorWithWhite:0.08 alpha:0.55];
    copyConfiguration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    copyConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(10.0, 18.0, 10.0, 18.0);
    self.yu_freezelens_copyButton.configuration = copyConfiguration;
    self.yu_freezelens_copyButton.layer.shadowColor = UIColor.blackColor.CGColor;
    self.yu_freezelens_copyButton.layer.shadowOpacity = 0.16f;
    self.yu_freezelens_copyButton.layer.shadowRadius = 7.0;
    self.yu_freezelens_copyButton.layer.shadowOffset = CGSizeMake(0, 3);
    self.yu_freezelens_copyButton.accessibilityLabel = @"仅复制截图";
    self.yu_freezelens_copyButton.accessibilityHint = @"把当前画面连同放大镜一起复制到剪贴板并关闭，不保存到相册或文件";
    [self.yu_freezelens_copyButton addTarget:self action:@selector(yu_freezelens_copyOnly) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.yu_freezelens_copyButton];
    self.view.accessibilityElements = @[self.closeButton, self.yu_freezelens_copyButton, self.lens];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    if (!yu_freezelens_ValidBounds(bounds)) return;
    self.backgroundImageView.frame = bounds;
    CGFloat available = MAX(1.0, MIN(bounds.size.width, bounds.size.height) - 16.0);
    self.effectiveDiameter = MIN(self.requestedDiameter, available);
    if (!self.hasLayout || !CGRectEqualToRect(bounds, self.lastBounds)) {
        self.sampleCenter = CGPointMake(CGRectGetMinX(bounds) + self.normalizedFocus.x * bounds.size.width,
                                        CGRectGetMinY(bounds) + self.normalizedFocus.y * bounds.size.height);
    }
    self.lastBounds = bounds;
    self.hasLayout = YES;
    [self yu_freezelens_clampAndRememberCenter];
    CGFloat d = self.effectiveDiameter;
    CGRect circle = CGRectMake(0.0, 0.0, d, d);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.lens.bounds = circle;
    self.lensContent.frame = circle;
    self.lensContent.layer.cornerRadius = d * 0.5;
    self.lens.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:circle].CGPath;
    self.yu_freezelens_glassView.frame = circle;
    CGFloat bevel = MIN(7.0, MAX(3.5, d * 0.024));
    self.yu_freezelens_glassOutline.frame = circle;
    self.yu_freezelens_glassOutline.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(circle, 0.6, 0.6)].CGPath;
    self.yu_freezelens_glassBevel.frame = circle;
    self.yu_freezelens_glassBevelMask.frame = circle;
    self.yu_freezelens_glassBevelMask.lineWidth = bevel;
    self.yu_freezelens_glassBevelMask.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(circle, bevel * 0.5 + 1.5, bevel * 0.5 + 1.5)].CGPath;
    self.yu_freezelens_glassRim.frame = circle;
    self.yu_freezelens_glassRimMask.frame = circle;
    self.yu_freezelens_glassRimMask.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(circle, 1.4, 1.4)].CGPath;
    [CATransaction commit];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    self.closeButton.frame = CGRectMake(CGRectGetMaxX(bounds) - safe.right - 54.0,
                                        CGRectGetMinY(bounds) + safe.top + 10.0, 44.0, 44.0);
    CGSize copyFit = [self.yu_freezelens_copyButton sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CGFloat copyWidth = MAX(104.0, ceil(copyFit.width));
    CGFloat copyHeight = MAX(44.0, ceil(copyFit.height));
    self.yu_freezelens_copyButton.frame = CGRectMake(round(CGRectGetMidX(bounds) - copyWidth * 0.5),
                                       CGRectGetMaxY(bounds) - safe.bottom - copyHeight - 8.0,
                                       copyWidth, copyHeight);
    [self yu_freezelens_updateLensImage];
}

- (void)yu_freezelens_clampAndRememberCenter {
    CGRect b = self.view.bounds;
    if (!yu_freezelens_ValidBounds(b)) return;
    // Clamp the actual center, NOT a separate sampling point. At a screen edge
    // half the lens may be offscreen; >= 70 pt remain on each axis on normal screens.
    // Keeping the center inside the capture is stricter than the 30 pt visibility floor.
    self.sampleCenter = CGPointMake(yu_freezelens_Clamp(yu_freezelens_Number(self.sampleCenter.x, CGRectGetMidX(b)), CGRectGetMinX(b), CGRectGetMaxX(b)),
                                    yu_freezelens_Clamp(yu_freezelens_Number(self.sampleCenter.y, CGRectGetMidY(b)), CGRectGetMinY(b), CGRectGetMaxY(b)));
    self.normalizedFocus = CGPointMake((self.sampleCenter.x - CGRectGetMinX(b)) / b.size.width,
                                       (self.sampleCenter.y - CGRectGetMinY(b)) / b.size.height);
}

- (void)yu_freezelens_updateLensImage {
    CGRect b = self.view.bounds;
    if (!self.hasLayout || !yu_freezelens_ValidBounds(b)) return;
    CGFloat half = self.effectiveDiameter * 0.5;
    CGFloat z = self.zoom;
    // The frozen background maps to bounds (ScaleToFill), so subtract bounds.origin.
    // No capture or CPU bitmap allocation occurs during gestures; Metal redraws the immutable texture on demand.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.lens.center = self.sampleCenter;
    self.lensImageView.frame = CGRectMake(half - (self.lens.center.x - CGRectGetMinX(b)) * z,
                                          half - (self.lens.center.y - CGRectGetMinY(b)) * z,
                                          b.size.width * z, b.size.height * z);
    // Shift reflection direction slightly as the glass moves, while the image center remains exact.
    CGFloat angle = (self.normalizedFocus.x - 0.5) * 0.20 + (self.normalizedFocus.y - 0.5) * 0.10;
    CATransform3D reflection = CATransform3DMakeRotation(angle, 0, 0, 1);
    self.yu_freezelens_glassBevel.transform = reflection;
    self.yu_freezelens_glassRim.transform = reflection;
    [self.yu_freezelens_glassView yu_freezelens_updateForBounds:b center:self.sampleCenter zoom:z diameter:self.effectiveDiameter];
    self.lens.accessibilityValue = [NSString stringWithFormat:@"%.1f 倍", (double)z];
    [CATransaction commit];
}

- (void)yu_freezelens_panLens:(UIPanGestureRecognizer *)recognizer {
    if (self.closed || !self.hasLayout) return;
    if (recognizer.state == UIGestureRecognizerStateBegan || recognizer.state == UIGestureRecognizerStateChanged) {
        CGPoint delta = [recognizer translationInView:self.view];
        [recognizer setTranslation:CGPointZero inView:self.view];
        if (!isfinite(delta.x) || !isfinite(delta.y)) return;
        self.sampleCenter = CGPointMake(self.sampleCenter.x + delta.x, self.sampleCenter.y + delta.y);
        [self yu_freezelens_clampAndRememberCenter];
        [self yu_freezelens_updateLensImage];
    }
}

- (void)yu_freezelens_pinchLens:(UIPinchGestureRecognizer *)recognizer {
    if (self.closed || !self.hasLayout) return;
    if (recognizer.state == UIGestureRecognizerStateBegan || recognizer.state == UIGestureRecognizerStateChanged) {
        CGFloat scale = recognizer.scale;
        recognizer.scale = 1.0; // Incremental deltas: no stale begin-center/zoom during simultaneous pan.
        if (!isfinite(scale) || scale <= 0.0) return;
        [self yu_freezelens_setLensZoom:self.zoom * scale];
    }
}

- (void)yu_freezelens_setLensZoom:(CGFloat)zoom {
    if (self.closed) return;
    self.zoom = yu_freezelens_Clamp(yu_freezelens_Number(zoom, self.zoom), 1.0, 6.0);
    [self yu_freezelens_updateLensImage];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return ([gestureRecognizer isKindOfClass:UIPanGestureRecognizer.class] && [other isKindOfClass:UIPinchGestureRecognizer.class]) ||
           ([gestureRecognizer isKindOfClass:UIPinchGestureRecognizer.class] && [other isKindOfClass:UIPanGestureRecognizer.class]);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (self.closed) return NO;
    CGPoint p = [touch locationInView:self.lens];
    CGFloat radius = self.effectiveDiameter * 0.5;
    return hypot(p.x - radius, p.y - radius) <= radius;
}

- (BOOL)yu_freezelens_accessibilityZoomIn:(UIAccessibilityCustomAction *)action {
    if (self.closed) return NO;
    [self yu_freezelens_setLensZoom:self.zoom + 0.5];
    return YES;
}

- (BOOL)yu_freezelens_accessibilityZoomOut:(UIAccessibilityCustomAction *)action {
    if (self.closed) return NO;
    [self yu_freezelens_setLensZoom:self.zoom - 0.5];
    return YES;
}

- (void)yu_freezelens_doubleTapLens:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateRecognized) [self yu_freezelens_closeExplicitly];
}

- (BOOL)accessibilityPerformEscape {
    [self yu_freezelens_closeExplicitly];
    return YES;
}

// 仅复制：把当前合成画面（定格底图 + 放大镜）放入剪贴板后关闭，不写入相册、文件或网络。
- (void)yu_freezelens_copyOnly {
    if (self.closed || self.copying || ![NSThread isMainThread]) return;
    self.copying = YES;
    // 复制画面只保留底图与放大镜本身，不带关闭和「仅复制」按钮。
    self.closeButton.hidden = YES;
    self.yu_freezelens_copyButton.enabled = NO;
    self.yu_freezelens_copyButton.hidden = YES;
    self.lens.userInteractionEnabled = NO;
    [CATransaction flush];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        YuFreezeLensViewController *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.closed) return;
        UIImage *composed = yu_freezelens_copyComposedImage();
        UIPasteboard.generalPasteboard.image = composed ?: strongSelf.frozenImage;
        UINotificationFeedbackGenerator *feedback = [[UINotificationFeedbackGenerator alloc] init];
        [feedback prepare];
        [feedback notificationOccurred:UINotificationFeedbackTypeSuccess];
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, @"已复制截图");
        [strongSelf yu_freezelens_closeExplicitly];
    });
}

- (void)yu_freezelens_closeExplicitly {
    if (self.closed || ![NSThread isMainThread]) return;
    self.closed = YES;
    [self.yu_freezelens_glassView yu_freezelens_releaseResources];
    dispatch_block_t handler = self.closeHandler;
    self.closeHandler = nil; // Break the callback chain before caller teardown/reentrancy.
    self.lens.userInteractionEnabled = NO;
    self.closeButton.enabled = NO;
    self.yu_freezelens_copyButton.enabled = NO;
    if (handler) handler();
    // Lifecycle/rotation teardown is Main's responsibility, not an implicit close callback.
}

- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }

@end
