#import "YuFreezeLensCommand.h"
#import <notify.h>
#import <math.h>

BOOL yu_freezelens_isURL(NSURL *url) {
    return [url isKindOfClass:[NSURL class]] && [url.scheme.lowercaseString isEqualToString:@"yufreezelens"];
}

static BOOL yu_freezelens_number(NSString *text, double minimum, double maximum, double *result) {
    if (!text.length || text.length > 16) return NO;
    NSScanner *scanner = [NSScanner scannerWithString:text];
    scanner.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    scanner.charactersToBeSkipped = nil;
    double number = 0;
    if (![scanner scanDouble:&number] || !scanner.isAtEnd || !isfinite(number) || number < minimum || number > maximum) return NO;
    *result = number;
    return YES;
}

BOOL yu_freezelens_parseURL(NSURL *url, YuFreezeLensCommand *outCommand) {
    if (!outCommand || !yu_freezelens_isURL(url) || url.absoluteString.length > 512) return NO;
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if (!parts || parts.user || parts.password || parts.port || parts.fragment) return NO;
    NSString *host = parts.host.lowercaseString;
    if (parts.path.length && ![parts.path isEqualToString:@"/"]) return NO;
    uint8_t action = (!host.length || [host isEqualToString:@"freeze"]) ? 1 : ([host isEqualToString:@"close"] ? 2 : 0);
    if (!action) return NO;
    YuFreezeLensCommand command = {action, 2.5, 230, {0.5, 0.5}, 0};
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSURLQueryItem *item in parts.queryItems) {
        NSString *key = item.name;
        if ([seen containsObject:key] || !item.value || action == 2) return NO;
        [seen addObject:key];
        double value = 0;
        if ([key isEqualToString:@"zoom"]) {
            if (!yu_freezelens_number(item.value, 1, 6, &value)) return NO;
            command.zoom = value;
        } else if ([key isEqualToString:@"size"]) {
            if (!yu_freezelens_number(item.value, 140, 420, &value)) return NO;
            command.diameter = value;
        } else if ([key isEqualToString:@"x"] || [key isEqualToString:@"y"]) {
            if (!yu_freezelens_number(item.value, 0, 1, &value)) return NO;
            if ([key isEqualToString:@"x"]) command.focus.x = value; else command.focus.y = value;
        } else if ([key isEqualToString:@"delay"]) {
            if (!yu_freezelens_number(item.value, 0, 2, &value)) return NO;
            command.delay = value;
        } else return NO;
    }
    *outCommand = command;
    return YES;
}

uint64_t yu_freezelens_encode(YuFreezeLensCommand command) {
    if ((command.action != 1 && command.action != 2) || !isfinite(command.zoom) || !isfinite(command.diameter) ||
        !isfinite(command.focus.x) || !isfinite(command.focus.y) || !isfinite(command.delay) ||
        command.zoom < 1 || command.zoom > 6 || command.diameter < 140 || command.diameter > 420 ||
        command.focus.x < 0 || command.focus.x > 1 || command.focus.y < 0 || command.focus.y > 1 ||
        command.delay < 0 || command.delay > 2) return 0;
    return ((uint64_t)0xF17E << 48) | command.action |
        ((uint64_t)llround(command.zoom * 10) << 2) |
        ((uint64_t)llround(command.diameter) << 8) |
        ((uint64_t)llround(command.focus.x * 1000) << 17) |
        ((uint64_t)llround(command.focus.y * 1000) << 27) |
        ((uint64_t)llround(command.delay * 10) << 37);
}

BOOL yu_freezelens_decode(uint64_t word, YuFreezeLensCommand *command) {
    if (!command || (word >> 48) != 0xF17E || ((word >> 42) & 0x3F)) return NO;
    YuFreezeLensCommand value = {(uint8_t)(word & 3), (CGFloat)((word >> 2) & 63) / 10,
        (CGFloat)((word >> 8) & 511), {(CGFloat)((word >> 17) & 1023) / 1000,
        (CGFloat)((word >> 27) & 1023) / 1000}, (CGFloat)((word >> 37) & 31) / 10};
    if (!yu_freezelens_encode(value)) return NO;
    *command = value;
    return YES;
}

BOOL yu_freezelens_sendURL(NSURL *url) {
    YuFreezeLensCommand command;
    if (!yu_freezelens_parseURL(url, &command)) return NO;
    static int token = -1;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        int registered = -1;
        if (notify_register_check(YU_FREEZELENS_NOTIFY, &registered) == NOTIFY_STATUS_OK) token = registered;
    });
    if (token < 0) return NO;
    uint64_t word = yu_freezelens_encode(command);
    if (!word || notify_set_state(token, word) != NOTIFY_STATUS_OK) return NO;
    return notify_post(YU_FREEZELENS_NOTIFY) == NOTIFY_STATUS_OK;
}
