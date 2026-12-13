#!/usr/bin/env python3
"""Execute extracted production URL hooks on macOS with a transport spy, not a device injection test."""
import pathlib,subprocess,sys,platform
ROOT=pathlib.Path(__file__).resolve().parents[1]
hook=(ROOT/'Hooks/YuFreezeLensURL.xm').read_text()
command=(ROOT/'Sources/YuFreezeLensCommand.m').read_text()
hook=hook.replace('#import <UIKit/UIKit.h>','#import <Foundation/Foundation.h>').replace('#import <substrate.h>','')
assert hook.count('NSClassFromString(')==3
# Resolve only owned fixture hosts: macOS Foundation can expose a real
# LSApplicationWorkspace. Never swizzle that system class in this test.
hook=hook.replace('NSClassFromString(', 'yu_freezelens_fixtureClass(')
assert hook.count('%ctor {')==1
assert hook.count('static void yu_freezelens_installProductionHooks(void) {')==1
# The installer under test is exact production code; lifecycle is compiled by
# check.sh and separately checked, not executed against macOS system images.
hook=hook.split('// Lifecycle:',1)[0]
assert command.count('BOOL yu_freezelens_sendURL(')==1
command=command.replace('BOOL yu_freezelens_sendURL(','BOOL yu_freezelens_unusedTransport(')
prefix=r'''
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "YuFreezeLensCommand.h"
#include <stdio.h>
#include <stdlib.h>
static unsigned sent, originalCalls, installs, checks;
static void MSHookMessageEx(Class c, SEL s, IMP replacement, IMP *original) {
    Method m=class_getInstanceMethod(c,s);*original=method_getImplementation(m);
    method_setImplementation(m,replacement);installs++;
}
BOOL yu_freezelens_sendURL(NSURL *url) { YuFreezeLensCommand c; if(!yu_freezelens_parseURL(url,&c))return NO;sent++;return YES; }
@interface YuFreezeLensFixtureApplication : NSObject
- (BOOL)canOpenURL:(NSURL *)url;
- (BOOL)openURL:(NSURL *)url;
@end
@implementation YuFreezeLensFixtureApplication
- (BOOL)canOpenURL:(NSURL *)url {(void)url;originalCalls++;return NO;}
- (BOOL)openURL:(NSURL *)url {(void)url;originalCalls++;return NO;}
@end
@interface YuFreezeLensFixtureSpringBoard : YuFreezeLensFixtureApplication
- (void)applicationOpenURL:(NSURL *)url;
@end
@implementation YuFreezeLensFixtureSpringBoard
- (void)applicationOpenURL:(NSURL *)url {(void)url;originalCalls++;}
@end
@interface YuFreezeLensBoolHost : NSObject
- (BOOL)applicationOpenURL:(NSURL *)url;
- (int)yu_freezelens_wrongReturn:(NSURL *)url;
@end
@implementation YuFreezeLensBoolHost
- (BOOL)applicationOpenURL:(NSURL *)url {(void)url;originalCalls++;return NO;}
- (int)yu_freezelens_wrongReturn:(NSURL *)url {(void)url;return 7;}
@end
static BOOL yu_freezelens_hostsAvailable = YES;
static Class yu_freezelens_fixtureClass(NSString *name) {
    if (!yu_freezelens_hostsAvailable) return Nil;
    if ([name isEqualToString:@"UIApplication"]) return YuFreezeLensFixtureApplication.class;
    if ([name isEqualToString:@"SpringBoard"]) return YuFreezeLensFixtureSpringBoard.class;
    return Nil; // absent optional host; do not resolve native macOS workspace
}
#define CHECK(x) do { checks++; if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);} }while(0)
'''
main=r'''
int main(void) { @autoreleasepool {
    printf("Native macOS LSApplicationWorkspace present: %s; fixture resolves only owned hosts\n", NSClassFromString(@"LSApplicationWorkspace") ? "yes" : "no");
    CHECK(yu_freezelens_fixtureClass(@"SpringBoard")==YuFreezeLensFixtureSpringBoard.class);
    CHECK(yu_freezelens_fixtureClass(@"UIApplication")==YuFreezeLensFixtureApplication.class);
    CHECK(yu_freezelens_fixtureClass(@"LSApplicationWorkspace")==Nil);
    yu_freezelens_hostsAvailable=NO;
    yu_freezelens_installProductionHooks();CHECK(installs==0);
    CHECK((yu_freezelens_diagnosticStatus & 0x3ffu)==0);
    yu_freezelens_hostsAvailable=YES;
    yu_freezelens_installProductionHooks();CHECK(installs==3);
    CHECK((yu_freezelens_diagnosticStatus & 0x3ffu)==7);
    yu_freezelens_installProductionHooks();CHECK(installs==3);
    YuFreezeLensFixtureSpringBoard *sb=[YuFreezeLensFixtureSpringBoard new];NSURL *freeze=[NSURL URLWithString:@"yufreezelens://freeze"];
    NSURL *close=[NSURL URLWithString:@"yufreezelens://close"],*web=[NSURL URLWithString:@"https://example.com"];
    NSURL *bad=[NSURL URLWithString:@"yufreezelens://freeze?unknown=1"];
    [sb applicationOpenURL:freeze];CHECK(sent==1 && originalCalls==0);
    [sb applicationOpenURL:close];CHECK(sent==2 && originalCalls==0);
    [sb applicationOpenURL:bad];CHECK(sent==2 && originalCalls==0);
    [sb applicationOpenURL:web];CHECK(sent==2 && originalCalls==1);
    [sb applicationOpenURL:nil];CHECK(sent==2 && originalCalls==2);
    CHECK([sb canOpenURL:freeze]);CHECK(![sb canOpenURL:web]);CHECK(originalCalls==3);
    CHECK([sb openURL:freeze]);CHECK(sent==3);CHECK(![sb openURL:web]);CHECK(originalCalls==4);
    yu_freezelens_install(YuFreezeLensBoolHost.class,@"applicationOpenURL:","Bc",3,(IMP)yu_freezelens_sbOpenBool,(IMP *)&yu_freezelens_originalSBOpenBool);
    CHECK(installs==4);YuFreezeLensBoolHost *b=[YuFreezeLensBoolHost new];
    CHECK([b applicationOpenURL:freeze]);CHECK(sent==4);
    CHECK(![b applicationOpenURL:bad]);CHECK(sent==4);
    CHECK(![b applicationOpenURL:web]);CHECK(originalCalls==5);
    IMP ignored=NULL;yu_freezelens_install(YuFreezeLensBoolHost.class,@"yu_freezelens_wrongReturn:","Bc",3,(IMP)yu_freezelens_sbOpenBool,&ignored);
    CHECK(installs==4 && ignored==NULL);CHECK([b yu_freezelens_wrongReturn:freeze]==7);
    yu_freezelens_install(YuFreezeLensBoolHost.class,@"applicationOpenURL:","Bc",4,(IMP)yu_freezelens_sbOpenBool,&ignored);CHECK(installs==4);
    yu_freezelens_install(Nil,@"applicationOpenURL:","v",3,(IMP)yu_freezelens_sbOpenVoid,&ignored);CHECK(installs==4);
    printf("Production URL hook native fixture: %u void/BOOL/forwarding/parser/ABI checks; mocked transport, not device injection\n",checks);
} return 0; }
'''
path=pathlib.Path(sys.argv[1] if len(sys.argv)>1 else '/tmp/yu-freezelens-urlhooks.mm')
path.write_text(prefix+'\n'+command+'\n'+hook+'\n'+main)
print('Extracted actual hooks/command parser native fixture:',path)
if '--run' in sys.argv:
 assert platform.system()=='Darwin'
 executable=path.with_suffix('')
 subprocess.run(['xcrun','clang++','-std=c++17','-fobjc-arc','-Wall','-Werror','-I'+str(ROOT/'Sources'),str(path),'-framework','Foundation','-framework','CoreGraphics','-o',str(executable)],check=True)
 subprocess.run([str(executable)],check=True)
