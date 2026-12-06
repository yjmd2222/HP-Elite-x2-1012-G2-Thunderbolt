//
//  kern_xhc2hold.cpp
//  XHC2Hold
//
//  Keep the Alpine Ridge TB xHCI (XHC2, 8086:15db) driver alive across a USB-C (non-TB) hot-unplug.
//
//  Why (Ventura 22H730 kernel collection RE): on unplug the AR xHCI disappears
//  (config/MMIO read 0xFFFFFFFF). AppleUSBXHCIPCI::regRead32 then raises hardwareException(0x80), and a failed
//  AppleUSBXHCI::lowerOnePowerStateTo (halt/save timeout on a vanished controller) raises hardwareException(2/4/0x10)
//  and returns kIOReturnDeviceError (0xe00002e9). AppleUSBHostController::hardwareException marks the controller
//  shut down (+0x408) and hardwareExceptionThreadCallGated logs "unrecoverable" -> the instance is dead for good,
//  and a fresh AppleUSBXHCIAR::start on the re-appeared controller fails ("unexpected PAGESIZE 0xfffff000").
//
//  2.0.17: Classify sleep entry as empty when the last poll read VID 0xFFFFFFFF, even if MODU is
//  stale at 1 (00:28 attach-during-sleep run). During an empty-at-entry cycle, hold every XHC2
//  exception and report failed lowers as success until the post-wake recovery finishes, even if
//  USB-C is attached during sleep and MODU becomes 1. Attached-at-entry cycles are unchanged.
//  2.0.16: On an unplugged-at-entry cycle, a readable PCI ID during wake can precede usable
//  controller registers. Hold XHC2's 0x80 until recovery and verify a native raise before skipping it.
//  2.0.15: After an attached sleep, defer XHC2's fatal 0x80 during wake until ACPI reports the
//  current USB mode. Arm recovery if unplugged in sleep, otherwise forward the exception to Apple.
//  2.0.14: Arm XHC2Hold at system sleep only when the last ACPI MODU sample says USB is unplugged.
//  Apply holds during that sleep/wake and recover only the first post-wake return of the controller.
//  2.0.13: A reappeared controller can be halted while macOS still reports state 3. Check the
//  hardware before deciding how to resume. If PM already reports 3 after the cold raise, invoke
//  Apple's raise(3) under the same gate to enable the secondary interrupters.
//  2.0.12: Use the live physical BAR for the gated probe and report which restart step failed.
//  2.0.11: On 22H730 AR::reset already initializes all three interrupters. The 2.0.10 ring errors were
//  logged by the PM thread before the manual raise(2). Initialize the halted controller under its
//  work-loop gate before makeUsable() advances the controller to state 3 or the root ports are cycled.
//  Keep the cold reset and discard of stale state from 2.0.10. Record the live rings around the raise.
//  2.0.8: 2.0.7 panicked (22:45, `invalid commandSleep while not holding the gate`): raiseOnePowerStateTo(2) sends a
//  command-ring no-op that commandSleeps, so it must run inside the driver's work-loop gate. Call it through an
//  IOCommandGate on gDriver->getWorkLoop() with runAction (same lock PM holds in setPowerStateGated).
//  2.0.7: 2.0.6 regs (22:26): after revival USBCMD 0 (Run/Stop 0), USBSTS 0x11 (HCH + PCD), PORTSC1 0x0e0206e1 (CCS 1,
//  PP 1, CSC pending): the hub IS detected but the controller was never started. Controller init (HCRST/run) only
//  happens in AppleUSBXHCI::raiseOnePowerStateTo(2) (raise to 1/3 returns 0 without touching HW), and
//  that raise failed at wake while the function was absent; makeUsable only went 2->3. Now, if USBCMD.RS 0 and
//  USBSTS.HCH 1 after the revival, call the original AR raiseOnePowerStateTo(2) once and log result + registers.
//  2.0.6: read-only xHCI register dump (USBCMD, USBSTS, CONFIG, PORTSC1-4) right after the port re-power and 3 s later
//  (XHC2Hold-Regs), to see why the revived ports never detect the hub (2.0.5 22:13: port-status 256/0, PORTSC 0).
//  2.0.5: 2.0.4's injected recovery powered the controller down (RTPC(0) -> DSB2 _PS3 cuts USB power) and killed it.
//  Back to 2.0.3's path (makeUsable only), then re-power just the root-hub port objects that failed at wake
//  (HS01/SS01 'powerOn: deadline passed, PORTSC 0'): changePowerStateTo(0) then makeUsable() on each port,
//  logging port-status (XHC2Hold-Ports).
//  2.0.4: 2.0.3 test 21:53: XHCI_CONNECT was already set on the plug (Apple's CM sets it); the dead ports come from the
//  wake-time port powerOn failing while the function was absent (PORTSC 0), and nothing re-powers them after the
//  revival. After makeUsable, run the controller's own recovery (original hardwareException(0x100), the path a
//  normal attached wake takes) so the controller is reset and the root-hub ports re-powered.
//  2.0.3: 2.0.2 revived the driver (ps 3, MMIO ok) but both ports showed PORTSC 0 ("powerOn: deadline passed"):
//  the xHCI was not connected to the Type-C port. An empty-port S3 clears the host router LC LINK_REQ (0x113+0xad)
//  bit31 XHCI_CONNECT (2026-12-05 20:17), which Linux's SW CM sets to connect the internal xHCI to the port
//  (lc.c tb_lc_xhci_connect). Set it via IOThunderboltController::configWriteDWord after _PS0, before re-init.
//  2.0.2: 2.0.1 test 21:40: the restored BAR0 did not survive _PS0/PCED (probe saw BAR0 0 for 3 s), makeUsable then
//  killed the driver. Order is now: _PS0 first, wait for VID, then restore + saveDeviceState, verify BAR0 and MMIO,
//  and only then re-init; if BAR0/MMIO never come back, do nothing (driver stays parked) and retry on the next back.
//  2.0.1: after _PS0 the MMIO probe read all ones once (21:34 test) and the back path gave up; now retry the probe
//  up to 3 s (log PMCSR), force D0 if needed, and run the re-init even if MMIO still reads dead.
//  2.0.0 (2026-12-05, empty-port S3 wake): with the port empty the Ridge keeps its
//  xHCI unpowered after S3 (function reads all ones until a USB device connects), so the driver's wake re-init fails
//  and the instance dies. Based on 1.2.6: swallow the exceptions / failed lower while the function is absent; a
//  driver raise counts as "wake handled" only if it succeeded with the function present (the failed raises during an
//  empty wake no longer suppress the back path); when the function comes back on a plug: restore our config
//  snapshot (+DSB2 windows), saveDeviceState, then evaluate XHC2._PS0 (PCED: USB force power, DSB2 link, wait for
//  the function; 1.2.6 never got a _PS0 after IOPCIFamily's _PS3) before makeUsable / hwexc(0x100) recovery.
//
//  What: on XHC2 only, while the controller is absent (VID reads 0xFFFFFFFF, or ACPI XHC2.MODU == 0), swallow
//  hardwareException and turn the failed lower-power transition into success. The same driver instance is then
//  re-initialised by the normal raise path when the cable comes back (kUSBSleepSupported false = full re-init),
//  like the boot-state replug that already works.
//

#include <Headers/kern_api.hpp>
#include <Headers/kern_util.hpp>
#include <IOKit/IOService.h>
#include <IOKit/IOWorkLoop.h>
#include <IOKit/IOCommandGate.h>
#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/RootDomain.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <IOKit/acpi/IOACPIPlatformDevice.h>
#include <kern/thread_call.h>
#include <kern/clock.h>

#include "kern_xhc2hold.hpp"

class IOThunderboltController : public IOService {
public:
	IOReturn configReadDWord(UInt64 route, UInt32 port, UInt32 space, UInt32 off, UInt32 *out);
	IOReturn configWriteDWord(UInt64 route, UInt32 port, UInt32 space, UInt32 off, UInt32 val);
};

// 2.0.3: host router (route 0) space 2 port 0, LC block of the Type-C port at 0x113 (cap_lc 0xFF + 0x14).
static void lcXhciConnect(char *out, size_t outLen) {
	OSDictionary *m = IOService::serviceMatching("IOThunderboltController");
	OSIterator *it = m ? IOService::getMatchingServices(m) : nullptr;
	OSSafeReleaseNULL(m);
	IOService *c = nullptr;
	if (it) { c = OSDynamicCast(IOService, it->getNextObject()); if (c) c->retain(); it->release(); }
	if (!c) { snprintf(out, outLen, "lc: no controller"); return; }
	auto tc = reinterpret_cast<IOThunderboltController *>(c);
	UInt32 id = 0, v = 0, v2 = 0, cs = 0; IOReturn w = kIOReturnNotReady;
	if (tc->configReadDWord(0, 0, 2, 0, &id) == kIOReturnSuccess && id == 0x15da8086 &&
	    tc->configReadDWord(0, 0, 2, 0x113 + 0xad, &v) == kIOReturnSuccess) {
		tc->configReadDWord(0, 0, 2, 0x113 + 0x2a, &cs);
		if (!(v & 0x80000000U)) w = tc->configWriteDWord(0, 0, 2, 0x113 + 0xad, v | 0x80000000U); else w = kIOReturnSuccess;
		tc->configReadDWord(0, 0, 2, 0x113 + 0xad, &v2);
	}
	snprintf(out, outLen, "lc: id %08x CS_42 %08x LINK_REQ %08x -> 0x%x -> %08x", id, cs, v, w, v2);
	c->release();
}

static XHC2HoldPlugin *callbackXH = nullptr;

static const char *kextPathUSBHost[] { "/System/Library/Extensions/IOUSBHostFamily.kext/Contents/MacOS/IOUSBHostFamily" };
static const char *kextPathXHCIPCI[] { "/System/Library/Extensions/IOUSBHostFamily.kext/Contents/PlugIns/AppleUSBXHCIPCI.kext/Contents/MacOS/AppleUSBXHCIPCI" };

// AppleUSBXHCIAR (AppleUSBXHCIPCI kext) overrides lower/raiseOnePowerStateTo; hook the AR methods themselves.
enum { kUSBHost = 0, kXHCI = 1 };
static KernelPatcher::KextInfo kextList[] {
	{ "com.apple.iokit.IOUSBHostFamily", kextPathUSBHost, 1, {true}, {}, KernelPatcher::KextInfo::Unloaded },
	{ "com.apple.driver.usb.AppleUSBXHCIPCI", kextPathXHCIPCI, 1, {true}, {}, KernelPatcher::KextInfo::Unloaded },
};

static const uint32_t kTBXhciVidDid = 0x15db8086;

// Visible state (early-boot Lilu logs get lost): IOResources gets XHC2Hold-Route-*, the XHC2 nub gets counters.
static volatile UInt32 gCalls[8];   // hwexc any, hwexc xhc2, swallowed, lower xhc2, lower forced ok, raise xhc2, kicks, kick polls

// 1.2: continuous poll of XHC2 once the driver is known (first lower/raise hook call). On every gone -> back
// transition: put back OUR snapshot of the healthy config (the re-appeared function comes back with BAR0 0, CMD 0 —
// XHC2Revive v6, and 1.1.0 test 14:13: raise "succeeded" against it, nothing enumerated), then make the driver
// re-initialise: makeUsable() if it is below its max power state, else the controller's own "power lost"
// recovery (hardwareException 0x100 -> "attempting recovery" = changePowerStateToPriv cycle).
static IOService *gDriver = nullptr;      // retained AppleUSBXHCIAR instance
static bool gWasGone = false;
// 1.2.1: a raise while XHC2 was "gone" = the driver handled it (sleep/wake). Then do nothing (1.2.0 injected a
// recovery on top of the wake recovery at 14:20:58 -> "unrecoverable: exception 0x8").
static volatile UInt32 gRaiseSeq = 0;   // 2.0.0: successful raises with the function present only
static UInt32 gGoneRaiseSeq = 0;
// The low bits hold the phase and one deferred exception. Higher bits identify the sleep cycle.
enum : UInt32 {
	kIdle, kSleepingEmpty, kWokeEmpty, kSleepingAttached, kWakingAttached, kCheckAttachedWake,
	kPhaseMask = 7, kDeferredException = 8, kEmptyAtEntry = 16, kCycleStride = 32,
};
static UInt32 gSleepCycle = kIdle;
static UInt32 gPublishedSleepCycle = 0xFFFFFFFF;
static int gLastModu = -1;
static UInt32 gLastVid = 0;   // 2.0.17: last polled config VID, read at sleep entry
static IONotifier *gSleepNotifier = nullptr;

static UInt32 sleepCycle() {
	return __atomic_load_n(&gSleepCycle, __ATOMIC_ACQUIRE);
}

static UInt32 cycleBase(UInt32 cycle) {
	return cycle & ~(kCycleStride - 1);
}

static bool changeSleepCycle(UInt32 &cycle, UInt32 next) {
	return __atomic_compare_exchange_n(&gSleepCycle, &cycle, next, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
}

static void finishSleepCycle(UInt32 cycle) {
	changeSleepCycle(cycle, cycleBase(cycle));
}

static bool holdingEmptyPort(UInt32 cycle) {
	UInt32 phase = cycle & kPhaseMask;
	return phase == kSleepingEmpty || phase == kWokeEmpty;
}

static void noteUnpluggedDuringWake(int modu) {
	if (modu != 0) return;
	UInt32 cycle = sleepCycle();
	UInt32 base = cycleBase(cycle);
	while (cycleBase(cycle) == base) {
		UInt32 phase = cycle & kPhaseMask;
		if (phase != kWakingAttached && phase != kCheckAttachedWake) return;
		UInt32 empty = phase == kWakingAttached ? kSleepingEmpty : kWokeEmpty;
		if (changeSleepCycle(cycle, base | empty)) {
			SYSLOG("XHC2HOLD", "armed on resume after USB-C unplug during sleep");
			return;
		}
	}
}

static IOReturn sleepMessage(void *, void *, UInt32 type, IOService *, void *, vm_size_t) {
	UInt32 cycle = sleepCycle();
	UInt32 base = cycleBase(cycle);
	if (type == kIOMessageSystemWillSleep) {
		int modu = __atomic_load_n(&gLastModu, __ATOMIC_ACQUIRE);
		UInt32 vid = __atomic_load_n(&gLastVid, __ATOMIC_ACQUIRE);
		// MODU can stay 1 after the function vanishes (2026-12-06 00:26), so an absent function also means empty.
		bool empty = modu == 0 || (modu != -1 && vid == 0xFFFFFFFF);
		UInt32 phase = empty ? kSleepingEmpty : modu == 1 ? kSleepingAttached : kIdle;
		UInt32 entry = empty ? kEmptyAtEntry : 0U;
		__atomic_store_n(&gSleepCycle, (base + kCycleStride) | phase | entry, __ATOMIC_RELEASE);
		SYSLOG("XHC2HOLD", "system sleep MODU %d VID 0x%08x hold %d", modu, vid, empty);
	} else if (type == kIOMessageSystemWillPowerOn && (cycle & kPhaseMask) == kSleepingAttached) {
		changeSleepCycle(cycle, base | kWakingAttached);
	} else if (type == kIOMessageSystemHasPoweredOn) {
		while (cycleBase(cycle) == base) {
			UInt32 phase = cycle & kPhaseMask;
			UInt32 next;
			if (phase == kSleepingEmpty) next = kWokeEmpty | (cycle & kEmptyAtEntry);
			else if (phase == kWakingAttached || phase == kSleepingAttached)
				next = kCheckAttachedWake | (cycle & kDeferredException);
			else break;
			if (changeSleepCycle(cycle, base | next)) break;
		}
	} else if (type == kIOMessageSystemWillNotSleep) {
		finishSleepCycle(cycle);
	}
	return kIOReturnSuccess;
}

static UInt32 gBackTicks = 0;
static UInt32 gParkTries = 0;   // 2.0.2: back-path retries while MMIO stays dead
static thread_call_t gPoll = nullptr;
static bool gHaveSnap = false;
static UInt32 gSnap[64];
static UInt8 gMsiOff = 0;
static void pollTick(thread_call_param_t, thread_call_param_t);
static void armPoll() {
	if (!gPoll) return;
	uint64_t dl; clock_interval_to_deadline(500, kMillisecondScale, &dl);
	thread_call_enter_delayed(gPoll, dl);
}
static void captureDriver(void *that) {
	if (gDriver) return;
	auto svc = static_cast<IOService *>(that);
	svc->retain();
	gDriver = svc;
	armPoll();
}
static char gRouteHw[48] = "not attempted", gRoutePw[48] = "not attempted";
static void publishRoute(const char *key, const char *val) {
	if (auto res = IORegistryEntry::fromPath("/IOResources", gIOServicePlane)) { res->setProperty(key, val); res->release(); }
}
static void publishLater(thread_call_param_t, thread_call_param_t) {
	publishRoute("XHC2Hold-Route-hardwareException", gRouteHw);
	publishRoute("XHC2Hold-Route-lowerRaise", gRoutePw);
	publishRoute("XHC2Hold-Init", gSleepNotifier ? "sleep notifier registered" : "sleep notifier unavailable");
}
static void publishCounts(IOPCIDevice *pci, const char *last) {
	if (!pci) return;
	UInt32 v[8]; for (int i = 0; i < 8; i++) v[i] = gCalls[i];
	if (auto d = OSData::withBytes(v, sizeof(v))) { pci->setProperty("XHC2Hold-Counts", d); d->release(); }
	if (last) pci->setProperty("XHC2Hold-Last", last);
}

// The PCI nub of a host controller instance, if it is the AR TB xHCI.
static IOPCIDevice *tbXhciNub(void *that) {
	auto svc = static_cast<IOService *>(that);
	auto pci = OSDynamicCast(IOPCIDevice, svc->getProvider());
	if (!pci) return nullptr;
	// Registry ids, not a config read: config space is gone exactly when we need this.
	auto ven = OSDynamicCast(OSData, pci->getProperty("vendor-id"));
	auto dev = OSDynamicCast(OSData, pci->getProperty("device-id"));
	if (!ven || !dev || ven->getLength() < 2 || dev->getLength() < 2) return nullptr;
	uint32_t id = *(const uint16_t *)ven->getBytesNoCopy() | ((uint32_t)*(const uint16_t *)dev->getBytesNoCopy() << 16);
	return id == kTBXhciVidDid ? pci : nullptr;
}

// Controller absent: config VID all-ones, or the ACPI USB-C mode flag says no USB device.
static bool controllerGone(IOPCIDevice *pci, uint32_t *vidOut, int *moduOut) {
	uint32_t vid = pci->configRead32(0);
	int modu = -1;
	if (auto acpi = OSDynamicCast(IOACPIPlatformDevice, pci->getProperty("acpi-device"))) {
		UInt32 v = 0;
		if (acpi->evaluateInteger("MODU", &v) == kIOReturnSuccess) modu = (int)v;
	}
	if (vidOut) *vidOut = vid;
	if (moduOut) *moduOut = modu;
	return vid == 0xFFFFFFFF || modu == 0;
}

bool XHC2HoldPlugin::init() {
	// Only these kernel families have a verified AppleUSBXHCI recovery layout.
	const auto kernel = getKernelVersion();
	if (kernel != KernelVersion::Ventura &&
	    (kernel != KernelVersion::Tahoe || getKernelMinorVersion() != 6)) {
		SYSLOG("XHC2HOLD", "unsupported AppleUSBXHCI recovery layout");
		return false;
	}

	callbackXH = this;
	gPoll = thread_call_allocate(pollTick, nullptr);
	if (gPoll) gSleepNotifier = registerPrioritySleepWakeInterest(sleepMessage, this);
	if (auto tc = thread_call_allocate(publishLater, nullptr)) {
		uint64_t dl; clock_interval_to_deadline(30, kSecondScale, &dl);
		thread_call_enter_delayed(tc, dl);
	}
	lilu.onKextLoadForce(kextList, arrsize(kextList),
	[](void *user, KernelPatcher &patcher, size_t index, mach_vm_address_t address, size_t size) {
		callbackXH->processKext(patcher, index, address, size);
	}, this);
	return true;
}

void XHC2HoldPlugin::deinit() {
	if (gSleepNotifier) {
		gSleepNotifier->remove();
		gSleepNotifier = nullptr;
	}
}

void XHC2HoldPlugin::hardwareExceptionHook(void *that, uint32_t type) {
	OSIncrementAtomic((volatile SInt32 *)&gCalls[0]);
	// May run from a register read in any context (the original disables interrupts + takes a spinlock), so only a
	// config read here, no ACPI evaluation.
	if (auto pci = tbXhciNub(that)) {
		OSIncrementAtomic((volatile SInt32 *)&gCalls[1]);
		uint32_t vid = pci->configRead32(0);
		UInt32 cycle = sleepCycle();
		UInt32 base = cycleBase(cycle);
		// MODU can lag the native error on wake. Resolve it in the poll thread, outside this hook.
		while (type == 0x80 && cycleBase(cycle) == base) {
			UInt32 phase = cycle & kPhaseMask;
			if (phase != kWakingAttached && phase != kCheckAttachedWake) break;
			bool first = !(cycle & kDeferredException);
			if (changeSleepCycle(cycle, cycle | kDeferredException)) {
				if (first) SYSLOG("XHC2HOLD", "deferred hardwareException(0x80) during attached wake");
				return;
			}
		}
		bool pendingEmptyWake = (cycle & kEmptyAtEntry) != 0;
		if (holdingEmptyPort(cycle) && (vid == 0xFFFFFFFF || pendingEmptyWake)) {
			OSIncrementAtomic((volatile SInt32 *)&gCalls[2]);
			SYSLOG("XHC2HOLD", "held hardwareException(0x%x) on XHC2, VID 0x%08x", type, vid);
			return;
		}
		SYSLOG("XHC2HOLD", "passing hardwareException(0x%x) on XHC2 (VID 0x%08x)", type, vid);
	}
	FunctionCast(hardwareExceptionHook, callbackXH->orgHardwareException)(that, type);
}

IOReturn XHC2HoldPlugin::lowerOnePowerStateToHook(void *that, unsigned long state) {
	IOReturn r = FunctionCast(lowerOnePowerStateToHook, callbackXH->orgLowerOnePowerStateTo)(that, state);
	if (auto pci = tbXhciNub(that)) {
		uint32_t vid; int modu;
		bool gone = controllerGone(pci, &vid, &modu);
		noteUnpluggedDuringWake(modu);
		OSIncrementAtomic((volatile SInt32 *)&gCalls[3]);
		SYSLOG("XHC2HOLD", "XHC2 lowerOnePowerStateTo(%lu) -> 0x%08x (VID 0x%08x MODU %d)", state, r, vid, modu);
		UInt32 lowerCycle = sleepCycle();
		bool hold = r != kIOReturnSuccess && holdingEmptyPort(lowerCycle) && (gone || (lowerCycle & kEmptyAtEntry));
		char buf[96];
		snprintf(buf, sizeof(buf), "lower(%lu) -> 0x%08x VID 0x%08x MODU %d%s", state, r, vid, modu,
		         hold ? " FORCED OK" : "");
		if (hold) {
			OSIncrementAtomic((volatile SInt32 *)&gCalls[4]);
			SYSLOG("XHC2HOLD", "XHC2 gone: report lower to %lu as success", state);
			r = kIOReturnSuccess;
		}
		captureDriver(that);
		publishCounts(pci, buf);
	}
	return r;
}

// 1.2.5: the upstream bridge (DSB2) may lose its windows too when the AR xHCI disappears; then MMIO to XHC2 fails
// even with XHC2's own BARs restored. Snapshot/restore DSB2's command + bus + memory windows as well.
static bool gHaveBrSnap = false;
static UInt32 gBr[16];          // DSB2 config dwords 0x00..0x3C
static IOPCIDevice *bridgeOf(IOPCIDevice *pci) {
	for (IORegistryEntry *e = pci->getParentEntry(gIOServicePlane); e; e = e->getParentEntry(gIOServicePlane))
		if (auto d = OSDynamicCast(IOPCIDevice, e)) return d;
	return nullptr;
}
static UInt32 mmioProbe(IOPCIDevice *pci, UInt32 *pagesize) {
	UInt32 b0 = pci->configRead32(kIOPCIConfigBaseAddress0), b1 = pci->configRead32(kIOPCIConfigBaseAddress1);
	UInt64 pa = (UInt64)(b0 & 0xFFFFFFF0) | (((b0 & 6) == 4) ? ((UInt64)b1 << 32) : 0);
	UInt32 cap = 0xDEADDEAD; *pagesize = 0xDEADDEAD;
	if (!pa || b0 == 0xFFFFFFFF || !(pci->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace)) return cap;
	if (auto md = IOMemoryDescriptor::withPhysicalAddress(pa, 0x100, kIODirectionInOut)) {
		if (auto map = md->map(kIOMapInhibitCache)) {
			volatile UInt32 *m = (volatile UInt32 *)map->getVirtualAddress();
			cap = m[0];
			UInt32 cl = cap & 0xFF;
			if (cl && cl < 0xF0) *pagesize = m[(cl + 8) / 4];
			map->release();
		}
		md->release();
	}
	return cap;
}


// Sample the controller and all three runtime interrupter sets from the restored BAR.
struct XhciRegisters {
	UInt32 command = 0xFFFFFFFF;
	UInt32 status = 0xFFFFFFFF;
	char description[340] {};
};

static void xhciRegs(IOPCIDevice *pci, XhciRegisters &regs) {
	UInt32 bar0 = pci->configRead32(kIOPCIConfigBaseAddress0);
	UInt64 address = bar0 & 0xFFFFFFF0;
	if ((bar0 & 6) == 4) address |= (UInt64)pci->configRead32(kIOPCIConfigBaseAddress1) << 32;
	snprintf(regs.description, sizeof(regs.description), "BAR0 %08x unavailable", bar0);
	if (bar0 == 0xFFFFFFFF || !address || !(pci->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace)) return;

	IOByteCount length = 0x1000;
	if (auto resource = pci->getDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0)) {
		// Use the enumerated resource size only to extend the read-only runtime register snapshot.
		if (resource->getPhysicalAddress() == address && resource->getLength() > length)
			length = resource->getLength() < 0x10000 ? resource->getLength() : 0x10000;
	}
	auto memory = IOMemoryDescriptor::withPhysicalAddress(address, length, kIODirectionInOut);
	auto map = memory ? memory->map(kIOMapInhibitCache) : nullptr;
	OSSafeReleaseNULL(memory);
	if (!map) return;
	const auto *mmio = reinterpret_cast<volatile const UInt32 *>(map->getVirtualAddress());
	UInt32 cap = mmio[0], capLength = cap & 0xFF;
	if (cap != 0xFFFFFFFF && capLength >= 0x20 && (capLength & 3) == 0) {
		const auto *op = mmio + capLength / 4;
		regs.command = op[0];
		regs.status = op[1];
		UInt32 runtime = mmio[6] & ~0x1FU;
		snprintf(regs.description, sizeof(regs.description), "USBCMD %08x USBSTS %08x PORTSC %08x %08x RTSOFF %08x",
		         regs.command, regs.status, op[0x400 / 4], op[0x420 / 4], runtime);
		if (runtime >= capLength && (UInt64)runtime + 0x80 <= map->getLength()) {
			for (unsigned i = 0; i < 3; i++) {
				const auto *irq = mmio + (runtime + 0x20 + i * 0x20) / 4;
				char ring[76];
				snprintf(ring, sizeof(ring), " I%u %08x/%08x%08x/%08x%08x",
				         i, irq[2], irq[5], irq[4], irq[7], irq[6]);
				strlcat(regs.description, ring, sizeof(regs.description));
			}
		}
	} else {
		snprintf(regs.description, sizeof(regs.description), "CAP %08x (unavailable)", cap);
	}
	map->release();
}

static bool controllerRunning(const XhciRegisters &regs) {
	return regs.command != 0xFFFFFFFF && regs.status != 0xFFFFFFFF &&
	       (regs.command & 1) && !(regs.status & 1);
}

static bool nativeControllerRunning(IOPCIDevice *pci) {
	XhciRegisters regs;
	xhciRegs(pci, regs);
	return controllerRunning(regs);
}

static IOReturn restartHaltedController(OSObject *owner, void *context, void *didRestart, void *sleepToken, void *) {
	auto &step = *static_cast<const char **>(context);
	auto &restarted = *static_cast<bool *>(didRestart);
	step = "empty-port recovery superseded";
	if (sleepCycle() != *static_cast<const UInt32 *>(sleepToken)) return kIOReturnNotReady;
	step = "XHC2 absent";
	auto pci = tbXhciNub(owner);
	if (!pci || pci->configRead32(0) != kTBXhciVidDid) return kIOReturnNotReady;

	XhciRegisters before, after;
	pci->removeProperty("XHC2Hold-Regs-AfterRaise");
	pci->removeProperty("XHC2Hold-Regs-AfterPorts");
	xhciRegs(pci, before);
	pci->setProperty("XHC2Hold-Regs-BeforeRaise", before.description);
	step = "operational registers unreadable";
	if (before.command == 0xFFFFFFFF || before.status == 0xFFFFFFFF) return kIOReturnNotReady;
	if (controllerRunning(before)) {
		step = "controller already running";
		return kIOReturnSuccess;
	}
	step = "controller not halted";
	if ((before.command & 1) || !(before.status & 1)) return kIOReturnNotReady;
	step = "original raise unavailable";
	if (!callbackXH->orgRaiseOnePowerStateTo) return kIOReturnNotReady;

	// AppleUSBXHCIAR::reset initializes three interrupters on 22H730 and 25G342.
	// AppleUSBXHCI::lowerOnePowerStateTo also clears the saved-state flag.
	const bool tahoe = getKernelVersion() == KernelVersion::Tahoe;
	const size_t interrupterOffset = tahoe ? 0xe40 : 0xd90;
	const size_t savedStateOffset = tahoe ? 0x580 : 0x541;
	static constexpr size_t discardRegistersSlot = 0x128 / sizeof(void *);
	auto bytes = reinterpret_cast<uint8_t *>(owner);
	auto interrupters = reinterpret_cast<OSObject **>(bytes + interrupterOffset);
	for (size_t i = 0; i < 3; ++i) {
		auto irq = interrupters[i];
		const OSMetaClass *meta = irq ? irq->getMetaClass() : nullptr;
		const char *name = meta ? meta->getClassName() : nullptr;
		if (!name || strncmp(name, "AppleUSBXHCIInterrupter", sizeof("AppleUSBXHCIInterrupter") - 1)) {
			step = "unexpected interrupter class";
			pci->setProperty("XHC2Hold-InterrupterClass", name ? name : "missing");
			return kIOReturnNotReady;
		}
	}
	for (size_t i = 0; i < 3; ++i) {
		auto irq = interrupters[i];
		using DiscardRegisters = IOReturn (*)(OSObject *);
		auto vtable = *reinterpret_cast<void ***>(irq);
		reinterpret_cast<DiscardRegisters>(vtable[discardRegistersSlot])(irq);
	}
	bytes[savedStateOffset] = 0;
	step = "Apple raise(2) returned an error";
	IOReturn result = FunctionCast(XHC2HoldPlugin::raiseOnePowerStateToHook,
	                               callbackXH->orgRaiseOnePowerStateTo)(owner, 2);
	xhciRegs(pci, after);
	pci->setProperty("XHC2Hold-Regs-AfterRaise", after.description);
	if (result != kIOReturnSuccess) return result;
	step = "controller did not run after raise";
	if (!controllerRunning(after)) return kIOReturnNotReady;
	if (static_cast<IOService *>(owner)->getPowerState() == 3) {
		step = "Apple raise(3) returned an error";
		result = FunctionCast(XHC2HoldPlugin::raiseOnePowerStateToHook,
		                      callbackXH->orgRaiseOnePowerStateTo)(owner, 3);
		if (result != kIOReturnSuccess) return result;
		step = "controller running after raises 2 and 3";
	} else {
		step = "controller running after raise 2";
	}
	restarted = true;
	return kIOReturnSuccess;
}

static void takeSnapshot(IOPCIDevice *pci) {
	UInt32 v = pci->configRead32(0);
	if (v != kTBXhciVidDid) return;
	UInt16 cmd = pci->configRead16(kIOPCIConfigCommand);
	if ((pci->configRead32(kIOPCIConfigBaseAddress0) & 0xFFFFFFF0) == 0 || !(cmd & kIOPCICommandMemorySpace)) return;
	for (UInt8 i = 0; i < 64; i++) gSnap[i] = pci->configRead32((UInt8)(i * 4));
	gMsiOff = 0;
	pci->findPCICapability(kIOPCIMSICapability, &gMsiOff);
	gHaveSnap = true;
	if (auto br = bridgeOf(pci)) {
		UInt32 c = br->configRead32(0);
		if (c != 0xFFFFFFFF && (br->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace)) {
			for (UInt8 i = 0; i < 16; i++) gBr[i] = br->configRead32((UInt8)(i * 4));
			gHaveBrSnap = true;
		}
	}
}

// BARs, interrupt line, MSI capability, D0, then the command register last.
static void restoreSnapshot(IOPCIDevice *pci) {
	for (UInt8 i = 4; i <= 9; i++) pci->configWrite32((UInt8)(i * 4), gSnap[i]);
	pci->configWrite32(0x3C, gSnap[0x3C / 4]);
	if (gMsiOff) {
		UInt16 ctl = (UInt16)(gSnap[gMsiOff / 4] >> 16);
		pci->configWrite32((UInt8)(gMsiOff + 4), gSnap[(gMsiOff + 4) / 4]);
		if (ctl & 0x80) {
			pci->configWrite32((UInt8)(gMsiOff + 8), gSnap[(gMsiOff + 8) / 4]);
			pci->configWrite16((UInt8)(gMsiOff + 12), (UInt16)gSnap[(gMsiOff + 12) / 4]);
		} else {
			pci->configWrite16((UInt8)(gMsiOff + 8), (UInt16)gSnap[(gMsiOff + 8) / 4]);
		}
		pci->configWrite16((UInt8)(gMsiOff + 2), ctl);
	}
	UInt8 pm = 0;
	if (pci->findPCICapability(kIOPCIPowerManagementCapability, &pm) && pm) {
		UInt16 pmcsr = pci->configRead16((UInt8)(pm + 4));
		if (pmcsr & 3) { pci->configWrite16((UInt8)(pm + 4), (UInt16)(pmcsr & ~3)); IOSleep(10); }
	}
	pci->configWrite16(kIOPCIConfigCommand, (UInt16)(gSnap[1] & 0xFFFF) | kIOPCICommandMemorySpace | kIOPCICommandBusMaster);
}

// 1.2.3 diagnostics: every change of (VID, MODU, driver power state, CMD) seen by the poll, last 12, uptime-stamped.
static char gEv[12][72];
static UInt32 gEvN = 0;
static UInt32 gLastKey = 0xFFFFFFFF;
static void pollEvent(IOPCIDevice *pci, uint32_t vid, int modu, unsigned long ps, UInt16 cmd) {
	UInt32 key = (vid == 0xFFFFFFFF ? 1 : 0) | ((modu & 0xF) << 1) | ((UInt32)(ps & 0xF) << 5) | ((UInt32)cmd << 9);
	if (key == gLastKey) return;
	gLastKey = key;
	uint64_t ns; absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
	snprintf(gEv[gEvN % 12], sizeof(gEv[0]), "%llu.%01llu vid=%08x modu=%d ps=%lu cmd=%04x",
	         ns / 1000000000ULL, (ns / 100000000ULL) % 10, vid, modu, ps, cmd);
	gEvN++;
	char all[12 * 74]; all[0] = 0;
	UInt32 first = gEvN > 12 ? gEvN - 12 : 0;
	for (UInt32 i = first; i < gEvN; i++) { strlcat(all, gEv[i % 12], sizeof(all)); strlcat(all, " | ", sizeof(all)); }
	pci->setProperty("XHC2Hold-Events", all);
}

static void pollTick(thread_call_param_t, thread_call_param_t) {
	if (!gDriver) return;
	auto pci = OSDynamicCast(IOPCIDevice, gDriver->getProvider());
	if (!pci || gDriver->isInactive()) {
		__atomic_store_n(&gLastModu, -1, __ATOMIC_RELEASE);
		finishSleepCycle(sleepCycle());
		gPublishedSleepCycle = 0xFFFFFFFF;
		gDriver->release();
		gDriver = nullptr;
		return;
	}
	OSIncrementAtomic((volatile SInt32 *)&gCalls[7]);
	UInt32 observedCycle = sleepCycle();
	uint32_t vid; int modu;
	bool gone = controllerGone(pci, &vid, &modu);
	__atomic_store_n(&gLastModu, modu, __ATOMIC_RELEASE);
	__atomic_store_n(&gLastVid, vid, __ATOMIC_RELEASE);
	noteUnpluggedDuringWake(modu);
	UInt32 cycle = sleepCycle();
	while ((observedCycle & kPhaseMask) == kCheckAttachedWake &&
	       cycleBase(observedCycle) == cycleBase(cycle) && (cycle & kPhaseMask) == kCheckAttachedWake) {
		UInt32 previous = cycle;
		if (!changeSleepCycle(cycle, cycleBase(cycle))) continue;
		cycle = cycleBase(previous);
		if (previous & kDeferredException) {
			SYSLOG("XHC2HOLD", "forwarding deferred hardwareException(0x80), MODU %d", modu);
			FunctionCast(XHC2HoldPlugin::hardwareExceptionHook,
			             callbackXH->orgHardwareException)(gDriver, 0x80);
		}
		break;
	}
	UInt32 phase = cycle & kPhaseMask;
	if (cycle != gPublishedSleepCycle) {
		pci->setProperty("XHC2Hold-SleepPhase", phase == kSleepingEmpty ? "empty sleep" :
		                 phase == kWokeEmpty ? "waiting for post-wake USB-C" : "idle");
		gPublishedSleepCycle = cycle;
	}
	pollEvent(pci, vid, modu, gDriver->getPowerState(), vid == 0xFFFFFFFF ? 0xFFFF : pci->configRead16(kIOPCIConfigCommand));
	if (gone) {
		if (!gWasGone) { gParkTries = 0; publishCounts(pci, "poll: XHC2 gone"); gGoneRaiseSeq = gRaiseSeq; }
		gWasGone = true; gBackTicks = 0;
	} else if (phase == kIdle) {
		gWasGone = false;
		gBackTicks = 0;
		takeSnapshot(pci);
	} else if (phase == kWokeEmpty && gWasGone && gRaiseSeq != gGoneRaiseSeq &&
	           (!(cycle & kEmptyAtEntry) || nativeControllerRunning(pci))) {
		// 1.2.4: the driver powered up while XHC2 was gone = wake path (1.2.3 events: wake = 3 raises, hot-replug = 0).
		// The continuous-vs-absolute clock test of 1.2.2/1.2.3 fired without any sleep (15:21 test) -> dropped.
		gWasGone = false;
		char b2[96]; snprintf(b2, sizeof(b2), "back after driver raise (raises %u, wake), no action", gRaiseSeq - gGoneRaiseSeq);
		publishCounts(pci, b2);
		finishSleepCycle(cycle);
	} else if (phase == kWokeEmpty && gWasGone && ++gBackTicks >= 3) {                 // back, ~1.5 s settle
		gWasGone = false;
		UInt32 bar0 = pci->configRead32(kIOPCIConfigBaseAddress0);
		UInt16 cmd = pci->configRead16(kIOPCIConfigCommand);
		bool restored = false, brRestored = false;
		UInt32 brWin = 0, brCmd = 0;
		IOPCIDevice *br = bridgeOf(pci);
		if (br) { brCmd = br->configRead16(kIOPCIConfigCommand); brWin = br->configRead32(0x20); }
		UInt32 ps0, cap0 = mmioProbe(pci, &ps0);
		// 2.0.2: power path first (XHC2._PS0 = PCED: USB force power, DSB2 link, wait for the function)
		IOReturn ps0r = kIOReturnNotFound;
		if (auto acpi = OSDynamicCast(IOACPIPlatformDevice, pci->getProperty("acpi-device")))
			ps0r = acpi->evaluateObject("_PS0");
		UInt32 vidw = 0;
		for (int t = 0; t < 20; t++) { vidw = pci->configRead32(0); if (vidw == kTBXhciVidDid) break; IOSleep(100); }
		if (sleepCycle() != cycle) {
			armPoll();
			return;
		}
		char lcb[120]; lcXhciConnect(lcb, sizeof(lcb));
		pci->setProperty("XHC2Hold-LC", lcb);
		if (br && gHaveBrSnap && (br->configRead32(0x20) != gBr[0x20 / 4] || !(br->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace) || br->configRead32(0x18) != gBr[0x18 / 4])) {
			br->configWrite32(0x18, gBr[0x18 / 4]);
			br->configWrite32(0x1C, gBr[0x1C / 4]);
			br->configWrite32(0x20, gBr[0x20 / 4]);
			for (UInt8 o = 0x24; o <= 0x30; o += 4) br->configWrite32(o, gBr[o / 4]);
			br->configWrite16(kIOPCIConfigCommand, (UInt16)(gBr[1] & 0xFFFF));
			brRestored = true;
		}
		if (gHaveSnap && vidw == kTBXhciVidDid) { restoreSnapshot(pci); restored = true; }
		IOSleep(50);
		IOReturn sv = (restored && pci->configRead32(kIOPCIConfigBaseAddress0) == gSnap[4]) ? pci->saveDeviceState() : kIOReturnNotReady;
		UInt32 ps1 = 0, cap1 = 0xDEADDEAD, waited = 0;
		for (; waited <= 1000; waited += 100) {
			cap1 = mmioProbe(pci, &ps1);
			if (cap1 != 0xFFFFFFFF && cap1 != 0xDEADDEAD) break;
			IOSleep(100);
		}
		{
			char w[120]; snprintf(w, sizeof(w), "probe: vid %08x BAR0 %08x CMD %04x cap %08x after %u ms", vidw,
			                      pci->configRead32(kIOPCIConfigBaseAddress0), pci->configRead16(kIOPCIConfigCommand), cap1, waited);
			pci->setProperty("XHC2Hold-Probe", w);
		}
		char dbg[230];
		snprintf(dbg, sizeof(dbg), "back-dbg: DSB2 cmd %04x win %08x br-restored %d; save 0x%x; _PS0 0x%x; MMIO cap %08x pgsz %08x -> cap %08x pgsz %08x",
		         brCmd, brWin, brRestored, sv, ps0r, cap0, ps0, cap1, ps1);
		pci->setProperty("XHC2Hold-BackDbg", dbg);
		unsigned long ps = gDriver->getPowerState();
		IOReturn r;
		const char *how;
		OSIncrementAtomic((volatile SInt32 *)&gCalls[6]);
		if (cap1 == 0xFFFFFFFF || cap1 == 0xDEADDEAD) {
			r = 0; how = "MMIO dead, parked";
			if (++gParkTries < 5) { gWasGone = true; gBackTicks = 0; }
		}
		else {
			IOWorkLoop *workLoop = gDriver->getWorkLoop();
			IOCommandGate *gate = workLoop ? IOCommandGate::commandGate(gDriver) : nullptr;
			const char *step = "command gate unavailable";
			bool restarted = false;
			r = kIOReturnNoResources;
			if (gate && workLoop->addEventSource(gate) == kIOReturnSuccess) {
				step = "command gate action did not run";
				r = gate->runAction(restartHaltedController, &step, &restarted, &cycle);
				workLoop->removeEventSource(gate);
			}
			OSSafeReleaseNULL(gate);
			char restart[96];
			snprintf(restart, sizeof(restart), "%s (0x%08x)", step, r);
			pci->setProperty("XHC2Hold-Raise2", restart);
			if (r != kIOReturnSuccess) {
				how = "controller restart failed, parked";
				if (++gParkTries < 5) { gWasGone = true; gBackTicks = 0; }
			} else if (restarted || gDriver->getPowerState() < 3) {
				if (gDriver->getPowerState() < 3) {
					r = gDriver->makeUsable();
					IOSleep(1000);
				}
				char pb[200]; pb[0] = 0;
				if (OSIterator *it = gDriver->getChildIterator(gIOServicePlane)) {
					while (OSObject *o = it->getNextObject()) {
						IOService *port = OSDynamicCast(IOService, o);
						if (!port || !port->metaCast("AppleUSBHostPort")) continue;
						port->changePowerStateTo(0);
						IOSleep(200);
						IOReturn mr = port->makeUsable();
						IOSleep(500);
						OSNumber *st = OSDynamicCast(OSNumber, port->getProperty("port-status"));
						char one[64];
						snprintf(one, sizeof(one), "%s ps %lu mu 0x%x st %u; ", port->getName(), port->getPowerState(), mr, st ? st->unsigned32BitValue() : 0xFFFF);
						strlcat(pb, one, sizeof(pb));
					}
					it->release();
				}
				pci->setProperty("XHC2Hold-Ports", pb);
				XhciRegisters live;
				xhciRegs(pci, live);
				pci->setProperty("XHC2Hold-Regs-AfterPorts", live.description);
				how = "controller ready, ports re-powered";
			} else {
				how = "controller already running in state 3";
			}
		}
		char buf[120];
		snprintf(buf, sizeof(buf), "back: BAR0 0x%08x CMD 0x%04x restored %d -> BAR0 0x%08x; ps %lu %s 0x%x",
		         bar0, cmd, restored, pci->configRead32(kIOPCIConfigBaseAddress0), ps, how, r);
		SYSLOG("XHC2HOLD", "%s", buf);
		publishCounts(pci, buf);
		if (!gWasGone) finishSleepCycle(cycle);
	}
	armPoll();
}

IOReturn XHC2HoldPlugin::raiseOnePowerStateToHook(void *that, unsigned long state) {
	IOReturn r = FunctionCast(raiseOnePowerStateToHook, callbackXH->orgRaiseOnePowerStateTo)(that, state);
	if (auto pci = tbXhciNub(that)) {
		uint32_t vid; int modu;
		controllerGone(pci, &vid, &modu);
		noteUnpluggedDuringWake(modu);
		OSIncrementAtomic((volatile SInt32 *)&gCalls[5]);
		if (r == kIOReturnSuccess && vid != 0xFFFFFFFF) OSIncrementAtomic((volatile SInt32 *)&gRaiseSeq);
		SYSLOG("XHC2HOLD", "XHC2 raiseOnePowerStateTo(%lu) -> 0x%08x (VID 0x%08x MODU %d)", state, r, vid, modu);
		char buf[96];
		snprintf(buf, sizeof(buf), "raise(%lu) -> 0x%08x VID 0x%08x MODU %d", state, r, vid, modu);
		captureDriver(that);
		publishCounts(pci, buf);
	}
	return r;
}

void XHC2HoldPlugin::processKext(KernelPatcher &patcher, size_t index, mach_vm_address_t address, size_t size) {
	if (index == kextList[kUSBHost].loadIndex) {
		KernelPatcher::RouteRequest req {"__ZN22AppleUSBHostController17hardwareExceptionEj", hardwareExceptionHook, orgHardwareException};
		bool ok = patcher.routeMultiple(index, &req, 1, address, size);
		snprintf(gRouteHw, sizeof(gRouteHw), ok ? "ok" : "FAILED error %d", patcher.getError());
		SYSLOG("XHC2HOLD", "route hardwareException: %s", gRouteHw);
		patcher.clearError();
	} else if (index == kextList[kXHCI].loadIndex) {
		KernelPatcher::RouteRequest reqs[] {
			{"__ZN14AppleUSBXHCIAR20lowerOnePowerStateToEm", lowerOnePowerStateToHook, orgLowerOnePowerStateTo},
			{"__ZN14AppleUSBXHCIAR20raiseOnePowerStateToEm", raiseOnePowerStateToHook, orgRaiseOnePowerStateTo},
		};
		bool ok = patcher.routeMultiple(index, reqs, arrsize(reqs), address, size);
		snprintf(gRoutePw, sizeof(gRoutePw), ok ? "ok" : "FAILED error %d", patcher.getError());
		SYSLOG("XHC2HOLD", "route AR lower/raise: %s", gRoutePw);
		patcher.clearError();
	}
}
