#include "mac_dynlayout.h"

#include <freerdp/settings.h>

#define MAC_DYNLAYOUT_TOLERANCE_PX 2
#define MAC_DYNLAYOUT_MAX_MATCH 16

static inline INT64 mac_dynlayout_abs64(INT64 value)
{
	return (value < 0) ? -value : value;
}

static UINT32 mac_dynlayout_fallback_single(const rdpSettings* settings, RdpMonitorSpec* outSpecs)
{
	const UINT32 width = freerdp_settings_get_uint32(settings, FreeRDP_DesktopWidth);
	const UINT32 height = freerdp_settings_get_uint32(settings, FreeRDP_DesktopHeight);

	if ((width == 0) || (height == 0))
		return 0;

	outSpecs[0].x = 0;
	outSpecs[0].y = 0;
	outSpecs[0].width = width;
	outSpecs[0].height = height;
	outSpecs[0].primary = TRUE;
	return 1;
}

static void mac_dynlayout_normalize_origin(RdpMonitorSpec* specs, UINT32 count)
{
	UINT32 primaryIdx = 0;
	BOOL foundPrimary = FALSE;

	for (UINT32 i = 0; i < count; i++)
	{
		if (specs[i].primary)
		{
			primaryIdx = i;
			foundPrimary = TRUE;
			break;
		}
	}

	if (!foundPrimary)
		specs[0].primary = TRUE;

	const INT64 originX = specs[primaryIdx].x;
	const INT64 originY = specs[primaryIdx].y;

	for (UINT32 i = 0; i < count; i++)
	{
		specs[i].x = (INT32)((INT64)specs[i].x - originX);
		specs[i].y = (INT32)((INT64)specs[i].y - originY);
	}
}

UINT32 mac_dynlayout_extract(rdpShadowClient* client, RdpMonitorSpec* outSpecs, UINT32 maxSpecs)
{
	if (!client || !outSpecs || (maxSpecs == 0))
		return 0;

	const rdpSettings* settings = client->context.settings;
	if (!settings)
		return 0;

	const UINT32 monCount = freerdp_settings_get_uint32(settings, FreeRDP_MonitorCount);
	if (monCount <= 1)
		return mac_dynlayout_fallback_single(settings, outSpecs);

	const UINT32 limit = (monCount < maxSpecs) ? monCount : maxSpecs;
	UINT32 validCount = 0;

	for (UINT32 i = 0; i < limit; i++)
	{
		const rdpMonitor* mon =
		    (const rdpMonitor*)freerdp_settings_get_pointer_array(settings, FreeRDP_MonitorDefArray, i);
		if (!mon || (mon->width < 1) || (mon->height < 1))
			continue;

		outSpecs[validCount].x = mon->x;
		outSpecs[validCount].y = mon->y;
		outSpecs[validCount].width = (UINT32)mon->width;
		outSpecs[validCount].height = (UINT32)mon->height;
		outSpecs[validCount].primary = mon->is_primary ? TRUE : FALSE;
		validCount++;
	}

	if (validCount == 0)
		return mac_dynlayout_fallback_single(settings, outSpecs);

	mac_dynlayout_normalize_origin(outSpecs, validCount);
	return validCount;
}

BOOL mac_dynlayout_matches(const RdpMonitorSpec* specs, UINT32 count, const MONITOR_DEF* current,
                           UINT32 currentCount)
{
	if (!specs || !current || (count == 0) || (currentCount == 0))
		return FALSE;

	if (count != currentCount)
		return FALSE;

	if (count > MAC_DYNLAYOUT_MAX_MATCH)
		return FALSE;

	/* positions are compared relative to the primary: the shared ones start at 0 */
	UINT32 curPrimary = 0;
	for (UINT32 j = 0; j < currentCount; j++)
	{
		if (current[j].flags & MONITOR_PRIMARY)
		{
			curPrimary = j;
			break;
		}
	}
	UINT32 specPrimary = 0;
	for (UINT32 i = 0; i < count; i++)
	{
		if (specs[i].primary)
		{
			specPrimary = i;
			break;
		}
	}

	BOOL matched[MAC_DYNLAYOUT_MAX_MATCH] = { FALSE };

	for (UINT32 i = 0; i < count; i++)
	{
		const INT64 specX = (INT64)specs[i].x - specs[specPrimary].x;
		const INT64 specY = (INT64)specs[i].y - specs[specPrimary].y;
		const INT64 specW = (INT64)specs[i].width;
		const INT64 specH = (INT64)specs[i].height;
		BOOL found = FALSE;

		for (UINT32 j = 0; j < currentCount; j++)
		{
			if (matched[j])
				continue;

			const INT64 curX = (INT64)current[j].left - current[curPrimary].left;
			const INT64 curY = (INT64)current[j].top - current[curPrimary].top;
			const INT64 curW = (INT64)current[j].right - (INT64)current[j].left + 1;
			const INT64 curH = (INT64)current[j].bottom - (INT64)current[j].top + 1;
			if ((curW <= 0) || (curH <= 0))
				continue;

			if ((mac_dynlayout_abs64(specX - curX) <= MAC_DYNLAYOUT_TOLERANCE_PX) &&
			    (mac_dynlayout_abs64(specY - curY) <= MAC_DYNLAYOUT_TOLERANCE_PX) &&
			    (mac_dynlayout_abs64(specW - curW) <= MAC_DYNLAYOUT_TOLERANCE_PX) &&
			    (mac_dynlayout_abs64(specH - curH) <= MAC_DYNLAYOUT_TOLERANCE_PX))
			{
				matched[j] = TRUE;
				found = TRUE;
				break;
			}
		}

		if (!found)
			return FALSE;
	}

	return TRUE;
}
