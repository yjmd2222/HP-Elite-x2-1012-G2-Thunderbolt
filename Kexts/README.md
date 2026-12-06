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

## Build and deploy

One Xcode project, `AlpineRidgeXHCI.xcodeproj`, builds all three kexts (target
`All`). XHC2SleepFix has no code; its target assembles the kext from
`XHC2SleepFix/Info.plist`. Needs full Xcode (tested target: Xcode 15.2 on
Ventura).

Fetch the two build dependencies into `Kexts/` first:

```sh
cd Kexts
git clone --depth 1 https://github.com/acidanthera/MacKernelSDK
# unzip a DEBUG release of Lilu (https://github.com/acidanthera/Lilu/releases)
# and copy its Lilu.kext here: Kexts/Lilu.kext
```

Then:

```sh
./deploy.sh              # build -> Kexts/build/Release/{XHC2Hold,XHC2Rescan,XHC2SleepFix}.kext
./deploy.sh --deploy     # build, back up the EFI copies to ~/kext-backups/, install into
                         # /Volumes/EFI/EFI/OC/Kexts and verify
```

Or open the project in Xcode and build the `All` scheme. Add the three kexts
under `Kernel → Add` in `config.plist` (XHC2Hold after Lilu).
