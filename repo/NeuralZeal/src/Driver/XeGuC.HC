// XeGuC.HC - GuC firmware load + CTB (Command Transport Buffer) mechanics for DG2.
// DG2 submission is GuC-only. CTB ring mechanics below are real; firmware layout,
// WOPCM offsets and action codes are PROVISIONAL and must be verified on the live card.
// Every stage is PFDR-guarded; failure leaves the system on the CPU render path.
// Load after Compat.HH, XePCI.HC, XeMMIO.HC, XeDMA.HC, XeRing.HC, PFDR.HC.

#include "XeRegs.HH"
#include "../Kernel/PFDR.HH"

public Bool xe_guc_ready = FALSE;

#define XE_CTB_DWORDS 1024

public class XeCTB
{
  U32 *buf;          // descriptor + payload ring (shared with GuC via GTT)
  U64  phys;
  I64  size_dw;
  I64  head;         // read from descriptor (GuC-owned)
  I64  tail;         // written by us into descriptor
};

public XeCTB xe_ctb_send;   // H2G: host -> GuC
public XeCTB xe_ctb_recv;   // G2H: GuC -> host

U32 xe_ctb_raw_send[XE_CTB_DWORDS + 1024];
U32 xe_ctb_raw_recv[XE_CTB_DWORDS + 1024];

// Integrator hook: read firmware file (e.g. i915/dg2_guc_70.bin) via ZealOS VFS.
// Returns bytes read into dst, or -1. PFDR VFS_IO guards the call site.
public I64 (*xe_fw_read_fn)(U8 *path, U8 *dst, I64 max) = NULL;

U0 XeCTBInit(XeCTB *c, U32 *raw)
{
  c->buf = (U32 *)(((U64)raw + 4095) & ~4095);
  c->phys = XeDmaPhys((U8 *)c->buf);
  c->size_dw = XE_CTB_DWORDS;
  c->head = 0; c->tail = 0;
  NMemSet(c->buf, 0, XE_CTB_DWORDS * 4);
  // descriptor layout (PROVISIONAL): [0]=head [1]=tail [2]=status, payload from dw 16
}

// H2G send: write action dwords into ring, update tail in descriptor.
public Bool XeCTBSend(XeCTB *c, U32 *action, I64 len)
{
  I64 i, space, used;
  used = (c->tail - c->head + c->size_dw) % c->size_dw;
  space = c->size_dw - used - 4;
  if (len > space) return FALSE;
  for (i = 0; i < len; i++)
  {
    c->buf[16 + c->tail] = action[i];
    c->tail = (c->tail + 1) % c->size_dw;
  }
  c->buf[1] = (U32)c->tail; // PROVISIONAL descriptor tail offset
  return TRUE;
}

// G2H receive: read GuC-written dwords, advance head.
public I64 XeCTBRecv(XeCTB *c, U32 *out, I64 max)
{
  I64 n = 0;
  c->head = c->buf[0]; // PROVISIONAL descriptor head offset
  while (c->head != c->buf[1] && n < max)
  {
    out[n++] = c->buf[16 + c->head];
    c->head = (c->head + 1) % c->size_dw;
  }
  c->buf[0] = (U32)c->head;
  return n;
}

// GuC submission hook installed into XeRing: route ring submit through CTB.
public I64 XeGuCSubmitContext(XeRing *r)
{
  U32 action[4];
  if (!xe_guc_ready) return -1;
  // PROVISIONAL: real flow = context registration + sched_context action with
  // ring descriptor (engine class/instance, ring base/size, tail). Verify codes on live DG2.
  action[0] = XE_GUC_ACTION_SCHED_CONTEXT;
  action[1] = (U32)r->phys;
  action[2] = (U32)(r->tail * 4);
  action[3] = r->engine_base;
  if (!XeCTBSend(&xe_ctb_send, action, 4)) return -1;
  r->seqno++;
  return 0;
}

// Firmware load stages. Each returns -1 on failure; XeInit keeps CPU path on any failure.
I64 XeGuCLoadFw(I64 arg)
{
  U8 *fw_buf = xe_dma_bounce;
  I64 n;
  if (!xe_fw_read_fn) return -1;
  n = xe_fw_read_fn("i915/dg2_guc_70.bin", fw_buf, XE_DMA_BOUNCE_SIZE);
  if (n <= 0) return -1;
  // PROVISIONAL stages (verify offsets on live DG2):
  // 1. DMA firmware into WOPCM region (XeDmaCopy to WOPCM physical window)
  // 2. write GuC boot registers (SOFT_SCRATCH etc.), release reset
  // 3. poll boot-done flag with timeout
  // 4. load ADS blob (CTB descriptors, scheduling policies)
  return -1; // staged: not enabled until register verification
}

I64 XeGuCFallback(I64 arg)
{
  xe_guc_ready = FALSE;
  return 0; // system stays on CPU render path
}

public U0 XeGuCInit()
{
  XeCTBInit(&xe_ctb_send, xe_ctb_raw_send);
  XeCTBInit(&xe_ctb_recv, xe_ctb_raw_recv);
  // GPU_COMMIT fallback is owned by Pipeline (software present); do not reconfigure it here.
  if (PFDrAllow(PFDR_OP_GPU_COMMIT))
  {
    if (XeGuCLoadFw(0) == 0)
    {
      PFDrReport(PFDR_OP_GPU_COMMIT, TRUE);
      xe_guc_ready = TRUE;
      xe_guc_submit_fn = &XeGuCSubmitContext;
      xe_render_ring.ready = TRUE;
      xe_bcs_ring.ready = TRUE;
    }
    else
      PFDrReport(PFDR_OP_GPU_COMMIT, FALSE);
  }
}
