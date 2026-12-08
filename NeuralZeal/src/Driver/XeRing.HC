// XeRing.HC - command ring buffer mechanics: head/tail, MI_NOOP padding,
// batch buffer start, seqno fences. On DG2 all engine submission goes through GuC,
// so XeRingSubmit routes to the GuC hook when installed; otherwise -1 (PFDR fallback).
// Load after Compat.HH, XePCI.HC, XeMMIO.HC, XeDMA.HC, PFDR.HC.

#include "XeRegs.HH"
#include "../Kernel/PFDR.HH"

#define XE_RING_DWORDS 4096

public XeRing xe_render_ring;
public XeRing xe_bcs_ring;

// GuC submission hook: XeGuC.HC installs &XeGuCSubmitContext at init.
public I64 (*xe_guc_submit_fn)(XeRing *r) = NULL;

U32 xe_ring_raw_render[XE_RING_DWORDS + 1024];
U32 xe_ring_raw_bcs[XE_RING_DWORDS + 1024];

public U0 XeRingInit(XeRing *r, U32 *raw, U32 engine_base)
{
  r->virt = (U32 *)(((U64)raw + 4095) & ~4095); // 4K-aligned ring start
  r->phys = XeDmaPhys((U8 *)r->virt);
  r->size_dw = XE_RING_DWORDS;
  r->tail = 0; r->head = 0; r->seqno = 0;
  r->engine_base = engine_base;
  r->ready = FALSE;
  NMemSet(r->virt, 0, XE_RING_DWORDS * 4);
}

I64 XeRingSpace(XeRing *r)
{
  I64 used = (r->tail - r->head + r->size_dw) % r->size_dw;
  return r->size_dw - used - 8; // keep a guard gap
}

public Bool XeRingEmit(XeRing *r, U32 dw)
{
  if (XeRingSpace(r) < 1) return FALSE;
  r->virt[r->tail] = dw;
  r->tail = (r->tail + 1) % r->size_dw;
  return TRUE;
}

public U0 XeRingPad(XeRing *r)
{
  while (r->tail % 2) XeRingEmit(r, MI_NOOP); // qword alignment for batch starts
}

// Emit MI_BATCH_BUFFER_START (PROVISIONAL encoding) pointing at a batch in GTT/VRAM.
public Bool XeRingBatch(XeRing *r, U64 batch_phys)
{
  XeRingPad(r);
  if (XeRingSpace(r) < 2) return FALSE;
  XeRingEmit(r, MI_BATCH_BUFFER_START | 0x1); // PROVISIONAL: address space bit
  XeRingEmit(r, (U32)batch_phys);
  return TRUE;
}

// Submit: DG2 requires GuC CTB. Direct RING_TAIL writes kept for register-level tests only.
public I64 XeRingSubmit(XeRing *r)
{
  if (!r->ready) return -1;
  if (xe_guc_submit_fn) return xe_guc_submit_fn(r);
  if (!xe_mmio_base) return -1;
  if (!XeForcewakeGet()) return -1;
  XeWrite32(r->engine_base + XE_REG_RING_START, (U32)r->phys);
  XeWrite32(r->engine_base + XE_REG_RING_CTL, 0x1 | ((r->size_dw * 4 - 1) & ~0xFFF));
  XeWrite32(r->engine_base + XE_REG_RING_TAIL, (U32)(r->tail * 4));
  XePost();
  XeForcewakePut();
  r->seqno++;
  return 0;
}

// Fence wait: poll head (or GuC breadcrumb). timeout in poll iterations.
public Bool XeRingWait(XeRing *r, I64 timeout)
{
  I64 i;
  for (i = 0; i < timeout; i++)
  {
    if (xe_mmio_base && XeForcewakeGet())
    {
      r->head = XeRead32(r->engine_base + XE_REG_RING_HEAD) / 4;
      XeForcewakePut();
    }
    if (r->head == r->tail) return TRUE;
  }
  return FALSE;
}

public U0 XeRingsInit()
{
  XeRingInit(&xe_render_ring, xe_ring_raw_render, XE_ENGINE_RENDER);
  XeRingInit(&xe_bcs_ring, xe_ring_raw_bcs, XE_ENGINE_BCS0);
}
