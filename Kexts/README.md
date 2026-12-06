# Alpine Ridge XHC2 kexts (macOS)

Kexts for the Alpine Ridge Thunderbolt USB controller (XHC2, `8086:15DB`) on the
HP Elite x2 1012 G2 with Apple-mode NVM and the ACPI tables in [../ACPI](../ACPI).
With the USB-C port empty, the controller powers its USB function off and macOS
loses XHC2. These kexts bring it back on plug and across sleep.

| Kext | Version | Purpose |
| --- | --- | --- |
| [XHC2SleepFix](XHC2SleepFix/) | 1.0.0 | Codeless. Sets `kUSBSleepSupported=false` on `8086:15DB` so macOS reinitializes the controller on wake. |
| [XHC2Rescan](XHC2Rescan/) | 1.17.0 | Plain IOKit kext. After an empty-port boot, rescans DSB2 on a plug: `SSDT-TBX2-DSB0` sends `USB_ON` and notifies DSB2, but macOS ignores that Bus Check. |
| [XHC2Hold](XHC2Hold/) | 0.2.19 | Lilu plugin. Keeps the XHC2 driver instance alive while the controller is gone and restarts it when the USB function comes back. |

Tested on Ventura 22H730 and Tahoe 25G342. XHC2Hold patches private
`AppleUSBXHCI` layouts checked on those two builds only. In OpenCore set
`MaxKernel` 25.6.0 for XHC2Hold and XHC2Rescan, and load XHC2Hold after Lilu.

## XHC2Hold

On unplug the controller vanishes (config and MMIO reads return `0xFFFFFFFF`).
macOS then raises `hardwareException`, marks the controller dead for good, and
a fresh driver start on the reappeared controller fails. XHC2Hold hooks:

- `AppleUSBHostController::hardwareException(unsigned)`: swallowed on XHC2
  while its vendor ID reads `0xFFFFFFFF`.
- `AppleUSBXHCIAR::lowerOnePowerStateTo(unsigned long)`: a failure is reported
  as success on XHC2 while it is gone (vendor ID all-ones or ACPI
  `XHC2.MODU == 0`).
- `AppleUSBXHCIAR::raiseOnePowerStateTo(unsigned long)`: logged.

When the controller comes back, XHC2Hold restores its saved PCI configuration
(and DSB2's bridge windows) and makes the driver reinitialize.

Boot arguments: `-xhc2holdoff` (disable), `-xhc2holddbg` (debug log).
Log: `log show --predicate 'eventMessage CONTAINS "XHC2HOLD"'`.

## Build

Both builds need [MacKernelSDK](https://github.com/acidanthera/MacKernelSDK) in
`Kexts/MacKernelSDK`. XHC2Hold also needs a DEBUG
[Lilu](https://github.com/acidanthera/Lilu/releases) `Lilu.kext` in
`Kexts/XHC2Hold/`:

```sh
cd Kexts
git clone --depth 1 https://github.com/acidanthera/MacKernelSDK
# unzip a Lilu DEBUG release and copy Lilu.kext into XHC2Hold/

(cd XHC2Hold && xcodebuild -configuration Release)   # -> XHC2Hold/build/Release/XHC2Hold.kext
(cd XHC2Rescan && ./build.sh)                         # -> XHC2Rescan/build/XHC2Rescan.kext
```

XHC2SleepFix has no code: copy `XHC2SleepFix/XHC2SleepFix.kext` as is.
