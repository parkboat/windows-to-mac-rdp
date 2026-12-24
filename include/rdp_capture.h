#ifndef RDP_CAPTURE_H
#define RDP_CAPTURE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RdpCaptureContext RdpCaptureContext;

typedef struct {
    uint32_t display_id;
    uint32_t width;
    uint32_t height;
    uint32_t fps;
} RdpCaptureConfig;

typedef struct {
    /* Opaque CVPixelBufferRef; valid only for the duration of the callback unless retained. */
    void *pixel_buffer;
    uint32_t width;
    uint32_t height;
    uint64_t pts_ns;
    bool is_dirty;
} RdpCaptureFrame;

typedef void (*RdpCaptureFrameCallback)(const RdpCaptureFrame *frame, void *user_data);

/* Create a ScreenCaptureKit capture context. Returns NULL on failure. */
RdpCaptureContext *rdp_capture_create(const RdpCaptureConfig *cfg,
                                      RdpCaptureFrameCallback cb,
                                      void *user_data);

/* Start capturing frames. Returns 0 on success. */
int rdp_capture_start(RdpCaptureContext *ctx);

/* Stop capturing frames. */
void rdp_capture_stop(RdpCaptureContext *ctx);

/* Destroy capture context and release resources. */
void rdp_capture_destroy(RdpCaptureContext *ctx);

#ifdef __cplusplus
}
#endif

#endif /* RDP_CAPTURE_H */
