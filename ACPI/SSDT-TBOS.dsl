/*
 * SSDT-TBOS — hand Thunderbolt from HP's firmware (BIOS-assist) to the OS, macOS only. Other OSes keep HP's behaviour.
 * Merged 2026-12-01 from SSDT-TBGNVS and SSDT-TINI; the code is unchanged.
 * X2G2 (HP Elite x2 1012 G2) Thunderbolt ACPI set — 2026-11-28. MASTER SOURCE: this .dsl (comments live here only;
 * the .aml next to it in OC/ACPI is compiled from it with `iasl -oa`). Never edit the .aml / never re-decompile to edit.
 * Set loaded by OpenCore: SSDT-TBOS, SSDT-TBX2-DSB0, -DSB1, -DSB2, -XHC2 (+ SSDT-Debug RMDT diagnostics).
 * Load order: after SSDT-OsxDetect (OSDW is called while this table loads).
 * Needs OC ACPI renames: RP01 _INI->XINI, _GPE NTFY->XTFY, RP01.PXSX _PS0/_PS3->XPS0/XPS3, _GPE TINI->XTNI.
 * NVM = osy Apple mode (ICM off at power-up). OS x ICM contract: macOS ICM OFF, Windows/Linux ICM ON.
 *
 * ---- GNVS part, original header (was SSDT-TBGNVS, 2026-11-26; before that SSDT-TWIN v1-v4) ----
 * Thunderbolt GNVS for an OS-managed controller, macOS only.
 *
 * TWIN = 1: tells HP's own DSDT that the OS manages Thunderbolt. HP _GPE.TBFF (hot-plug path _E16 -> XTBT -> TBFF) sends
 * the BIOS-assist OS_UP handshake when TWIN == 0 and the UPSB is not readable; the osy/benbender port also gates its
 * macOS hot-plug and power-management paths on TWIN != 0.
 * SOHP = 0: HP _GPE.XTBT raises the TB software SMI (TBSF 0x15/0x1A, SSMP 0xF7) on every plug/unplug when SOHP == 1, so
 * HP's SMM BIOS-assist hot-plug handler runs under macOS's live PCI tree (a real Mac has no such SMI). NTFY (gated by
 * OHPN) still runs. The other SOHP uses in the HP DSDT sit behind If (One) and are dead.
 * HP firmware writes both every boot; this runs at table load, after that. Windows keeps the stock values.
 * macOS ACPICA (20160930) runs table-level code only inside If/While blocks.
 *
 * ---- TINI part, original header (was SSDT-TINI) ----
 * Skip HP's _GPE.TINI (BIOS-assist OS_UP handshake to the TB controller) on macOS; other OSes run the original (XTNI).
 * On macOS the Apple driver owns the controller, so HP's OS_UP only times out (~5 s at boot).
 * Needs the DSDT rename TINI -> XTNI (find 54494E4909414442470D54494E49, replace 58544E4909414442470D54494E49).
 */

DefinitionBlock ("", "SSDT", 2, "YJMD22", "TBOS", 0x00000001)
{
    External (_GPE.XTNI, MethodObj)    // 1 Arguments
    External (OSDW, MethodObj)    // 0 Arguments
    External (SOHP, FieldUnitObj)
    External (TWIN, FieldUnitObj)

    If (CondRefOf (\OSDW))
    {
        If (\OSDW ())
        {
            TWIN = One
            SOHP = Zero
        }
    }

    Scope (_GPE)
    {
        Method (TINI, 1, Serialized)
        {
            If (OSDW ())
            {
                Debug = "TB:TINI skipped on macOS (Apple driver owns the TB controller)"
                Return (Zero)
            }

            XTNI (Arg0)
        }
    }
}
