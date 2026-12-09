#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// On-demand GPU rendering of one immutable screenshot; all UI methods are main-thread only.
/// The host keeps its UIImageView underneath as the non-Metal fallback.
@interface YuFreezeLensGlassView : UIView

/// Returns nil for invalid images, unavailable Metal, or shader/texture/pipeline failure.
/// Does not retain the UIImage after initialization; uploads its CGImage exactly once.
- (nullable instancetype)initWithImage:(UIImage *)image NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithFrame:(CGRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

/// screenBounds and screenCenter must share the host's screen coordinate space.
/// Changes this view's bounds to a diameter square, NOT its center or the host's frame.
/// Zoom is sanitized to 1...6, diameter to 1...420 pt. Invalid screen geometry hides Metal.
- (void)yu_freezelens_updateForBounds:(CGRect)screenBounds
                             center:(CGPoint)screenCenter
                               zoom:(CGFloat)zoom
                           diameter:(CGFloat)diameter;

/// Idempotent, terminal teardown. In-flight command buffers retain only GPU resources
/// until completion, never this view. Recreate the view to display another snapshot.
- (void)yu_freezelens_releaseResources;

/// Identical to the marked literal source in the implementation, useful for shader CI.
+ (NSString *)yu_freezelens_shaderSource;

@end

NS_ASSUME_NONNULL_END
