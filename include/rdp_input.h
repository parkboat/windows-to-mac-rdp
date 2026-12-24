#ifndef RDP_INPUT_H
#define RDP_INPUT_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RdpInputContext RdpInputContext;

typedef struct {
    bool swap_ctrl_cmd;
    uint16_t korean_toggle_keycode;
} RdpInputConfig;

typedef struct {
    uint16_t scancode;
    bool extended;
    bool down;
} RdpKeyEvent;

typedef struct {
    int32_t x;
    int32_t y;
    uint16_t flags;
    int16_t wheel_delta;
} RdpMouseEvent;

/* Create a CGEvent-based input injection context. Returns NULL on failure. */
RdpInputContext *rdp_input_create(const RdpInputConfig *cfg);

/* Inject a keyboard event mapped from RDP scancode to CGKeyCode. Returns 0 on success. */
int rdp_input_send_key(RdpInputContext *ctx, const RdpKeyEvent *ev);

/* Inject a mouse move, button, or wheel event. Returns 0 on success. */
int rdp_input_send_mouse(RdpInputContext *ctx, const RdpMouseEvent *ev);

/* Release all currently held modifier keys to prevent stuck modifiers. */
void rdp_input_release_all_modifiers(RdpInputContext *ctx);

/* Destroy input context. */
void rdp_input_destroy(RdpInputContext *ctx);

#ifdef __cplusplus
}
#endif

#endif /* RDP_INPUT_H */
