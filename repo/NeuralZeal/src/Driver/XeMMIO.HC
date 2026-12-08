// XeMMIO.HC - BAR0 mapping, forcewake, register access with posting reads.
// Real-hardware path. Mapping is delegated to an integrator hook because ZealOS
// page-table API names vary between snapshots; default assumes identity mapping.

#include "XeRegs.HH"

public U8 *xe_mmio_base = NULL;

// Integrator hook: map physical MMIO into kernel address space, return virtual base.
// Default: identity mapping (valid when the kernel maps the physical range 1:1).
public U8 *(*xe_map_fn)(U64 phys, U64 size) = NULL;

public Bool XeMmioInit()
{
  if (!xe_pci.found || xe_pci.bar0_phys == 0) return FALSE;
  if (xe_map_fn)
    xe_mmio_base = xe_map_fn(xe_pci.bar0_phys, xe_pci.bar0_size);
  else
    xe_mmio_base = (U8 *)xe_pci.bar0_phys; // identity-map assumption
  if (!xe_mmio_base) return FALSE;
  return TRUE;
}

public U32 XeRead32(U32 reg)
{
  return *(U32 *)(xe_mmio_base + reg);
}

public U0 XeWrite32(U32 reg, U32 val)
{
  *(U32 *)(xe_mmio_base + reg) = val;
}

// posting read: flush posted writes
public U0 XePost()
{
  XeRead32(XE_REG_GFX_MODE);
}

// Forcewake (PROVISIONAL registers): hold the GT awake around register bursts.
public Bool XeForcewakeGet()
{
  I64 i;
  if (!xe_mmio_base) return FALSE;
  XeWrite32(XE_REG_FORCEWAKE, 0x00010001);
  for (i = 0; i < 100000; i++)
    if (XeRead32(XE_REG_FORCEWAKE_ACK) & 1) return TRUE;
  return FALSE; // PFDR will route around a failed forcewake
}

public U0 XeForcewakePut()
{
  if (!xe_mmio_base) return;
  XeWrite32(XE_REG_FORCEWAKE, 0x00010000);
  XePost();
}

// Sanity: read a register that must be nonzero on a live, awake GT.
public Bool XeMmioSanity()
{
  U32 v;
  if (!xe_mmio_base) return FALSE;
  if (!XeForcewakeGet()) return FALSE;
  v = XeRead32(XE_REG_GFX_MODE);
  XeForcewakePut();
  return v != 0 && v != 0xFFFFFFFF;
}
