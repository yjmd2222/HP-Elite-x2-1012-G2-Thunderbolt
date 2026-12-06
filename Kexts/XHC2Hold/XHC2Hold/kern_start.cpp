//
//  kern_start.cpp
//  XHC2Hold
//

#include <Headers/plugin_start.hpp>
#include <Headers/kern_api.hpp>

#include "kern_xhc2hold.hpp"

static XHC2HoldPlugin xhc2hold;

static const char *bootargOff[] { "-xhc2holdoff" };
static const char *bootargDebug[] { "-xhc2holddbg" };
static const char *bootargBeta[] { "-xhc2holdbeta" };

PluginConfiguration ADDPR(config) {
	xStringify(PRODUCT_NAME),
	parseModuleVersion(xStringify(MODULE_VERSION)),
	LiluAPI::AllowNormal | LiluAPI::AllowInstallerRecovery | LiluAPI::AllowSafeMode,
	bootargOff,
	arrsize(bootargOff),
	bootargDebug,
	arrsize(bootargDebug),
	bootargBeta,
	arrsize(bootargBeta),
	KernelVersion::Ventura,
	KernelVersion::Tahoe,
	[]() {
		xhc2hold.init();
	}
};
