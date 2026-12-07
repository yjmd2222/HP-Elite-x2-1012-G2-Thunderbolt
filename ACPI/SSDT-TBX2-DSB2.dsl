/*
 * SSDT-TBX2-DSB2 — DSB2 (downstream bridge 2, the TB xHCI path) under RP01.PXSX; benbender/osy port.
 * X2G2 (HP Elite x2 1012 G2) Thunderbolt ACPI set — 2026-11-28. MASTER SOURCE: this .dsl (comments live here only;
 * the .aml next to it in OC/ACPI is compiled from it with `iasl -oa`). Never edit the .aml / never re-decompile to edit.
 * Set loaded by OpenCore: SSDT-TBOS, SSDT-TBX2-DSB0, -DSB1, -DSB2, -XHC2 (+ SSDT-Debug RMDT diagnostics).
 * Needs OC ACPI renames: RP01 _INI->XINI, _GPE NTFY->XTFY, RP01.PXSX _PS0/_PS3->XPS0/XPS3, _GPE TINI->XTNI.
 * NVM = osy Apple mode (ICM off at power-up). OS x ICM contract: macOS ICM OFF, Windows/Linux ICM ON.
 * DSB2 is PCI device 2, function 0 under the Alpine Ridge UPSB. Its _STA returns
 * 0x0F on all OSes. SSDT-TBX2-XHC2 adds the xHCI device below it on macOS.
 *
 * yjmd2222 & AI ported this Thunderbolt ACPI set to the HP Elite x2 1012 G2
 * and enabled USB-C hot-plug through XHC2. The XHC2SleepFix, XHC2Rescan and
 * XHC2Hold kexts handle the separate USB controller across wake and hot-plug.
 *
 * ---- original header (kept for credits) ----
 * Partition and continuation of Thunderbolt 3 patch.
 * 
 * Credits @benbender
 */


DefinitionBlock ("", "SSDT", 2, "YJMD22", "_TBDSB2", 0x00000001)
{
    /* Support methods */
    External (DTGP, MethodObj)
    External (OSDW, MethodObj)                        // OS Is Darwin?

    External (_SB.PCI0.RP01.PXSX, DeviceObj)

    External (_SB.PCI0.RP01.TBST, MethodObj) // 0 Arguments
    External (_SB.PCI0.RP01.UGIO, MethodObj) // 0 Arguments

    External (_SB.PCI0.RP01.GXCI, IntObj)

    External (TBSE, IntObj)
    External (TBTS, IntObj)

    If (((TBTS == One) && (TBSE == One)))
    {
        Scope (\_SB.PCI0.RP01.PXSX)
        {
            // x2: no TBDU in the HP DSDT

            Device (DSB2)
            {
                Name (_ADR, 0x00020000)  // _ADR: Address

                Name (RUSB, One)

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
                    Return (SECB) /* SECB */
                }

                Method (_STA, 0, NotSerialized)
                {
                    If (OSDW ())
                    {
                        Return (0x0F) // Used in OSX
                    }

                    Return (0x0F) // Also present and enabled on other OSes
                }

                Method (_RMV, 0, NotSerialized)  // _RMV: Removal Status
                {
                    Return (Zero)
                }

                Name (IIP3, Zero)
                Name (PRSR, Zero)
                Name (PCIA, One)
            
                /**
                * Enable upstream link
                */
                Method (PCEU, 0, Serialized)
                {
                    Debug = "TB:DSB2:PCEU"

                    PRSR = Zero
                    Debug = "TB:DSB2:PCEU - Put upstream bridge back into D0 "

                    If (PSTA != Zero)
                    {
                        Debug = "TB:DSB2:PCEU - exit D0, restored = true"
                        PRSR = One
                        PSTA = Zero
                    }

                    If (LDIS == One)
                    {
                        Debug = "TB:DSB2:PCEU - Clear link disable on upstream bridge"
                        Debug = "TB:DSB2:PCEU - clear link disable, restored = true"
                        PRSR = One
                        LDIS = Zero
                    }
                }

                /**
                * PCI disable link
                */
                Method (PCDA, 0, Serialized)
                {
                    Debug = "TB:DSB2:PCDA"

                    If (POFX () != Zero)
                    {
                        PCIA = Zero

                        Debug = "TB:DSB2:PCDA - Put upstream bridge into D3"
                        PSTA = 0x03

                        Debug = "TB:DSB2:PCDA - Set link disable on upstream bridge"
                        LDIS = One

                        Local5 = (Timer + 0x00989680)
                        While (Timer <= Local5)
                        {
                            Debug = "TB:DSB2:PCDA - Wait for link to drop..."
                            If (LACR == One)
                            {
                                If (LACT == Zero)
                                {
                                    Debug = "TB:DSB2:PCDA - No link activity"
                                    Break
                                }
                            }
                            ElseIf (AVND == 0xFFFFFFFF)
                            {
                                Debug = "TB:DSB2:PCDA - VID/DID is -1"
                                Break
                            }

                            Sleep (0x0A)
                        }

                        Debug = "TB:DSB2:PCDA - Request USB-GPIO to be disabled"
                        \_SB.PCI0.RP01.GXCI = Zero
                        \_SB.PCI0.RP01.UGIO ()
                    }
                    Else
                    {
                        Debug = "TB:DSB2:PCDA - Not disabling"
                    }

                    IIP3 = One
                }

                /**
                 * Is power saving requested?
                 */
                Method (POFX, 0, Serialized)
                {
                    Debug = Concatenate ("TB:DSB2:POFX - Result (!RUSB): ", (!RUSB))

                    Return (!RUSB)
                }

                Method (_PS0, 0, Serialized)  // _PS0: Power State 0
                {
                    Debug = "TB:DSB2:_PS0"

                    PCEU ()

                    // \_SB.PCI0.RP01.TBST ()
                }

                Method (_PS3, 0, Serialized)  // _PS3: Power State 3
                {
                    Debug = "TB:DSB2:_PS3"

                    PCDA ()

                    // \_SB.PCI0.RP01.TBST ()
                }

                Method (_DSM, 4, NotSerialized)  // _DSM: Device-Specific Method
                {
                    If (Arg0 == ToUUID ("a0b5b7c6-1318-441c-b0c9-fe695eaf949b"))
                    {
                        Local0 = Package ()
                            {
                                "PCIHotplugCapable",  // 2026-12-05: One so a DSB2 Bus Check rescans for XHC2
                                One
                            }
                        DTGP (Arg0, Arg1, Arg2, Arg3, RefOf (Local0))
                        Return (Local0)
                    }

                    Return (Zero)
                }
            }
        }
    }
}

