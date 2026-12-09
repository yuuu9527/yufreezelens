#import <UIKit/UIKit.h>

@interface YuFreezeLensViewController : UIViewController
- (instancetype)initWithImage:(UIImage *)image
                         zoom:(CGFloat)zoom
                     diameter:(CGFloat)diameter
                        focus:(CGPoint)normalizedFocus
                      onClose:(dispatch_block_t)onClose;
@end
