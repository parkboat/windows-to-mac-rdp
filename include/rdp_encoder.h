#ifndef RDP_ENCODER_H
#define RDP_ENCODER_H

#include "rdp_config.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RdpEncoderContext RdpEncoderContext;

typedef struct {
    uint32_t width;
    uint32_t height;
    uint32_t fps;
    uint32_t bitrate_kbps;
    RdpCodecMode codec_mode;
    uint32_t keyframe_interval;
} RdpEncoderConfig;

typedef struct {
    const uint8_t *data;
    size_t size;
    /* Auxiliary stream for AVC444 residual chroma; NULL for AVC420. */
    const uint8_t *aux_data;
    size_t aux_size;
    uint64_t pts_ns;
    bool is_keyframe;
    bool is_avc444;
} RdpEncodedPacket;

typedef void (*RdpEncoderOutputCallback)(const RdpEncodedPacket *pkt, void *user_data);

/* Create a VideoToolbox hardware H.264 encoder. Returns NULL on failure. */
RdpEncoderContext *rdp_encoder_create(const RdpEncoderConfig *cfg,
                                      RdpEncoderOutputCallback cb,
                                      void *user_data);

/* Encode a CVPixelBufferRef (passed as opaque pointer). Returns 0 on success. */
int rdp_encoder_encode(RdpEncoderContext *ctx, void *pixel_buffer, uint64_t pts_ns);

/* Request the next encoded frame to be an IDR keyframe. */
void rdp_encoder_request_idr(RdpEncoderContext *ctx);

/* Dynamically update target bitrate in kbps. Returns 0 on success. */
int rdp_encoder_set_bitrate(RdpEncoderContext *ctx, uint32_t bitrate_kbps);

/* Destroy encoder context and flush pending frames. */
void rdp_encoder_destroy(RdpEncoderContext *ctx);

#ifdef __cplusplus
}
#endif

#endif /* RDP_ENCODER_H */
