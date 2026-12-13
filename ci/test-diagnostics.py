#!/usr/bin/env python3
"""Actual diagnostic helpers with notify spies; not device IPC or injection."""
import pathlib,subprocess,sys,platform
ROOT=pathlib.Path(__file__).resolve().parents[1]
source=r'''
#import <Foundation/Foundation.h>
#import <notify.h>
#include <stdio.h>
#include <stdlib.h>
static uint64_t challenge, reply;
static unsigned checks, registrations, writes, cancels;
static void (^handler)(int);
static uint32_t yu_freezelens_mockCheck(const char *name, int *token) { (void)name; registrations++;*token=11;return NOTIFY_STATUS_OK; }
static uint32_t yu_freezelens_mockDispatch(const char *name, int *token, dispatch_queue_t queue, void (^block)(int)) {
    (void)name;(void)queue;registrations++;*token=22;handler=[block copy];return NOTIFY_STATUS_OK;
}
static uint32_t yu_freezelens_mockGet(int token, uint64_t *state) { (void)token;*state=challenge;return NOTIFY_STATUS_OK; }
static uint32_t yu_freezelens_mockSet(int token, uint64_t state) { (void)token;reply=state;writes++;return NOTIFY_STATUS_OK; }
static uint32_t yu_freezelens_mockCancel(int token) { (void)token;cancels++;return NOTIFY_STATUS_OK; }
#define notify_register_check yu_freezelens_mockCheck
#define notify_register_dispatch yu_freezelens_mockDispatch
#define notify_get_state yu_freezelens_mockGet
#define notify_set_state yu_freezelens_mockSet
#define notify_cancel yu_freezelens_mockCancel
#import "YuFreezeLensDiagnostics.h"
#define CHECK(x) do {checks++;if(!(x)){fprintf(stderr,"FAIL %d %s\n",__LINE__,#x);exit(1);}}while(0)
int main(void) {@autoreleasepool {
    for (uint32_t nonce=1;nonce<10001;nonce++) {
        uint32_t status=YU_FREEZELENS_DIAG_LOADED | (nonce*1234567u);
        uint64_t word=yu_freezelens_probeReply(nonce,status);
        CHECK(yu_freezelens_probeMatches(word,nonce));
        CHECK(!yu_freezelens_probeMatches(word,nonce+1));
        CHECK(!yu_freezelens_probeMatches(word,0));
        CHECK((uint32_t)word==status);
    }
    CHECK(!yu_freezelens_probeMatches(yu_freezelens_probeReply(1,0),1));
    yu_freezelens_diagnosticStart(YU_FREEZELENS_CORE_REPLY);
    CHECK(registrations==2 && handler && cancels==0);
    yu_freezelens_diagnosticStart(YU_FREEZELENS_CORE_REPLY);CHECK(registrations==2);
    yu_freezelens_diagnosticSet(YU_FREEZELENS_DIAG_STARTED | 7);
    challenge=731;handler(22);
    CHECK(writes==1 && yu_freezelens_probeMatches(reply,731));
    CHECK(((uint32_t)reply & YU_FREEZELENS_DIAG_STARTED) && ((uint32_t)reply & 0x3ffu)==7);
    challenge=0;handler(22);CHECK(writes==1);
    challenge=(uint64_t)UINT32_MAX+1;handler(22);CHECK(writes==1);
    challenge=UINT32_MAX;handler(22);CHECK(writes==2 && yu_freezelens_probeMatches(reply,UINT32_MAX));
    printf("Diagnostic native fixture: %u nonce/status/once/response checks; notify spy, not device IPC\n",checks);
}return 0;}
'''
path=pathlib.Path(sys.argv[1] if len(sys.argv)>1 else '/tmp/yu-freezelens-diagnostics.mm')
path.write_text(source)
print('Actual diagnostic header fixture:',path)
if '--run' in sys.argv:
 assert platform.system()=='Darwin'
 executable=path.with_suffix('')
 subprocess.run(['xcrun','clang++','-std=c++17','-fobjc-arc','-Wall','-Werror','-I'+str(ROOT/'Sources'),str(path),'-framework','Foundation','-o',str(executable)],check=True)
 subprocess.run([str(executable)],check=True)
