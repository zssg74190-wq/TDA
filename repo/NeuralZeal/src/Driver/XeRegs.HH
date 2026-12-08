// XeRegs.HH - Intel Xe / DG2 (Arc Alchemist) definitions.
// PCI-level values are standard and correct.
// MMIO register offsets marked PROVISIONAL must be verified against intel-gpu-tools / xe docs
// on the real card before enabling the corresponding stage (see docs/XE-BRINGUP.md).

#ifndef NZ_XEREGS_HH
#define NZ_XEREGS_HH

// DG2 PCI device IDs (vendor 0x8086)
#define XE_VENDOR_INTEL   0x8086
#define XE_ID_A770        0x56A0
#define XE_ID_A750        0x56A1
#define XE_ID_A580        0x56A2
#define XE_ID_A380        0x56A5
#define XE_ID_A310        0x56A6
#define XE_ID_DG2_LO      0x5690   // mobile / variant range
#define XE_ID_DG2_HI      0x56BF

// PCI config space (standard)
#define PCI_COMMAND       0x04
#define PCI_CMD_MEM       0x0002
#define PCI_CMD_BUSMASTER 0x0004
#define PCI_BAR0          0x10
#define PCI_BAR1          0x14
#define PCI_BAR2          0x18
#define PCI_BAR3          0x1C
#define PCI_CAP_PTR       0x34
#define PCI_CAP_MSIX      0x11
#define PCI_CAP_PCIE      0x10
#define PCIE_DEVCTL       0x08     // relative to PCIe cap; bit15 = FLR
#define MSIX_CTRL         0x02     // relative to MSI-X cap
#define MSIX_TABLE        0x04     // offset/BIR
#define MSIX_PBA          0x08

// MMIO (PROVISIONAL - verify on live DG2)
#define XE_REG_FORCEWAKE       0xA188   // PROVISIONAL render forcewake
#define XE_REG_FORCEWAKE_ACK   0xA18C   // PROVISIONAL
#define XE_REG_GT_IIR          0x44020  // PROVISIONAL GT interrupt identity
#define XE_REG_GT_IMR          0x44024  // PROVISIONAL
#define XE_REG_GT_IER          0x44028  // PROVISIONAL
#define XE_REG_GFX_MODE        0x209C   // PROVISIONAL
#define XE_REG_RING_HEAD       0x2034   // PROVISIONAL relative engine base
#define XE_REG_RING_TAIL       0x2030   // PROVISIONAL
#define XE_REG_RING_START      0x2038   // PROVISIONAL
#define XE_REG_RING_CTL        0x203C   // PROVISIONAL
#define XE_ENGINE_RENDER       0x2000   // PROVISIONAL render ring base
#define XE_ENGINE_BCS0         0x22000  // PROVISIONAL blitter ring base
#define XE_REG_SOFTWARE_FLAG   0x235C   // PROVISIONAL GT reset done

// GuC (PROVISIONAL - DG2 submission is GuC-only; CTB mechanics below are generic)
#define XE_GUC_WOPCM_BASE      0xC000   // PROVISIONAL
#define XE_GUC_SOFT_SCRATCH    0xC180   // PROVISIONAL
#define XE_GUC_CT_DESC_OFFSET  0x0      // inside GuC ADS blob, PROVISIONAL
#define XE_GUC_ACTION_NOP      0x0000   // PROVISIONAL action codes
#define XE_GUC_ACTION_SCHED_CONTEXT 0x1000 // PROVISIONAL

// MI commands (standard-ish, verify)
#define MI_NOOP                0x00000000
#define MI_BATCH_BUFFER_START  0x31000000 // PROVISIONAL dword0 opcode on DG2
#define MI_FLUSH_DW            0x26000000 // PROVISIONAL

// Command ring (shared type: XeRing.HC mechanics, XeGuC.HC submission)
public class XeRing
{
  U32 *virt;
  U64  phys;
  I64  size_dw;
  I64  tail;          // producer index (dwords)
  I64  head;          // consumer index, read from HW or GuC breadcrumb
  U32  engine_base;
  U64  seqno;
  Bool ready;
};

#endif
