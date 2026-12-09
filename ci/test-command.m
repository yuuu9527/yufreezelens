#import "YuFreezeLensCommand.h"
#import <math.h>
#import <stdio.h>
#import <stdlib.h>

static unsigned long yu_freezelens_checks;
#define YFL_CHECK(x) do { yu_freezelens_checks++; if (!(x)) { fprintf(stderr, "Command test failed at line %d\n", __LINE__); abort(); } } while (0)

int main(void) {
    @autoreleasepool {
        NSArray<NSString *> *valid = @[
            @"yufreezelens://freeze", @"yufreezelens://", @"YUFREEZELENS://FREEZE/",
            @"yufreezelens://close", @"yufreezelens://freeze?zoom=1&size=140&x=0&y=1&delay=0",
            @"yufreezelens://freeze?zoom=6&size=420&x=1&y=0&delay=2",
            @"yufreezelens://freeze?zoom=2.5&size=230&x=0.234&y=0.876&delay=0.3"
        ];
        for (NSString *text in valid) {
            YuFreezeLensCommand c, d;
            YFL_CHECK(yu_freezelens_parseURL([NSURL URLWithString:text], &c));
            uint64_t word = yu_freezelens_encode(c);
            YFL_CHECK(word != 0 && yu_freezelens_decode(word, &d));
            YFL_CHECK(d.action == c.action && fabs(d.zoom - c.zoom) <= 0.051 && fabs(d.focus.x - c.focus.x) <= 0.00051);
        }
        NSArray<NSString *> *invalid = @[
            @"https://freeze", @"yufreezelens://unknown", @"yufreezelens://freeze/path", @"yufreezelens://freeze#fragment",
            @"yufreezelens://user:password@freeze", @"yufreezelens://freeze:1", @"yufreezelens://close?zoom=2",
            @"yufreezelens://freeze?unknown=1", @"yufreezelens://freeze?zoom=2&zoom=3", @"yufreezelens://freeze?zoom",
            @"yufreezelens://freeze?zoom=", @"yufreezelens://freeze?zoom=0.9", @"yufreezelens://freeze?zoom=6.1",
            @"yufreezelens://freeze?zoom=NaN", @"yufreezelens://freeze?zoom=inf", @"yufreezelens://freeze?zoom=1e309",
            @"yufreezelens://freeze?zoom=2x", @"yufreezelens://freeze?zoom=%202", @"yufreezelens://freeze?zoom=2%20",
            @"yufreezelens://freeze?zoom=2,5", @"yufreezelens://freeze?size=139", @"yufreezelens://freeze?size=421",
            @"yufreezelens://freeze?x=-1", @"yufreezelens://freeze?y=1.001", @"yufreezelens://freeze?delay=2.1"
        ];
        for (NSString *text in invalid) { YuFreezeLensCommand c; YFL_CHECK(!yu_freezelens_parseURL([NSURL URLWithString:text], &c)); }
        YuFreezeLensCommand c = {1, 2.5, 230, {0.5,0.5},0}, d;
        YFL_CHECK(!yu_freezelens_parseURL(nil, &c));
        YFL_CHECK(!yu_freezelens_parseURL([NSURL URLWithString:valid[0]], NULL));
        uint64_t good = yu_freezelens_encode(c);
        YFL_CHECK(!yu_freezelens_decode(good, NULL));
        for (unsigned bit=42; bit<64; bit++) YFL_CHECK(!yu_freezelens_decode(good ^ ((uint64_t)1 << bit), &d));
        for (int z=10; z<=60; z++) for (int size=140; size<=420; size++) for (int delay=0; delay<=20; delay++) {
            c = (YuFreezeLensCommand){1, (CGFloat)z/10, size, {(CGFloat)(size-140)/280, (CGFloat)(z-10)/50}, (CGFloat)delay/10};
            uint64_t word = yu_freezelens_encode(c);
            YFL_CHECK(word != 0 && yu_freezelens_decode(word, &d));
            YFL_CHECK(d.action==1 && fabs(d.zoom-c.zoom)<1e-8 && fabs(d.diameter-c.diameter)<1e-8 && fabs(d.focus.x-c.focus.x)<=0.000501 && fabs(d.focus.y-c.focus.y)<=0.000501 && fabs(d.delay-c.delay)<1e-8);
        }
        uint64_t random=0x7D294BFD66C5EDE3;
        for (int i=0; i<100000; i++) {
            random ^= random << 13; random ^= random >> 7; random ^= random << 17;
            if (yu_freezelens_decode(random, &d)) YFL_CHECK(yu_freezelens_encode(d)==random);
        }
        c = (YuFreezeLensCommand){1, NAN,230,{0.5,0.5},0}; YFL_CHECK(yu_freezelens_encode(c)==0);
        c.zoom=2.5; c.focus.x=INFINITY; YFL_CHECK(yu_freezelens_encode(c)==0);
        printf("Production command parser/protocol: %lu checks passed\n",yu_freezelens_checks);
    }
    return 0;
}
