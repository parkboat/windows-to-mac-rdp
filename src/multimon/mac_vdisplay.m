#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#include <pthread.h>
#include <stdatomic.h>
#include <unistd.h>

#include "mac_vdisplay.h"

#define MAC_VDISPLAY_VENDOR_ID 0x1234u
#define MAC_VDISPLAY_PRODUCT_ID 0x5678u
#define MAC_VDISPLAY_MIN_MAX_WIDTH 3840u
#define MAC_VDISPLAY_MIN_MAX_HEIGHT 2160u
#define MAC_VDISPLAY_REFRESH_RATE 60.0
#define MAC_VDISPLAY_WAIT_TIMEOUT_MS 2000u
#define MAC_VDISPLAY_FINAL_TIMEOUT_MS 1000u
/* macOS can take the physical display offline a moment after a virtual one was added */
#define MAC_VDISPLAY_SETTLE_MS 500u
#define MAC_VDISPLAY_LOST_POLLS 2u
#define MAC_VDISPLAY_WAIT_POLL_US 50000u
#define MAC_VDISPLAY_MM_PER_INCH 25.4
#define MAC_VDISPLAY_DEFAULT_DPI 96.0
#define MAC_VDISPLAY_REMOVED_CAP 32u

/* set once displays were arranged by this process, see mac_vdisplay_refresh_list */
static atomic_bool g_arranged = false;

void mac_vdisplay_refresh_list(void)
{
	if (!atomic_load(&g_arranged))
		return;

	/* an empty transaction that completes brings the list up to date; a cancelled one does not */
	CGDisplayConfigRef config = NULL;
	if (CGBeginDisplayConfiguration(&config) == kCGErrorSuccess && config)
		(void)CGCompleteDisplayConfiguration(config, kCGConfigureForAppOnly);
}

/* Track torn-down virtual display IDs because CGGetActiveDisplayList in a CLI process can stay stale. */
static pthread_mutex_t g_removedLock = PTHREAD_MUTEX_INITIALIZER;
static CGDirectDisplayID g_removedDisplayIds[MAC_VDISPLAY_REMOVED_CAP];
static UINT32 g_removedDisplayCount = 0;

void mac_vdisplay_mark_removed(CGDirectDisplayID displayID)
{
	if (displayID == kCGNullDirectDisplay)
		return;

	pthread_mutex_lock(&g_removedLock);
	for (UINT32 i = 0; i < g_removedDisplayCount; i++)
	{
		if (g_removedDisplayIds[i] == displayID)
		{
			pthread_mutex_unlock(&g_removedLock);
			return;
		}
	}
	if (g_removedDisplayCount < MAC_VDISPLAY_REMOVED_CAP)
	{
		g_removedDisplayIds[g_removedDisplayCount++] = displayID;
	}
	else
	{
		for (UINT32 i = 1; i < MAC_VDISPLAY_REMOVED_CAP; i++)
			g_removedDisplayIds[i - 1] = g_removedDisplayIds[i];
		g_removedDisplayIds[MAC_VDISPLAY_REMOVED_CAP - 1] = displayID;
	}
	pthread_mutex_unlock(&g_removedLock);
}

static void mac_vdisplay_unmark_removed(CGDirectDisplayID displayID)
{
	if (displayID == kCGNullDirectDisplay)
		return;

	pthread_mutex_lock(&g_removedLock);
	for (UINT32 i = 0; i < g_removedDisplayCount; i++)
	{
		if (g_removedDisplayIds[i] == displayID)
		{
			for (UINT32 j = i + 1; j < g_removedDisplayCount; j++)
				g_removedDisplayIds[j - 1] = g_removedDisplayIds[j];
			g_removedDisplayCount--;
			break;
		}
	}
	pthread_mutex_unlock(&g_removedLock);
}

BOOL mac_vdisplay_is_removed(CGDirectDisplayID displayID)
{
	if (displayID == kCGNullDirectDisplay)
		return FALSE;

	BOOL found = FALSE;
	pthread_mutex_lock(&g_removedLock);
	for (UINT32 i = 0; i < g_removedDisplayCount; i++)
	{
		if (g_removedDisplayIds[i] == displayID)
		{
			found = TRUE;
			break;
		}
	}
	pthread_mutex_unlock(&g_removedLock);
	return found;
}

/* Forward declarations for private CoreGraphics virtual display classes (macOS 12.3+). */
@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic) unsigned int vendorID;
@property(nonatomic) unsigned int productID;
@property(nonatomic) unsigned int serialNum;
@property(nonatomic, copy) NSString* name;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) unsigned int maxPixelsWide;
@property(nonatomic) unsigned int maxPixelsHigh;
@property(nonatomic) CGPoint redPrimary;
@property(nonatomic) CGPoint greenPrimary;
@property(nonatomic) CGPoint bluePrimary;
@property(nonatomic) CGPoint whitePoint;
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, copy) void (^terminationHandler)(id, id);
@end

@interface CGVirtualDisplayMode : NSObject
@property(nonatomic, readonly) unsigned int width;
@property(nonatomic, readonly) unsigned int height;
@property(nonatomic, readonly) double refreshRate;
- (instancetype)initWithWidth:(unsigned int)width
                       height:(unsigned int)height
                  refreshRate:(double)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(nonatomic, copy) NSArray<CGVirtualDisplayMode*>* modes;
@end

@interface CGVirtualDisplay : NSObject
@property(nonatomic, readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor*)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings*)settings;
@end

typedef struct
{
	Class descriptorClass;
	Class modeClass;
	Class settingsClass;
	Class displayClass;
} MacVDisplayClasses;

static BOOL mac_vdisplay_load_classes(MacVDisplayClasses* classes)
{
	if (!classes)
		return FALSE;

	classes->descriptorClass = objc_getClass("CGVirtualDisplayDescriptor");
	classes->modeClass = objc_getClass("CGVirtualDisplayMode");
	classes->settingsClass = objc_getClass("CGVirtualDisplaySettings");
	classes->displayClass = objc_getClass("CGVirtualDisplay");

	return (classes->descriptorClass != Nil && classes->modeClass != Nil &&
	        classes->settingsClass != Nil && classes->displayClass != Nil)
	           ? TRUE
	           : FALSE;
}

static uint64_t mac_vdisplay_now_ms(void)
{
	struct timespec ts;
	if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0)
		return 0;
	return ((uint64_t)ts.tv_sec * 1000ull) + ((uint64_t)ts.tv_nsec / 1000000ull);
}

static BOOL mac_vdisplay_all_displays_active(const CGDirectDisplayID* expectedIds,
                                             UINT32 expectedCount)
{
	if (!expectedIds || expectedCount == 0)
		return TRUE;

	uint32_t activeCount = 0;
	if (CGGetActiveDisplayList(0, NULL, &activeCount) != kCGErrorSuccess || activeCount == 0)
		return FALSE;

	CGDirectDisplayID* activeList =
	    (CGDirectDisplayID*)calloc((size_t)activeCount, sizeof(CGDirectDisplayID));
	if (!activeList)
		return FALSE;

	uint32_t fetchedCount = 0;
	CGError err = CGGetActiveDisplayList(activeCount, activeList, &fetchedCount);
	if (err != kCGErrorSuccess)
	{
		free(activeList);
		return FALSE;
	}

	BOOL allFound = TRUE;
	for (UINT32 i = 0; i < expectedCount; i++)
	{
		CGDirectDisplayID target = expectedIds[i];
		if (target == kCGNullDirectDisplay)
		{
			allFound = FALSE;
			break;
		}

		BOOL found = FALSE;
		for (uint32_t j = 0; j < fetchedCount; j++)
		{
			if (mac_vdisplay_is_removed(activeList[j]))
				continue;
			if (activeList[j] == target)
			{
				found = TRUE;
				break;
			}
		}

		if (!found)
		{
			allFound = FALSE;
			break;
		}
	}

	free(activeList);
	return allFound;
}

static BOOL mac_vdisplay_wait_for_active(const CGDirectDisplayID* expectedIds,
                                         UINT32 expectedCount, UINT32 timeoutMs)
{
	uint64_t startMs = mac_vdisplay_now_ms();
	for (;;)
	{
		mac_vdisplay_refresh_list();
		if (mac_vdisplay_all_displays_active(expectedIds, expectedCount))
			return TRUE;

		uint64_t elapsedMs = mac_vdisplay_now_ms() - startMs;
		if (elapsedMs >= timeoutMs)
			return FALSE;

		usleep(MAC_VDISPLAY_WAIT_POLL_US);
	}
}

typedef enum
{
	MAC_VDISPLAY_SETTLED,
	MAC_VDISPLAY_PRIMARY_LOST,
	MAC_VDISPLAY_TIMEOUT
} MacVDisplaySettle;

/* Wait until the physical primary and the virtual displays have all been active for
 * MAC_VDISPLAY_SETTLE_MS without a break, or the primary has gone offline. */
static MacVDisplaySettle mac_vdisplay_wait_settled(CGDirectDisplayID primary,
                                                   const CGDirectDisplayID* virtualIds,
                                                   UINT32 virtualCount, UINT32 timeoutMs)
{
	const uint64_t startMs = mac_vdisplay_now_ms();
	uint64_t stableMs = 0;
	BOOL stable = FALSE;
	UINT32 lostPolls = 0;

	for (;;)
	{
		const uint64_t now = mac_vdisplay_now_ms();
		mac_vdisplay_refresh_list();
		const BOOL primaryActive =
		    CGDisplayIsActive(primary) && mac_vdisplay_all_displays_active(&primary, 1);

		lostPolls = primaryActive ? 0 : lostPolls + 1;
		if (lostPolls >= MAC_VDISPLAY_LOST_POLLS)
			return MAC_VDISPLAY_PRIMARY_LOST;

		if (primaryActive && mac_vdisplay_all_displays_active(virtualIds, virtualCount))
		{
			if (!stable)
				stableMs = now;
			stable = TRUE;
			if (now - stableMs >= MAC_VDISPLAY_SETTLE_MS)
				return MAC_VDISPLAY_SETTLED;
		}
		else
			stable = FALSE;

		if (now - startMs >= timeoutMs)
			return MAC_VDISPLAY_TIMEOUT;

		usleep(MAC_VDISPLAY_WAIT_POLL_US);
	}
}

static BOOL mac_vdisplay_all_displays_inactive(const CGDirectDisplayID* removedIds,
                                               UINT32 removedCount)
{
	if (!removedIds || removedCount == 0)
		return TRUE;

	uint32_t activeCount = 0;
	if (CGGetActiveDisplayList(0, NULL, &activeCount) != kCGErrorSuccess || activeCount == 0)
		return TRUE;

	CGDirectDisplayID* activeList =
	    (CGDirectDisplayID*)calloc((size_t)activeCount, sizeof(CGDirectDisplayID));
	if (!activeList)
		return FALSE;

	uint32_t fetchedCount = 0;
	CGError err = CGGetActiveDisplayList(activeCount, activeList, &fetchedCount);
	if (err != kCGErrorSuccess)
	{
		free(activeList);
		return FALSE;
	}

	BOOL anyFound = FALSE;
	for (UINT32 i = 0; i < removedCount && !anyFound; i++)
	{
		CGDirectDisplayID target = removedIds[i];
		if (target == kCGNullDirectDisplay)
			continue;
		for (uint32_t j = 0; j < fetchedCount; j++)
		{
			if (activeList[j] == target)
			{
				anyFound = TRUE;
				break;
			}
		}
	}

	free(activeList);
	return !anyFound;
}

static BOOL mac_vdisplay_wait_for_inactive(const CGDirectDisplayID* removedIds,
                                           UINT32 removedCount, UINT32 timeoutMs)
{
	if (!removedIds || removedCount == 0)
		return TRUE;

	uint64_t startMs = mac_vdisplay_now_ms();
	for (;;)
	{
		if (mac_vdisplay_all_displays_inactive(removedIds, removedCount))
			return TRUE;

		uint64_t elapsedMs = mac_vdisplay_now_ms() - startMs;
		if (elapsedMs >= timeoutMs)
			return FALSE;

		usleep(MAC_VDISPLAY_WAIT_POLL_US);
	}
}

@interface MacVDisplayEntry : NSObject
@property(nonatomic, strong) CGVirtualDisplay* display;
@property(nonatomic) CGDirectDisplayID displayID;
@property(nonatomic) UINT32 width;
@property(nonatomic) UINT32 height;
@property(nonatomic) UINT32 maxWidth;
@property(nonatomic) UINT32 maxHeight;
@property(nonatomic) UINT32 serial;
@end

@implementation MacVDisplayEntry
@end

@interface MacVDisplayManager : NSObject
@property(nonatomic, strong) NSMutableArray<MacVDisplayEntry*>* entries;
@property(nonatomic, strong) dispatch_queue_t queue;
- (void)clear;
- (BOOL)syncWithSpecs:(const RdpMonitorSpec*)specs
                count:(UINT32)count
       primaryDisplay:(CGDirectDisplayID)primaryDisplay;
@end

@implementation MacVDisplayManager

- (instancetype)init
{
	self = [super init];
	if (self)
	{
		_entries = [[NSMutableArray alloc] init];
		_queue = dispatch_queue_create("com.freerdp.shadow.mac.vdisplay", DISPATCH_QUEUE_SERIAL);
		if (!_entries || !_queue)
			return nil;
	}
	return self;
}

- (void)clear
{
	for (MacVDisplayEntry* e in self.entries)
		mac_vdisplay_mark_removed(e.displayID);
	[self.entries removeAllObjects];
}

- (BOOL)applyResolution:(UINT32)width
                 height:(UINT32)height
              toDisplay:(CGVirtualDisplay*)display
                classes:(const MacVDisplayClasses*)classes
{
	if (!display || !classes || width == 0 || height == 0)
		return FALSE;

	CGVirtualDisplayMode* mode =
	    [[classes->modeClass alloc] initWithWidth:(unsigned int)width
	                                       height:(unsigned int)height
	                                  refreshRate:MAC_VDISPLAY_REFRESH_RATE];
	if (!mode)
		return FALSE;

	CGVirtualDisplaySettings* settings = [[classes->settingsClass alloc] init];
	if (!settings)
		return FALSE;

	settings.hiDPI = 0;
	settings.modes = @[ mode ];

	return [display applySettings:settings] ? TRUE : FALSE;
}

- (MacVDisplayEntry*)createEntryWithWidth:(UINT32)width
                                   height:(UINT32)height
                                   serial:(UINT32)serial
                                  classes:(const MacVDisplayClasses*)classes
{
	if (!classes || width == 0 || height == 0)
		return nil;

	UINT32 maxW = (width > MAC_VDISPLAY_MIN_MAX_WIDTH) ? width : MAC_VDISPLAY_MIN_MAX_WIDTH;
	UINT32 maxH = (height > MAC_VDISPLAY_MIN_MAX_HEIGHT) ? height : MAC_VDISPLAY_MIN_MAX_HEIGHT;

	CGVirtualDisplayDescriptor* desc = [[classes->descriptorClass alloc] init];
	if (!desc)
		return nil;

	desc.vendorID = MAC_VDISPLAY_VENDOR_ID;
	desc.productID = MAC_VDISPLAY_PRODUCT_ID;
	desc.serialNum = (unsigned int)serial;
	desc.name = [NSString stringWithFormat:@"RDP Virtual Display %u", serial];
	desc.sizeInMillimeters = CGSizeMake(
	    ((double)width * MAC_VDISPLAY_MM_PER_INCH) / MAC_VDISPLAY_DEFAULT_DPI,
	    ((double)height * MAC_VDISPLAY_MM_PER_INCH) / MAC_VDISPLAY_DEFAULT_DPI);
	desc.maxPixelsWide = (unsigned int)maxW;
	desc.maxPixelsHigh = (unsigned int)maxH;
	desc.redPrimary = CGPointMake(0.6400, 0.3300);
	desc.greenPrimary = CGPointMake(0.3000, 0.6000);
	desc.bluePrimary = CGPointMake(0.1500, 0.0600);
	desc.whitePoint = CGPointMake(0.3127, 0.3290);
	desc.queue = self.queue;

	CGVirtualDisplay* display = [[classes->displayClass alloc] initWithDescriptor:desc];
	if (!display || display.displayID == kCGNullDirectDisplay)
		return nil;

	mac_vdisplay_unmark_removed(display.displayID);

	if (![self applyResolution:width height:height toDisplay:display classes:classes])
		return nil;

	MacVDisplayEntry* entry = [[MacVDisplayEntry alloc] init];
	if (!entry)
		return nil;

	entry.display = display;
	entry.displayID = display.displayID;
	entry.width = width;
	entry.height = height;
	entry.maxWidth = maxW;
	entry.maxHeight = maxH;
	entry.serial = serial;
	return entry;
}

- (UINT32)nextAvailableSerial
{
	for (UINT32 s = 1; s <= RDP_MAX_MONITORS + 16; s++)
	{
		BOOL used = FALSE;
		for (MacVDisplayEntry* e in self.entries)
		{
			if (e.serial == s)
			{
				used = TRUE;
				break;
			}
		}
		if (!used)
			return s;
	}
	return (UINT32)self.entries.count + 1;
}

- (BOOL)configureOriginsWithPrimaryID:(CGDirectDisplayID)primaryDisplay
                          primarySpec:(const RdpMonitorSpec*)primarySpec
                        virtualSpecs:(const RdpMonitorSpec*)virtualSpecs
                         virtualCount:(UINT32)virtualCount
                          entryOffset:(NSUInteger)entryOffset
{
	CGDisplayConfigRef config = NULL;
	if (CGBeginDisplayConfiguration(&config) != kCGErrorSuccess || !config)
		return FALSE;

	if (CGConfigureDisplayOrigin(config, primaryDisplay, 0, 0) != kCGErrorSuccess)
	{
		CGCancelDisplayConfiguration(config);
		return FALSE;
	}

	/* the arrangement of the client, monitors left of or above the primary included: the client
	 * lays out its windows by the monitor layout it gets back */
	for (UINT32 i = 0; i < virtualCount; i++)
	{
		MacVDisplayEntry* entry = self.entries[entryOffset + i];
		const int32_t relX = (int32_t)(virtualSpecs[i].x - primarySpec->x);
		const int32_t relY = (int32_t)(virtualSpecs[i].y - primarySpec->y);

		if (CGConfigureDisplayOrigin(config, entry.displayID, relX, relY) != kCGErrorSuccess)
		{
			CGCancelDisplayConfiguration(config);
			return FALSE;
		}
	}

	atomic_store(&g_arranged, true);
	if (CGCompleteDisplayConfiguration(config, kCGConfigureForSession) != kCGErrorSuccess)
		return FALSE;

	return TRUE;
}

- (BOOL)syncWithSpecs:(const RdpMonitorSpec*)specs
                count:(UINT32)count
       primaryDisplay:(CGDirectDisplayID)primaryDisplay
{
	if (!specs || count == 0)
		return FALSE;

	mac_vdisplay_refresh_list();

	CGDirectDisplayID resolvedPrimary =
	    (primaryDisplay != kCGNullDirectDisplay && !mac_vdisplay_is_removed(primaryDisplay) &&
	     CGDisplayIsActive(primaryDisplay))
	        ? primaryDisplay
	        : CGMainDisplayID();
	if (resolvedPrimary == kCGNullDirectDisplay)
		return FALSE;

	NSUInteger primaryEntryIdx = NSNotFound;
	for (NSUInteger i = 0; i < self.entries.count; i++)
	{
		if (self.entries[i].displayID == resolvedPrimary)
		{
			primaryEntryIdx = i;
			break;
		}
	}
	BOOL primaryIsVirtual = (primaryEntryIdx != NSNotFound);
	if (primaryIsVirtual && primaryEntryIdx != 0)
	{
		MacVDisplayEntry* p = self.entries[primaryEntryIdx];
		[self.entries removeObjectAtIndex:primaryEntryIdx];
		[self.entries insertObject:p atIndex:0];
	}
	NSUInteger entryOffset = primaryIsVirtual ? 1 : 0;

	UINT32 effectiveCount = (count > RDP_MAX_MONITORS) ? RDP_MAX_MONITORS : count;
	UINT32 primaryIndex = 0;
	BOOL foundPrimary = FALSE;
	for (UINT32 i = 0; i < effectiveCount; i++)
	{
		if (specs[i].width == 0 || specs[i].height == 0)
			return FALSE;
		if (!foundPrimary && specs[i].primary)
		{
			primaryIndex = i;
			foundPrimary = TRUE;
		}
	}

	RdpMonitorSpec virtualSpecs[RDP_MAX_MONITORS];
	UINT32 virtualCount = 0;
	for (UINT32 i = 0; i < effectiveCount; i++)
	{
		if (i == primaryIndex)
			continue;
		virtualSpecs[virtualCount++] = specs[i];
	}

	MacVDisplayClasses classes = { Nil, Nil, Nil, Nil };
	if (virtualCount == 0)
	{
		CGDirectDisplayID removedIds[RDP_MAX_MONITORS];
		UINT32 removedCount = 0;

		@autoreleasepool
		{
			if (primaryIsVirtual)
			{
				while (self.entries.count > 1)
				{
					MacVDisplayEntry* last = self.entries.lastObject;
					if (last && last.displayID != kCGNullDirectDisplay)
					{
						mac_vdisplay_mark_removed(last.displayID);
						if (removedCount < RDP_MAX_MONITORS)
							removedIds[removedCount++] = last.displayID;
					}
					[self.entries removeLastObject];
				}
				MacVDisplayEntry* primaryEntry = self.entries[0];
				UINT32 pW = specs[primaryIndex].width;
				UINT32 pH = specs[primaryIndex].height;
				if ((primaryEntry.width != pW || primaryEntry.height != pH) &&
				    pW <= primaryEntry.maxWidth && pH <= primaryEntry.maxHeight &&
				    mac_vdisplay_load_classes(&classes))
				{
					if ([self applyResolution:pW
					                   height:pH
					                toDisplay:primaryEntry.display
					                  classes:&classes])
					{
						primaryEntry.width = pW;
						primaryEntry.height = pH;
					}
				}
			}
			else
			{
				for (MacVDisplayEntry* e in self.entries)
				{
					if (e.displayID != kCGNullDirectDisplay && removedCount < RDP_MAX_MONITORS)
						removedIds[removedCount++] = e.displayID;
				}
				[self clear];
			}
		}

		/* Give WindowServer a brief moment to tear down removed virtual displays without stalling on stale CGGetActiveDisplayList. */
		if (removedCount > 0)
			usleep(250000);
		return mac_vdisplay_wait_for_active(&resolvedPrimary, 1, MAC_VDISPLAY_WAIT_TIMEOUT_MS);
	}

	if (!mac_vdisplay_load_classes(&classes))
		return FALSE;

	if (primaryIsVirtual)
	{
		MacVDisplayEntry* primaryEntry = self.entries[0];
		UINT32 pW = specs[primaryIndex].width;
		UINT32 pH = specs[primaryIndex].height;
		if ((primaryEntry.width != pW || primaryEntry.height != pH) &&
		    pW <= primaryEntry.maxWidth && pH <= primaryEntry.maxHeight)
		{
			if ([self applyResolution:pW
			                   height:pH
			                toDisplay:primaryEntry.display
			                  classes:&classes])
			{
				primaryEntry.width = pW;
				primaryEntry.height = pH;
			}
		}
	}

	CGDirectDisplayID removedIds[RDP_MAX_MONITORS];
	UINT32 removedCount = 0;
	@autoreleasepool
	{
		while (self.entries.count > entryOffset + virtualCount)
		{
			MacVDisplayEntry* last = self.entries.lastObject;
			if (last && last.displayID != kCGNullDirectDisplay)
			{
				mac_vdisplay_mark_removed(last.displayID);
				if (removedCount < RDP_MAX_MONITORS)
					removedIds[removedCount++] = last.displayID;
			}
			[self.entries removeLastObject];
		}
	}

	for (UINT32 i = 0; i < virtualCount; i++)
	{
		UINT32 targetW = virtualSpecs[i].width;
		UINT32 targetH = virtualSpecs[i].height;
		NSUInteger entryIdx = entryOffset + i;

		if (entryIdx < self.entries.count)
		{
			MacVDisplayEntry* existing = self.entries[entryIdx];
			BOOL reused = FALSE;

			if (existing.display && existing.displayID != kCGNullDirectDisplay &&
			    existing.displayID != resolvedPrimary)
			{
				if (existing.width == targetW && existing.height == targetH)
				{
					reused = TRUE;
				}
				else if (targetW <= existing.maxWidth && targetH <= existing.maxHeight)
				{
					if ([self applyResolution:targetW
					                   height:targetH
					                toDisplay:existing.display
					                  classes:&classes])
					{
						existing.width = targetW;
						existing.height = targetH;
						reused = TRUE;
					}
				}
			}

			if (reused)
			{
				/* it is alive: undo a mark left by a capture that kept failing */
				mac_vdisplay_unmark_removed(existing.displayID);
				continue;
			}

			MacVDisplayEntry* replacement = [self createEntryWithWidth:targetW
			                                                    height:targetH
			                                                    serial:[self nextAvailableSerial]
			                                                   classes:&classes];
			if (!replacement)
				return FALSE;

			self.entries[entryIdx] = replacement;
		}
		else
		{
			MacVDisplayEntry* created = [self createEntryWithWidth:targetW
			                                                height:targetH
			                                                serial:[self nextAvailableSerial]
			                                               classes:&classes];
			if (!created)
				return FALSE;

			[self.entries addObject:created];
		}
	}

	CGDirectDisplayID virtualIds[RDP_MAX_MONITORS];
	for (UINT32 i = 0; i < virtualCount; i++)
		virtualIds[i] = self.entries[entryOffset + i].displayID;

	if (removedCount > 0)
		usleep(250000);

	BOOL primaryLost = FALSE;
	if (!primaryIsVirtual)
	{
		const MacVDisplaySettle settle = mac_vdisplay_wait_settled(
		    resolvedPrimary, virtualIds, virtualCount, MAC_VDISPLAY_WAIT_TIMEOUT_MS);
		if (settle == MAC_VDISPLAY_TIMEOUT)
			return FALSE;
		primaryLost = (settle == MAC_VDISPLAY_PRIMARY_LOST);
	}

	/* macOS took the physical display offline: the first virtual display becomes the primary
	 * and another one is created for the monitor it stood for. */
	if (primaryLost)
	{
		primaryIsVirtual = TRUE;
		entryOffset = 1;
		resolvedPrimary = self.entries[0].displayID;

		MacVDisplayEntry* primaryEntry = self.entries[0];
		UINT32 pW = specs[primaryIndex].width;
		UINT32 pH = specs[primaryIndex].height;
		if ((primaryEntry.width != pW || primaryEntry.height != pH) &&
		    pW <= primaryEntry.maxWidth && pH <= primaryEntry.maxHeight)
		{
			if ([self applyResolution:pW
			                   height:pH
			                toDisplay:primaryEntry.display
			                  classes:&classes])
			{
				primaryEntry.width = pW;
				primaryEntry.height = pH;
			}
		}

		for (UINT32 i = 0; i < virtualCount; i++)
		{
			UINT32 targetW = virtualSpecs[i].width;
			UINT32 targetH = virtualSpecs[i].height;
			NSUInteger entryIdx = entryOffset + i;

			if (entryIdx < self.entries.count)
			{
				MacVDisplayEntry* existing = self.entries[entryIdx];
				if ((existing.width != targetW || existing.height != targetH) &&
				    targetW <= existing.maxWidth && targetH <= existing.maxHeight)
				{
					if ([self applyResolution:targetW
					                   height:targetH
					                toDisplay:existing.display
					                  classes:&classes])
					{
						existing.width = targetW;
						existing.height = targetH;
					}
				}
			}
			else
			{
				MacVDisplayEntry* created = [self createEntryWithWidth:targetW
				                                                height:targetH
				                                                serial:[self nextAvailableSerial]
				                                               classes:&classes];
				if (!created)
					return FALSE;

				[self.entries addObject:created];
			}
		}
	}

	CGDirectDisplayID expectedIds[RDP_MAX_MONITORS];
	expectedIds[0] = resolvedPrimary;
	for (UINT32 i = 0; i < virtualCount; i++)
		expectedIds[i + 1] = self.entries[entryOffset + i].displayID;

	if (!mac_vdisplay_wait_for_active(expectedIds, virtualCount + 1, MAC_VDISPLAY_WAIT_TIMEOUT_MS))
		return FALSE;

	if (![self configureOriginsWithPrimaryID:resolvedPrimary
	                             primarySpec:&specs[primaryIndex]
	                           virtualSpecs:virtualSpecs
	                            virtualCount:virtualCount
	                             entryOffset:entryOffset])
		return FALSE;

	return mac_vdisplay_wait_for_active(expectedIds, virtualCount + 1,
	                                    MAC_VDISPLAY_FINAL_TIMEOUT_MS);
}

@end

MacVDisplayMgr* mac_vdisplay_new(void)
{
	@autoreleasepool
	{
		MacVDisplayManager* obj = [[MacVDisplayManager alloc] init];
		if (!obj)
			return NULL;
		return (MacVDisplayMgr*)CFBridgingRetain(obj);
	}
}

void mac_vdisplay_free(MacVDisplayMgr* mgr)
{
	if (!mgr)
		return;

	@autoreleasepool
	{
		MacVDisplayManager* obj = (MacVDisplayManager*)CFBridgingRelease((void*)mgr);
		[obj clear];
	}
}

BOOL mac_vdisplay_sync(MacVDisplayMgr* mgr, const RdpMonitorSpec* specs, UINT32 count,
                       CGDirectDisplayID primaryDisplay)
{
	if (!mgr)
		return FALSE;

	@autoreleasepool
	{
		MacVDisplayManager* obj = (__bridge MacVDisplayManager*)(void*)mgr;
		return [obj syncWithSpecs:specs count:count primaryDisplay:primaryDisplay];
	}
}

void mac_vdisplay_clear(MacVDisplayMgr* mgr)
{
	if (!mgr)
		return;

	@autoreleasepool
	{
		MacVDisplayManager* obj = (__bridge MacVDisplayManager*)(void*)mgr;
		[obj clear];
	}
}
