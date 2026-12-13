#ifndef YU_FREEZELENS_DIAGNOSTICS_H
#define YU_FREEZELENS_DIAGNOSTICS_H
#import <Foundation/Foundation.h>
#import <notify.h>
#include <stdint.h>

// A nonce-bound, read-only liveness probe. No URL, image, file or user data is sent.
#define YU_FREEZELENS_PROBE "com.yu.freezelens.diagnostic.probe.v1"
#define YU_FREEZELENS_CORE_REPLY "com.yu.freezelens.diagnostic.core.v1"
#define YU_FREEZELENS_SB_REPLY "com.yu.freezelens.diagnostic.sbbridge.v1"
#define YU_FREEZELENS_SHORTCUT_REPLY "com.yu.freezelens.diagnostic.shortcutbridge.v1"
#define YU_FREEZELENS_DIAG_LOADED (1u << 31)
#define YU_FREEZELENS_DIAG_STARTED (1u << 30)
#define YU_FREEZELENS_DIAG_SB_CLASS (1u << 29)
#define YU_FREEZELENS_DIAG_UI_CLASS (1u << 28)
#define YU_FREEZELENS_DIAG_LS_CLASS (1u << 27)

static inline uint64_t yu_freezelens_probeReply(uint32_t nonce, uint32_t status) {
    return ((uint64_t)nonce << 32) | status;
}
static inline BOOL yu_freezelens_probeMatches(uint64_t reply, uint32_t nonce) {
    return nonce && (uint32_t)(reply >> 32) == nonce && ((uint32_t)reply & YU_FREEZELENS_DIAG_LOADED);
}

// Internal linkage: core and URL dylibs must keep independent responder state.
static uint32_t yu_freezelens_diagnosticStatus;
static inline void yu_freezelens_diagnosticSet(uint32_t status) {
    __atomic_store_n(&yu_freezelens_diagnosticStatus, status | YU_FREEZELENS_DIAG_LOADED, __ATOMIC_RELAXED);
}
static inline void yu_freezelens_diagnosticStart(const char *replyName) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        yu_freezelens_diagnosticSet(0);
        int response = -1, request = -1;
        if (notify_register_check(replyName, &response) != NOTIFY_STATUS_OK) return;
        uint32_t result = notify_register_dispatch(YU_FREEZELENS_PROBE, &request, dispatch_get_main_queue(), ^(int token) {
            uint64_t challenge = 0;
            if (notify_get_state(token, &challenge) != NOTIFY_STATUS_OK || !challenge || challenge > UINT32_MAX) return;
            uint32_t status = __atomic_load_n(&yu_freezelens_diagnosticStatus, __ATOMIC_RELAXED);
            (void)notify_set_state(response, yu_freezelens_probeReply((uint32_t)challenge, status));
        });
        if (result != NOTIFY_STATUS_OK) notify_cancel(response);
        // On success both tokens intentionally live until this injected process exits.
    });
}
#endif
