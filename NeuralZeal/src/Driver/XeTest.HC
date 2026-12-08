// XeTest.HC - live-hardware smoke test: PCI discovery, BARs, MSI-X capability, MMIO sanity.
// Safe first contact with the real card: config-space reads + one forcewake burst.
// Load after Xe.HC.

#include "XeRegs.HH"

public U0 XePciSelfTest()
{
  I64 pass = 0, total = 0;

  total++;
  if (XePciFind()) pass++;
  else { Print("XT1 FAIL: no DG2 device on PCI (is Arc seated / CSM+Above4G on?)\n"); }

  if (xe_pci.found)
  {
    XePciEnable();
    XePciCaps();
    XePciPrint();

    total++;
    if (xe_pci.bar0_phys != 0) pass++;
    else Print("XT2 FAIL: BAR0 = 0\n");

    total++;
    if (xe_pci.msix_cap != 0 && xe_pci.msix_count > 0) pass++;
    else Print("XT3 FAIL: MSI-X capability missing\n");

    total++;
    if (XeMmioInit() && XeMmioSanity()) pass++;
    else Print("XT4 WARN: MMIO sanity failed - verify PROVISIONAL forcewake regs\n");
  }

  Print("Xe PCI self-test: %d/%d passed\n", pass, total);
}
