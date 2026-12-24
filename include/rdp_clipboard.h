#ifndef RDP_CLIPBOARD_H
#define RDP_CLIPBOARD_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RdpClipboardContext RdpClipboardContext;

typedef struct {
    void (*on_local_text_changed)(const char *utf8_text, size_t len, void *user_data);
    void (*on_local_image_changed)(const uint8_t *png_data, size_t len, void *user_data);
    void (*on_local_files_changed)(const char **paths, size_t count, void *user_data);
} RdpClipboardCallbacks;

/* Create an NSPasteboard clipboard bridge context. Returns NULL on failure. */
RdpClipboardContext *rdp_clipboard_create(const RdpClipboardCallbacks *cbs, void *user_data);

/* Start polling NSPasteboard for local changes. Returns 0 on success. */
int rdp_clipboard_start(RdpClipboardContext *ctx);

/* Stop polling NSPasteboard. */
void rdp_clipboard_stop(RdpClipboardContext *ctx);

/* Write remote UTF-8 text into local NSPasteboard without triggering a feedback loop. */
int rdp_clipboard_set_text(RdpClipboardContext *ctx, const char *utf8_text, size_t len);

/* Write remote PNG image bytes into local NSPasteboard without triggering a feedback loop. */
int rdp_clipboard_set_image(RdpClipboardContext *ctx, const uint8_t *png_data, size_t len);

/* Destroy clipboard context. */
void rdp_clipboard_destroy(RdpClipboardContext *ctx);

#ifdef __cplusplus
}
#endif

#endif /* RDP_CLIPBOARD_H */
