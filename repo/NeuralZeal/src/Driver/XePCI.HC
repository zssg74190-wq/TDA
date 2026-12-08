// XePCI.HC - real PCI configuration access (ports 0xCF8/0xCFC), DG2 discovery,
// BAR decode, MEM/BUSMASTER enable, MSI-X capability walk, FLR.
// Talks to REAL hardware config space - no mocks in the target path.
// Load after Compat.HH (NMemSet etc.).

#include "XeRegs.HH"

public class XePciDev
{
  U8  bus, dev, fn;
  U16 device_id;
  U64 bar0_phys, bar0_size;   // MMIO registers
  U64 bar2_phys, bar2_size;   // local memory (VRAM) window
  U8  msix_cap;               // 0 if absent
  U8  msix_bir;
  U32 msix_table_off;
  U16 msix_count;
  U8  pcie_cap;
  Bool found;
};

public XePciDev xe_pci;

public U32 XePciRead32(U8 bus, U8 dev, U8 fn, U8 off)
{
  U32 addr = 0x80000000 | ((U32)bus << 16) | ((U32)dev << 11) | ((U32)fn << 8) | (off & 0xFC);
  Asm {
    MOV EAX, [addr]
    MOV DX, 0xCF8
    OUT DX, EAX
    MOV DX, 0xCFC
    IN  EAX, DX
    RET
  }
}

public U0 XePciWrite32(U8 bus, U8 dev, U8 fn, U8 off, U32 val)
{
  U32 addr = 0x80000000 | ((U32)bus << 16) | ((U32)dev << 11) | ((U32)fn << 8) | (off & 0xFC);
  Asm {
    MOV EAX, [addr]
    MOV DX, 0xCF8
    OUT DX, EAX
    MOV EAX, [val]
    MOV DX, 0xCFC
    OUT DX, EAX
    RET
  }
}

public U16 XePciRead16(U8 bus, U8 dev, U8 fn, U8 off)
{
  U32 v = XePciRead32(bus, dev, fn, off);
  return (v >> ((off & 2) * 8)) & 0xFFFF;
}

public U0 XePciWrite16(U8 bus, U8 dev, U8 fn, U8 off, U16 val)
{
  U32 v = XePciRead32(bus, dev, fn, off);
  I64 shift = (off & 2) * 8;
  v = (v & ~(0xFFFF << shift)) | ((U32)val << shift);
  XePciWrite32(bus, dev, fn, off, v);
}

Bool XeIsDG2(U16 id)
{
  if (id == XE_ID_A770 || id == XE_ID_A750 || id == XE_ID_A580 ||
      id == XE_ID_A380 || id == XE_ID_A310) return TRUE;
  if (id >= XE_ID_DG2_LO && id <= XE_ID_DG2_HI) return TRUE;
  return FALSE;
}

// Find the first DG2 function. Scans buses 0..31 (extend if behind bridges).
public Bool XePciFind()
{
  U8 bus, dev, fn;
  U16 vend, id;
  NMemSet(&xe_pci, 0, sizeof(xe_pci));
  for (bus = 0; bus < 32; bus++)
    for (dev = 0; dev < 32; dev++)
      for (fn = 0; fn < 8; fn++)
      {
        vend = XePciRead16(bus, dev, fn, 0);
        if (vend != XE_VENDOR_INTEL) continue;
        id = XePciRead16(bus, dev, fn, 2);
        if (!XeIsDG2(id)) continue;
        xe_pci.bus = bus; xe_pci.dev = dev; xe_pci.fn = fn;
        xe_pci.device_id = id;
        xe_pci.found = TRUE;
        return TRUE;
      }
  return FALSE;
}

U64 XePciBar64(U8 off)
{
  U32 lo = XePciRead32(xe_pci.bus, xe_pci.dev, xe_pci.fn, off);
  U32 hi = XePciRead32(xe_pci.bus, xe_pci.dev, xe_pci.fn, off + 4);
  if (lo & 4) // 64-bit BAR
    return ((U64)hi << 32) | (lo & 0xFFFFFFF0);
  return lo & 0xFFFFFFF0;
}

// Size a BAR by writing all-ones and reading back (device must be idle).
U64 XePciBarSize(U8 off)
{
  U32 save_lo = XePciRead32(xe_pci.bus, xe_pci.dev, xe_pci.fn, off);
  U32 save_hi = XePciRead32(xe_pci.bus, xe_pci.dev, xe_pci.fn, off + 4);
  U64 mask;
  XePciWrite32(xe_pci.bus, xe_pci.dev, xe_pci.fn, off, 0xFFFFFFFF);
  XePciWrite32(xe_pci.bus, xe_pci.dev, xe_pci.fn, off + 4, 0xFFFFFFFF);
  mask = XePciBar64(off);
  XePciWrite32(xe_pci.bus, xe_pci.dev, xe_pci.fn, off, save_lo);
  XePciWrite32(xe_pci.bus, xe_pci.dev, xe_pci.fn, off + 4, save_hi);
  if (mask == 0) return 0;
  return (~mask) + 1;
}

public U0 XePciEnable()
{
  U16 cmd;
  xe_pci.bar0_phys = XePciBar64(PCI_BAR0);
  xe_pci.bar2_phys = XePciBar64(PCI_BAR2);
  xe_pci.bar0_size = XePciBarSize(PCI_BAR0);
  xe_pci.bar2_size = XePciBarSize(PCI_BAR2);
  cmd = XePciRead16(xe_pci.bus, xe_pci.dev, xe_pci.fn, PCI_COMMAND);
  cmd |= PCI_CMD_MEM | PCI_CMD_BUSMASTER;
  XePciWrite16(xe_pci.bus, xe_pci.dev, xe_pci.fn, PCI_COMMAND, cmd);
}

// Walk capabilities: MSI-X table location + PCIe cap (for FLR).
public U0 XePciCaps()
{
  U8 cap, id;
  U16 ctrl;
  U32 tbl;
  I64 guard = 0;
  cap = XePciRead16(xe_pci.bus, xe_pci.dev, xe_pci.fn, PCI_CAP_PTR) & 0xFF;
  while (cap && guard++ < 48)
  {
    id = XePciRead16(xe_pci.bus, xe_pci.dev, xe_pci.fn, cap) & 0xFF;
    if (id == PCI_CAP_MSIX)
    {
      xe_pci.msix_cap = cap;
      ctrl = XePciRead16(xe_pci.bus, xe_pci.dev, xe_pci.fn, cap + MSIX_CTRL);
      xe_pci.msix_count = (ctrl & 0x7FF) + 1;
      tbl = XePciRead32(xe_pci.bus, xe_pci.dev, xe_pci.fn, cap + MSIX_TABLE);
      xe_pci.msix_bir = tbl & 7;
      xe_pci.msix_table_off = tbl & ~7;
    }
    else if (id == PCI_CAP_PCIE)
      xe_pci.pcie_cap = cap;
    cap = (XePciRead16(xe_pci.bus, xe_pci.dev, xe_pci.fn, cap) >> 8) & 0xFF;
  }
}

public U0 XePciFLR()
{
  U16 dc;
  I64 i;
  if (!xe_pci.pcie_cap) return;
  dc = XePciRead16(xe_pci.bus, xe_pci.dev, xe_pci.fn, xe_pci.pcie_cap + PCIE_DEVCTL);
  XePciWrite16(xe_pci.bus, xe_pci.dev, xe_pci.fn, xe_pci.pcie_cap + PCIE_DEVCTL, dc | 0x8000);
  // spec: wait 100ms; poll config space readiness here.
  for (i = 0; i < 100000; i++)
    if (XePciRead16(xe_pci.bus, xe_pci.dev, xe_pci.fn, 0) == XE_VENDOR_INTEL) break;
}

public U0 XePciPrint()
{
  Print("Xe PCI: %02x:%02x.%d id=0x%04x BAR0=0x%x (%d MB) BAR2=0x%x (%d MB)\n",
        xe_pci.bus, xe_pci.dev, xe_pci.fn, xe_pci.device_id,
        xe_pci.bar0_phys, xe_pci.bar0_size >> 20,
        xe_pci.bar2_phys, xe_pci.bar2_size >> 20);
  Print("  MSI-X cap=%d count=%d bir=%d table_off=0x%x PCIe cap=%d\n",
        xe_pci.msix_cap, xe_pci.msix_count, xe_pci.msix_bir,
        xe_pci.msix_table_off, xe_pci.pcie_cap);
}
