# HP Elite x2 1012 G2 Thunderbolt

Thunderbolt 3 for the HP Elite x2 1012 G2 under OpenCore: the Apple-mode NVM
patch and flashing procedure, the ACPI tables that hand the controller to the
right connection manager on macOS, Windows and Linux, and the macOS kexts for
USB-C hotplug and sleep.

Tested hardware: P87 BIOS 01.51, board ID `82CA`, one Thunderbolt 3 USB-C
port, Intel JHL6340 Alpine Ridge (`8086:15DA`), TI TPS65982 PD controller, HP
rev46 (`2.5.5.1`) NVM on a separate W25Q80DVIG SPI chip. Tested OSes: macOS
Ventura 13.7.8 and Tahoe 26.7.3, Windows 11, Ubuntu.

## Who might benefit from this guide

- Thunderbolt-side USB-C is not recognized in macOS when unattached at boot or hotplugged after wake.
- Thunderbolt power and enumeration mode is not configurable in BIOS. macOS freezes on wake with Fast Boot off and does not freeze with Fast Boot on.

## Contents

| Path | Contents |
| --- | --- |
| [ACPI/](ACPI/) | Commented DSL sources and compiled AML for the Thunderbolt tables. |
| [NVM/X2G2_Apple_Mode_rev46.plist](NVM/X2G2_Apple_Mode_rev46.plist) | Board-specific patch for [osy's ThunderboltPatcher](https://github.com/osy/ThunderboltPatcher): stock rev46 to Apple mode, and back. |
| [NVM/rev46-hp-drom.bin](NVM/rev46-hp-drom.bin) | The 107-byte HP DROM from the rev46 bank (reference). |
| [NVM/rev46-macos-ssdt-drom.bin](NVM/rev46-macos-ssdt-drom.bin) | The edited DROM that `SSDT-TBX2-DSB0` gives macOS (reference). |
| [NVM/SHA256SUMS](NVM/SHA256SUMS) | Checksums: `cd NVM && shasum -a 256 -c SHA256SUMS`. |
| [Kexts/](Kexts/) | XHC2SleepFix, XHC2Rescan and XHC2Hold sources for macOS USB-C hotplug and sleep. |

The rev46 firmware itself is not included. It comes from HP SoftPaq
`sp120392`. `tbpatch` checks the stock bytes before it writes.

## Design in one table

| OS | Connection manager | Who sets it up |
| --- | --- | --- |
| macOS | Apple's software connection manager. The Intel firmware connection manager (ICM) must be **off**. | `RP01._INI` calls `ICMD` |
| Windows | ICM must be **on**. The inbox driver expects it. | `RP01._INI` calls `ICMS` |
| Linux | ICM must be **on**. | The Linux driver starts it (`thunderbolt.start_icm=1`). ACPI does not. |

One NVM (Apple mode) serves all three OSes. Apple mode powers up with the ICM
off, which is what macOS needs. The ACPI tables start it for Windows and the
Linux driver starts it for Linux.

## 1. BIOS (F10)

- Enable the Thunderbolt port. The tested setup used security level
  **No Security**.
- Enable **Fast Boot**. It is required for macOS sleep and wake with a hub
  attached at boot (see [Fast Boot](#fast-boot)).

## 2. Flash the NVM to Apple mode

Flash from macOS with `tbpatch`. Flash from other OS is outside the scope of this guide.

### The controller must be powered for the flash interface

`tbpatch` reaches the NVM through the Thunderbolt controller
(`AppleHPMIECS` → `AppleHPMDevice`). macOS only creates those devices when
the controller is powered and enumerated at boot. With **stock** NVM and a
cold boot, the controller stays hidden from macOS, so there is nothing to
flash through. Get it powered first in one of two ways:

1. **Warm reboot from an OS where Thunderbolt works.** Boot Windows (or
   Linux), where the ICM brings the controller up, then warm-reboot into
   macOS. The controller keeps its state across a warm reboot. The verified
   Apple-mode flash was done this way, on Ventura with a USB-C hub attached
   and `TbtForcePower.efi` off.
2. **`TbtForcePower.efi`** ([al3xtjames](https://github.com/al3xtjames/TbtForcePower)),
   loaded as an OpenCore driver. It turns on the controller's force-power GPIO
   before macOS starts. HPM enumeration with stock NVM was also seen this way.
   Remove it again after flashing: the everyday setup does not use it.

Once the NVM is in Apple mode and the tables below are installed, macOS
brings the controller up by itself on cold and warm boots, and `AppleHPMIECS`
is present without either step.

Only IECS works on this machine. ThunderboltPatcher's host-I²C path does
not: the PD controller does not answer on the host `I2C0` bus, and probing
it panicked macOS (VoodooI2C drives the touchscreen on that bus).

### Flash

Use stable AC power. Keep a verified full-chip backup (external SPI
programmer) for recovery.

```sh
cd NVM
sudo tbpatch list -p AppleHPMDevice@0      # must list exactly one TPS65982 on the RP01 path
sudo tbpatch dump -p AppleHPMDevice@0 -o 0x4000 -s 0x1000 -f before-bank-a.bin
# stock rev46 -> Apple mode
sudo tbpatch patch -p AppleHPMDevice@0 -f X2G2_Apple_Mode_rev46.plist
# or Apple mode -> stock
sudo tbpatch restore -p AppleHPMDevice@0 -f X2G2_Apple_Mode_rev46.plist
```

If `list` does not show the TPS65982, stop: a USB hub showing up under XHC2
does not mean the flash interface is there. After writing, read the bank back
and compare, then **shut down** (not a warm reboot) so the controller fully
power-cycles.

If a bad flash leaves the controller without the IECS interface, recover with
an external SPI programmer and the full-chip backup.

## 3. OpenCore ACPI

Add the AML files under `ACPI → Add`. If your EFI already defines the root
`OSDW` and `DTGP` helpers, keep yours and omit `SSDT-OsxDetect`. Disable
older Thunderbolt hot-plug, GNVS and connection-manager patches that override
the same methods, and leave `TbtForcePower.efi` off.

| Table | Role |
| --- | --- |
| [SSDT-OsxDetect](ACPI/SSDT-OsxDetect.dsl) | `OSDW` and `DTGP` helpers. |
| [SSDT-TBOS](ACPI/SSDT-TBOS.dsl) | On macOS, sets `TWIN=1` and `SOHP=0` and skips HP's `_GPE.TINI` handshake. Other OSes run the original method. |
| [SSDT-TBX2-DSB0](ACPI/SSDT-TBX2-DSB0.dsl) | `RP01._INI` (power, `ICMD`/`ICMS`), the upstream bridge and NHI, the macOS DROM, USB-C power and cable notifications. |
| [SSDT-TBX2-DSB1](ACPI/SSDT-TBX2-DSB1.dsl) | Downstream bridge for external PCIe tunnels. |
| [SSDT-TBX2-DSB2](ACPI/SSDT-TBX2-DSB2.dsl) | Internal bridge to Alpine Ridge's USB controller. |
| [SSDT-TBX2-XHC2](ACPI/SSDT-TBX2-XHC2.dsl) | macOS XHC2 with one USB 2 port (`HS01`) and one SuperSpeed port (`SS01`) for the single receptacle. |

These SSDTs target a single-port configuration. For a different port number, configure `DSB4`. No consumer-grade Thunderbolt card with more than two ports is known.

### ACPI patches for P87 01.51

Under `ACPI → Patch`, `TableSignature` `DSDT` (`44534454`), `Count=1`,
`Skip=0`. The offsets are the first match in the stock P87 01.51 DSDT. Check
them against your firmware before using another BIOS revision.

| Stock method → alias | Find (hex) | Replace (hex) | First DSDT match |
| --- | --- | --- | --- |
| `\_SB.PCI0.RP01._INI` → `XINI` | `142A5F494E490070` | `142A58494E490070` | `0xEF17` |
| `\_GPE.NTFY` → `XTFY` | `4E54465909` | `5854465909` | `0x21635` |
| `\_GPE.TINI` → `XTNI` | `54494E4909414442470D54494E49` | `58544E4909414442470D54494E49` | `0x22197` |
| `\_SB.PCI0.RP01.PXSX._PS0` and `_PS3` → `XPS0` and `XPS3` | `14065F50533008144F045F50533308` | `14065850533008144F045850533308` | `0x2255C` |

`RP01._INI` calls HP's original `XINI` first. The PXSX rename keeps HP's
power methods for Windows and Linux. Leave the injected `RP01.PXSX` scope
without an added `_STA`.

Edit the DSL sources and rebuild with ACPICA iASL:

```sh
for table in ACPI/*.dsl; do iasl -oa "$table" || exit; done
```

## 4. Linux kernel arguments

Linux needs both arguments. Without them, a Linux boot on Apple-mode NVM can
hang and lose networking.

```text
acpi_osi=Linux-HP-X2G2 thunderbolt.start_icm=1
```

- Put them in `GRUB_CMDLINE_LINUX` in `/etc/default/grub`, then run
  `sudo update-grub`. OpenLinuxBoot reads the same file, so this covers both
  GRUB and OpenLinuxBoot.
- Also add them to OpenLinuxBoot's `Arguments` under `UEFI → Drivers`, so a
  fresh install booted through OpenCore gets them before you edit its GRUB
  file:

  ```text
  autoopts+="acpi_osi=Linux-HP-X2G2 thunderbolt.start_icm=1"
  ```

  `autoopts+=` adds to the options from `/etc/default/grub`. Passing each
  argument twice is harmless.

Strictly, only `thunderbolt.start_icm=1` is needed for functionality. Linux reports `_OSI ("Windows 2015")` as true, so the ICM starts and fails, then is reset and restarted by `thunderbolt.start_icm=1`. `acpi_osi` avoids that cycle. See [Why ICMD and ICMS](#why-icmd-and-icms).

## Why ICMD and ICMS

**ICMD (macOS).** Apple's driver must own the fabric, so the ICM must be off.
A cold boot in Apple mode already has it off (`FW_STS` `0x1A0`). A warm
reboot from Windows or Linux leaves it running. `ICMD` reads `FW_STS` at
NHI BAR0 + `0x39944`. If the ICM runs, it writes the stop request, clears
`ICM_EN_INVERT`, and resets the controller (CIO reset through the upstream
bridge's VSEC) back to the cold-boot state. Stopping without the reset left
macOS with only the NHI and one port and no switch.

**ICMS (Windows).** A port of Linux `icm_firmware_start()`: skip if already
running, set the start bits in `FW_STS`, CIO reset, wait for the ICM. Windows'
nhi driver accepts the result (`0x800001A2`, event 9001). Apple's own
`|= 0x06` start alone is rejected by Intel's driver.

**Why Linux skips ICMS.** Linux answers `_OSI("Windows 2015")` like Windows,
because firmware is only tested on Windows. The private string
`acpi_osi=Linux-HP-X2G2` lets `RP01._INI` tell Linux apart without changing
the BIOS's other `_OSI` checks. Linux then starts the ICM itself: it looks
at `ICM_EN` (bit 0 of `FW_STS`) to choose a connection manager, and Apple mode
keeps that bit clear even with the ICM running. `thunderbolt.start_icm=1`
makes the driver start the firmware manager anyway instead of falling back to
its software connection manager. A Linux boot without the marker takes the
Windows `ICMS` path.

**Hotplug and bus numbers.** HP's `PCI0._OSC` denies native PCIe hotplug,
SHPC and PME to every OS. macOS hotplug therefore runs on the ACPI
notifications and power methods in these tables. macOS renumbers the
Thunderbolt buses after boot, so runtime code follows the live bridge bus
numbers. The BIOS-time NHI bus number is only used inside `_INI`.

**One receptacle.** The USB 2 and USB 3 links of the port both run through
Alpine Ridge's XHC2. External Thunderbolt PCIe devices use DSB1.

## DROM for macOS

The 107-byte HP DROM sits at offset `0x210` of the active rev46 bank (`0x4210`
in the full SPI image when that bank starts at `0x4000`). macOS reads an
edited copy from the `ThunderboltDROM` property in `NHI0._DSM`. The NVM keeps
HP's original. (Flashing to the chip was not tested.)

Reasons for edits: in an adapter entry, bit 7 marks an adapter, bit 6 disables it, and bits 5–0
give its number.

| DROM offset | HP → macOS | Reason |
| --- | --- | --- |
| `0x2B` | `C5` → `85` | Enables adapter 5, for Thunderbolt networking. |
| `0x38` | `87` → `C7` | Disables adapter 7, which points to a second-port bridge (`DSB4`, PCI `04.0`) this one-port HP lacks. Ventura waited for it. With it disabled, Ventura uses adapter 6 for the PCIe tunnel. |
| `0x09`–`0x0C` | `96 83 E1 68` → `95 16 A7 71` | CRC32C `0x68E18396` → `0x71A71695`. |

Windows and Linux tunnel NVMe through DSB1 with the firmware manager and the
original DROM.

## macOS USB-C hotplug and sleep

With the port empty, the controller cuts power to its USB function, and
macOS loses XHC2. `SSDT-TBX2-DSB0` sends `USB_ON` from the cable and bridge
power paths and notifies DSB2. The kexts in [Kexts/](Kexts/) handle the macOS
side (build steps in [Kexts/README.md](Kexts/README.md)):

| Kext | Purpose |
| --- | --- |
| `XHC2SleepFix` | Sets `kUSBSleepSupported=false` for `8086:15DB` so macOS reinitializes the controller after wake. |
| `XHC2Rescan` | Rescans DSB2 after a cable notification when no XHC2 PCI device exists, as after a boot with the port empty. |
| `XHC2Hold` | Lilu plugin that keeps the Alpine Ridge USB driver alive and restores it when the USB function comes back. Load after Lilu. Use the build for your macOS kernel. |

For the tested ASM2464 NVMe enclosure on Ventura, `tbtflags=0xb` plus the
DROM adapter-7 change gave Thunderbolt PCIe enumeration. Check for the NVMe
device behind DSB1 to tell the PCIe tunnel apart from USB fallback.

## Fast Boot

With Fast Boot **Off**, macOS could freeze on wake when a hub was attached at
boot. Fast Boot **On** fixed it, reproduced by toggling the setting. On P87
01.51 Fast Boot skips the BIOS's recursive PCI USB connection pass and only
connects targeted devices. The sampled PCI registers were the same either
way. The exact firmware step responsible is still unidentified.

## Verification

| Platform | Result with Apple-mode rev46 |
| --- | --- |
| Ventura 13.7.8 | Full fabric and `AppleHPMIECS` on cold and warm boots. USB-C hub hotplug after an empty boot and recovery across sleep/wake with XHC2Hold 2.0.17 and XHC2Rescan 1.17.0. ASM2464 NVMe over Thunderbolt PCIe. |
| Tahoe 26.7.3 (25G342) | XHC2Hold 0.2.19 and XHC2Rescan 1.17.0. Hub-attached RTC wake, unplug and replug after wake, hotplug after an empty boot. Sleep starting with an empty port is still open. |
| Windows 11 | ACPI `ICMS` accepted (nhi event 9001). NVMe over Thunderbolt on cold boot, warm boot and hotplug. |
| Ubuntu | With `acpi_osi=Linux-HP-X2G2 thunderbolt.start_icm=1`: firmware connection manager, Thunderbolt domain up, networking up (2026-12-06). ASM2464 NVMe over PCIe on the earlier ACPI-start setup. |

## Credits

The TBX2 tables adapt [benbender's ThinkPad X1 Carbon Alpine Ridge port](https://github.com/benbender/x1c6-hackintosh)
and [osy's HaC-Mini work](https://github.com/osy/HaC-Mini), via the tables in
[Tyler Nguyen's X1 Carbon repo](https://github.com/tylernguyen/x1c6-hackintosh).
Original credits stay in the source headers; upstream notices are in
[LICENSES](LICENSES/). NVM patching uses [osy's ThunderboltPatcher](https://github.com/osy/ThunderboltPatcher).
DROM extraction used `loadfwfile` from
[joevt's ThunderboltUtil.sh](https://gist.github.com/joevt/4f6d4d97b560efab9603ac509bf00122).
XHC2Hold is a [Lilu](https://github.com/acidanthera/Lilu) plugin and builds
against [MacKernelSDK](https://github.com/acidanthera/MacKernelSDK).
