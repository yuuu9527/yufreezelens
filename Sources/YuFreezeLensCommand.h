#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

#define YU_FREEZELENS_NOTIFY "com.yu.freezelens.command-v1"
typedef struct {
    uint8_t action; // 1=freeze, 2=close
    CGFloat zoom;
    CGFloat diameter;
    CGPoint focus; // normalized position on screen
    CGFloat delay;
} YuFreezeLensCommand;

// Matching URLs are always consumed, including invalid commands; never launch another app.
BOOL yu_freezelens_isURL(NSURL *url);
BOOL yu_freezelens_parseURL(NSURL *url, YuFreezeLensCommand *command);
uint64_t yu_freezelens_encode(YuFreezeLensCommand command);
BOOL yu_freezelens_decode(uint64_t word, YuFreezeLensCommand *command);
BOOL yu_freezelens_sendURL(NSURL *url);
