//
//  kern_xhc2hold.hpp
//  XHC2Hold
//

#ifndef kern_xhc2hold_hpp
#define kern_xhc2hold_hpp

#include <Headers/kern_patcher.hpp>

class XHC2HoldPlugin {
public:
	bool init();
	void deinit();

public:  // pollTick (free function) calls the original hardwareException
	void processKext(KernelPatcher &patcher, size_t index, mach_vm_address_t address, size_t size);

	static void hardwareExceptionHook(void *that, uint32_t type);
	static IOReturn lowerOnePowerStateToHook(void *that, unsigned long state);
	static IOReturn raiseOnePowerStateToHook(void *that, unsigned long state);

	mach_vm_address_t orgHardwareException {};
	mach_vm_address_t orgLowerOnePowerStateTo {};
	mach_vm_address_t orgRaiseOnePowerStateTo {};
};

#endif /* kern_xhc2hold_hpp */
