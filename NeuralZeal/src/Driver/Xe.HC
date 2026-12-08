// Xe.HC - top-level driver orchestration for REAL Intel Arc (DG2) hardware.
// Bring-up order: PCI -> FLR -> MMIO -> DMA/rings -> MSI-X -> GuC -> display.
// Every stage degrades gracefully under PFDR; the CPU render path always survives.
// Load after all other Driver/*.HC files.

#include "XeRegs.HH"
#include "../Kernel/PFDR.HH"

public Bool xe_driver_up = FALSE;

public Bool XeInit()
{
  if (!XePciFind())
  {
    Print("Xe: no DG2/Arc device found on PCI - staying on CPU render path\n");
    return FALSE;
  }
  XePciEnable();
  XePciCaps();
  XePciPrint();
  XePciFLR();

  if (!XeMmioInit())
  {
    Print("Xe: BAR0 map failed - CPU path\n");
    return FALSE;
  }

  XeDmaInit();
  XeRingsInit();
  XeIrqPfdrConfig();
  xe_bcs_ready_fn = &XeBcsReady;

  if (!XeMmioSanity())
  {
    Print("Xe: MMIO sanity failed (forcewake/registers PROVISIONAL?) - CPU path\n");
    return FALSE;
  }
  Print("Xe: MMIO alive\n");

  // MSI-X under PFDR (fallback = mask+poll)
  if (PFDrAllow(PFDR_OP_IRQ_HANDLE))
  {
    if (XeIrqInit(xe_irq_vector))
      PFDrReport(PFDR_OP_IRQ_HANDLE, TRUE);
    else
      PFDrReport(PFDR_OP_IRQ_HANDLE, FALSE);
  }

  XeGuCInit();      // staged: stays on CPU path until firmware/CTB verified
  XeDisplayInit(NZ_OUT_W, NZ_OUT_H, XeDmaPhys((U8 *)nz_out));
  if (xe_display_ready)
    nz_gpu_present_fn = &XeDisplayFlip;

  xe_driver_up = TRUE;
  Print("Xe: init done (guc=%d display=%d irq=%d)\n",
        xe_guc_ready, xe_display_ready, xe_irq_enabled);
  return TRUE;
}

public U0 XeShutdown()
{
  XeIrqMask();
  xe_guc_ready = FALSE;
  xe_display_ready = FALSE;
  nz_gpu_present_fn = NULL;
  xe_driver_up = FALSE;
}
nz_gpu_present_fn = NULL;
  xe_driver_up = FALSE;
}
