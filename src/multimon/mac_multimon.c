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

#include <limits.h>
#include <stdlib.h>
#include <string.h>

#include <winpr/assert.h>
#include <winpr/crt.h>
#include <winpr/interlocked.h>
#include <winpr/synch.h>

#include <freerdp/codec/color.h>
#include <freerdp/codec/region.h>
#include <freerdp/log.h>

#include "mac_capture.h"
#include "mac_multimon.h"
#include "mac_vdisplay.h"

#define TAG SERVER_TAG("shadow.mac.multimon")

#define MAC_MULTIMON_DIRTY_INFLATE 8.0
#define MAC_MULTIMON_DEFAULT_FPS 30
#define MAC_MULTIMON_AUDIO_RATE 48000
#define MAC_MULTIMON_AUDIO_CHANNELS 2
/* one try a second: a display just created can take a moment to show up */
#define MAC_MULTIMON_MAX_FAILURES 10

typedef struct mac_multimon_slot
{
	MacMultiMon* parent;
	UINT32 index;
	CGDirectDisplayID displayId;
	CGRect bounds;
	MONITOR_DEF surfaceRect;
	UINT32 width;
	UINT32 height;
	macCapture* capture;
	CVPixelBufferRef latestFrame;
	REGION16 dirtyRegion;
	CRITICAL_SECTION lock;
	BOOL active;
	BOOL sizeWarned;
	volatile LONG stopped; /* set by the stream when it ended by itself */
	UINT32 failures;       /* times in a row the display could not be found */
} MacMultiMonSlot;

struct mac_multimon
{
	rdpShadowSubsystem* subsystem;
	HANDLE frameEvent;
	MacMultiMonSlot slots[RDP_MAX_MONITORS];
	UINT32 count;
	UINT32 fps;
	BOOL audio;
	MacMultiMonAudioFn onAudio;
	MacMultiMonStoppedFn onStopped;
	void* userContext;
};

static void mac_multimon_wake_update(const MacMultiMon* mm)
{
	if (mm && mm->frameEvent)
		(void)SetEvent(mm->frameEvent);
}

static void mac_multimon_slot_clear_frame(MacMultiMonSlot* slot)
{
	EnterCriticalSection(&slot->lock);
	if (slot->latestFrame)
	{
		CVPixelBufferRelease(slot->latestFrame);
		slot->latestFrame = NULL;
	}
	region16_clear(&slot->dirtyRegion);
	LeaveCriticalSection(&slot->lock);
}

static void mac_multimon_on_frame(void* context, CVPixelBufferRef frame, const CGRect* dirty,
                                  size_t count)
{
	MacMultiMonSlot* slot = (MacMultiMonSlot*)context;
	if (!slot || !slot->parent || !frame)
		return;

	const size_t frameWidth = CVPixelBufferGetWidth(frame);
	const size_t frameHeight = CVPixelBufferGetHeight(frame);
	if ((frameWidth == 0) || (frameHeight == 0))
		return;

	const CGRect frameBounds = CGRectMake(0.0, 0.0, (CGFloat)frameWidth, (CGFloat)frameHeight);

	EnterCriticalSection(&slot->lock);

	/* Retain newest frame only; accumulated dirtyRegion preserves earlier changes. */
	CVPixelBufferRetain(frame);
	if (slot->latestFrame)
		CVPixelBufferRelease(slot->latestFrame);
	slot->latestFrame = frame;

	if (!dirty || (count == 0))
	{
		const RECTANGLE_16 full = { 0, 0, (UINT16)frameWidth, (UINT16)frameHeight };
		(void)region16_union_rect(&slot->dirtyRegion, &slot->dirtyRegion, &full);
	}
	else
	{
		for (size_t i = 0; i < count; i++)
		{
			/* Inflate dirty rect by 8px on each side and clip to display bounds. */
			const CGRect inflated =
			    CGRectInset(dirty[i], -MAC_MULTIMON_DIRTY_INFLATE, -MAC_MULTIMON_DIRTY_INFLATE);
			const CGRect clipped = CGRectIntegral(CGRectIntersection(inflated, frameBounds));
			if (CGRectIsEmpty(clipped))
				continue;

			const RECTANGLE_16 rect = {
				.left = (UINT16)clipped.origin.x,
				.top = (UINT16)clipped.origin.y,
				.right = (UINT16)(clipped.origin.x + clipped.size.width),
				.bottom = (UINT16)(clipped.origin.y + clipped.size.height)
			};
			(void)region16_union_rect(&slot->dirtyRegion, &slot->dirtyRegion, &rect);
		}
	}

	LeaveCriticalSection(&slot->lock);

	mac_multimon_wake_update(slot->parent);
}

static void mac_multimon_on_audio(void* context, const float* samples, size_t frames, UINT32 channels,
                                  UINT32 rate)
{
	MacMultiMonSlot* slot = (MacMultiMonSlot*)context;
	if (!slot || !slot->parent || (slot->index != 0))
		return;

	MacMultiMon* mm = slot->parent;
	if (mm->onAudio)
		mm->onAudio(mm->userContext, samples, frames, channels, rate);
}

static void mac_multimon_on_stopped(void* context)
{
	MacMultiMonSlot* slot = (MacMultiMonSlot*)context;
	if (!slot || !slot->parent)
		return;

	(void)InterlockedExchange(&slot->stopped, 1);

	MacMultiMon* mm = slot->parent;
	if (mm->onStopped)
		mm->onStopped(mm->userContext, slot->index);
}

MacMultiMon* mac_multimon_new(rdpShadowSubsystem* subsystem, HANDLE frameEvent)
{
	MacMultiMon* mm = (MacMultiMon*)calloc(1, sizeof(MacMultiMon));
	if (!mm)
		return NULL;

	mm->subsystem = subsystem;
	mm->frameEvent = frameEvent;
	mm->fps = MAC_MULTIMON_DEFAULT_FPS;

	for (UINT32 i = 0; i < RDP_MAX_MONITORS; i++)
	{
		MacMultiMonSlot* slot = &mm->slots[i];
		slot->parent = mm;
		slot->index = i;
		if (!InitializeCriticalSectionEx(&slot->lock, 0, 0))
		{
			for (UINT32 j = 0; j < i; j++)
			{
				region16_uninit(&mm->slots[j].dirtyRegion);
				DeleteCriticalSection(&mm->slots[j].lock);
			}
			free(mm);
			return NULL;
		}
		region16_init(&slot->dirtyRegion);
	}

	return mm;
}

void mac_multimon_free(MacMultiMon* mm)
{
	if (!mm)
		return;

	mac_multimon_stop(mm);

	for (UINT32 i = 0; i < RDP_MAX_MONITORS; i++)
	{
		MacMultiMonSlot* slot = &mm->slots[i];
		region16_uninit(&slot->dirtyRegion);
		DeleteCriticalSection(&slot->lock);
	}

	free(mm);
}

void mac_multimon_set_callbacks(MacMultiMon* mm, MacMultiMonAudioFn onAudio,
                                MacMultiMonStoppedFn onStopped, void* userContext)
{
	if (!mm)
		return;

	mm->onAudio = onAudio;
	mm->onStopped = onStopped;
	mm->userContext = userContext;
}

/* (Re)start the stream of one slot; its geometry is already set. */
static BOOL mac_multimon_slot_start(MacMultiMonSlot* slot)
{
	MacMultiMon* mm = slot->parent;

	slot->active = FALSE;
	if (slot->capture)
	{
		mac_capture_stop(slot->capture);
		mac_capture_free(slot->capture);
		slot->capture = NULL;
	}
	slot->sizeWarned = FALSE;
	mac_multimon_slot_clear_frame(slot);
	(void)InterlockedExchange(&slot->stopped, 0);

	/* Enable audio capture ONLY on slot 0 (primary display). */
	const BOOL slotAudio = (mm->audio && (slot->index == 0));

	const macCaptureConfig cfg = {
		.display = slot->displayId,
		.width = slot->width,
		.height = slot->height,
		.fps = mm->fps,
		.showCursor = FALSE,
		.audio = slotAudio,
		.audioRate = MAC_MULTIMON_AUDIO_RATE,
		.audioChannels = MAC_MULTIMON_AUDIO_CHANNELS,
		.onFrame = mac_multimon_on_frame,
		.onAudio = slotAudio ? mac_multimon_on_audio : NULL,
		.onStopped = mac_multimon_on_stopped,
		.context = slot
	};

	slot->capture = mac_capture_new(&cfg);
	if (!slot->capture)
	{
		slot->failures++;
		WLog_ERR(TAG, "slot %" PRIu32 ": no capture for display %" PRIu32 " (%" PRIu32 " in a row)",
		         slot->index, slot->displayId, slot->failures);
		return FALSE;
	}
	if (!mac_capture_start(slot->capture))
	{
		WLog_ERR(TAG, "slot %" PRIu32 ": failed to start capture for display %" PRIu32, slot->index,
		         slot->displayId);
		mac_capture_free(slot->capture);
		slot->capture = NULL;
		return FALSE;
	}

	slot->failures = 0;
	slot->active = TRUE;
	return TRUE;
}

static UINT32 mac_multimon_active_count(const MacMultiMon* mm)
{
	UINT32 active = 0;
	for (UINT32 i = 0; i < mm->count; i++)
	{
		if (mm->slots[i].active)
			active++;
	}
	return active;
}

BOOL mac_multimon_start(MacMultiMon* mm, const CGDirectDisplayID* ids, const CGRect* bounds,
                        const MONITOR_DEF* surfaceRects, UINT32 count, UINT32 captureFps,
                        BOOL audio)
{
	if (!mm || !ids || !bounds || !surfaceRects || (count == 0) || (count > RDP_MAX_MONITORS))
		return FALSE;

	mac_multimon_stop(mm);

	for (UINT32 i = 0; i < count; i++)
	{
		const MONITOR_DEF* srect = &surfaceRects[i];
		if ((srect->right < srect->left) || (srect->bottom < srect->top))
		{
			WLog_ERR(TAG, "slot %" PRIu32 ": invalid surfaceRect (%d,%d,%d,%d)", i, srect->left,
			         srect->top, srect->right, srect->bottom);
			return FALSE;
		}

		MacMultiMonSlot* slot = &mm->slots[i];
		slot->displayId = ids[i];
		slot->bounds = bounds[i];
		slot->surfaceRect = *srect;
		slot->width = (UINT32)(srect->right - srect->left + 1);
		slot->height = (UINT32)(srect->bottom - srect->top + 1);
		slot->failures = 0;
	}

	mm->count = count;
	mm->fps = (captureFps > 0) ? captureFps : MAC_MULTIMON_DEFAULT_FPS;
	mm->audio = audio;

	/* One display that cannot be captured must not freeze the others. */
	BOOL all = TRUE;
	for (UINT32 i = 0; i < count; i++)
	{
		if (!mac_multimon_slot_start(&mm->slots[i]))
			all = FALSE;
	}

	if (mac_multimon_active_count(mm) == 0)
		mac_multimon_stop(mm);
	return all;
}

BOOL mac_multimon_is_started(const MacMultiMon* mm)
{
	return mm && (mm->count > 0);
}

BOOL mac_multimon_retry(MacMultiMon* mm)
{
	if (!mm || (mm->count == 0))
		return FALSE;

	BOOL all = TRUE;
	for (UINT32 i = 0; i < mm->count; i++)
	{
		MacMultiMonSlot* slot = &mm->slots[i];
		if (InterlockedCompareExchange(&slot->stopped, 0, 0) != 0)
			slot->active = FALSE;
		if (slot->active)
			continue;

		/* ask Quartz first: ScreenCaptureKit would log an error on every try */
		if (!CGDisplayIsActive(slot->displayId) || CGDisplayIsAsleep(slot->displayId) ||
		    !mac_multimon_slot_start(slot))
			all = FALSE;
	}

	/* Quartz can go on listing a display that is gone. ScreenCaptureKit knows better: once it
	 * keeps missing a display while another one is captured, the layout is made without it. */
	if (mac_multimon_active_count(mm) > 0)
	{
		for (UINT32 i = 0; i < mm->count; i++)
		{
			const MacMultiMonSlot* slot = &mm->slots[i];
			if (slot->active || (slot->failures < MAC_MULTIMON_MAX_FAILURES) ||
			    mac_vdisplay_is_removed(slot->displayId))
				continue;
			WLog_WARN(TAG, "display %" PRIu32 " cannot be captured: leaving it out",
			          slot->displayId);
			mac_vdisplay_mark_removed(slot->displayId);
		}
	}
	return all;
}

void mac_multimon_stop(MacMultiMon* mm)
{
	if (!mm)
		return;

	for (UINT32 i = 0; i < RDP_MAX_MONITORS; i++)
	{
		MacMultiMonSlot* slot = &mm->slots[i];
		if (slot->capture)
		{
			mac_capture_stop(slot->capture);
			mac_capture_free(slot->capture);
			slot->capture = NULL;
		}
		mac_multimon_slot_clear_frame(slot);
		slot->active = FALSE;
		slot->sizeWarned = FALSE;
	}

	mm->count = 0;
}

void mac_multimon_refresh(MacMultiMon* mm)
{
	if (!mm)
		return;

	for (UINT32 i = 0; i < mm->count; i++)
	{
		MacMultiMonSlot* slot = &mm->slots[i];
		if (!slot->active)
			continue;

		const RECTANGLE_16 full = { 0, 0, (UINT16)slot->width, (UINT16)slot->height };
		EnterCriticalSection(&slot->lock);
		(void)region16_union_rect(&slot->dirtyRegion, &slot->dirtyRegion, &full);
		LeaveCriticalSection(&slot->lock);
	}

	mac_multimon_wake_update(mm);
}

BOOL mac_multimon_compose(MacMultiMon* mm, rdpShadowSurface* surface)
{
	if (!mm || !surface || !surface->data)
		return FALSE;

	BOOL updated = FALSE;
	REGION16 region;
	region16_init(&region);

	for (UINT32 i = 0; i < mm->count; i++)
	{
		MacMultiMonSlot* slot = &mm->slots[i];
		if (!slot->active)
			continue;

		EnterCriticalSection(&slot->lock);
		CVPixelBufferRef frame = slot->latestFrame;
		if (frame)
			CVPixelBufferRetain(frame);
		(void)region16_copy(&region, &slot->dirtyRegion);
		region16_clear(&slot->dirtyRegion);
		LeaveCriticalSection(&slot->lock);

		if (!frame)
			continue;

		if (region16_is_empty(&region))
		{
			CVPixelBufferRelease(frame);
			continue;
		}

		const size_t fw = CVPixelBufferGetWidth(frame);
		const size_t fh = CVPixelBufferGetHeight(frame);
		if ((fw != slot->width) || (fh != slot->height))
		{
			if (!slot->sizeWarned)
			{
				WLog_DBG(TAG,
				         "slot %" PRIu32 ": frame %zux%zu does not match slot %" PRIu32 "x%" PRIu32,
				         i, fw, fh, slot->width, slot->height);
				slot->sizeWarned = TRUE;
			}
			CVPixelBufferRelease(frame);
			continue;
		}
		slot->sizeWarned = FALSE;

		if ((slot->surfaceRect.left < 0) || (slot->surfaceRect.top < 0) ||
		    ((UINT32)slot->surfaceRect.left >= surface->width) ||
		    ((UINT32)slot->surfaceRect.top >= surface->height))
		{
			CVPixelBufferRelease(frame);
			continue;
		}

		const UINT32 availW = surface->width - (UINT32)slot->surfaceRect.left;
		const UINT32 availH = surface->height - (UINT32)slot->surfaceRect.top;
		const RECTANGLE_16 clipRect = {
			0, 0,
			(UINT16)((slot->width < availW) ? slot->width : availW),
			(UINT16)((slot->height < availH) ? slot->height : availH)
		};
		(void)region16_intersect_rect(&region, &region, &clipRect);

		if (region16_is_empty(&region))
		{
			CVPixelBufferRelease(frame);
			continue;
		}

		if (CVPixelBufferLockBaseAddress(frame, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess)
		{
			CVPixelBufferRelease(frame);
			continue;
		}

		const BYTE* srcData = (const BYTE*)CVPixelBufferGetBaseAddress(frame);
		const size_t srcStride = CVPixelBufferGetBytesPerRow(frame);
		UINT32 rectCount = 0;
		const RECTANGLE_16* rects = region16_rects(&region, &rectCount);

		if (srcData && (rectCount > 0))
		{
			EnterCriticalSection(&surface->lock);
			for (UINT32 r = 0; r < rectCount; r++)
			{
				const RECTANGLE_16* rect = &rects[r];
				const UINT32 copyW = (UINT32)(rect->right - rect->left);
				const UINT32 copyH = (UINT32)(rect->bottom - rect->top);
				if ((copyW == 0) || (copyH == 0))
					continue;

				const UINT32 dstX = (UINT32)slot->surfaceRect.left + rect->left;
				const UINT32 dstY = (UINT32)slot->surfaceRect.top + rect->top;

				(void)freerdp_image_copy_no_overlap(
				    surface->data, surface->format, surface->scanline, dstX, dstY, copyW, copyH,
				    srcData, PIXEL_FORMAT_BGRX32, (UINT32)srcStride, rect->left, rect->top, NULL,
				    FREERDP_FLIP_NONE);

				const RECTANGLE_16 dstRect = {
					.left = (UINT16)dstX,
					.top = (UINT16)dstY,
					.right = (UINT16)(dstX + copyW),
					.bottom = (UINT16)(dstY + copyH)
				};
				(void)region16_union_rect(&surface->invalidRegion, &surface->invalidRegion,
				                          &dstRect);
				updated = TRUE;
			}
			LeaveCriticalSection(&surface->lock);
		}

		(void)CVPixelBufferUnlockBaseAddress(frame, kCVPixelBufferLock_ReadOnly);
		CVPixelBufferRelease(frame);
	}

	region16_uninit(&region);
	return updated;
}

BOOL mac_multimon_map_mouse(const MacMultiMon* mm, UINT16 x, UINT16 y, CGPoint* outGlobal)
{
	if (!mm || !outGlobal)
		return FALSE;

	const INT32 px = (INT32)x;
	const INT32 py = (INT32)y;
	const MacMultiMonSlot* bestSlot = NULL;
	INT64 bestDistSq = INT64_MAX;

	for (UINT32 i = 0; i < mm->count; i++)
	{
		const MacMultiMonSlot* slot = &mm->slots[i];
		if (!slot->active)
			continue;

		const MONITOR_DEF* sr = &slot->surfaceRect;
		if ((px >= sr->left) && (px <= sr->right) && (py >= sr->top) && (py <= sr->bottom))
		{
			bestSlot = slot;
			break;
		}

		/* Track nearest slot in case pointer lands in an irregular bounding-box gap. */
		const INT32 cx = (px < sr->left) ? sr->left : ((px > sr->right) ? sr->right : px);
		const INT32 cy = (py < sr->top) ? sr->top : ((py > sr->bottom) ? sr->bottom : py);
		const INT64 dx = (INT64)(px - cx);
		const INT64 dy = (INT64)(py - cy);
		const INT64 distSq = dx * dx + dy * dy;
		if (distSq < bestDistSq)
		{
			bestDistSq = distSq;
			bestSlot = slot;
		}
	}

	if (!bestSlot)
		return FALSE;

	const MONITOR_DEF* sr = &bestSlot->surfaceRect;
	const INT32 clampedX = (px < sr->left) ? sr->left : ((px > sr->right) ? sr->right : px);
	const INT32 clampedY = (py < sr->top) ? sr->top : ((py > sr->bottom) ? sr->bottom : py);
	const CGFloat localX = (CGFloat)(clampedX - sr->left);
	const CGFloat localY = (CGFloat)(clampedY - sr->top);
	const CGFloat scaleX =
	    (bestSlot->width > 0) ? (bestSlot->bounds.size.width / (CGFloat)bestSlot->width) : 1.0;
	const CGFloat scaleY =
	    (bestSlot->height > 0) ? (bestSlot->bounds.size.height / (CGFloat)bestSlot->height) : 1.0;

	*outGlobal = CGPointMake(bestSlot->bounds.origin.x + localX * scaleX,
	                         bestSlot->bounds.origin.y + localY * scaleY);
	return TRUE;
}
