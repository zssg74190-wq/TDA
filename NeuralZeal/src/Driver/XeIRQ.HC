// XeIRQ.HC - MSI-X: program the table entry, install the handler via integrator hook,
// GT IIR acknowledge. PFDR IRQ_HANDLE fallback = mask + poll.
// Load after Compat.HH, XePCI.HC, XeMMIO.HC, PFDR.HC.

#include "XeRegs.HH"
#include "../Kernel/PFDR.HH"

public U8 xe_irq_vector = 0x50;      // integrator: pick a free IDT vector
public U64 xe_irq_count = 0;
public Bool xe_irq_enabled = FALSE;
public U32 xe_irq_last_iir = 0;

// Integrator hooks: ZealOS IDT install + LAPIC EOI.
public U0 (*xe_irq_install_fn)(U8 vector, U0 (*handler)()) = NULL;
public U0 (*xe_irq_eoi_fn)() = NULL;

// Called from the IDT stub (integrator). Reads + clears GT IIR (W1C).
public U0 XeIrqHandler()
{
  U32 iir;
  xe_irq_count++;
  if (xe_mmio_base)
  {
    iir = XeRead32(XE_REG_GT_IIR);
    xe_irq_last_iir = iir;
    if (iir) XeWrite32(XE_REG_GT_IIR, iir);
  }
  if (xe_irq_eoi_fn) xe_irq_eoi_fn();
}

U8 *XeMsixTableBase()
{
  U64 phys;
  if (!xe_pci.msix_cap) return NULL;
  if (xe_pci.msix_bir == 0) phys = xe_pci.bar0_phys;
  else if (xe_pci.msix_bir == 2) phys = xe_pci.bar2_phys;
  else return NULL;
  if (xe_map_fn) return xe_map_fn(phys + xe_pci.msix_table_off, 4096);
  return (U8 *)(phys + xe_pci.msix_table_off);
}

public Bool XeIrqInit(U8 vector)
{
  U8 *tbl;
  U32 *entry;
  U16 ctrl;
  tbl = XeMsixTableBase();
  if (!tbl) return FALSE;
  xe_irq_vector = vector;
  entry = (U32 *)tbl; // vector 0
  // x86 MSI address format: 0xFEE00000 | dest<<12, fixed delivery, physical dest 0
  entry[0] = 0xFEE00000;
  entry[1] = 0x00000000;
  entry[2] = vector;          // data: vector, edge, fixed
  entry[3] = 0x00000000;      // unmask
  if (xe_irq_install_fn) xe_irq_install_fn(vector, &XeIrqHandler);
  if (xe_mmio_base)
  {
    XeWrite32(XE_REG_GT_IMR, 0x00000000);
    XeWrite32(XE_REG_GT_IER, 0x00000001); // PROVISIONAL bit
    XePost();
  }
  ctrl = XePciRead16(xe_pci.bus, xe_pci.dev, xe_pci.fn, xe_pci.msix_cap + MSIX_CTRL);
  XePciWrite16(xe_pci.bus, xe_pci.dev, xe_pci.fn, xe_pci.msix_cap + MSIX_CTRL, ctrl | 0x8000);
  xe_irq_enabled = TRUE;
  return TRUE;
}

public U0 XeIrqMask()
{
  if (xe_mmio_base) XeWrite32(XE_REG_GT_IMR, 0xFFFFFFFF);
  xe_irq_enabled = FALSE;
}

// PFDR fallback path: poll instead of interrupts.
public I64 XeIrqPollFallback(I64 arg)
{
  if (!xe_mmio_base) return -1;
  xe_irq_last_iir = XeRead32(XE_REG_GT_IIR);
  if (xe_irq_last_iir) XeWrite32(XE_REG_GT_IIR, xe_irq_last_iir);
  return 0;
}

public U0 XeIrqPfdrConfig()
{
  PFDrConfig(PFDR_OP_IRQ_HANDLE, "IRQ_HANDLE", 0.7, 0.3, 1, 3000, &XeIrqPollFallback);
}
