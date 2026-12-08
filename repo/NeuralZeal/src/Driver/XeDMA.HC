// XeDMA.HC - zero-copy intent: device BCS copy-engine when available,
// bounce-buffer CPU copy as PFDR fallback. Cache maintenance via integrator hook.
// Load after Compat.HH, XePCI.HC, PFDR.HC.

#include "XeRegs.HH"
#include "../Kernel/PFDR.HH"

#define XE_DMA_BOUNCE_SIZE (1 << 20)

public class XeDmaReq
{
  U64 dst_phys, src_phys;
  I64 len;
};

// Bounce buffer with guaranteed 4K alignment (manual align, no compiler attributes).
U8 xe_dma_bounce_raw[XE_DMA_BOUNCE_SIZE + 4096];
public U8 *xe_dma_bounce = NULL;

public U64 (*xe_dma_alloc_fn)(I64 size) = NULL;  // returns physical addr of contiguous buf
public U0 (*xe_cache_flush_fn)(U64 phys, I64 size) = NULL;

public U64 XeDmaPhys(U8 *virt)
{
  // identity-map assumption (ZealOS maps RAM 1:1); override for exotic setups
  return (U64)virt;
}

I64 XeDmaFallback(I64 arg)
{
  XeDmaReq *r = (XeDmaReq *)arg;
  U8 *dst = (U8 *)r->dst_phys; // identity map
  U8 *src = (U8 *)r->src_phys;
  NMemCpy(dst, src, r->len);
  if (xe_cache_flush_fn) xe_cache_flush_fn(r->dst_phys, r->len);
  return 0;
}

// Primary: BCS copy via command ring (requires GuC submission on DG2 - staged).
// XeRing.HC loads after this file; wire the BCS path via hook at XeInit time.
public Bool (*xe_bcs_ready_fn)() = NULL;
I64 XeDmaPrimary(I64 arg)
{
  if (!xe_bcs_ready_fn || !xe_bcs_ready_fn()) return -1;
  // Stage BCS copy commands here once GuC/BCS bring-up is verified on the live card.
  return -1; // not yet enabled -> PFDR routes to CPU bounce copy
}

public I64 XeDmaCopy(U64 dst_phys, U64 src_phys, I64 len)
{
  XeDmaReq req;
  if (len > XE_DMA_BOUNCE_SIZE) return -1; // chunk at call site
  req.dst_phys = dst_phys; req.src_phys = src_phys; req.len = len;
  if (xe_cache_flush_fn) xe_cache_flush_fn(src_phys, len);
  return PFDrGuard(PFDR_OP_DMA_XFER, &XeDmaPrimary, (I64)&req);
}

public U0 XeDmaInit()
{
  xe_dma_bounce = (U8 *)(((U64)xe_dma_bounce_raw + 4095) & ~4095);
  PFDrConfig(PFDR_OP_DMA_XFER, "DMA_XFER", 0.6, 0.25, 2, 2000, &XeDmaFallback);
}
