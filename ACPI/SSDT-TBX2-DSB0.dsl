/*
 * SSDT-TBX2-DSB0 — main X2G2 TB table: root port RP01 helpers + PXSX (UPSB) > DSB0 > NHI0.
 * X2G2 (HP Elite x2 1012 G2) Thunderbolt ACPI set — 2026-11-28. MASTER SOURCE: this .dsl (comments live here only;
 * the .aml next to it in OC/ACPI is compiled from it with `iasl -oa`). Never edit the .aml / never re-decompile to edit.
 * Set loaded by OpenCore: SSDT-TBOS, SSDT-TBX2-DSB0, -DSB1, -DSB2, -XHC2 (+ SSDT-Debug RMDT diagnostics).
 * Needs OC ACPI renames: RP01 _INI->XINI, _GPE NTFY->XTFY, RP01.PXSX _PS0/_PS3->XPS0/XPS3, _GPE TINI->XTNI.
 * NVM = osy Apple mode (ICM off at power-up). OS x ICM contract: macOS ICM OFF, Windows/Linux ICM ON.
 *
 * What this table does (X2G2 changes marked "x2" in the body):
 *  - Live addresses (offset bounce): macOS renumbers the TB buses after table load (RP01 bus range seen 59:126, 3:7).
 *    Every config/MMIO window is computed per call from RP01's CURRENT secondary bus (XUPA/XDSA/XNHA/XRSA, MMIO()).
 *    Exception: at _INI (BIOS numbering) NHI = RP01.sec+2 is valid; after macOS renumbering it is NOT (sec+2 = TB xHCI)
 *    -> runtime code walks UPSB.sec -> DSB0.sec instead.
 *  - RP01._INI: call HP's XINI if present, power on if needed, and save PCI config with STOR.
 *    Then call ICMD on macOS or ICMS on Windows/Linux.
 *  - ICMD (macOS): sample FW_STS at NHI BAR0+0x39944 if the boot-time BAR is readable.
 *    After CNHI restores bridge configuration, resolve the NHI BAR again for the stop sequence. If the ICM runs
 *    (EN bits or bit31; e.g. left running by Windows/Linux across a warm reboot): write 0x102 (stop) -> 0x1A2,
 *    then clear ICM_EN_INVERT (bit1) -> 0x1A0 and CIO-reset the ridge (UPSB VSEC pcie2cio 0x50 BIT9) -> cold-boot
 *    state; the Apple driver then owns the fabric. (Stop alone left macOS with NHI + 1 port, no switch.)
 *    Breadcrumbs XB01..XB09 -> printed by SSDT-Debug (RMDT.DBG7).
 *  - ICMS (Windows/Linux): exact port of Linux drivers/thunderbolt/icm.c icm_firmware_start()/icm_firmware_reset():
 *    skip if FW_STS bit0; find UPSB VSEC; FW_STS |= BIT30; FW_STS |= BIT1|BIT2; CIO reset; wait bit31.
 *    Windows nhi accepts the result (0x800001A2, event 9001). Apple's "|= 0x06" alone is rejected by Intel nhi.
 *  - VERIFIED 2026-11-28: mac cold/warm full fabric + AppleHPMIECS; mac->Windows nhi 9001; Windows->mac full fabric;
 *    macOS RTC sleep/wake (empty port) OK.
 *
 * yjmd2222 & AI ported this Thunderbolt ACPI set to the HP Elite x2 1012 G2
 * and enabled USB-C hot-plug through XHC2. XHC2SleepFix.kext handles
 * the separate USB controller reinitialization on wake.
 *
 * Based on the X1 Carbon 6th Gen Alpine Ridge port, which adapted link
 * training and enumeration from Mac AML and osy86's HaC-Mini work.
 * Copyright (c) 2019 osy86
 * Copyleft (c) 2020 benben
 * Credits @benbender
 */


DefinitionBlock ("", "SSDT", 2, "YJMD22", "_TBDSB0", 0x00000001)
{
    // Common utils from SSDT-Darwin.dsl
    External (DTGP, MethodObj) // 5 Arguments
    External (OSDW, MethodObj) // 0 Arguments

    External (_SB.PCI0.RP01, DeviceObj)              // PCIe-port
    External (_SB.PCI0.RP01.XPS0, MethodObj)
    External (_SB.PCI0.RP01.XPS3, MethodObj)
    External (_SB.PCI0.RP01.PXSX, DeviceObj)         // original PCIe-bridge
    External (_SB.PCI0.XHC, DeviceObj)               // USB2/3 device

    External (_SB.PCI0.GPCB, MethodObj)              // 0 Arguments

    External (_GPE.XTFY, MethodObj)                  // Notify TB-controller on hotplug
    External (MMRP, MethodObj)                       // Memory mapped root port
    External (FPGN, FieldUnitObj)                    // x2: TB force-power GPIO pad
    External (FPLV, FieldUnitObj)                    // x2: its active level
    External (GPRW, MethodObj)                     // HP wake package helper
    External (_SB.GGOV, MethodObj)
    External (_SB.TBFP, MethodObj)
    External (_SB.PCI0.RP01.PXSX.EP02, DeviceObj)    // x2: HP DSDT device at DSB2 address
    External (_SB.PCI0.RP01.XINI, MethodObj)         // x2: HP DSDT RP01._INI renamed by OC
    External (_SB.PCI0.RP01.PXSX.XPS0, MethodObj)    // x2: HP DSDT PXSX._PS0 renamed by OC
    External (_SB.PCI0.RP01.PXSX.XPS3, MethodObj)    // x2: HP DSDT PXSX._PS3 renamed by OC
    External (MMTB, MethodObj)                       // Memory mapped TB port

    External (_SB.PCI0.RP01.VDID, FieldUnitObj)

    External (_SB.PCI0.RP01.PXSX.DSB2.XHC2, DeviceObj)
    External (_SB.PCI0.RP01.PXSX.DSB2.RUSB, IntObj)

    External (TNAT, FieldUnitObj)                    // Native hot plug
    External (TBSF, FieldUnitObj)
    External (SOHP, FieldUnitObj)                    // SMI on Hot Plug
    External (TWIN, FieldUnitObj)                    // TB Windows native mode
    External (GP5F, FieldUnitObj)
    External (NOHP, FieldUnitObj)                    // Notify HotPlug
    External (TBSE, FieldUnitObj)                    // TB root port number
    External (WKFN, FieldUnitObj)
    External (TBTS, IntObj)                          // TB enabled
    External (TARS, FieldUnitObj)
    External (FPEN, FieldUnitObj)
    External (FPG1, FieldUnitObj)
    External (FP1L, FieldUnitObj)
    External (CPGN, FieldUnitObj)                    // CIO Hotplug GPIO
    External (CPG1, FieldUnitObj)
    External (TRWA, FieldUnitObj)
    External (TBOD, FieldUnitObj)
    External (TSXW, FieldUnitObj)
    External (RTBT, IntObj)                          // Runtime D3 on TB enabled
    External (RTBC, FieldUnitObj)
    External (TBCD, FieldUnitObj)
    External (USME, FieldUnitObj)
    External (USBP, FieldUnitObj)



    Scope (\_GPE)
    {
        Method (NTFY, 1, Serialized)
        {
            Debug = "TB:_GPE:NTFY"

            // Patch only if in windows native mode and OSX
            If (OSDW () && (\TWIN != Zero) && (NOHP == 0x01) && Arg0 == One)
            {
                Debug = "TB:_GPE:NTFY() - call AMPE ()"

                \_SB.PCI0.RP01.PXSX.AMPE () // Notify UPSB
            }
            Else
            {
                XTFY (Arg0)
            }
        }
    }


    If (((TBTS == One) && (TBSE == One)))
    {
        Scope (\_SB.PCI0.RP01)
        {
            Name (UPN1, 0x01)                                // USBCPortNumber of SSP1/HS03
            Name (UPN2, 0x02)                                // USBCPortNumber of SSP2/HS04

            Name (R020, Zero)
            Name (R024, Zero)
            Name (R028, Zero)
            Name (R02C, Zero)

            Name (R118, Zero)
            Name (R119, Zero)
            Name (R11A, Zero)
            Name (R11C, Zero)
            Name (R120, Zero)
            Name (R124, Zero)
            Name (R128, Zero)
            Name (R12C, Zero)

            Name (R218, Zero)
            Name (R219, Zero)
            Name (R21A, Zero)
            Name (R21C, Zero)
            Name (R220, Zero)
            Name (R224, Zero)
            Name (R228, Zero)
            Name (R22C, Zero)

            Name (R318, Zero)
            Name (R319, Zero)
            Name (R31A, Zero)
            Name (R31C, Zero)
            Name (R320, Zero)
            Name (R324, Zero)
            Name (R328, Zero)
            Name (R32C, Zero)

            Name (R418, Zero)
            Name (R419, Zero)
            Name (R41A, Zero)
            Name (R41C, Zero)
            Name (R420, Zero)
            Name (R424, Zero)
            Name (R428, Zero)
            Name (R42C, Zero)
            Name (RVES, Zero)

            Name (R518, Zero)
            Name (R519, Zero)
            Name (R51A, Zero)
            Name (R51C, Zero)
            Name (R520, Zero)
            Name (R524, Zero)
            Name (R528, Zero)
            Name (R52C, Zero)
            Name (R618, Zero)
            Name (R619, Zero)
            Name (R61A, Zero)
            Name (R61C, Zero)
            Name (R620, Zero)
            Name (R624, Zero)
            Name (R628, Zero)
            Name (R62C, Zero)

            Name (RH10, Zero)
            Name (RH14, Zero)

            Name (POC0, Zero)


            /**
             * Get PCI base address
             * Arg0 = bus, Arg1 = device, Arg2 = function
             */

            // x2 2026-11-25: live MMIO bases (macOS renumbers PCI buses after table load on the X2G2)
            Method (XUPA, 0, Serialized)  // UPSB config base, from RP01's current secondary bus
            {
                Return (MMIO (RP19, Zero, Zero))
            }

            /**
             * Apple ACPI helper, seen in the Macmini7,1 DSDT.
             * osy86's ThunderboltReset also implements it. This X2G2 port inherits
             * the commented method below from benbender's X1C6 DSB0.
             * Apple's MacBookPro14,1 calls TBTC(0x05) for GO2SX from the
             * non-Darwin UPSB._PS3 path.
             * Kept for reference. X2G2 has no TBTC callers, and the P2TR/T2PR
             * fields in this port are scoped inside other methods.
             */
            // Method (TBTC, 1, Serialized)
            // {
            //     Debug = "TB:TBTC"

            //     P2TR = Arg0

            //     Local0 = 0x64
            //     Local1 = T2PR /* T2PR */

            //     While ((Local1 & One) == Zero)
            //     {
            //         If (Local1 == 0xFFFFFFFF)
            //         {
            //             Return (Zero)
            //         }

            //         Local0--
            //         If (Local0 == Zero)
            //         {
            //             Break
            //         }

            //         Local1 = T2PR /* T2PR */
            //         Sleep (0x32)
            //     }

            //     P2TR = Zero

            //     Return (Zero)
            // }

            /**
             * X2G2 mailbox helper. Both helpers use
             * Intel's discrete Thunderbolt mailbox: PCIE2TBT at UPSB + 0x54C
             * and TBT2PCIE at UPSB + 0x548. The ACPI method names are firmware-local.
             *
             * XMBX resolves the live UPSB address via XUPA() and checks that
             * config space is readable. Arg0 includes the command's valid bit.
             * The helper waits up to about one second for acknowledgment.
             *
             * The X2G2 macOS PXSX._PS0 path needs XMBX(0x33) after PCED to resend
             * USB_ON, which HP PEI module 74_0811 sends at cold boot. Reissuing
             * it keeps XHC2 present across USB-C unplug after S3. In testing,
             * XHC2 stayed visible in PCI config space and the hub re-enumerated.
             * XHC2SleepFix.kext handles AppleUSBXHCIAR reinitialization on wake.
             */
            Method (XMBX, 1, Serialized)
            {
                OperationRegion (XMBR, SystemMemory, XUPA (), 0x0550)
                Field (XMBR, DWordAcc, NoLock, Preserve)
                {
                    XUVD,   32,
                    Offset (0x548),
                    XT2P,   32,
                    XP2T,   32
                }

                If (XUVD == 0xFFFFFFFF)
                {
                    Debug = "TB:XMBX - UPSB not readable, skip"
                    Return (0xFF)
                }

                Debug = Concatenate ("TB:XMBX - send ", ToHexString (Arg0))
                Debug = Concatenate ("TB:XMBX - TBT2PCIE before: ", ToHexString (XT2P))
                XP2T = Arg0
                Local0 = 0x64
                Local1 = XT2P
                While (((Local1 & One) == Zero) && (Local0 != Zero))
                {
                    Sleep (0x0A)
                    Local0--
                    Local1 = XT2P
                }

                Debug = Concatenate ("TB:XMBX - TBT2PCIE after: ", ToHexString (Local1))
                If ((Local1 & One) == Zero)
                {
                    Debug = "TB:XMBX - no ack (timeout)"
                }
                Else
                {
                    Debug = "TB:XMBX - ack"
                }

                XP2T = Zero
                Return (Local1)
            }

            Method (XDSA, 1, Serialized)  // DSB<Arg0> config base, from UPSB's current secondary bus
            {
                OperationRegion (XUSR, SystemMemory, XUPA (), 0x20)
                Field (XUSR, ByteAcc, NoLock, Preserve)
                {
                    Offset (0x19),
                    XU19,   8
                }

                Return (MMIO (XU19, Arg0, Zero))
            }

            Method (XNHA, 0, Serialized)  // NHI config base, from DSB0's current secondary bus
            {
                OperationRegion (XD0R, SystemMemory, XDSA (Zero), 0x20)
                Field (XD0R, ByteAcc, NoLock, Preserve)
                {
                    Offset (0x19),
                    XD19,   8
                }

                Return (MMIO (XD19, Zero, Zero))
            }

            Method (XRSA, 0, Serialized)  // NHI BAR0 + 0x39858 (FW_STS at +0xEC), from the current BAR
            {
                OperationRegion (XNHR, SystemMemory, XNHA (), 0x20)
                Field (XNHR, DWordAcc, NoLock, Preserve)
                {
                    Offset (0x10),
                    XN10,   32
                }

                Return (((XN10 & 0xFFFFFFF0) + 0x00039858))
            }

            // x2 2026-11-25: controller power on the TB force-power GPIO (replaces the X1C6 RTD3 PSTA/PON/POFF)
            Method (TPST, 0, Serialized)
            {
                If ((\_SB.GGOV (FPGN) == FPLV))
                {
                    Return (One)
                }

                Return (Zero)
            }

            Method (TPON, 0, Serialized)
            {
                Debug = "TB:TPON - force power on"
                \_SB.TBFP (One)
                Debug = Concatenate ("TB:TPON - force-power GPIO now: ", ToHexString (\_SB.GGOV (FPGN)))
                OperationRegion (XUPR, SystemMemory, XUPA (), 0x04)
                Field (XUPR, DWordAcc, NoLock, Preserve)
                {
                    XUVD,   32
                }

                // RP01 (00:1C.0) PCIe Link Control (cap 0x40 + 0x10) / Link Status (+0x12)
                OperationRegion (XRPL, SystemMemory, MMIO (Zero, 0x1C, Zero), 0x54)
                Field (XRPL, WordAcc, NoLock, Preserve)
                {
                    Offset (0x50),
                    XLCT,   16,
                    XLST,   16
                }

                // Wait 1 s for UPSB config space, retrain RP01
                // (LCTL bit 5), then cycle Link Disable (bit 4) if the bridge still reads all ones.
                // A stock-NVM cold boot with an empty port still failed this test: force power
                // was asserted and the link was active, but the UPSB config space stayed unavailable.
                Local0 = 0x03E8
                While (((Local0 > Zero) && (XUVD == 0xFFFFFFFF)))
                {
                    Sleep (One)
                    Local0--
                }

                If (XUVD == 0xFFFFFFFF)
                {
                    Debug = Concatenate ("TB:TPON - no UPSB after 1 s, RP01 LNKCTL/LNKSTA: ", Concatenate (ToHexString (XLCT), ToHexString (XLST)))
                    XLCT |= 0x20            // Retrain Link
                    Local0 = 0x07D0
                    While (((Local0 > Zero) && (XUVD == 0xFFFFFFFF)))
                    {
                        Sleep (One)
                        Local0--
                    }

                    Debug = Concatenate ("TB:TPON - after retrain, LNKSTA/UPSB: ", Concatenate (ToHexString (XLST), ToHexString (XUVD)))
                }

                If (XUVD == 0xFFFFFFFF)
                {
                    XLCT |= 0x10            // Link Disable
                    Sleep (0x14)
                    XLCT &= ~0x10           // Link Enable
                    Local0 = 0x07D0
                    While (((Local0 > Zero) && (XUVD == 0xFFFFFFFF)))
                    {
                        Sleep (One)
                        Local0--
                    }

                    Debug = Concatenate ("TB:TPON - after link disable/enable, LNKSTA/UPSB: ", Concatenate (ToHexString (XLST), ToHexString (XUVD)))
                }

                Debug = Concatenate ("TB:TPON - UPSB vendor/device: ", XUVD)
            }

            Method (TPOF, 0, Serialized)
            {
                Debug = "TB:TPOF - force power off"
                \_SB.TBFP (Zero)
            }

            Method (MMIO, 3, NotSerialized)
            {
                Local0 = \_SB.PCI0.GPCB () // base address
                Local0 += (Arg0 << 20)
                Local0 += (Arg1 << 15)
                Local0 += (Arg2 << 12)
                Return (Local0)
            }

            // Root port configuration base
            OperationRegion (RPSM, SystemMemory, MMRP (TBSE), 0x54)
            Field (RPSM, DWordAcc, NoLock, Preserve)
            {
                RPVD,   32, 
                RPR4,   8, 
                Offset (0x18), 
                RP18,   8, 
                RP19,   8, 
                RP1A,   8, 
                Offset (0x1C), 
                RP1C,   16, 
                Offset (0x20), 
                R_20,   32, 
                R_24,   32, 
                R_28,   32, 
                R_2C,   32, 
                Offset (0x52), 
                    ,   11, 
                RPLT,   1, 
                Offset (0x54)
            }

            // UPSB (up stream port) configuration base
            // x2: UPSM is declared per method (live address)

            // DSB0 configuration base
            // x2: DNSM is declared per method (live address)

            // DSB1 configuration base
            // x2: DS3M is declared per method (live address)

            // DSB2 configuration base
            // x2: DS4M is declared per method (live address)

            // DSB4 configuration base
            // x2: DS5M is declared per method (live address)
            // x2: NHIM is declared per method (live address)
            // x2: RSTR is declared per method (live address)

            Method (STOR, 0, Serialized)  // x2: save ridge config (used by RP01._INI before the ICM handoff)
            {
                OperationRegion (UPSM, SystemMemory, XUPA (), 0x0550)
                Field (UPSM, DWordAcc, NoLock, Preserve)
                {
                UPVD,   32,
                UP04,   8,
                Offset (0x08),
                CLRD,   32,
                Offset (0x18),
                UP18,   8,
                UP19,   8,
                UP1A,   8,
                Offset (0x1C),
                UP1C,   16,
                Offset (0x20),
                UP20,   32,
                UP24,   32,
                UP28,   32,
                UP2C,   32,
                Offset (0xD2),
                ,   11,
                UPLT,   1,
                Offset (0xD4),
                Offset (0x544),
                UPMB,   1,
                Offset (0x548),
                T2PR,   32,
                P2TR,   32
                }

                OperationRegion (DNSM, SystemMemory, XDSA (Zero), 0xD4)
                Field (DNSM, DWordAcc, NoLock, Preserve)
                {
                DPVD,   32,
                DP04,   8,
                Offset (0x18),
                DP18,   8,
                DP19,   8,
                DP1A,   8,
                Offset (0x1C),
                DP1C,   16,
                Offset (0x20),
                DP20,   32,
                DP24,   32,
                DP28,   32,
                DP2C,   32,
                Offset (0xD2),
                ,   11,
                DPLT,   1,
                Offset (0xD4)
                }

                OperationRegion (DS3M, SystemMemory, XDSA (One), 0x40)
                Field (DS3M, DWordAcc, NoLock, Preserve)
                {
                D3VD,   32,
                D304,   8,
                Offset (0x18),
                D318,   8,
                D319,   8,
                D31A,   8,
                Offset (0x1C),
                D31C,   16,
                Offset (0x20),
                D320,   32,
                D324,   32,
                D328,   32,
                D32C,   32
                }

                OperationRegion (DS4M, SystemMemory, XDSA (0x02), 0x0568)
                Field (DS4M, DWordAcc, NoLock, Preserve)
                {
                D4VD,   32,
                D404,   8,
                Offset (0x18),
                D418,   8,
                D419,   8,
                D41A,   8,
                Offset (0x1C),
                D41C,   16,
                Offset (0x20),
                D420,   32,
                D424,   32,
                D428,   32,
                D42C,   32,
                Offset (0x564),
                DVES,   32
                }

                OperationRegion (DS5M, SystemMemory, XDSA (0x04), 0x40)
                Field (DS5M, DWordAcc, NoLock, Preserve)
                {
                D5VD,   32,
                D504,   8,
                Offset (0x18),
                D518,   8,
                D519,   8,
                D51A,   8,
                Offset (0x1C),
                D51C,   16,
                Offset (0x20),
                D520,   32,
                D524,   32,
                D528,   32,
                D52C,   32
                }

                OperationRegion (NHIM, SystemMemory, XNHA (), 0x40)
                Field (NHIM, DWordAcc, NoLock, Preserve)
                {
                NH00,   32,
                NH04,   8,
                Offset (0x10),
                NH10,   32,
                NH14,   32
                }

                Debug = "TB:INIT - Save Ridge Config on Boot ICM"
                R020 = R_20 /* \_SB.PCI0.RP01.R_20 */
                R024 = R_24 /* \_SB.PCI0.RP01.R_24 */
                R028 = R_28 /* \_SB.PCI0.RP01.R_28 */
                R02C = R_2C /* \_SB.PCI0.RP01.R_2C */
                R118 = UP18 /* UP18 */
                R119 = UP19 /* UP19 */
                R11A = UP1A /* UP1A */
                R11C = UP1C /* UP1C */
                R120 = UP20 /* UP20 */
                R124 = UP24 /* UP24 */
                R128 = UP28 /* UP28 */
                R12C = UP2C /* UP2C */
                R218 = DP18 /* DP18 */
                R219 = DP19 /* DP19 */
                R21A = DP1A /* DP1A */
                R21C = DP1C /* DP1C */
                R220 = DP20 /* DP20 */
                R224 = DP24 /* DP24 */
                R228 = DP28 /* DP28 */
                R228 = DP28 /* DP28 */
                R318 = D318 /* D318 */
                R319 = D319 /* D319 */
                R31A = D31A /* D31A */
                R31C = D31C /* D31C */
                R320 = D320 /* D320 */
                R324 = D324 /* D324 */
                R328 = D328 /* D328 */
                R32C = D32C /* D32C */
                R418 = D418 /* D418 */
                R419 = D419 /* D419 */
                R41A = D41A /* D41A */
                R41C = D41C /* D41C */
                R420 = D420 /* D420 */
                R424 = D424 /* D424 */
                R428 = D428 /* D428 */
                R42C = D42C /* D42C */
                RVES = DVES /* DVES */
                R518 = D518 /* D518 */
                R519 = D519 /* D519 */
                R51A = D51A /* D51A */
                R51C = D51C /* D51C */
                R520 = D520 /* D520 */
                R524 = D524 /* D524 */
                R528 = D528 /* D528 */
                R52C = D52C /* D52C */
                RH10 = NH10 /* NH10 */
                RH14 = NH14 /* NH14 */
                // Log the saved NHI BARs to compare them with the live CNHI readback.
                Debug = Concatenate ("TB:STOR - saved NHI BAR0/BAR1 RH10 RH14: ", Concatenate (ToHexString (RH10), ToHexString (RH14)))
                Debug = "TB:INIT - Store Complete"
            }

            Method (TDBG, 0, NotSerialized)
            {
                Concatenate("TB:TDBG: TBSF - Thunderbolt(TM) SMI Function Number: ", TBSF, Debug)
                Concatenate("TB:TDBG: SOHP - SMI on Hot Plug for TBT devices: ", SOHP, Debug)
                Concatenate("TB:TDBG: TWIN - TbtWin10Support: ", TWIN, Debug)
                Concatenate("TB:TDBG: GP5F - Gpio filter to detect USB Hotplug event: ", GP5F, Debug)
                Concatenate("TB:TDBG: NOHP - Notify on Hot Plug for TBT devices: ", NOHP, Debug)
                Concatenate("TB:TDBG: TBSE - Thunderbolt(TM) Root port selector: ", TBSE, Debug)
                Concatenate("TB:TDBG: WKFN - WAK Finished: ", WKFN, Debug)
                Concatenate("TB:TDBG: TBTS - Thunderbolt support: ", TBTS, Debug)
                Concatenate("TB:TDBG: TARS - TbtAcpiRemovalSupport: ", TARS, Debug)
                // Expected on this P87 setup: FPEN = 0, FPG1 = 0, FP1L = 0.
                // HP CGWR ignores FPEN, and the stock DSDT does not use FPG1 or FP1L.
                // This SSDT requests force power via HP TBFP(1), which uses FPGN (GPP_E4)
                // and FPLV (1, active high). TPON logs the live GPIO level after the call.
                Concatenate("TB:TDBG: FPEN - TbtFrcPwrEn: ", FPEN, Debug)
                Concatenate("TB:TDBG: FPG1 - TbtFrcPwrGpioNo: ", FPG1, Debug)
                Concatenate("TB:TDBG: FP1L - TbtFrcPwrGpioLevel: ", FP1L, Debug)
                Concatenate("TB:TDBG: CPG1 - TbtCioPlugEventGpioNo: ", CPG1, Debug)
                Concatenate("TB:TDBG: TRWA - Titan Ridge Osup command: ", TRWA, Debug)
                Concatenate("TB:TDBG: TBOD - Rtd3TbtOffDelay TBT RTD3 Off Delay: ", TBOD, Debug)
                Concatenate("TB:TDBG: TSXW - TbtSxWakeSwitchLogicEnable Set True if TBT_WAKE_N will be routed to PCH WakeB at Sx entry point. HW logic is required: ", TSXW, Debug)
                Concatenate("TB:TDBG: RTBT - RP01 Thunderbolt force-on request: ", RTBT, Debug)
                Concatenate("TB:TDBG: RTBC - Enable TBT RTD3 CLKREQ mask: ", RTBC, Debug)
                Concatenate("TB:TDBG: TBCD - TBT RTD3 CLKREQ mask delay: ", TBCD, Debug)
                Concatenate("TB:TDBG: USBP - Allow USB2 PHY Core Power Gating (ALLOW_USB2_CORE_PG): ", USBP, Debug)
                Concatenate("TB:TDBG: USME - X2G2 tested at 0 with HS01 and SS01 on XHC2: ", USME, Debug)
            }

            /**
             * Thunderbolt status
             */
            Method (TBST, 0, Serialized)
            {
                OperationRegion (UPSM, SystemMemory, XUPA (), 0x0550)
                Field (UPSM, DWordAcc, NoLock, Preserve)
                {
                UPVD,   32,
                UP04,   8,
                Offset (0x08),
                CLRD,   32,
                Offset (0x18),
                UP18,   8,
                UP19,   8,
                UP1A,   8,
                Offset (0x1C),
                UP1C,   16,
                Offset (0x20),
                UP20,   32,
                UP24,   32,
                UP28,   32,
                UP2C,   32,
                Offset (0xD2),
                ,   11,
                UPLT,   1,
                Offset (0xD4),
                Offset (0x544),
                UPMB,   1,
                Offset (0x548),
                T2PR,   32,
                P2TR,   32
                }

                OperationRegion (DNSM, SystemMemory, XDSA (Zero), 0xD4)
                Field (DNSM, DWordAcc, NoLock, Preserve)
                {
                DPVD,   32,
                DP04,   8,
                Offset (0x18),
                DP18,   8,
                DP19,   8,
                DP1A,   8,
                Offset (0x1C),
                DP1C,   16,
                Offset (0x20),
                DP20,   32,
                DP24,   32,
                DP28,   32,
                DP2C,   32,
                Offset (0xD2),
                ,   11,
                DPLT,   1,
                Offset (0xD4)
                }

                OperationRegion (DS3M, SystemMemory, XDSA (One), 0x40)
                Field (DS3M, DWordAcc, NoLock, Preserve)
                {
                D3VD,   32,
                D304,   8,
                Offset (0x18),
                D318,   8,
                D319,   8,
                D31A,   8,
                Offset (0x1C),
                D31C,   16,
                Offset (0x20),
                D320,   32,
                D324,   32,
                D328,   32,
                D32C,   32
                }

                OperationRegion (DS4M, SystemMemory, XDSA (0x02), 0x0568)
                Field (DS4M, DWordAcc, NoLock, Preserve)
                {
                D4VD,   32,
                D404,   8,
                Offset (0x18),
                D418,   8,
                D419,   8,
                D41A,   8,
                Offset (0x1C),
                D41C,   16,
                Offset (0x20),
                D420,   32,
                D424,   32,
                D428,   32,
                D42C,   32,
                Offset (0x564),
                DVES,   32
                }

                OperationRegion (DS5M, SystemMemory, XDSA (0x04), 0x40)
                Field (DS5M, DWordAcc, NoLock, Preserve)
                {
                D5VD,   32,
                D504,   8,
                Offset (0x18),
                D518,   8,
                D519,   8,
                D51A,   8,
                Offset (0x1C),
                D51C,   16,
                Offset (0x20),
                D520,   32,
                D524,   32,
                D528,   32,
                D52C,   32
                }

                OperationRegion (NHIM, SystemMemory, XNHA (), 0x40)
                Field (NHIM, DWordAcc, NoLock, Preserve)
                {
                NH00,   32,
                NH04,   8,
                Offset (0x10),
                NH10,   32,
                NH14,   32
                }

                Debug = Concatenate ("TB:TBST - MDUV: ", \_SB.PCI0.RP01.PXSX.MDUV)
                Debug = Concatenate ("TB:TBST - NHI: ", NH00)
                Debug = Concatenate ("TB:TBST - Root port: ", \_SB.PCI0.RP01.RPVD)
                Debug = Concatenate ("TB:TBST - Upstream port: ", UPVD)
                Debug = Concatenate ("TB:TBST - DSB0: ", DPVD)
                Debug = Concatenate ("TB:TBST - DSB1: ", D3VD)
                Debug = Concatenate ("TB:TBST - DSB2: ", D4VD)
                // D5VD is the inherited field name for the
                // vendor/device ID at PCI device 4, function 0 below UPSB. The X2G2
                // has no bridge there and reads 0xFFFFFFFF for that config dword.
                Debug = Concatenate ("TB:TBST - DSB4 (Single-port TB configuration: Expecting 0xFFFFFFFF): ", D5VD)
            }

            /**
             * ICM Disable

             * Disable ICM to allow the OSX-driver to take control
             *
             * #define REG_FW_STS			        0x39944
             * #define REG_FW_STS_NVM_AUTH_DONE	    BIT(31)
             * #define REG_FW_STS_CIO_RESET_REQ	    BIT(30)
             * #define REG_FW_STS_ICM_EN_CPU		BIT(2)
             * #define REG_FW_STS_ICM_EN_INVERT	    BIT(1)
             * #define REG_FW_STS_ICM_EN		    BIT(0)
             *
             * Source: https://github.com/torvalds/linux/blob/master/drivers/thunderbolt/nhi.h
             */ 
            // x2 2026-11-28 ICMD breadcrumbs, printed on demand by RMDT.DBG7 (SSDT-Debug + ACPIDebug.kext)
            Name (XB01, 0xDEAD)   // live FW_STS at ICMD entry (0xDEAD = NHI cfg/BAR unreadable)
            Name (XB02, Zero)     // phase: 1 = ICM seen at entry, 2 = CNHI ok, 3 = CNHI failed
            Name (XB03, 0xDEAD)   // ICME after CNHI (before kill)
            Name (XB04, 0xDEAD)   // ICME after kill path
            Name (XB05, 0xDEAD)   // NHI VID/DID at entry
            Name (XB06, 0xDEAD)   // NHI BAR0 at entry
            Name (XB07, 0xDEAD)   // FW_STS after clearing ICM_EN_INVERT (bit1)
            Name (XB08, 0xDEAD)   // PCIE2CIO_CMD after CIO reset
            Name (XB09, 0xDEAD)   // FW_STS 1 s after CIO reset

            Method (ICMD, 0, Serialized)
            {
                // Take an optional snapshot of FW_STS using the
                // boot-time NHI address. Continue through CNHI even if the snapshot shows
                // a running ICM. A Windows/Linux warm reboot can leave ICM active, which
                // prevented macOS from exposing the full Thunderbolt switch.
                Debug = "TB:ICMD - Disable ICM"
                Local0 = XNCP ()
                OperationRegion (XNCF, SystemMemory, Local0, 0x14)
                Field (XNCF, DWordAcc, NoLock, Preserve)
                {
                    XNVD,   32, 
                    Offset (0x10), 
                    XNB0,   32
                }

                XB05 = XNVD
                XB06 = XNB0
                If (((XNVD != 0xFFFFFFFF) && ((XNB0 & 0xFFFFFFF0) != Zero)))
                {
                    OperationRegion (XNFW, SystemMemory, ((XNB0 & 0xFFFFFFF0) + 0x00039944), 0x04)
                    Field (XNFW, DWordAcc, NoLock, Preserve)
                    {
                        XFWS,   32
                    }

                    XB01 = XFWS
                    Debug = Concatenate ("TB:ICMD - FW_STS live: ", XFWS)
                    If (((XFWS != 0xFFFFFFFF) && (XFWS & 0x80000000)))
                    {
                        // VERIFIED 2026-11-28 (TBFWS): skipping leaves the ICM running under macOS (live FW_STS
                        // 0x800001A2 with the Apple driver loaded, no switch) -> fall through to CNHI + kill.
                        Debug = "TB:ICMD - ICM up from previous OS -> kill"
                        XB02 = One
                    }
                }

                \_SB.PCI0.RP01.POC0 = One
                If (\_SB.PCI0.RP01.CNHI ())
                {
                    OperationRegion (RSTR, SystemMemory, XRSA (), 0x0100)
                    Field (RSTR, DWordAcc, NoLock, Preserve)
                    {
                        XCIO,   32,
                        Offset (0xB8),
                        ISTA,   32,
                        Offset (0xEC),
                        ICME,   32
                    }

                    Debug = Concatenate ("TB:ICMD - ICME 1: ", ICME)
                    XB02 = 0x02
                    XB03 = ICME
                    If ((ICME != 0xFFFFFFFF))
                    {
                        \_SB.PCI0.RP01.WTLT ()
                        If ((ICME & 0x80000003))
                        {
                            Debug = "TB:ICMD - ICM running, resetting"
                            ICME = 0x0102
                            Local0 = 0x03E8
                            While (((ICME & One) == Zero))
                            {
                                Local0--
                                If ((Local0 == Zero))
                                {
                                    Break
                                }

                                Sleep (One)
                            }

                            Sleep (0x03E8)
                        }

                        Debug = Concatenate ("TB:ICMD - ICME 2: ", ICME)
                        XB04 = ICME
                        // x2 experiment 2026-11-28: a killed ICM leaves 0x1A2 (bit1 INVERT set); cold boot = 0x1A0.
                        // Clear bit1, then CIO-reset the ridge (Linux icm_ar_cio_reset) so it matches a cold start.
                        If (((ICME & 0x80000002) == 0x02))
                        {
                            ICME &= ~0x02
                            XB07 = ICME
                            Local4 = XUPA ()
                            Local6 = XVSC (Local4)
                            If ((Local6 != Zero))
                            {
                                XB08 = XCIR ((Local4 + Local6))
                                Sleep (0x03E8)
                                XB09 = ICME
                            }
                        }
                    }
                }
                Else
                {
                    XB02 = 0x03
                    Debug = "TB:ICMD - CNHI failed"
                }

                \_SB.PCI0.RP01.POC0 = Zero
            }

            Method (XR32, 1, Serialized)
            {
                OperationRegion (XRGN, SystemMemory, Arg0, 0x04)
                Field (XRGN, DWordAcc, NoLock, Preserve)
                {
                    XRVL,   32
                }

                Return (XRVL)
            }

            Method (XW32, 2, Serialized)
            {
                OperationRegion (XWGN, SystemMemory, Arg0, 0x04)
                Field (XWGN, DWordAcc, NoLock, Preserve)
                {
                    XWVL,   32
                }

                XWVL = Arg1
            }

            // Boot-time NHI config probe. After CNHI, XRSA follows the live DSB0 secondary bus.
            Method (XNCP, 0, NotSerialized)
            {
                Return (MMIO ((RP19 + 0x02), Zero, Zero))
            }

            // Find the first vendor-specific extended capability in UPSB config space.
            Method (XVSC, 1, NotSerialized)
            {
                Local0 = 0x0100
                While (((Local0 >= 0x0100) && (Local0 < 0x1000)))
                {
                    Local1 = XR32 ((Arg0 + Local0))
                    If (((Local1 == 0xFFFFFFFF) || (Local1 == Zero)))
                    {
                        Break
                    }

                    If (((Local1 & 0xFFFF) == 0x0B))
                    {
                        Return (Local0)
                    }

                    Local0 = ((Local1 >> 0x14) & 0x0FFC)
                }

                Return (Zero)
            }

            // Send CIO reset through the VSEC and return the final PCIE2CIO_CMD.
            Method (XCIR, 1, Serialized)
            {
                XW32 ((Arg0 + 0x34), 0x0200)
                XW32 ((Arg0 + 0x30), 0x40300050)
                Local0 = 0x64
                While ((XR32 ((Arg0 + 0x30)) & 0x40000000))
                {
                    Local0--
                    If ((Local0 == Zero))
                    {
                        Break
                    }

                    Sleep (0x32)
                }

                Return (XR32 ((Arg0 + 0x30)))
            }

            // Start the firmware connection manager for Windows and Linux. Skip if
            // FW_STS.ICM_EN (bit 0) is already set. At RP01._INI, the firmware bus
            // numbering puts the UPSB at RP01.sec and the NHI at RP01.sec+2.
            //
            // Follow Linux icm_firmware_start(): request a CIO reset, set INVERT,
            // reset through the UPSB vendor capability, and wait for FW_STS bit 31.
            // INVERT changes the ARC startup state without modifying the NVM default
            // (EE_ARC_ENABLE, digital offset 0x81 bit 7).
            //
            // HP rev46 stock/native reports 0x800001A1 after automatic startup.
            // Apple mode starts at 0x000001A0 and reaches 0x800001A2 after ICMS.
            // Bit 0 remains 0 in 0x800001A2, and strict configuration expects 1.
            // Windows does not care if Bit 0 0 and accepts 0x800001A2 as to use ICM.
            // Ubuntu rejects if Bit 0 0, so use thunderbolt.start_icm=1 to start ICM.
            // for Ubuntu's firmware-CM probe on this boot path.
            Method (ICMS, 0, Serialized)
            {
                If (OSDW ())
                {
                    Return (Zero)
                }

                Local0 = XNCP ()
                OperationRegion (NHCF, SystemMemory, Local0, 0x14)
                Field (NHCF, DWordAcc, NoLock, Preserve)
                {
                    NVID,   32, 
                    NCMD,   32, 
                    Offset (0x10), 
                    NBA0,   32
                }

                Debug = Concatenate ("TB:ICMS - NHI VID/DID: ", NVID)
                If ((NVID == 0xFFFFFFFF))
                {
                    Return (Zero)
                }

                Local1 = (NBA0 & 0xFFFFFFF0)
                Debug = Concatenate ("TB:ICMS - NHI BAR0: ", Local1)
                If (((Local1 == Zero) || (Local1 == 0xFFFFFFF0)))
                {
                    Return (Zero)
                }

                NCMD |= 0x06
                OperationRegion (NHFW, SystemMemory, (Local1 + 0x00039944), 0x04)
                Field (NHFW, DWordAcc, NoLock, Preserve)
                {
                    FWST,   32
                }

                Debug = Concatenate ("TB:ICMS - FW_STS 1: ", FWST)
                If ((FWST == 0xFFFFFFFF))
                {
                    Return (Zero)
                }

                // icm_firmware_running(): ICM_EN (bit0)
                If ((FWST & One))
                {
                    Return (One)
                }

                // icm_ar_is_supported(): first PCI_EXT_CAP_ID_VNDR (0x0B) on the upstream port (UPSB, bus RP01.sec)
                Local4 = XUPA ()
                Local6 = XVSC (Local4)

                Debug = Concatenate ("TB:ICMS - UPSB VSEC: ", Local6)
                If ((Local6 == Zero))
                {
                    Return (Zero)
                }

                // icm_firmware_reset(): put ARC to wait for CIO reset event
                FWST |= 0x40000000
                // re-start ARC
                FWST |= 0x06
                // icm_ar_cio_reset(): pcie2cio_write(TB_CFG_SWITCH=2, port 0, index 0x50, BIT(9))
                Debug = Concatenate ("TB:ICMS - PCIE2CIO_CMD: ", XCIR ((Local4 + Local6)))
                // icm_firmware_start(): wait for NVM_AUTH_DONE (bit31), 10 x 300 ms
                Local2 = 0x0A
                While (((FWST & 0x80000000) == Zero))
                {
                    Local2--
                    If ((Local2 == Zero))
                    {
                        Break
                    }

                    Sleep (0x012C)
                }

                Debug = Concatenate ("TB:ICMS - FW_STS 2: ", FWST)
                Return (One)
            }

            /**
             * PCI bus check for plug detection. Apple uses
             * DS18.CMPE on MacPro7,1; HP uses NTFY(1) in its Windows path.
             * Calling CMPE from the macOS NTFY branch ran a bus check on each
             * reconnect but did not fix the post-wake USB replug failure.
             * On macOS, XHC2SleepFix.kext sets kUSBSleepSupported=false on Alpine Ridge XHC2
             * so AppleUSBXHCIAR reinitializes the controller on wake and USB devices can re-enumerate.
             */
            // Method (CMPE, 0, Serialized)
            // {
            //     Debug = "TB:CMPE"

            //     Notify (\_SB.PCI0.RP01, Zero) // Bus Check
            // }

            Method (CNHI, 0, Serialized)
            {
                OperationRegion (UPSM, SystemMemory, XUPA (), 0x0550)
                Field (UPSM, DWordAcc, NoLock, Preserve)
                {
                UPVD,   32,
                UP04,   8,
                Offset (0x08),
                CLRD,   32,
                Offset (0x18),
                UP18,   8,
                UP19,   8,
                UP1A,   8,
                Offset (0x1C),
                UP1C,   16,
                Offset (0x20),
                UP20,   32,
                UP24,   32,
                UP28,   32,
                UP2C,   32,
                Offset (0xD2),
                ,   11,
                UPLT,   1,
                Offset (0xD4),
                Offset (0x544),
                UPMB,   1,
                Offset (0x548),
                T2PR,   32,
                P2TR,   32
                }

                OperationRegion (DNSM, SystemMemory, XDSA (Zero), 0xD4)
                Field (DNSM, DWordAcc, NoLock, Preserve)
                {
                DPVD,   32,
                DP04,   8,
                Offset (0x18),
                DP18,   8,
                DP19,   8,
                DP1A,   8,
                Offset (0x1C),
                DP1C,   16,
                Offset (0x20),
                DP20,   32,
                DP24,   32,
                DP28,   32,
                DP2C,   32,
                Offset (0xD2),
                ,   11,
                DPLT,   1,
                Offset (0xD4)
                }

                OperationRegion (DS3M, SystemMemory, XDSA (One), 0x40)
                Field (DS3M, DWordAcc, NoLock, Preserve)
                {
                D3VD,   32,
                D304,   8,
                Offset (0x18),
                D318,   8,
                D319,   8,
                D31A,   8,
                Offset (0x1C),
                D31C,   16,
                Offset (0x20),
                D320,   32,
                D324,   32,
                D328,   32,
                D32C,   32
                }

                OperationRegion (DS4M, SystemMemory, XDSA (0x02), 0x0568)
                Field (DS4M, DWordAcc, NoLock, Preserve)
                {
                D4VD,   32,
                D404,   8,
                Offset (0x18),
                D418,   8,
                D419,   8,
                D41A,   8,
                Offset (0x1C),
                D41C,   16,
                Offset (0x20),
                D420,   32,
                D424,   32,
                D428,   32,
                D42C,   32,
                Offset (0x564),
                DVES,   32
                }

                OperationRegion (DS5M, SystemMemory, XDSA (0x04), 0x40)
                Field (DS5M, DWordAcc, NoLock, Preserve)
                {
                D5VD,   32,
                D504,   8,
                Offset (0x18),
                D518,   8,
                D519,   8,
                D51A,   8,
                Offset (0x1C),
                D51C,   16,
                Offset (0x20),
                D520,   32,
                D524,   32,
                D528,   32,
                D52C,   32
                }

                OperationRegion (NHIM, SystemMemory, XNHA (), 0x40)
                Field (NHIM, DWordAcc, NoLock, Preserve)
                {
                NH00,   32,
                NH04,   8,
                Offset (0x10),
                NH10,   32,
                NH14,   32
                }

                Debug = "TB:CNHI"
                
                Local0 = 10

                Debug = "TB:CNHI - Configure root port"
                While (Local0)
                {
                    R_20 = R020 // Memory Base/Limit
                    R_24 = R024 // Prefetch Base/Limit
                    R_28 = R028 /* \_SB.PCI0.RP01.R028 */
                    R_2C = R02C /* \_SB.PCI0.RP01.R02C */
                    RPR4 = 0x07 // Command
                
                    If (R020 == R_20) // read back check
                    {
                        Break
                    }

                    Sleep (One)
                    Local0--
                }

                If (R020 != R_20) // configure root port failed
                {
                    Debug = "TB:CNHI - Error: configure root port failed"

                    Return (Zero)
                }

                Local0 = 10

                Debug = "TB:CNHI - Configure UPSB"
                While (Local0)
                {

                    UP18 = R118 // UPSB Pri Bus
                    UP19 = R119 // UPSB Sec Bus
                    UP1A = R11A // UPSB Sub Bus
                    UP1C = R11C // UPSB IO Base/Limit
                    UP20 = R120 // UPSB Memory Base/Limit
                    UP24 = R124 // UPSB Prefetch Base/Limit
                    UP28 = R128 /* \_SB.PCI0.RP01.R128 */
                    UP2C = R12C /* \_SB.PCI0.RP01.R12C */
                    UP04 = 0x07 // Command

                    If (R119 == UP19) // read back check
                    {
                        Break
                    }

                    Sleep (One)
                    Local0--
                }

                If (R119 != UP19) // configure UPSB failed
                {
                    Debug = "TB:CNHI - Error: configure UPSB failed"

                    Return (Zero)
                }

                Debug = "TB:CNHI - Wait for link training"
                If (WTLT () != One)
                {
                    Debug = "TB:CNHI - Error: Wait for link training failed"

                    Return (Zero)
                }

                Local0 = 10

                // Configure DSB0
                Debug = "TB:CNHI - Configure DSB"
                While (Local0)
                {
                    DP18 = R218 // Pri Bus
                    DP19 = R219 // Sec Bus
                    DP1A = R21A // Sub Bus
                    DP1C = R21C // IO Base/Limit
                    DP20 = R220 // Memory Base/Limit
                    DP24 = R224 // Prefetch Base/Limit
                    DP28 = R228 /* \_SB.PCI0.RP01.R228 */
                    DP2C = R22C /* \_SB.PCI0.RP01.R22C */
                    DP04 = 0x07 // Command
                    Debug = "TB:CNHI - Configure NHI Dp 0 done"

                    D318 = R318 // Pri Bus
                    D319 = R319 // Sec Bus
                    D31A = R31A // Sub Bus
                    D31C = R31C // IO Base/Limit
                    D320 = R320 // Memory Base/Limit
                    D324 = R324 // Prefetch Base/Limit
                    D328 = R328 /* \_SB.PCI0.RP01.R328 */
                    D32C = R32C /* \_SB.PCI0.RP01.R32C */
                    D304 = 0x07 // Command
                    Debug = "TB:CNHI - Configure NHI Dp 3 done"

                    D418 = R418 // Pri Bus
                    D419 = R419 // Sec Bus
                    D41A = R41A // Sub Bus
                    D41C = R41C // IO Base/Limit
                    D420 = R420 // Memory Base/Limit
                    D424 = R424 // Prefetch Base/Limit
                    D428 = R428 /* \_SB.PCI0.RP01.R428 */
                    D42C = R42C /* \_SB.PCI0.RP01.R42C */
                    DVES = RVES // DSB2 0x564
                    D404 = 0x07 // Command
                    Debug = "TB:CNHI - Configure NHI Dp 4 done"

                    D518 = R518 // Pri Bus
                    D519 = R519 // Sec Bus
                    D51A = R51A // Sub Bus
                    D51C = R51C // IO Base/Limit
                    D520 = R520 // Memory Base/Limit
                    D524 = R524 // Prefetch Base/Limit
                    D528 = R528 /* \_SB.PCI0.RP01.R528 */
                    D52C = R52C /* \_SB.PCI0.RP01.R52C */
                    D504 = 0x07 // Command
                    Debug = "TB:CNHI - Configure NHI Dp 5 done"

                    If (R219 == DP19)
                    {
                        Break
                    }

                    Sleep (One)
                    Local0--
                }

                If (R219 != DP19) // configure DSB failed
                {
                    Debug = "TB:CNHI - Error: configure DSB failed"

                    Return (Zero)
                }

                If (WTDL () != One)
                {
                    Debug = "TB:CNHI - Error: Configure NHI DPs failed"

                    Return (Zero)
                }

                // Configure NHI
                Debug = "TB:CNHI - Configure NHI"
                // Log the NHI config address and saved/live BARs while retrying.
                // A stock-NVM test failed to read back the BAR0 write and left ICM active under macOS.
                // Allow up to about 2 s for the BAR readback.
                Debug = Concatenate ("TB:CNHI - NHI cfg base XNHA: ", ToHexString (XNHA ()))
                Debug = Concatenate ("TB:CNHI - saved RH10/RH14: ", Concatenate (ToHexString (RH10), ToHexString (RH14)))
                Debug = Concatenate ("TB:CNHI - NHI VID before: ", ToHexString (NH00))
                Debug = Concatenate ("TB:CNHI - NHI BAR0 before: ", ToHexString (NH10))
                Debug = Concatenate ("TB:CNHI - DSB0 mem base/limit (0x20): ", ToHexString (DP20))

                // x2 2026-12-01 FIX (stock NVM): STOR runs before the BIOS-assisted ICM has the NHI configured, so it saves
                // NHI BAR0/BAR1 = FFFFFFFF. Writing FFFFFFFF to a BAR is a size probe (reads back FFFC0000 = 256 KiB BAR), so
                // the read-back check could never pass (00:13 log). Use the base of DSB0's memory window instead (the NHI is
                // DSB0's only child; the window is >= 256 KiB when base <= limit). BAR1 = 0 (32-bit placement).
                If ((RH10 == 0xFFFFFFFF) || ((RH10 & 0xFFFFFFF0) == Zero))
                {
                    Local2 = ((DP20 & 0xFFF0) << 0x10)              // window base  [31:20]
                    Local3 = ((DP20 & 0xFFF00000) | 0x000FFFFF)     // window limit [31:20] + 1 MiB - 1
                    Debug = Concatenate ("TB:CNHI - saved NHI BAR invalid, DSB0 window base ", Concatenate (ToHexString (Local2), Concatenate (" limit ", ToHexString (Local3))))
                    If ((DP20 != 0xFFFFFFFF) && (Local2 != Zero) && (Local3 > Local2) && ((Local3 - Local2) >= 0x0003FFFF))
                    {
                        RH10 = Local2
                        RH14 = Zero
                        Debug = Concatenate ("TB:CNHI - using NHI BAR0 ", ToHexString (RH10))
                    }
                    Else
                    {
                        Debug = "TB:CNHI - DSB0 window not usable, cannot place NHI BAR"
                    }
                }

                Local0 = 2000
                Local1 = Zero

                While (Local0)
                {
                    NH10 = RH10 // NHI BAR 0
                    NH14 = RH14 // NHI BAR 1
                    NH04 = 0x07 // NHI Command

                    If (RH10 == NH10)
                    {
                        Break
                    }

                    If ((Local1 % 0xC8) == Zero)
                    {
                        Debug = Concatenate ("TB:CNHI - retry ms ", Concatenate (ToDecimalString (Local1), Concatenate (" VID ", Concatenate (ToHexString (NH00), Concatenate (" BAR0 ", ToHexString (NH10))))))
                    }

                    Sleep (One)
                    Local0--
                    Local1++
                }

                Debug = Concatenate ("TB:CNHI - NHI loop end ms ", Concatenate (ToDecimalString (Local1), Concatenate (" VID ", Concatenate (ToHexString (NH00), Concatenate (" BAR0 ", ToHexString (NH10))))))

                If (RH10 != NH10) // configure failed
                {
                    Debug = "TB:CNHI - Error: Configure NHI failed"

                    Return (Zero)
                }

                Debug = "TB:CNHI - Configure NHI0 done"

                Return (One)
            }

            /**
             * Uplink check
             */
            Method (UPCK, 0, Serialized)
            {
                OperationRegion (UPSM, SystemMemory, XUPA (), 0x0550)
                Field (UPSM, DWordAcc, NoLock, Preserve)
                {
                UPVD,   32,
                UP04,   8,
                Offset (0x08),
                CLRD,   32,
                Offset (0x18),
                UP18,   8,
                UP19,   8,
                UP1A,   8,
                Offset (0x1C),
                UP1C,   16,
                Offset (0x20),
                UP20,   32,
                UP24,   32,
                UP28,   32,
                UP2C,   32,
                Offset (0xD2),
                ,   11,
                UPLT,   1,
                Offset (0xD4),
                Offset (0x544),
                UPMB,   1,
                Offset (0x548),
                T2PR,   32,
                P2TR,   32
                }

                Debug = Concatenate ("TB:UPCK - Up Stream VID/DID: ", UPVD)

                // Accepts every intel device
                If ((UPVD & 0xFFFF) == 0x8086)
                {
                    Return (One)
                }

                Return (Zero)
            }

            /**
             * Uplink training check
             */
            Method (ULTC, 0, Serialized)
            {
                OperationRegion (UPSM, SystemMemory, XUPA (), 0x0550)
                Field (UPSM, DWordAcc, NoLock, Preserve)
                {
                UPVD,   32,
                UP04,   8,
                Offset (0x08),
                CLRD,   32,
                Offset (0x18),
                UP18,   8,
                UP19,   8,
                UP1A,   8,
                Offset (0x1C),
                UP1C,   16,
                Offset (0x20),
                UP20,   32,
                UP24,   32,
                UP28,   32,
                UP2C,   32,
                Offset (0xD2),
                ,   11,
                UPLT,   1,
                Offset (0xD4),
                Offset (0x544),
                UPMB,   1,
                Offset (0x548),
                T2PR,   32,
                P2TR,   32
                }

                Debug = "TB:ULTC"

                If (RPLT == Zero)
                {
                    If (UPLT == Zero)
                    {
                        Return (One)
                    }
                }

                Return (Zero)
            }

            /**
             * Wait for link training
             */
            Method (WTLT, 0, Serialized)
            {
                // Debug = "TB:WTLT"

                Local0 = 0x07D0
                Local1 = Zero

                While (Local0)
                {
                    If (RPR4 == 0x07)
                    {
                        If (ULTC ())
                        {
                            If (UPCK ())
                            {
                                Local1 = One
                                Break
                            }
                        }
                    }

                    Sleep (One)
                    Local0--
                }

                Return (Local1)
            }

            /**
             * Downlink training check
             */
            Method (DLTC, 0, Serialized)
            {
                OperationRegion (UPSM, SystemMemory, XUPA (), 0x0550)
                Field (UPSM, DWordAcc, NoLock, Preserve)
                {
                UPVD,   32,
                UP04,   8,
                Offset (0x08),
                CLRD,   32,
                Offset (0x18),
                UP18,   8,
                UP19,   8,
                UP1A,   8,
                Offset (0x1C),
                UP1C,   16,
                Offset (0x20),
                UP20,   32,
                UP24,   32,
                UP28,   32,
                UP2C,   32,
                Offset (0xD2),
                ,   11,
                UPLT,   1,
                Offset (0xD4),
                Offset (0x544),
                UPMB,   1,
                Offset (0x548),
                T2PR,   32,
                P2TR,   32
                }

                OperationRegion (DNSM, SystemMemory, XDSA (Zero), 0xD4)
                Field (DNSM, DWordAcc, NoLock, Preserve)
                {
                DPVD,   32,
                DP04,   8,
                Offset (0x18),
                DP18,   8,
                DP19,   8,
                DP1A,   8,
                Offset (0x1C),
                DP1C,   16,
                Offset (0x20),
                DP20,   32,
                DP24,   32,
                DP28,   32,
                DP2C,   32,
                Offset (0xD2),
                ,   11,
                DPLT,   1,
                Offset (0xD4)
                }

                // Debug = "TB:DLTC"

                If (RPLT == Zero)
                {
                    If (UPLT == Zero)
                    {
                        If (DPLT == Zero)
                        {
                            Return (One)
                        }
                    }
                }

                Return (Zero)
            }

            /**
             * Wait for downlink training
             */
            Method (WTDL, 0, Serialized)
            {
                // Debug = "TB:WTDL"

                Local0 = 0x07D0
                Local1 = Zero
                While (Local0)
                {
                    If (RPR4 == 0x07)
                    {
                        If (DLTC ())
                        {
                            If (UPCK ())
                            {
                                Local1 = One
                                Break
                            }
                        }
                    }

                    Sleep (One)
                    Local0--
                }

                Return (Local1)
            }

            Name (IIP3, Zero)
            Name (PRSR, Zero)
            Name (PCIA, One)

            /**
             * Bring up PCI link
             * Train downstream link
             */
            Method (PCEU, 0, Serialized)
            {
                Debug = "TB:PCEU"
                PRSR = Zero

                Debug = "TB:PCEU - Put upstream bridge back into D0 "
                If (PSTX != Zero)
                {
                    Debug = "TB:PCEU - exit D0, restored = true"
                    PRSR = One
                    PSTX = Zero
                }

                If (LDXX == One)
                {
                    Debug = "TB:PCEU - Clear link disable on upstream bridge"
                    Debug = "TB:PCEU - clear link disable, restored = true"
                    PRSR = One
                    LDXX = Zero
                }

                // If (\_SB.PCI0.RP01.PXSX.DSB0.NHI0.XRTE != Zero)
                // {
                //     Debug = "TB:PCEU - XRST changed, restored = true"
                //     \_SB.PCI0.RP01.PRSR = One
                //     \_SB.PCI0.RP01.PXSX.DSB0.NHI0.XRST (Zero)
                // }
            }

            /**
             * Bring down PCI link
             */
            Method (PCDA, 0, Serialized)
            {
                Debug = "TB:PCDA"
                If (POFX () != Zero)
                {
                    PCIA = Zero

                    Debug = "TB:PCDA - Put upstream bridge into D3"
                    PSTX = 0x03

                    Debug = "TB:PCDA - Set link disable on upstream bridge"
                    LDXX = One

                    Local5 = (Timer + 10000000)
                    While (Timer <= Local5)
                    {
                        Debug = "TB:PCDA - Wait for link to drop..."
                        If (LACR == One)
                        {
                            If (LACT == Zero)
                            {
                                Debug = "TB:PCDA - No link activity"
                                Break
                            }
                        }
                        ElseIf (^PXSX.AVND == 0xFFFFFFFF)
                        {
                            Debug = "TB:PCDA - UPSB is down - VID/DID is -1"
                            Break
                        }

                        Sleep (0x0A)
                    }

                    Debug = "TB:PCDA - Request PCI-GPIO to be disabled"
                    GPCI = Zero
                    UGIO ()
                }
                Else
                {
                    Debug = "TB:PCDA - Already disabled, not disabling"
                }

                IIP3 = One
            }

            /**
             * Returns true if both TB and TB-USB are idle
             */
            Method (POFX, 0, Serialized)
            {
                Debug = Concatenate ("TB:POFX - Result (!RTBT && !RUSB): ", (!RTBT && !^PXSX.DSB2.RUSB))

                Return ((!RTBT && !^PXSX.DSB2.RUSB))
            }

            Name (GPCI, One)
            Name (GNHI, One)
            Name (GXCI, One)
            Name (RTBT, One)
            Name (RUSB, One)
            Name (CTPD, Zero)


            /**
             * Send power down ack to CP
             */
            Method (CTBT, 0, Serialized)
            {
                Debug = "TB:CTBT"

                // If ((GGDV (0x02060000) == One) && (\_SB.PCI0.RP01.PXSX.AVND != 0xFFFFFFFF))
                If (\_SB.PCI0.RP01.TPST () == One && ^PXSX.AVND != 0xFFFFFFFF)
                {
                    Debug = "TB:CTBT - UPSB-device enabled"
                    Local2 = ^PXSX.CRMW (0x3C, Zero, 0x02, 0x04000000, 0x04000000)

                    If (Local2 == Zero)
                    {
                        Debug = "TB:CTBT - Set CP_ACK_POWERDOWN_OVERRIDE"
                        CTPD = One
                    }
                }
                Else
                {
                    Debug = "TB:CTBT - UPSB-device disabled"
                }
            }

            /**
             * Toggle controller power
             *
             * Power controllers either up or down depending on the request.
             * On Macs, there's two GPIO signals for controlling TB and XHC 
             * separately. If such signals exist, we need to find it. Otherwise 
             * we lose the power saving capabilities.
             *
             * Returns non-zero Local2 if GPIOs changed and reinit is necessary
             */
            Method (UGIO, 0, Serialized)
            {
                Debug = "TB:UGIO"

                If (GPCI == Zero)
                {
                    Debug = "TB:UGIO - PCI wants off (GPCI)"
                }
                Else
                {
                    Debug = "TB:UGIO - PCI wants on (GPCI)"
                }

                If (GNHI == Zero)
                {
                    Debug = "TB:UGIO - NHI wants off (GNHI)"
                }
                Else
                {
                    Debug = "TB:UGIO - NHI wants on (GNHI)"
                }

                If (GXCI == Zero)
                {
                    Debug = "TB:UGIO - XHCI wants off (GXCI)"
                }
                Else
                {
                    Debug = "TB:UGIO - XHCI wants on (GXCI)"
                }

                If (RTBT == Zero)
                {
                    Debug = "TB:UGIO - TBT allows off (RTBT)"
                }
                Else
                {
                    Debug = "TB:UGIO - TBT forced on (RTBT)"
                }

                If (^PXSX.DSB2.RUSB == Zero)
                {
                    Debug = "TB:UGIO - USB allows off (RUSB)"
                }
                Else
                {
                    Debug = "TB:UGIO - USB forced on (RUSB)"
                }

                // Which controller is requested to be on?
                Local0 = (GNHI || RTBT) // TBT
                Local1 = (GXCI || ^PXSX.DSB2.RUSB) // USB

                If (GPCI != Zero)
                {
                    // if neither are requested to be on but the NHI controller 
                    // needs to be up, then we go ahead and power it on anyways
                    If ((Local0 == Zero) && (Local1 == Zero))
                    {
                        Local0 = One
                        Local1 = One
                    }
                }

                If (Local0 == Zero)
                {
                    Debug = "TB:UGIO - TBT GPIO should be off"
                }
                Else
                {
                    Debug = "TB:UGIO - TBT GPIO should be on"
                }

                If (Local1 == Zero)
                {
                    Debug = "TB:UGIO - USB GPIO should be off"
                }
                Else
                {
                    Debug = "TB:UGIO - USB GPIO should be on"
                }

                Local2 = Zero

                /**
                 * Force power to CIO
                 */
                If (Local0 != Zero && \_SB.PCI0.RP01.TPST () == Zero)
                {
                    Debug = "TB:UGIO - Make sure TBT is on"

                    Local2 = One

                    CTPD = Zero
                }

                /**
                 * Force power to USB
                 */
                If (Local1 != Zero && \_SB.PCI0.RP01.TPST () == Zero)
                {
                    Debug = "TB:UGIO - Make sure USB is on"

                    Local2 = One
                }

                // if we did power on
                If (Local2 != Zero)
                {
                    Debug = "TB:UGIO - force PON ()"
                    \_SB.PCI0.RP01.TPON ()

                    Sleep (500)
                }

                Local3 = Zero

                /**
                 * Disable force power to CIO
                 */
                If (Local0 == Zero && \_SB.PCI0.RP01.TPST () == One)
                {
                    Debug = "TB:UGIO - Make sure TBT is off"

                    CTBT ()

                    If (CTPD != Zero)
                    {
                        Debug = "TB:UGIO - Turn off TBT GPIO"

                        Local3 = One
                    }
                }

                /**
                 * Disable force power to USB
                 */
                If (Local1 == Zero && \_SB.PCI0.RP01.TPST () == One)
                {
                    Debug = "TB:UGIO - Make sure USB is off"

                    Local3 = One
                }

                // The X2G2 shares one force-power GPIO (TBFP)
                // between Thunderbolt and XHC2. Dropping it while either side still
                // needed power caused XHC2 power-on failures (0xffffffff or 0xeeeeeeee)
                // after wake. Release force power when both sides are off.
                If ((Local3 != Zero) && (Local0 == Zero) && (Local1 == Zero))
                {
                    Debug = "TB:UGIO - force POFF ()"

                    \_SB.PCI0.RP01.TPOF () 
                    Sleep (100)
                }
                ElseIf (Local3 != Zero)
                {
                    Debug = "TB:UGIO - keep shared force power on (other half still needs it)"
                }

                Debug = Concatenate ("TB:UGIO finished - Result: ", Local2)

                Return (Local2)
            }

            Method (_PS0, 0, Serialized)  // _PS0: Power State 0
            {
                Debug = "TB:_PS0"

                If (CondRefOf (\_SB.PCI0.RP01.XPS0))
                {
                    \_SB.PCI0.RP01.XPS0 ()
                }

                If (OSDW () && \TWIN != Zero)
                {
                    PCEU ()

                    TBST ()
                }
            }

            Method (_PS3, 0, Serialized)  // _PS3: Power State 3
            {
                Debug = "TB:_PS3"

                If (OSDW () && \TWIN != Zero)
                {
                    If (POFX () != Zero)
                    {
                        \_SB.PCI0.RP01.CTBT ()
                    }

                    PCDA ()

                    TBST ()
                }
                
                If (CondRefOf (\_SB.PCI0.RP01.XPS3))
                {
                    \_SB.PCI0.RP01.XPS3 ()
                }
            }

            Method (TGPE, 0, Serialized)
            {
                Debug = "TB:TGPE"

                Notify (\_SB.PCI0.RP01, 0x02) // Device Wake
            }

            Method (UTLK, 2, Serialized)
            {
                Debug = "TB:UTLK"

                Local0 = Zero

                // if CIO force power is zero
                If (\_SB.PCI0.RP01.TPST () == Zero)
                // If ((GGOV (0x02060000) == Zero) && (GGDV (0x02060000) == Zero))
                {
                    PSTX = Zero

                    While (One)
                    {
                        If (LDXX == One)
                        {
                            LDXX = Zero
                        }

                        // here, we force CIO power on
                        // SGDI (0x02060000)
                        \_SB.PCI0.RP01.TPON ()

                        Local1 = Zero
                        Local2 = (Timer + 10000000)
                        While (Timer <= Local2)
                        {
                            If (LACR == Zero)
                            {
                                If (LTRN != One)
                                {
                                    Break
                                }
                            }
                            ElseIf ((LTRN != One) && (LACT == One))
                            {
                                Break
                            }

                            Sleep (0x0A)
                        }

                        Sleep (Arg1)
                        While (Timer <= Local2)
                        {
                            If (^PXSX.AVND != 0xFFFFFFFF)
                            {
                                Local1 = One
                                Break
                            }

                            Sleep (0x0A)
                        }

                        If (Local1 == One)
                        {
                            MABT = One
                            Break
                        }

                        If (Local0 == 0x04)
                        {
                            Break
                        }

                        Local0++

                        // CIO force power back to 0
                        // SGOV (0x02060000, Zero)
                        // SGDO (0x02060000)

                        Sleep (0x03E8)
                    }
                }

                Debug = Concatenate ("UTLK: Up Stream VID/DID: ", ^PXSX.AVND)
                Debug = Concatenate ("UTLK: Root Port VID/DID: ", AVND)
                Debug = Concatenate ("UTLK: Root Port PRIB: ", PRIB)
                Debug = Concatenate ("UTLK: Root Port SECB: ", SECB)
                Debug = Concatenate ("UTLK: Root Port SUBB: ", SUBB)
            }

            OperationRegion (A1E0, PCI_Config, Zero, 0x40)
            Field (A1E0, ByteAcc, NoLock, Preserve)
            {
                AVND,   32, 
                BMIE,   3, 
                Offset (0x18), 
                PRIB,   8, 
                SECB,   8, 
                SUBB,   8, 
                Offset (0x1E), 
                    ,   13, 
                MABT,   1
            }

            OperationRegion (HD94, PCI_Config, 0x0D94, 0x08)
            Field (HD94, ByteAcc, NoLock, Preserve)
            {
                Offset (0x04), 
                PLEQ,   1, 
                Offset (0x08)
            }

            OperationRegion (A1E1, PCI_Config, 0x40, 0x40)
            Field (A1E1, ByteAcc, NoLock, Preserve)
            {
                Offset (0x01), 
                Offset (0x02), 
                Offset (0x04), 
                Offset (0x08), 
                Offset (0x0A), 
                    ,   5, 
                TPEN,   1, 
                Offset (0x0C), 
                SSPD,   4, 
                    ,   16, 
                LACR,   1, 
                Offset (0x10), 
                    ,   4, 
                LDXX,   1, 
                LRTN,   1, 
                Offset (0x12), 
                CSPD,   4, 
                CWDT,   6, 
                    ,   1, 
                LTRN,   1, 
                    ,   1, 
                LACT,   1, 
                Offset (0x14), 
                Offset (0x30), 
                TSPD,   4
            }

            OperationRegion (A1E2, PCI_Config, 0xA0, 0x08)
            Field (A1E2, ByteAcc, NoLock, Preserve)
            {
                Offset (0x01), 
                Offset (0x02), 
                Offset (0x04), 
                PSTX,   2
            }

            OperationRegion (OE2H, PCI_Config, 0xE2, One)
            Field (OE2H, ByteAcc, NoLock, Preserve)
            {
                    ,   2, 
                L23X,   1, 
                L23D,   1
            }

            OperationRegion (DMIH, PCI_Config, 0x0324, One)
            Field (DMIH, ByteAcc, NoLock, Preserve)
            {
                    ,   3, 
                LEDX,   1
            }

            OperationRegion (A1E3, PCI_Config, 0x0200, 0x20)
            Field (A1E3, ByteAcc, NoLock, Preserve)
            {
                Offset (0x14), 
                Offset (0x16), 
                PSTS,   4
            }

            Method (_RMV, 0, NotSerialized)  // _RMV: Removal Status
            {
                Return (Zero)
            }

            Scope (PXSX)
            {
                OperationRegion (A1E0, PCI_Config, Zero, 0x40)
                Field (A1E0, ByteAcc, NoLock, Preserve)
                {
                    AVND,   32, 
                    BMIE,   3, 
                    Offset (0x18), 
                    PRIB,   8, 
                    SECB,   8, 
                    SUBB,   8, 
                    Offset (0x1E), 
                        ,   13, 
                    MABT,   1
                }

                OperationRegion (A1E1, PCI_Config, 0xC0, 0x40)
                Field (A1E1, ByteAcc, NoLock, Preserve)
                {
                    Offset (0x01), 
                    Offset (0x02), 
                    Offset (0x04), 
                    Offset (0x08), 
                    Offset (0x0A), 
                        ,   5, 
                    TPEN,   1, 
                    Offset (0x0C), 
                    SSPD,   4, 
                        ,   16, 
                    LACR,   1, 
                    Offset (0x10), 
                        ,   4, 
                    LDIS,   1, 
                    LRTN,   1, 
                    Offset (0x12), 
                    CSPD,   4, 
                    CWDT,   6, 
                        ,   1, 
                    LTRN,   1, 
                        ,   1, 
                    LACT,   1, 
                    Offset (0x14), 
                    Offset (0x30), 
                    TSPD,   4
                }

                OperationRegion (A1E2, PCI_Config, 0x80, 0x08)
                Field (A1E2, ByteAcc, NoLock, Preserve)
                {
                    Offset (0x01), 
                    Offset (0x02), 
                    Offset (0x04), 
                    PSTA,   2
                }

                Method (_STA, 0, NotSerialized)  // _STA: Status
                {
                    Debug = "TB:UPSB:_STA()"

                    If (OSDW ())
                    {
                        Return (0xF) // visible for OSX
                    }

                    Return (Zero) // hidden for others
                }

                Method (_BBN, 0, NotSerialized)  // _BBN: BIOS Bus Number
                {
                    Return (SECB) /* \_SB.PCI0.RP01.PXSX.SECB */
                }

                // x2: PXSX._RMV dropped, the HP DSDT defines RP01.PXSX._RMV


                // x2 2026-11-29: UPSB (RP01.PXSX) "PCI-Thunderbolt" = 1 for macOS, as on a real MBP14,1 (SSDT-4 RP05.UPSB._DSM)
                // and benbender's SSDT-TB3 (RP09.UPSB._DSM); missing from the split TB-DSB* set we ported. Without it macOS does
                // not treat the tree as a TB tunnel (UPSB IOPCIHPType 0x20 vs 0x31, DSB1 bus 6:6) -> no PCIe device behind DSB1.
                Method (_DSM, 4, NotSerialized)  // _DSM: Device-Specific Method
                {
                    If (OSDW ())
                    {
                        If ((Arg0 == ToUUID ("a0b5b7c6-1318-441c-b0c9-fe695eaf949b")))
                        {
                            Local0 = Package (0x02)
                                {
                                    "PCI-Thunderbolt", 
                                    One
                                }
                            DTGP (Arg0, Arg1, Arg2, Arg3, RefOf (Local0))
                            Return (Local0)
                        }
                    }

                    Return (Zero)
                }

                /**
                * Enable downstream link
                */
                Method (PCED, 0, Serialized)
                {
                    Debug = "TB:UPSB:PCED"
                    Debug = "TB:UPSB:PCED - Request TB-GPIO to be enabled"
                    ^^GPCI = One

                    // power up the controller
                    If (^^UGIO () != Zero)
                    {
                        Debug = "TB:UPSB:PCED - GPIOs changed, restored = true"
                        ^^PRSR = One
                    }

                    Local0 = Zero
                    Local1 = Zero

                    If (^^IIP3 != Zero)
                    {
                        ^^PRSR = One

                        Local0 = One

                        Debug = "TB:UPSB:PCED - Set link disable on upstream bridge"
                        ^^LDXX = One
                    }

                    Local5 = (Timer + 0x00989680)

                    Debug = Concatenate ("TB:UPSB:PCED - restored flag, THUNDERBOLT_PCI_LINK_MGMT_DEVICE.PRSR: ", ^^PRSR)

                    If (^^PRSR != Zero)
                    {
                        Debug = "TB:UPSB:PCED - Wait for power up"

                        Sleep (0x1E)

                        If ((Local0 != Zero) || (Local1 != Zero))
                        {
                            ^^TSPD = One

                            If (Local1 != Zero) {}
                            ElseIf (Local0 != Zero)
                            {
                                Debug = "TB:UPSB:PCED - Clear link disable on upstream bridge"
                                ^^LDXX = Zero
                            }

                            While (Timer <= Local5)
                            {
                                Debug = "TB:UPSB:PCED - Wait for link training..."
                                If (^^LACR == Zero)
                                {
                                    If (^^LTRN != One)
                                    {
                                        Debug = "TB:UPSB:PCED - GENSTEP WA - Link training cleared"
                                        Break
                                    }
                                }
                                ElseIf ((^^LTRN != One) && (^^LACT == One))
                                {
                                    Debug = "TB:UPSB:PCED - GENSTEP WA - Link training cleared and link is active"
                                    Break
                                }

                                Sleep (0x0A)
                            }

                            Sleep (0x78)
                            While (Timer <= Local5)
                            {
                                Debug = "TB:UPSB:PCED - PEG WA - Wait for config space..."
                                If (AVND != 0xFFFFFFFF)
                                {
                                    Debug = "TB:UPSB:PCED - UPSB UP - Read VID/DID"
                                    Break
                                }

                                Sleep (0x0A)
                            }

                            ^^TSPD = 0x03
                            ^^LRTN = One
                        }

                        Debug = "TB:UPSB:PCED - Wait for downstream bridge to appear"
                        Local5 = (Timer + 0x00989680)
                        While (Timer <= Local5)
                        {
                            Debug = "TB:UPSB:PCED - Wait for link training..."
                            If (^^LACR == Zero)
                            {
                                If (^^LTRN != One)
                                {
                                    Debug = "TB:UPSB:PCED - Link training cleared"
                                    Break
                                }
                            }
                            ElseIf ((^^LTRN != One) && (^^LACT == One))
                            {
                                Debug = "TB:UPSB:PCED - Link training cleared and link is active"
                                Break
                            }

                            Sleep (0x0A)
                        }

                        Sleep (0xFA)
                    }

                    ^^PRSR = Zero

                    While (Timer <= Local5)
                    {
                        Debug = "TB:UPSB:PCED - Wait for config space..."
                        If (AVND != 0xFFFFFFFF)
                        {
                            Debug = "TB:UPSB:PCED - UPSB up"
                            Break
                        }

                        Sleep (0x0A)
                    }

                    If (^^CSPD != 0x03)
                    {
                        If (^^SSPD == 0x03)
                        {
                            If (SSPD == 0x03)
                            {
                                If (^^TSPD != 0x03)
                                {
                                    ^^TSPD = 0x03
                                }

                                If (TSPD != 0x03)
                                {
                                    TSPD = 0x03
                                }

                                ^^LRTN = One

                                Local2 = (Timer + 0x00989680)
                                While (Timer <= Local2)
                                {
                                    If (^^LACR == Zero)
                                    {
                                        If ((^^LTRN != One) && (AVND != 0xFFFFFFFF))
                                        {
                                            ^^PCIA = One

                                            Local1 = One
                                            Break
                                        }
                                    }
                                    ElseIf (((^^LTRN != One) && (^^LACT == One)) && (AVND != 0xFFFFFFFF))
                                    {
                                        ^^PCIA = One
                                        Local1 = One
                                        Break
                                    }

                                    Sleep (0x0A)
                                }
                            }
                            Else
                            {
                                ^^PCIA = One
                            }
                        }
                        Else
                        {
                            ^^PCIA = One
                        }
                    }
                    Else
                    {
                        ^^PCIA = One
                    }

                    ^^IIP3 = Zero
                }

                /**
                * Hotplug notify
                * Called by ACPI
                */
                Method (AMPE, 0, Serialized)
                {
                    Debug = "TB:UPSB:AMPE() - Hotplug notify to NHI0 by ACPI"

                    Notify (^DSB0.NHI0, Zero) // Bus Check
                }

                /**
                * Hotplug notify
                *
                * MUST called by NHI driver indicating cable plug-in
                * This passes the message to the XHC driver
                */
                Method (UMPE, 0, Serialized)
                {
                    Debug = "TB:UPSB:UMPE() - Hotplug notify XHC2 & XHC by NHI"

                    Notify (^DSB2.XHC2, Zero) // Bus Check

                    // 2026-12-05: a cloaked XHC2 has no PCI nub, so the XHC2 notify cannot
                    // create it. Bus Check on DSB2 (PCIHotplugCapable=1 in SSDT-TBX2-DSB2)
                    // makes IOPCIFamily rescan the bridge.
                    Notify (^DSB2, Zero) // Bus Check

                    // x2 2026-11-30: removed Notify (\_SB.PCI0.XHC, Zero). It came from osy's optional
                    // #ifdef XHC_ROOT; MacPro7,1 UMPE notifies only its own TB xHCI, and the X2G2 USB-C port
                    // (HS+SS) is entirely on XHC2, so the PCH XHC never changes on a USB-C plug.
                }

                Name (MDUV, One) // plug status

                /**
                * Cable status callback
                * Called from NHI driver on hotplug
                */
                Method (MUST, 1, Serialized)
                {
                    LCDM (Concatenate ("MUST ", ToHexString (Arg0)))  // 2026-12-05 read-only LC dump

                    If (MDUV != Arg0)
                    {
                        Debug = Concatenate ("TB:UPSB:MUST calling Hotplug to XHC2 & XHC setting MDUV to: ", Arg0)

                        MDUV = Arg0

                        // 2026-12-05: resend USB_ON before the rescan so XHC2 is
                        // uncloaked after an empty-port boot or wake.
                        If (Arg0 == One)
                        {
                            Debug = "TB:UPSB:MUST - XMBX USB_ON"
                            \_SB.PCI0.RP01.XMBX (0x33)
                        }

                        UMPE ()

                        // Test workaround for HDMI hot-plug detect (HPD)
                        // staying low after a USB-C hub reconnect with Apple-mode NVM.
                        // MacPro7,1 sends NHI0 a Device Check via DPNT from its DP-mux GPE (_L26).
                        // X2G2 has no equivalent GPE, so send the notification from MUST(1).
                        // This notification was tested as a workaround. HDMI also depends on DDI C mapping.
                        If (Arg0 == One)
                        {
                            Debug = "TB:UPSB:MUST - DP mux notify NHI0 (Device Check)"
                            Notify (^DSB0.NHI0, One) // Device Check
                        }
                    }
                    Else 
                    {
                        Debug = Concatenate ("TB:UPSB:MUST not changed, leavin MDUV, called with args: ", Arg0)
                    }

                    Return (Zero)
                }

                Method (_PS0, 0, Serialized)  // _PS0: Power State 0
                {
                    Debug = "TB:UPSB:_PS0"
                    If (!OSDW ())  // x2: HP's original (renamed XPS0 by OC) for other OSes
                    {
                        If (CondRefOf (\_SB.PCI0.RP01.PXSX.XPS0))
                        {
                            \_SB.PCI0.RP01.PXSX.XPS0 ()
                        }
                    }

                    If (OSDW ())
                    {
                        PCED () // enable downlink
                        
                        // some magical commands to CIO
                        CRMW (0x013E, Zero, 0x02, 0x0200, 0x0200)
                        CRMW (0x023E, Zero, 0x02, 0x0200, 0x0200)

                        // S3 clears the USB_ON state set by HP PEI at cold boot.
                        // Resend it here to keep Alpine Ridge XHC2 visible across USB-C unplug after wake.
                        Debug = "TB:UPSB:_PS0 - XMBX USB_ON"
                        ^^XMBX (0x33)
                        LCDM ("UPSB _PS0 after USB_ON")  // 2026-12-05 read-only LC dump

                        ^^TBST ()
                    }
                }

                Method (_PS3, 0, Serialized)  // _PS3: Power State 3
                {
                    Debug = "TB:UPSB:_PS3"
                    If (!OSDW ())  // x2: HP's original (renamed XPS3 by OC: SXST mailbox) for other OSes
                    {
                        If (CondRefOf (\_SB.PCI0.RP01.PXSX.XPS3))
                        {
                            \_SB.PCI0.RP01.PXSX.XPS3 ()
                        }
                    }

                    If (OSDW ())
                    {
                        \_SB.PCI0.RP01.TBST ()
                    }
                }

                OperationRegion (H548, PCI_Config, 0x0548, 0x20)
                Field (H548, DWordAcc, Lock, Preserve)
                {
                    T2PC,   32, 
                    PC2T,   32
                }

                OperationRegion (H530, PCI_Config, 0x0530, 0x0C)
                Field (H530, DWordAcc, Lock, Preserve)
                {
                    DWIX,   13, 
                    PORT,   6, 
                    SPCE,   2, 
                    CMD0,   1, 
                    CMD1,   1, 
                    CMD2,   1, 
                        ,   6, 
                    PROG,   1, 
                    TMOT,   1, 
                    WDAT,   32, 
                    RDAT,   32
                }

                /**
                * CIO write
                */
                Method (CIOW, 4, Serialized)
                {
                    WDAT = Arg3
                    Debug = Concatenate ("TB:UPSB:CIOW - WDAT: ", WDAT)

                    DWIX = Arg0
                    PORT = Arg1
                    SPCE = Arg2
                    CMD0 = One
                    CMD1 = Zero
                    CMD2 = Zero
                    TMOT = Zero
                    PROG = One

                    Local1 = One
                    Local0 = 0x2710

                    While (Zero < Local0)
                    {
                        If (PROG == Zero)
                        {
                            Local1 = Zero
                            Break
                        }

                        Stall (0x19)
                        Local0--
                    }

                    If (Local1 == Zero)
                    {
                        Local1 = TMOT /* \_SB.PCI0.RP01.PXSX.TMOT */
                    }

                    If (Local1)
                    {
                        Debug = Concatenate ("TB:UPSB:CIOW - Error: ", Local1)
                    }

                    Return (Local1)
                }

                /**
                * CIO read
                */
                Method (CIOR, 3, Serialized)
                {
                    RDAT = Zero
                    DWIX = Arg0
                    PORT = Arg1
                    SPCE = Arg2
                    CMD0 = Zero
                    CMD1 = Zero
                    CMD2 = Zero
                    TMOT = Zero
                    PROG = One

                    Local1 = One
                    Local0 = 0x2710

                    While (Zero < Local0)
                    {
                        If (PROG == Zero)
                        {
                            Local1 = Zero
                            Break
                        }

                        Stall (0x19)
                        Local0--
                    }

                    If (Local1 == Zero)
                    {
                        Local1 = TMOT /* \_SB.PCI0.RP01.PXSX.TMOT */
                    }

                    If (Local1)
                    {
                        Debug = Concatenate ("TB:UPSB:CIOR - Error: ", Local1)
                        Debug = Concatenate ("TB:UPSB:CIOR - RDAT: ", RDAT)
                    }

                    If (Local1 == Zero)
                    {
                        Return (Package ()
                        {
                            Zero, 
                            RDAT
                        })
                    }
                    Else
                    {
                        Return (Package ()
                        {
                            One, 
                            RDAT
                        })
                    }
                }

                /**
                 * 2026-12-05 READ-ONLY diagnostic: dump the host router's link-controller (LC)
                 * registers that Linux's software CM uses to attach the AR xHCI to the Type-C port
                 * (linux drivers/thunderbolt lc.c/switch.c): per-port LC block =
                 * cap_lc + DESC.start + phys * DESC.port_size; CS_42 (0x2a) bit31 USB_PLUGGED,
                 * LINK_REQ (0xad) bit31 XHCI_CONNECT, PORT_MODE (0x26), SX_CTRL (0x96).
                 * cap_lc = router (space 2, port 0) VSE capability (cap 0x05) with vsec id 0x06.
                 */
                Method (LCRD, 1, Serialized)  // read router config dword Arg0, Ones on error
                {
                    Local0 = CIOR (Arg0, Zero, 0x02)
                    If (DerefOf (Local0 [Zero]) != Zero)
                    {
                        Debug = Concatenate ("TB:LCRD error at dword ", ToHexString (Arg0))
                        Return (Ones)
                    }

                    Return (DerefOf (Local0 [One]))
                }

                Name (LCCB, Zero)  // cached cap_lc (found at _INI)
                Name (LCDS, Zero)  // cached LC_DESC

                // 2026-12-05: LCDM calls removed (runtime CIO reads return zeros); method kept for _INI-time use.
                Method (LCDM, 1, Serialized)
                {
                    If ((\_SB.PCI0.RP01.TPST () != One) || (AVND == 0xFFFFFFFF))
                    {
                        Debug = Concatenate ("TB:LCDM skip (no power/UPSB) ", Arg0)
                        Return (Zero)
                    }

                    Local1 = LCCB                    // cap_lc (cached)
                    Local0 = Zero
                    If (Local1 == Zero)
                    {
                        Local0 = (LCRD (One) & 0xFF)  // first capability pointer
                    }
                    Local2 = 0x20                    // loop guard
                    While ((Local0 != Zero) && (Local2 != Zero))
                    {
                        Local3 = LCRD (Local0)
                        If (Local3 == Ones)
                        {
                            Break
                        }

                        If ((((Local3 >> 0x08) & 0xFF) == 0x05) && (((Local3 >> 0x10) & 0xFF) == 0x06))
                        {
                            Local1 = Local0
                            Break
                        }

                        If ((Local3 & 0xFF) == Zero && ((Local3 >> 0x18) & 0xFF) == Zero)
                        {
                            // long capability: next pointer in the following dword, low 16 bits
                            Local0 = (LCRD (Local0 + One) & 0xFFFF)
                        }
                        Else
                        {
                            Local0 = (Local3 & 0xFF)
                        }

                        Local2--
                    }

                    If (Local1 == Zero)
                    {
                        Debug = Concatenate ("TB:LCDM no LC capability ", Arg0)
                        Return (Zero)
                    }

                    If (LCDS == Zero)
                    {
                        LCCB = Local1
                        LCDS = LCRD (Local1 + 0x02)
                    }

                    Local4 = LCDS                  // LC_DESC (cached)
                    Local5 = ((Local4 >> 0x08) & 0xFF)    // start
                    Local6 = ((Local4 >> 0x10) & 0x0FFF)  // port size
                    Debug = Concatenate (Concatenate ("TB:LCDM ", Arg0), Concatenate (" cap_lc ", Concatenate (ToHexString (Local1), Concatenate (" desc ", ToHexString (Local4)))))

                    Local7 = Zero  // phys port 0, 1
                    While (Local7 < 0x02)
                    {
                        Local0 = (Local1 + Local5 + (Local7 * Local6))
                        Debug = Concatenate (Concatenate ("TB:LCDM ", Arg0), Concatenate (Concatenate (" p", ToHexString (Local7)), Concatenate (" base ", ToHexString (Local0))))
                        Debug = Concatenate ("TB:LCDM   CS_42 (b31 USB_PLUGGED): ", ToHexString (LCRD (Local0 + 0x2A)))
                        Debug = Concatenate ("TB:LCDM   LINK_REQ (b31 XHCI_CONNECT): ", ToHexString (LCRD (Local0 + 0xAD)))
                        Debug = Concatenate ("TB:LCDM   PORT_MODE: ", ToHexString (LCRD (Local0 + 0x26)))
                        Debug = Concatenate ("TB:LCDM   SX_CTRL: ", ToHexString (LCRD (Local0 + 0x96)))
                        Local7++
                    }

                    Return (One)
                }

                /**
                * CIO Read Modify Write
                */
                Method (CRMW, 5, Serialized)
                {
                    OperationRegion (RSTR, SystemMemory, XRSA (), 0x0100)
                    Field (RSTR, DWordAcc, NoLock, Preserve)
                    {
                    XCIO,   32,
                    Offset (0xB8),
                    ISTA,   32,
                    // Offset (0xF0),
                    Offset (0xEC),
                    ICME,   32
                    }

                    Local1 = One

                    If (\_SB.PCI0.RP01.TPST () == One && AVND != 0xFFFFFFFF)
                    {
                        Local3 = Zero

                        While (Local3 <= 0x04)
                        {
                            Local2 = CIOR (Arg0, Arg1, Arg2)

                            If (DerefOf (Local2 [Zero]) == Zero)
                            {
                                Local2 = DerefOf (Local2 [One])
                                // Debug = Concatenate ("TB:UPSB:CRMW - Read Value: ", Local2)

                                Local2 &= ~Arg4
                                Local2 |= Arg3
                                // Debug = Concatenate ("TB:UPSB:CRMW - Write Value: ", Local2)

                                Local2 = CIOW (Arg0, Arg1, Arg2, Local2)

                                If (Local2 == Zero)
                                {
                                    Local2 = CIOR (Arg0, Arg1, Arg2)

                                    If (DerefOf (Local2 [Zero]) == Zero)
                                    {
                                        Local2 = DerefOf (Local2 [One])
                                        // Debug = Concatenate ("TB:UPSB:CRMW - Read Value 2: ", Local2)

                                        Local2 &= Arg4

                                        If (Local2 == Arg3)
                                        {
                                            // Debug = "TB:UPSB:CRMW - Success"

                                            Local1 = Zero

                                            Break
                                        }
                                    }
                                }
                            }

                            Local3++

                            Sleep (0x64)
                        }
                    }

                    If (Local1)
                    {
                        Debug = Concatenate ("TB:UPSB:CRMW - Error value: ", Local1)
                    }

                    Return (Local1)
                }

                /**
                * Run on _PTS
                */
                Method (LSTX, 2, Serialized)
                {
                    Debug = "TB:UPSB:LSTX"

                    If (T2PC != 0xFFFFFFFF)
                    {
                        Local0 = Zero
                        If ((T2PC & One) && One)
                        {
                            Local0 = One
                        }

                        If (Local0 == Zero)
                        {
                            Local1 = 0x2710
                            While (Zero < Local1)
                            {
                                If (T2PC == Zero)
                                {
                                    Break
                                }

                                Stall (0x19)
                                Local1--
                            }

                            If (Zero == Local1)
                            {
                                Local0 = One
                            }
                        }

                        If (Local0 == Zero)
                        {
                            Local1 = One
                            Local1 |= 0x14
                            Local1 |= (Arg0 << 0x08)
                            Local1 |= (Arg1 << 0x0C)
                            Local1 |= 0x00400000
                            PC2T = Local1
                        }

                        If (Local0 == Zero)
                        {
                            Local1 = 0x2710
                            While (Zero < Local1)
                            {
                                If (T2PC == 0x15)
                                {
                                    Break
                                }

                                Stall (0x19)
                                Local1--
                            }

                            If (Zero == Local1)
                            {
                                Local0 = One
                            }
                        }

                        Sleep (0x0A)
                        PC2T = Zero
                    }
                }

                Device (DSB0)
                {
                    Name (_ADR, Zero)  // _ADR: Address
                    OperationRegion (A1E0, PCI_Config, Zero, 0x40)
                    Field (A1E0, ByteAcc, NoLock, Preserve)
                    {
                        AVND,   32, 
                        BMIE,   3, 
                        Offset (0x18), 
                        PRIB,   8, 
                        SECB,   8, 
                        SUBB,   8, 
                        Offset (0x1E), 
                            ,   13, 
                        MABT,   1
                    }

                    OperationRegion (A1E1, PCI_Config, 0xC0, 0x40)
                    Field (A1E1, ByteAcc, NoLock, Preserve)
                    {
                        Offset (0x01), 
                        Offset (0x02), 
                        Offset (0x04), 
                        Offset (0x08), 
                        Offset (0x0A), 
                            ,   5, 
                        TPEN,   1, 
                        Offset (0x0C), 
                        SSPD,   4, 
                            ,   16, 
                        LACR,   1, 
                        Offset (0x10), 
                            ,   4, 
                        LDIS,   1, 
                        LRTN,   1, 
                        Offset (0x12), 
                        CSPD,   4, 
                        CWDT,   6, 
                            ,   1, 
                        LTRN,   1, 
                            ,   1, 
                        LACT,   1, 
                        Offset (0x14), 
                        Offset (0x30), 
                        TSPD,   4
                    }

                    OperationRegion (A1E2, PCI_Config, 0x80, 0x08)
                    Field (A1E2, ByteAcc, NoLock, Preserve)
                    {
                        Offset (0x01), 
                        Offset (0x02), 
                        Offset (0x04), 
                        PSTA,   2
                    }

                    Method (_BBN, 0, NotSerialized)  // _BBN: BIOS Bus Number
                    {
                        Return (SECB) /* \_SB.PCI0.RP01.PXSX.DSB0.SECB */
                    }

                    Method (_STA, 0, NotSerialized)  // _STA: Status
                    {
                        Return (0x0F)
                    }

                    Method (_RMV, 0, NotSerialized)  // _RMV: Removal Status
                    {
                        Return (Zero)
                    }

                    Name (IIP3, Zero)
                    Name (PRSR, Zero)
                    Name (PCIA, One)

                    Method (PCEU, 0, Serialized)
                    {
                        Debug = "TB:DSB0:PCEU"
                        PRSR = Zero

                        Debug = "TB:DSB0:PCEU - Put upstream bridge back into D0 "
                        If (PSTA != Zero)
                        {
                            Debug = "TB:DSB0:PCEU - exit D0, restored = true"
                            PRSR = One
                            PSTA = Zero
                        }

                        If (LDIS == One)
                        {
                            Debug = "TB:DSB0:PCEU - Clear link disable on upstream bridge"
                            Debug = "TB:DSB0:PCEU - clear link disable, restored = true"
                            PRSR = One
                            LDIS = Zero
                        }
                    }

                    Method (PCDA, 0, Serialized)
                    {
                        Debug = "TB:DSB0:PCDA"

                        If (POFX () != Zero)
                        {
                            PCIA = Zero
                            Debug = "TB:DSB0:PCDA - Put upstream bridge into D3"

                            PSTA = 0x03
                            Debug = "TB:DSB0:PCDA - Set link disable on upstream bridge"

                            LDIS = One

                            Local5 = (Timer + 0x00989680)

                            While (Timer <= Local5)
                            {
                                Debug = "TB:DSB0:PCDA - Wait for link to drop..."
                                If (LACR == One)
                                {
                                    If (LACT == Zero)
                                    {
                                        Debug = "TB:DSB0:PCDA - No link activity"
                                        Break
                                    }
                                }
                                ElseIf (^NHI0.AVND == 0xFFFFFFFF)
                                {
                                    Debug = "TB:DSB0:PCDA - VID/DID is -1"
                                    Break
                                }

                                Sleep (0x0A)
                            }

                            Debug = "TB:DSB0:PCDA - Request NHI-GPIO to be disabled"
                            \_SB.PCI0.RP01.GNHI = Zero
                            \_SB.PCI0.RP01.UGIO ()
                        }
                        Else
                        {
                            Debug = "TB:DSB0:PCDA - Not disabling"
                        }

                        IIP3 = One
                    }

                    Method (POFX, 0, Serialized)
                    {
                        Debug = Concatenate ("TB:DSB0:POFX - Result (!RTBT): ", (!\_SB.PCI0.RP01.RTBT))

                        Return (!\_SB.PCI0.RP01.RTBT)
                    }

                    Method (_PS0, 0, Serialized)  // _PS0: Power State 0
                    {
                        Debug = "TB:DSB0:_PS0"

                        If (OSDW ())
                        {
                            PCEU ()

                            \_SB.PCI0.RP01.TBST ()
                        }
                    }

                    Method (_PS3, 0, Serialized)  // _PS3: Power State 3
                    {
                        Debug = "TB:DSB0:_PS3"

                        If (OSDW ())
                        {
                            PCDA ()

                            \_SB.PCI0.RP01.TBST ()
                        }
                    }

                    Method (_DSM, 4, NotSerialized)  // _DSM: Device-Specific Method
                    {
                        If (OSDW ())
                        {
                            If (Arg0 == ToUUID ("a0b5b7c6-1318-441c-b0c9-fe695eaf949b"))
                            {
                                Local0 = Package ()
                                    {
                                        "PCIHotplugCapable", 
                                        Zero
                                    }
                                DTGP (Arg0, Arg1, Arg2, Arg3, RefOf (Local0))
                                Return (Local0)
                            }
                        }

                        Return (Zero)
                    }

                    Device (NHI0)
                    {
                        Name (_ADR, Zero)  // _ADR: Address
                        Name (_STR, Unicode ("Thunderbolt"))  // _STR: Description String

                        /**
                        * Enable downstream link
                        */
                        Method (PCED, 0, Serialized)
                        {
                            Debug = "TB:NHI0:PCED"
                            Debug = "TB:NHI0:PCED - Request NHI-GPIO to be enabled"
                            \_SB.PCI0.RP01.GNHI = One


                            // we should not need to force power since 
                            // UPSX init should already have done so!
                            If (\_SB.PCI0.RP01.UGIO () != Zero)
                            {
                                Debug = "TB:NHI0:PCED - GPIOs changed, restored = true"
                                ^^PRSR = One
                            }

                            // Do some link training
                            // Local0 = Zero
                            // Local1 = Zero

                            Local5 = (Timer + 0x00989680)
                            Debug = Concatenate ("TB:NHI0:PCED - restored flag, THUNDERBOLT_PCI_LINK_MGMT_DEVICE.PRSR: ", ^^PRSR)

                            If (^^PRSR != Zero)
                            {
                                Debug = "TB:NHI0:PCED - Wait for power up"
                                Debug = "TB:NHI0:PCED - Wait for downstream bridge to appear"

                                Local5 = (Timer + 0x00989680)
                                While (Timer <= Local5)
                                {
                                    Debug = "TB:NHI0:PCED - Wait for link training..."
                                    If (^^LACR == Zero)
                                    {
                                        If (^^LTRN != One)
                                        {
                                            Debug = "TB:NHI0:PCED - Link training cleared"
                                            Break
                                        }
                                    }
                                    ElseIf ((^^LTRN != One) && (^^LACT == One))
                                    {
                                        Debug = "TB:NHI0:PCED - Link training cleared and link is active"
                                        Break
                                    }

                                    Sleep (0x0A)
                                }

                                Sleep (0x96)
                            }

                            ^^PRSR = Zero

                            While (Timer <= Local5)
                            {
                                Debug = "TB:NHI0:PCED - Wait for config space..."
                                If (AVND != 0xFFFFFFFF)
                                {
                                    Debug = "TB:NHI0:PCED - DSB0 UP - Read VID/DID"
                                    ^^PCIA = One
                                    Break
                                }

                                Sleep (0x0A)
                            }

                            ^^IIP3 = Zero
                        }

                        Method (_RMV, 0, NotSerialized)  // _RMV: Removal Status
                        {
                            Return (Zero)
                        }

                        OperationRegion (A1E0, PCI_Config, Zero, 0x40)
                        Field (A1E0, ByteAcc, NoLock, Preserve)
                        {
                            AVND,   32, 
                            BMIE,   3, 
                            Offset (0x18), 
                            PRIB,   8, 
                            SECB,   8, 
                            SUBB,   8, 
                            Offset (0x1E), 
                                ,   13, 
                            MABT,   1
                        }

                        /**
                        * Run Time Power Check
                        *
                        * Called by NHI driver when link is idle.
                        * Once both XHC and NHI idle, we can power down.
                        */
                        Method (RTPC, 1, Serialized)
                        {
                            Debug = Concatenate ("TB:NHI0:RTPC called with args: ", Arg0)

                            If (Arg0 <= One)
                            {
                                // Force TB on if usb is on - Test XXX
                                If (!(Arg0 == Zero && \_SB.PCI0.RP01.PXSX.DSB2.RUSB == One))
                                {
                                    Debug = Concatenate ("TB:NHI0:RTPC setting RTBT to: ", Arg0)
                                    \_SB.PCI0.RP01.RTBT = Arg0
                                }
                                Else
                                {
                                    Debug = "TB:NHI0:RTPC leaving RTBT as RUSB is One"
                                }
                            }

                            Return (Zero)
                        }

                        /**
                        * Cable detection callback
                        * Called by NHI driver on hotplug
                        */
                        Method (MUST, 1, Serialized)
                        {
                            Debug = "TB:NHI0:MUST - called Cable detection by NHI"

                            Return (\_SB.PCI0.RP01.PXSX.MUST (Arg0))
                        }

                        Method (_PS0, 0, Serialized)  // _PS0: Power State 0
                        {
                            Debug = "TB:NHI0:_PS0"

                            If (OSDW ())
                            {
                                PCED ()

                                \_SB.PCI0.RP01.CTBT ()

                                \_SB.PCI0.RP01.TBST ()
                            }
                        }

                        Method (_PS3, 0, Serialized)  // _PS3: Power State 3
                        {
                            Debug = "TB:NHI0:_PS3"
                        }

                        Method (TRPE, 2, Serialized)
                        {
                            Debug = Concatenate ("TB:NHI0:TRPE called with Arg0: ", Arg0)
                            Debug = Concatenate ("TB:NHI0:TRPE called with Arg1: ", Arg1)

                            If (Arg0 <= One)
                            {
                                If (Arg0 == Zero)
                                {
                                    \_SB.PCI0.RP01.PSTX = 0x03
                                    \_SB.PCI0.RP01.LDXX = One

                                    Local0 = (Timer + 0x00989680)
                                    While (Timer <= Local0)
                                    {
                                        If (\_SB.PCI0.RP01.LACR == One)
                                        {
                                            If (\_SB.PCI0.RP01.LACT == Zero)
                                            {
                                                Break
                                            }
                                        }
                                        ElseIf (\_SB.PCI0.RP01.PXSX.AVND == 0xFFFFFFFF)
                                        {
                                            Break
                                        }

                                        Sleep (0x0A)
                                    }

                                    // SGOV (0x02060000, Zero)
                                    // SGDO (0x02060000)
                                }
                                Else
                                {
                                    Local0 = Zero

                                    // If ((GGOV (0x02060000) == Zero) && (GGDV (0x02060000) == Zero))
                                    If (\_SB.PCI0.RP01.TPST () == Zero)
                                    {
                                        \_SB.PCI0.RP01.PSTX = Zero

                                        While (One)
                                        {
                                            If (\_SB.PCI0.RP01.LDXX == One)
                                            {
                                                \_SB.PCI0.RP01.LDXX = Zero
                                            }

                                            \_SB.PCI0.RP01.TPON ()

                                            // SGDI (0x02060000)
                                            Local1 = Zero
                                            Local2 = (Timer + 0x00989680)
                                            While (Timer <= Local2)
                                            {
                                                If (\_SB.PCI0.RP01.LACR == Zero)
                                                {
                                                    If (\_SB.PCI0.RP01.LTRN != One)
                                                    {
                                                        Break
                                                    }
                                                }
                                                ElseIf ((\_SB.PCI0.RP01.LTRN != One) && (\_SB.PCI0.RP01.LACT == One))
                                                {
                                                    Break
                                                }

                                                Sleep (0x0A)
                                            }

                                            Sleep (Arg1)
                                            While (Timer <= Local2)
                                            {
                                                If (\_SB.PCI0.RP01.PXSX.AVND != 0xFFFFFFFF)
                                                {
                                                    Local1 = One
                                                    Break
                                                }

                                                Sleep (0x0A)
                                            }

                                            If (Local1 == One)
                                            {
                                                MABT = One
                                                Break
                                            }

                                            If (Local0 == 0x04)
                                            {
                                                Return (Zero)
                                            }

                                            Local0++

                                            // SGOV (0x02060000, Zero)
                                            // SGDO (0x02060000)
                                            Sleep (0x03E8)
                                        }

                                        If (\_SB.PCI0.RP01.CSPD != 0x03)
                                        {
                                            If (\_SB.PCI0.RP01.SSPD == 0x03)
                                            {
                                                If (\_SB.PCI0.RP01.PXSX.SSPD == 0x03)
                                                {
                                                    If (\_SB.PCI0.RP01.TSPD != 0x03)
                                                    {
                                                        \_SB.PCI0.RP01.TSPD = 0x03
                                                    }

                                                    If (\_SB.PCI0.RP01.PXSX.TSPD != 0x03)
                                                    {
                                                        \_SB.PCI0.RP01.PXSX.TSPD = 0x03
                                                    }

                                                    \_SB.PCI0.RP01.LRTN = One
                                                    Local2 = (Timer + 0x00989680)
                                                    While (Timer <= Local2)
                                                    {
                                                        If (\_SB.PCI0.RP01.LACR == Zero)
                                                        {
                                                            If ((\_SB.PCI0.RP01.LTRN != One) && (\_SB.PCI0.RP01.PXSX.AVND != 0xFFFFFFFF))
                                                            {
                                                                Local1 = One
                                                                Break
                                                            }
                                                        }
                                                        ElseIf (((\_SB.PCI0.RP01.LTRN != One) && (\_SB.PCI0.RP01.LACT == One)) && 
                                                            (\_SB.PCI0.RP01.PXSX.AVND != 0xFFFFFFFF))
                                                        {
                                                            Local1 = One
                                                            Break
                                                        }

                                                        Sleep (0x0A)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Return (Zero)
                        }

                        Method (_DSM, 4, NotSerialized)  // _DSM: Device-Specific Method
                        {
                            Local0 = Package ()
                                {
                                    // x2: X2G2 controller DROM, from its own NVM (digital+0x210, 107 B: vendor 0x00F0, model 0x82CA, HP Inc. / HP Elite_x2_1012_G2)
                                    "ThunderboltDROM",
                                    Buffer (0x6B)
                                    {
                                        0xCF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF0,
                                        0x00, 0x95, 0x16, 0xA7, 0x71, 0x01, 0x5E, 0x00,   // x2 2026-12-02: CRC32C (bytes 13..end) for port 5 enabled, adapter 7 disabled
                                        0xF0, 0x00, 0xCA, 0x82, 0x01, 0x2E, 0x08, 0x81,
                                        0x80, 0x02, 0x80, 0x00, 0x00, 0x00, 0x08, 0x82,
                                        0x90, 0x01, 0x80, 0x00, 0x00, 0x00, 0x02, 0xC3,
                                        0x02, 0xC4, 0x02, 0x85, 0x0B, 0x86, 0x20, 0x01,   // x2 test: enable DROM port 5 for AppleThunderboltIP
                                        0x00, 0x64, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03,
                                        // Disable DROM adapter 7 (0x87 -> 0xC7).
                                        // It maps to PCI device 4, which is absent on this two-channel controller.
                                        // AppleThunderboltPCIUpAdapter waited for the missing bridge and dropped
                                        // the PCIe tunnel. Keep the DROM CRC32C consistent with the bytes below.
                                        0xC7, 0x80, 0x05, 0x88, 0x50, 0x40, 0x00, 0x05,
                                        0x89, 0x50, 0x00, 0x00, 0x05, 0x8A, 0x50, 0x00,
                                        0x00, 0x02, 0xCB, 0x0A, 0x01, 0x48, 0x50, 0x20,
                                        0x49, 0x6E, 0x63, 0x2E, 0x00, 0x16, 0x02, 0x48,
                                        0x50, 0x20, 0x45, 0x6C, 0x69, 0x74, 0x65, 0x5F,
                                        0x78, 0x32, 0x5F, 0x31, 0x30, 0x31, 0x32, 0x5F,
                                        0x47, 0x32, 0x00
                                    },

                                    "ThunderboltConfig", 
                                    Buffer (0x20)
                                    {
                                        /* 0000 */  0x00, 0x02, 0x1C, 0x00, 0x02, 0x00, 0x05, 0x03,  // ........
                                        /* 0008 */  0x01, 0x00, 0x04, 0x00, 0x05, 0x03, 0x02, 0x00,  // ........
                                        /* 0010 */  0x03, 0x00, 0x05, 0x03, 0x01, 0x00, 0x00, 0x00,  // ........
                                        /* 0018 */  0x03, 0x03, 0x02, 0x00, 0x01, 0x00, 0x02, 0x00   // ........
                                    }, 

                                    "TBTDPLowToHigh",
                                    Buffer (One)
                                    {
                                            0x01, 0x00, 0x00, 0x00
                                    },

                                    "TBTFlags",
                                    Buffer ()
                                    {
                                        0x03, 0x00, 0x00, 0x00
                                    },

                                    "sscOffset",
                                    Buffer ()
                                    {
                                            0x00, 0x07
                                    },

                                    "linkDetails", 
                                    Buffer ()
                                    {
                                        0x08, 0x00, 0x00, 0x00, 0x03, 0x00, 0x00, 0x00
                                    },

                                    "power-save", 
                                    One, 

                                    Buffer (One)
                                    {
                                        0x00
                                    }
                                }
                            DTGP (Arg0, Arg1, Arg2, Arg3, RefOf (Local0))
                            Return (Local0)
                        }

                        /**
                        * Apple NHI late-sleep hook. This stub only logs the call.
                        * On a MacBookPro14,1, SXFP(0) drops force power.
                        * The X2G2 shares force power between Thunderbolt and XHC2.
                        */
                        Method (SXFP, 1, Serialized)
                        {
                            Debug = "TB:NHI0:SXFP"

                            If (Arg0 == Zero)
                            {
                                
                            //     If (GGDV (0x02060001) == One)
                            //     {
                            //         SGOV (0x02060001, Zero)
                            //         SGDO (0x02060001)
                            //         Sleep (0x64)
                            //     }

                            //     SGOV (0x02060000, Zero)
                            //     SGDO (0x02060000)

                            //     Sleep (0x64)
                            }
                        }

                        /**
                         * Optional Apple NHI platform reset. On the MacBookPro14,1,
                         * XRST(1) prepares the link for L2/L3 and asserts PERST#.
                         * XRTE records the request so PCEU can call XRST(0) on restore.
                         *
                         * The HP X2G2 uses native PCH root-port reset and has no
                         * firmware-controlled Thunderbolt PERST# GPIO. Keep this
                         * Apple sequence disabled so the driver uses its path
                         * for platforms without the XRST method.
                         */
                        // Name (XRTE, Zero)

                        // Method (XRST, 1, Serialized)
                        // {
                        //     Debug = "TB:NHI0:XRST - called with arg:"
                        //     Debug = Arg0
                        //     If (Arg0 == Zero)
                        //     {
                        //         XRTE = Zero
                        //         If (XLTP == Zero)
                        //         {
                        //             Debug = "TB:NHI0:XRST - TRPE L23 Detect"
                        //             \_SB.PCI0.RP01.L23D = One
                        //             Sleep (One)
                        //             Local2 = Zero
                        //             While (\_SB.PCI0.RP01.L23D)
                        //             {
                        //                 If (Local2 > 0x04)
                        //                 {
                        //                     Break
                        //                 }

                        //                 Sleep (One)
                        //                 Local2++
                        //             }

                        //             Debug = "TB:NHI0:XRST - TRPE Clear LEDM"
                        //             \_SB.PCI0.RP01.LEDX = Zero
                        //             // SGDI (0x02060004)
                        //         }
                        //     }
                        //     ElseIf (Arg0 == One)
                        //     {
                        //         XRTE = One
                        //         If (XLTP == Zero)
                        //         {
                        //             \_SB.PCI0.RP01.PSTX = 0x03
                        //             If (\_SB.PCI0.RP01.LACR == One)
                        //             {
                        //                 If (\_SB.PCI0.RP01.LACT == Zero)
                        //                 {
                        //                     Debug = "TB:NHI0:XRST: Root Port LDIS - Skipping L23 Ready Request"
                        //                 }
                        //                 Else
                        //                 {
                        //                     Debug = "TB:NHI0:XRST Root Port Requesting L23 Ready"
                        //                     \_SB.PCI0.RP01.L23X = One
                        //                     Sleep (One)
                        //                     Local2 = Zero
                        //                     While (\_SB.PCI0.RP01.L23X == One)
                        //                     {
                        //                         If (Local2 > 0x04)
                        //                         {
                        //                             Break
                        //                         }

                        //                         Sleep (One)
                        //                         Local2++
                        //                     }

                        //                     Debug = "TB:NHI0:XRST Root Port Set DMI L1 EN"
                        //                     \_SB.PCI0.RP01.LEDX = One
                        //                 }
                        //             }

                        //             // SGOV (0x02060004, Zero)
                        //             // SGDO (0x02060004)
                        //             Sleep (0x4B)
                        //         }
                        //     }
                        // }
                    }
                }
            }
        }
    }

    // x2: HP's DSDT has RP01.PXSX.EP02 at DSB2's address (0x00020000); hide it on macOS so only DSB2 matches
    If (CondRefOf (\_SB.PCI0.RP01.PXSX.EP02))
    {
        Scope (\_SB.PCI0.RP01.PXSX.EP02)
        {
            Method (_STA, 0, NotSerialized)
            {
                If (OSDW ())
                {
                    Return (Zero)
                }

                Return (0x0F)
            }
        }
    }

    Scope (\_SB.PCI0.RP01)
    {
        Name (TDBE, Zero)  // Set to One to dump Thunderbolt GNVS fields at boot.

        Method (_INI, 0, NotSerialized)
        {
            If (CondRefOf (XINI))
            {
                XINI ()
            }

            If ((TPST () == Zero))
            {
                TPON ()
            }

            If (TDBE)
            {
                TDBG ()
            }

            STOR ()

            If (OSDW ())
            {
                // Kill ICM on macOS
                ICMD ()
            }
            // Start ICM on Windows only. Linux answers _OSI("Windows 2015") too, so its
            // kernel command line adds acpi_osi=Linux-HP-X2G2; Linux then starts ICM itself (thunderbolt.start_icm=1).
            ElseIf (!\_OSI ("Linux-HP-X2G2") && \_OSI ("Windows 2015"))
            {
                ICMS ()
            }
        }
    }
}
