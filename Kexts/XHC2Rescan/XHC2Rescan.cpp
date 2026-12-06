// SPDX-License-Identifier: GPL-2.0-only
// Copyright (c) 2026 yjmd2222. All rights reserved.
//
// XHC2Rescan 1.17.0: enumerate the Alpine Ridge xHCI (XHC2, 8086:15DB) on a USB-C plug after an empty-port boot on
// the HP Elite x2 1012 G2 (Apple-mode TB NVM, macOS Ventura and Tahoe). Clean build after the 2026-12-05
// investigation.
//
// - With the port empty the Ridge keeps its xHCI power domain off (function reads all ones); it powers up only on a
//   real USB connection (PD Data Status). No register (USB_ON/BOOT_ON mailbox, LC CS_42 b31, LC LINK_REQ
//   XHCI_CONNECT) brings it up without a device.
// - On a plug, SSDT-TBX2-DSB0 MUST(1) sends USB_ON, brings the DSB2 link up and Notifies DSB2; macOS ignores that
//   Bus Check, so this service rescans DSB2 (kernelRequestProbe NeedsScan|Done) when DSB2 has no XHC2 nub.
// - AppleThunderboltNHIType3 installs its IOPCIDevice config handler only on nubs present at its start; copy DSB2's
//   handler onto a nub created here.
// Known limits: a rescan-created XHC2 does not survive an attached S3 (driver: 0x100 -> extra D3 cycle -> 0x80
// unrecoverable); an XHC2 driver alive across an empty-port S3 dies at wake. Neither is fixed here.
// Boot-arg -xhc2rescanoff disables it. ioreg: XHC2Rescan-Status, XHC2Rescan-Count, XHC2Rescan-Log (last 64 lines).
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOWorkLoop.h>
#include <IOKit/IOTimerEventSource.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <IOKit/acpi/IOACPIPlatformDevice.h>
#include <IOKit/acpi/IOACPITypes.h>
#include <pexpert/pexpert.h>
#include <stdarg.h>
#include <kern/clock.h>

#define kNotifyDelayMs 300
#define kMaxRescans    3

class XHC2Rescan : public IOService {
	OSDeclareDefaultStructors(XHC2Rescan)
	IOPCIDevice *pci {nullptr};
	IOACPIPlatformDevice *acpi {nullptr};
	IOWorkLoop *loop {nullptr};
	IOTimerEventSource *timer {nullptr};
	IONotifier *notifier {nullptr};
	UInt32 rescans {0}, total {0};
	OSArray *logArr {nullptr};
	IOLock *logLock {nullptr};
	void tick();
	IOPCIDevice *child(bool includeInactive);
	void klog(const char *fmt, ...) __printflike(2, 3);
	static IOReturn acpiMsg(void *target, void *ref, UInt32 type, IOService *prov, void *arg, vm_size_t size);
public:
	IOService *probe(IOService *provider, SInt32 *score) override;
	bool start(IOService *provider) override;
	void stop(IOService *provider) override;
};

OSDefineMetaClassAndStructors(XHC2Rescan, IOService)

void XHC2Rescan::klog(const char *fmt, ...) {
	char buf[200];
	va_list ap; va_start(ap, fmt); vsnprintf(buf, sizeof(buf), fmt, ap); va_end(ap);
	IOLog("XHC2Rescan: %s\n", buf);
	setProperty("XHC2Rescan-Status", buf);
	if (!logLock) return;
	IOLockLock(logLock);
	if (!logArr) logArr = OSArray::withCapacity(64);
	if (logArr) {
		char line[220];
		clock_sec_t sec; clock_usec_t us; clock_get_system_microtime(&sec, &us);
		snprintf(line, sizeof(line), "%lu.%03u %s", (unsigned long)sec, (unsigned)(us / 1000), buf);
		OSString *str = OSString::withCString(line);
		if (str) { if (logArr->getCount() >= 64) logArr->removeObject(0); logArr->setObject(str); str->release(); }
		OSArray *copy = OSArray::withArray(logArr);
		if (copy) { setProperty("XHC2Rescan-Log", copy); copy->release(); }
	}
	IOLockUnlock(logLock);
}

IOService *XHC2Rescan::probe(IOService *provider, SInt32 *score) {
	if (!provider || strcmp(provider->getName(), "DSB2") != 0) return nullptr;
	if (PE_parse_boot_argn("-xhc2rescanoff", nullptr, 0)) return nullptr;
	return IOService::probe(provider, score);
}

IOPCIDevice *XHC2Rescan::child(bool includeInactive) {
	IOPCIDevice *found = nullptr;
	OSIterator *it = IORegistryIterator::iterateOver(pci, gIOServicePlane, kIORegistryIterateRecursively);
	if (!it) return nullptr;
	while (OSObject *o = it->getNextObject()) {
		IOPCIDevice *d = OSDynamicCast(IOPCIDevice, o);
		if (d && (includeInactive || !d->isInactive())) { found = d; break; }
	}
	if (found) found->retain();
	it->release();
	return found;
}

void XHC2Rescan::tick() {
	if (IOPCIDevice *x = child(true)) { x->release(); rescans = 0; klog("notify: XHC2 present"); return; }
	if (rescans >= kMaxRescans) { klog("notify: no XHC2, rescan limit %u reached", rescans); return; }
	rescans++; total++;
	setProperty("XHC2Rescan-Count", total, 32);
	IOReturn r = pci->kernelRequestProbe(kIOPCIProbeOptionNeedsScan | kIOPCIProbeOptionDone);
	IOSleep(200);
	IOPCIDevice *n = child(false);
	if (!n) { klog("notify: rescan DSB2 ret 0x%x try %u, no XHC2", r, rescans); return; }
	n->setProperty("XHC2Rescan-Created", kOSBooleanTrue);
	IOPCIDeviceConfigHandler h = nullptr; void *ref = nullptr;
	pci->setConfigHandler(nullptr, nullptr, &h, &ref);   // read DSB2's handler (setConfigHandler always overwrites)
	pci->setConfigHandler(h, ref, nullptr, nullptr);     // and put it back
	IOReturn hr = h ? n->setConfigHandler(h, ref, nullptr, nullptr) : kIOReturnNotFound;
	klog("notify: rescan DSB2 ret 0x%x try %u, XHC2 created, NHI handler copy 0x%x", r, rescans, hr);
	n->release();
}

IOReturn XHC2Rescan::acpiMsg(void *target, void *, UInt32 type, IOService *, void *, vm_size_t) {
	XHC2Rescan *self = static_cast<XHC2Rescan *>(target);
	if (type == kIOACPIMessageDeviceNotification && self && self->timer) self->timer->setTimeoutMS(kNotifyDelayMs);
	return kIOReturnSuccess;
}

bool XHC2Rescan::start(IOService *provider) {
	if (!IOService::start(provider)) return false;
	logLock = IOLockAlloc();
	pci = OSDynamicCast(IOPCIDevice, provider);
	if (!pci) return false;
	acpi = OSDynamicCast(IOACPIPlatformDevice, pci->getProperty("acpi-device"));
	if (!acpi) { klog("no acpi-device on DSB2"); return false; }
	loop = IOWorkLoop::workLoop();
	if (!loop) return false;
	timer = IOTimerEventSource::timerEventSource(this, [](OSObject *o, IOTimerEventSource *) {
		static_cast<XHC2Rescan *>(o)->tick();
	});
	if (!timer || loop->addEventSource(timer) != kIOReturnSuccess) return false;
	notifier = acpi->registerInterest(gIOGeneralInterest, &XHC2Rescan::acpiMsg, this, nullptr);
	klog(notifier ? "1.17.0 started, notify hooked" : "1.17.0 started, notify hook missing");
	registerService();
	return true;
}

void XHC2Rescan::stop(IOService *provider) {
	if (notifier) { notifier->remove(); notifier = nullptr; }
	if (timer) { timer->cancelTimeout(); if (loop) loop->removeEventSource(timer); timer->release(); timer = nullptr; }
	OSSafeReleaseNULL(loop);
	OSSafeReleaseNULL(logArr);
	if (logLock) { IOLockFree(logLock); logLock = nullptr; }
	IOService::stop(provider);
}
