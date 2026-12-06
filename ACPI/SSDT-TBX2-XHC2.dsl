/*
 * SSDT-TBX2-XHC2 describes the Thunderbolt xHCI controller under DSB2.
 * The HP Elite x2 1012 G2 has one USB-C receptacle. Its USB 2 and SuperSpeed
 * links appear as XHC2.RHUB.HS01 and SS01 when USME is zero.
 * This table loads the XHC2 device only on macOS. XHC2SleepFix.kext
 * makes AppleUSBXHCIAR reinitialize the controller after wake.
 * DSB0 separately resends USB_ON so XHC2 survives a post-wake unplug.
 * Build this source with iasl -oa. Load with SSDT-TBX2-DSB0 and SSDT-TBX2-DSB2.
 */

DefinitionBlock ("", "SSDT", 2, "YJMD22", "_TBXHC2", 0x00000001)
{
    External (_SB_.PCI0.RP01.GXCI, IntObj)
    External (_SB_.PCI0.RP01.PXSX, DeviceObj)
    External (_SB_.PCI0.RP01.PXSX.DSB0.NHI0, DeviceObj)
    External (_SB_.PCI0.RP01.PXSX.DSB2, DeviceObj)
    External (_SB_.PCI0.RP01.PXSX.DSB2.IIP3, FieldUnitObj)
    External (_SB_.PCI0.RP01.PXSX.DSB2.LACR, FieldUnitObj)
    External (_SB_.PCI0.RP01.PXSX.DSB2.LACT, FieldUnitObj)
    External (_SB_.PCI0.RP01.PXSX.DSB2.LTRN, FieldUnitObj)
    External (_SB_.PCI0.RP01.PXSX.DSB2.PCIA, FieldUnitObj)
    External (_SB_.PCI0.RP01.PXSX.DSB2.PRSR, FieldUnitObj)
    External (_SB_.PCI0.RP01.PXSX.DSB2.RUSB, FieldUnitObj)
    External (_SB_.PCI0.RP01.PXSX.MDUV, IntObj)
    External (_SB_.PCI0.RP01.TBST, MethodObj)    // 0 Arguments
    External (_SB_.PCI0.RP01.UGIO, MethodObj)
    External (_SB_.PCI0.RP01.UPN1, IntObj)
    External (_SB_.PCI0.RP01.UPN2, IntObj)
    External (DTGP, MethodObj)    // 5 Arguments
    External (OSDW, MethodObj)    // 0 Arguments
    External (TBSE, IntObj)
    External (TBTS, IntObj)
    External (USME, IntObj)

    // Install the Apple XHC2 ACPI device and its diagnostics only on macOS.
    If (OSDW () && (TBTS == One) && (TBSE == One))
    {
        Scope (\_SB.PCI0.RP01.PXSX.DSB0.NHI0)
        {
            // x2 2026-11-29 DEBUG: NHI FW_STS (BAR0 + 0x39944) for XDMP; read-only
            OperationRegion (XDNC, PCI_Config, Zero, 0x14)
            Field (XDNC, DWordAcc, NoLock, Preserve)
            {
                XNVD,   32, 
                XNCS,   32, 
                Offset (0x10), 
                XNB0,   32
            }

            Method (XDFW, 0, Serialized)
            {
                Debug = Concatenate ("TB:XDMP NHI VID/DID: ", XNVD)
                Debug = Concatenate ("TB:XDMP NHI PCI CMD/STS: ", XNCS)
                Debug = Concatenate ("TB:XDMP NHI BAR0: ", XNB0)
                If ((XNVD != 0xFFFFFFFF) && ((XNB0 & 0xFFFFFFF0) != Zero) && ((XNCS & 0x02) != Zero))
                {
                    OperationRegion (XFWS, SystemMemory, ((XNB0 & 0xFFFFFFF0) + 0x00039944), 0x04)
                    Field (XFWS, DWordAcc, NoLock, Preserve)
                    {
                        XFST,   32
                    }
                    Debug = Concatenate ("TB:XDMP NHI FW_STS (b0 ICM_EN b31 NVM_AUTH_DONE): ", XFST)
                }
                Else
                {
                    Debug = "TB:XDMP NHI FW_STS not readable"
                }
            }
        }

        Scope (\_SB.PCI0.RP01.PXSX.DSB2)
        {
            Device (XHC2)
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

                // XDMP reads PCI command/BAR, xHCI USBCMD/USBSTS and NHI FW_STS.
                // PCED and _PS3 call it and write the results to the ACPI Debug object.
                OperationRegion (XDCF, PCI_Config, Zero, 0x18)
                Field (XDCF, DWordAcc, NoLock, Preserve)
                {
                    XVID,   32, 
                    XCMS,   32, 
                    Offset (0x10), 
                    XBR0,   32, 
                    XBR1,   32
                }

                Method (XDMP, 1, Serialized)
                {
                    Debug = Concatenate ("TB:XDMP ", Arg0)
                    Debug = Concatenate ("TB:XDMP XHC2 VID/DID: ", XVID)
                    Debug = Concatenate ("TB:XDMP XHC2 PCI CMD/STS: ", XCMS)
                    Debug = Concatenate ("TB:XDMP XHC2 BAR0: ", XBR0)
                    Debug = Concatenate ("TB:XDMP XHC2 BAR1: ", XBR1)
                    Local0 = ((XBR1 << 0x20) | (XBR0 & 0xFFFFFFF0))
                    If ((XVID != 0xFFFFFFFF) && ((XBR0 & 0xFFFFFFF0) != Zero) && ((XCMS & 0x02) != Zero))
                    {
                        OperationRegion (XMMI, SystemMemory, Local0, 0x40)
                        Field (XMMI, DWordAcc, NoLock, Preserve)
                        {
                            XCAP,   32
                        }
                        Local1 = (XCAP & 0xFF)
                        Debug = Concatenate ("TB:XDMP xHCI CAPLENGTH/HCIVERSION: ", XCAP)
                        OperationRegion (XOPR, SystemMemory, (Local0 + Local1), 0x10)
                        Field (XOPR, DWordAcc, NoLock, Preserve)
                        {
                            XUCM,   32, 
                            XUST,   32
                        }
                        Debug = Concatenate ("TB:XDMP xHCI USBCMD: ", XUCM)
                        Debug = Concatenate ("TB:XDMP xHCI USBSTS (b0 HCH b2 HSE b11 CNR b12 HCE): ", XUST)
                    }
                    Else
                    {
                        Debug = "TB:XDMP xHCI MMIO not readable (no VID, no BAR or memory decode off)"
                    }
                    If (CondRefOf (\_SB.PCI0.RP01.PXSX.DSB0.NHI0.XDFW))
                    {
                        \_SB.PCI0.RP01.PXSX.DSB0.NHI0.XDFW ()
                    }
                }

                Method (_PS0, 0, Serialized)  // _PS0: Power State 0
                {
                    Debug = "TB:DSB2:XHC2:_PS0"
                    Sleep (0xC8)
                    PCED ()
                    If (CondRefOf (\_SB.PCI0.RP01.TBST))
                    {
                        \_SB.PCI0.RP01.TBST ()
                    }
                }

                Method (_PS3, 0, Serialized)  // _PS3: Power State 3
                {
                    Debug = "TB:DSB2:XHC2:_PS3"
                    XDMP ("start of _PS3")
                    Sleep (0xC8)
                    If (CondRefOf (\_SB.PCI0.RP01.TBST))
                    {
                        \_SB.PCI0.RP01.TBST ()
                    }
                }

                Method (_STA, 0, NotSerialized)  // _STA: Status
                {
                    Return (0x0F)
                }

                // USME is an HP firmware flag. The X2G2 HS01/SS01 layout uses USME = 0,
                // so UsbCompanionControllerPresent stays zero. The inherited USME = 1
                // path advertises PCH XHC as the USB 2 companion when NHI0 exists.
                Method (_DSM, 4, NotSerialized)  // _DSM: Device-Specific Method
                {
                    Local0 = Package (0x06)
                        {
                            "USBBusNumber", 
                            Zero, 
                            "AAPL,xhci-clock-id", 
                            One, 
                            "UsbCompanionControllerPresent", 
                            Zero
                        }
                    If ((CondRefOf (\_SB.PCI0.RP01.PXSX.DSB0.NHI0) && (\USME == One)))
                    {
                        Local0 [0x05] = One
                    }

                    DTGP (Arg0, Arg1, Arg2, Arg3, RefOf (Local0))
                    Return (Local0)
                }

                If ((CondRefOf (\_SB.PCI0.RP01.PXSX.DSB0.NHI0) && (\USME == One)))
                {
                    Name (HS, Package (0x01)
                    {
                        "XHC"
                    })
                    Name (FS, Package (0x01)
                    {
                        "XHC"
                    })
                    Name (LS, Package (0x01)
                    {
                        "XHC"
                    })
                }

                Method (PCED, 0, Serialized)
                {
                    Debug = "TB:DSB2:XHC2:PCED"
                    Debug = "TB:DSB2:XHC2:PCED - Request USB-GPIO to be enabled & force TBT-GPIO"
                    \_SB.PCI0.RP01.GXCI = One
                    If ((\_SB.PCI0.RP01.UGIO () != Zero))
                    {
                        Debug = "TB:DSB2:XHC2:PCED - GPIOs changed, restored = true"
                        ^^PRSR = One
                    }

                    Local5 = (Timer + 0x00989680)
                    Debug = Concatenate ("TB:DSB2:XHC2:PCED - restored flag, THUNDERBOLT_PCI_LINK_MGMT_DEVICE.PRSR: ", ^^PRSR)
                    If ((^^PRSR != Zero))
                    {
                        Debug = "TB:DSB2:XHC2:PCED - Wait for power up"
                        Debug = "TB:DSB2:XHC2:PCED - Wait for downstream bridge to appear"
                        Local5 = (Timer + 0x00989680)
                        While ((Timer <= Local5))
                        {
                            Debug = "TB:DSB2:XHC2:PCED - Wait for link training..."
                            If ((^^LACR == Zero))
                            {
                                If ((^^LTRN != One))
                                {
                                    Debug = "TB:DSB2:XHC2:PCED - Link training cleared"
                                    Break
                                }
                            }
                            ElseIf (((^^LTRN != One) && (^^LACT == One)))
                            {
                                Debug = "TB:DSB2:XHC2:PCED - Link training cleared and link is active"
                                Break
                            }

                            Sleep (0x0A)
                        }

                        Sleep (0x96)
                    }

                    ^^PRSR = Zero
                    While ((Timer <= Local5))
                    {
                        Debug = "TB:DSB2:XHC2:PCED - Wait for config space..."
                        If ((AVND != 0xFFFFFFFF))
                        {
                            Debug = "TB:DSB2:XHC2:PCED - DSB2 Up - Read VID/DID"
                            ^^PCIA = One
                            Break
                        }

                        Sleep (0x0A)
                    }

                    ^^IIP3 = Zero
                    XDMP ("end of PCED")
                }

                Method (RTPC, 1, Serialized)
                {
                    Debug = Concatenate ("TB:DSB2:XHC2:RTPC called with Arg0: ", Arg0)
                    Debug = Concatenate ("TB:DSB2:XHC2:RTPC setting RUSB to: ", Arg0)
                    ^^RUSB = Arg0
                    Return (Zero)
                }

                Method (MODU, 0, Serialized)
                {
                    If (CondRefOf (\_SB.PCI0.RP01.PXSX.MDUV))
                    {
                        Debug = Concatenate ("TB:DSB2:XHC2:MODU - MDUV - return: ", \_SB.PCI0.RP01.PXSX.MDUV)
                        Return (\_SB.PCI0.RP01.PXSX.MDUV) /* External reference */
                    }
                    Else
                    {
                        Debug = Concatenate ("TB:DSB2:XHC2:MODU - return: ", ^^RUSB)
                        Return (^^RUSB) /* External reference */
                    }
                }

                Device (RHUB)
                {
                    Name (_ADR, Zero)  // _ADR: Address
                    // In companion mode, USB 2 belongs to PCH XHC and XHC2 exposes SS01 only.
                    If ((USME == Zero))
                    {
                        Device (HS01)
                        {
                            Name (_ADR, One)  // _ADR: Address
                            Method (_UPC, 0, NotSerialized)  // _UPC: USB Port Capabilities
                            {
                                Return (Package (0x04)
                                {
                                    One, 
                                    0x08, 
                                    Zero, 
                                    Zero
                                })
                            }
                        }
                    }

                    Device (SS01)
                    {
                        Name (_ADR, 0x03)  // _ADR: Address
                        Method (_UPC, 0, NotSerialized)  // _UPC: USB Port Capabilities
                        {
                            Local0 = Package (0x04)
                                {
                                    One, 
                                    0x09, 
                                    Zero, 
                                    Zero
                                }
                            If ((USME == Zero))
                            {
                                Local0 [One] = 0x0A
                            }

                            Return (Local0)
                        }

                        // Inherited companion mapping for SS01 uses PCH XHC port 3
                        // for high, full, and low speed. UPN1 supplies UsbCPortNumber below.
                        If ((CondRefOf (\_SB.PCI0.RP01.PXSX.DSB0.NHI0) && (\USME == One)))
                        {
                            Name (HS, Package (0x02)
                            {
                                "XHC", 
                                0x03
                            })
                            Name (FS, Package (0x02)
                            {
                                "XHC", 
                                0x03
                            })
                            Name (LS, Package (0x02)
                            {
                                "XHC", 
                                0x03
                            })
                        }

                        Method (_DSM, 4, NotSerialized)  // _DSM: Device-Specific Method
                        {
                            If (((CondRefOf (\_SB.PCI0.RP01.PXSX.DSB0.NHI0) && CondRefOf (\_SB.PCI0.RP01.UPN1)) && (\USME == One)))
                            {
                                Local0 = Package (0x04)
                                    {
                                        "UsbCPortNumber", 
                                        \_SB.PCI0.RP01.UPN1, 
                                        "UsbCompanionPortPresent", 
                                        One
                                    }
                            }
                            Else
                            {
                                Local0 = Package (0x01){}
                            }

                            DTGP (Arg0, Arg1, Arg2, Arg3, RefOf (Local0))
                            Return (Local0)
                        }
                    }
                }
            }
        }
    }
}

