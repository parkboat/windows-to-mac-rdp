/**
 * FreeRDP: A Remote Desktop Protocol Implementation
 * Multi-display capture and surface compositing for macOS shadow server
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

#ifndef MAC_MULTIMON_H
#define MAC_MULTIMON_H

#include <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>

#include <winpr/wtypes.h>
#include <freerdp/server/shadow.h>

#include "rdp_multimon.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct mac_multimon MacMultiMon;

typedef void (*MacMultiMonAudioFn)(void* context, const float* samples, size_t frames,
                                   UINT32 channels, UINT32 rate);
typedef void (*MacMultiMonStoppedFn)(void* context, UINT32 slotIndex);

/* Allocate a multi-monitor capture manager bound to a shadow subsystem and frameEvent. */
MacMultiMon* mac_multimon_new(rdpShadowSubsystem* subsystem, HANDLE frameEvent);

/* Stop all active streams and release all resources. */
void mac_multimon_free(MacMultiMon* mm);

/* Register optional audio (slot 0 only) and stream-stopped callbacks. */
void mac_multimon_set_callbacks(MacMultiMon* mm, MacMultiMonAudioFn onAudio,
                                MacMultiMonStoppedFn onStopped, void* userContext);

/* Start capture streams for up to RDP_MAX_MONITORS displays.
 * Audio is enabled only on slot 0 (primary display) when audio is TRUE.
 * @return TRUE when every display is captured. On FALSE the ones that work still are, see
 * mac_multimon_is_started and mac_multimon_retry. */
BOOL mac_multimon_start(MacMultiMon* mm, const CGDirectDisplayID* ids, const CGRect* bounds,
                        const MONITOR_DEF* surfaceRects, UINT32 count, UINT32 captureFps,
                        BOOL audio);

/* TRUE while at least one display was captured since the last start. */
BOOL mac_multimon_is_started(const MacMultiMon* mm);

/* Start the streams that are missing or ended, without touching the others.
 * @return TRUE when every display is captured. */
BOOL mac_multimon_retry(MacMultiMon* mm);

/* Stop all active capture streams and clear pending frames/regions. */
void mac_multimon_stop(MacMultiMon* mm);

/* Mark all active displays as dirty and wake subsystem->updateEvent. */
void mac_multimon_refresh(MacMultiMon* mm);

/* Compose dirty regions from all active displays into surface->data and
 * union updated rectangles into surface->invalidRegion. */
BOOL mac_multimon_compose(MacMultiMon* mm, rdpShadowSurface* surface);

/* Map RDP virtual desktop coordinates (x, y) to macOS global display coordinates.
 * @return FALSE when no display is captured; outGlobal is then left as it is. */
BOOL mac_multimon_map_mouse(const MacMultiMon* mm, UINT16 x, UINT16 y, CGPoint* outGlobal);

#ifdef __cplusplus
}
#endif

#endif /* MAC_MULTIMON_H */
