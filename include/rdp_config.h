#ifndef RDP_CONFIG_H
#define RDP_CONFIG_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    RDP_CODEC_AVC420 = 0,
    RDP_CODEC_AVC444 = 1
} RdpCodecMode;

typedef struct {
    uint16_t port;
    uint32_t fps;
    uint32_t bitrate_kbps;
    RdpCodecMode codec_mode;
    bool swap_ctrl_cmd;
    uint32_t korean_toggle_scancode;
    char tls_cert_path[512];
    char tls_key_path[512];
    bool nla_enabled;
} RdpConfig;

/* Initialize RdpConfig with default settings (port 3389, 60fps, AVC420). */
void rdp_config_init_defaults(RdpConfig *cfg);

/* Load configuration overrides from a key=value file. Returns 0 on success. */
int rdp_config_load_file(RdpConfig *cfg, const char *path);

#ifdef __cplusplus
}
#endif

#endif /* RDP_CONFIG_H */
