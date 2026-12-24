#ifndef RDP_MULTIMON_CONTRACT_H
#define RDP_MULTIMON_CONTRACT_H

#include <winpr/wtypes.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Maximum total displays supported simultaneously (physical + virtual). */
#define RDP_MAX_MONITORS 4

/* Environment variable controlling dynamic multi-monitor mode ("auto" or "off"). */
#define RDP_MULTIMON_ENV "RDP_MULTIMON"

/* Environment variable controlling whether virtual displays persist across disconnects ("1" or "0"). */
#define RDP_VDISPLAY_PERSIST_ENV "RDP_VDISPLAY_PERSIST"

/* Normalized monitor layout specification extracted from an RDP client. */
typedef struct rdp_monitor_spec
{
	INT32 x;
	INT32 y;
	UINT32 width;
	UINT32 height;
	BOOL primary;
} RdpMonitorSpec;

#ifdef __cplusplus
}
#endif

#endif /* RDP_MULTIMON_CONTRACT_H */
