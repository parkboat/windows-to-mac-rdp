#ifndef MAC_DYNLAYOUT_H
#define MAC_DYNLAYOUT_H

#include <winpr/wtypes.h>
#include <freerdp/server/shadow.h>

#include "rdp_multimon.h"

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Extract the normalized monitor layout specification from a connected RDP client.
 *
 * Reads FreeRDP_MonitorCount and FreeRDP_MonitorDefArray from client->context.settings.
 * Falls back to a single monitor using FreeRDP_DesktopWidth x FreeRDP_DesktopHeight
 * when MonitorCount <= 1 (or when no valid monitor definitions are available).
 * Normalizes coordinates so the primary monitor is located at (0, 0).
 *
 * @param client   Connected shadow client.
 * @param outSpecs Output array to receive up to maxSpecs monitor specifications.
 * @param maxSpecs Capacity of outSpecs.
 * @return Number of monitor specifications written to outSpecs, or 0 on error.
 */
UINT32 mac_dynlayout_extract(rdpShadowClient* client, RdpMonitorSpec* outSpecs, UINT32 maxSpecs);

/**
 * Check whether an extracted monitor specification matches the current subsystem monitors.
 *
 * Compares monitor count and performs a 1-to-1 dimension match within a 2-pixel tolerance.
 *
 * @param specs        Desired monitor specifications.
 * @param count        Number of entries in specs.
 * @param current      Current subsystem MONITOR_DEF array.
 * @param currentCount Number of entries in current.
 * @return TRUE if count and all monitor dimensions match within 2px tolerance, FALSE otherwise.
 */
BOOL mac_dynlayout_matches(const RdpMonitorSpec* specs, UINT32 count, const MONITOR_DEF* current,
                           UINT32 currentCount);

#ifdef __cplusplus
}
#endif

#endif /* MAC_DYNLAYOUT_H */
