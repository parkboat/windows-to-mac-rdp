#ifndef MAC_VDISPLAY_H
#define MAC_VDISPLAY_H

#include <CoreGraphics/CoreGraphics.h>
#include <winpr/wtypes.h>

#include "rdp_multimon.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct mac_vdisplay_mgr MacVDisplayMgr;

/* Create a virtual display manager instance. Returns NULL on failure. */
MacVDisplayMgr* mac_vdisplay_new(void);

/* Destroy a virtual display manager and release all managed virtual displays. */
void mac_vdisplay_free(MacVDisplayMgr* mgr);

/*
 * Synchronize virtual displays to match the given monitor specs.
 * Creates or reuses virtual displays for non-primary specs (up to RDP_MAX_MONITORS
 * total displays), configures display origins relative to primaryDisplay, and
 * waits up to 1500ms for CGGetActiveDisplayList to reflect all displays.
 * Returns FALSE safely on any failure.
 */
BOOL mac_vdisplay_sync(MacVDisplayMgr* mgr, const RdpMonitorSpec* specs, UINT32 count,
                       CGDirectDisplayID primaryDisplay);

/* Release all managed virtual displays. */
void mac_vdisplay_clear(MacVDisplayMgr* mgr);

/* Make CoreGraphics read the displays again. Once a process has arranged displays, it is no longer
 * told reliably about the ones added or removed later. Does nothing before that. */
void mac_vdisplay_refresh_list(void);

/* Ignore a display that no longer exists but stays in this process' CoreGraphics list. */
void mac_vdisplay_mark_removed(CGDirectDisplayID displayID);

/* Return TRUE if displayID belongs to a virtual display that was torn down in this process. */
BOOL mac_vdisplay_is_removed(CGDirectDisplayID displayID);

#ifdef __cplusplus
}
#endif

#endif /* MAC_VDISPLAY_H */
