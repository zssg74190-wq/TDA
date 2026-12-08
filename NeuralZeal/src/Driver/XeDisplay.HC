// XeDisplay.HC - display engine bring-up (staged).
// Until DE modeset is verified on the live card, presentation stays on the VBE
// framebuffer (nz_present_fn hook), so the screen never goes dark during driver init.
// Load after Compat.HH, XePCI.HC, XeMMIO.HC, PFDR.HC.

#include "XeRegs.HH"
#include "../Kernel/PFDR.HH"

public Bool xe_display_ready = FALSE;

// PROVISIONAL DG2 display registers - verify against intel-gpu-tools before enabling.
#define XE_REG_PIPE_SRC        0x60000  // PROVISIONAL
#define XE_REG_PIPE_CONF       0x70008  // PROVISIONAL
#define XE_REG_PLANE_SURF      0x7019C  // PROVISIONAL
#define XE_REG_PLANE_CTL       0x70180  // PROVISIONAL
#define XE_REG_PLANE_STRIDE    0x70188  // PROVISIONAL

public class XeDisplayMode
{
  I64 w, h;
  U64 fb_phys;      // scanout surface (GTT or VRAM via BAR2 window)
  I64 stride_bytes;
};

public XeDisplayMode xe_mode;

I64 XeDisplayModesetPrimary(I64 arg)
{
  XeDisplayMode *m = (XeDisplayMode *)arg;
  if (!xe_mmio_base) return -1;
  // PROVISIONAL sequence (verify on live DG2):
  // 1. program pipe source size, enable pipe
  // 2. program plane stride/surface/ctrl (XR24, linear or CCS-modifier)
  // 3. wait for vblank, flip
  return -1; // staged: DE not yet enabled
}

I64 XeDisplayFallback(I64 arg)
{
  xe_display_ready = FALSE;
  return 0; // keep VBE path
}

public U0 XeDisplayInit(I64 w, I64 h, U64 fb_phys)
{
  xe_mode.w = w; xe_mode.h = h;
  xe_mode.fb_phys = fb_phys;
  xe_mode.stride_bytes = w * 4;
  // GPU_COMMIT fallback is owned by Pipeline; use allow/report, not Guard.
  if (PFDrAllow(PFDR_OP_GPU_COMMIT))
  {
    if (XeDisplayModesetPrimary((I64)&xe_mode) == 0)
    {
      PFDrReport(PFDR_OP_GPU_COMMIT, TRUE);
      xe_display_ready = TRUE;
    }
    else
      PFDrReport(PFDR_OP_GPU_COMMIT, FALSE);
  }
}

// Page flip: called by Pipeline's nz_gpu_present_fn once DE is live.
public I64 XeDisplayFlip(I64 arg)
{
  if (!xe_display_ready) return -1;
  if (!XeForcewakeGet()) return -1;
  XeWrite32(XE_REG_PLANE_SURF, (U32)xe_mode.fb_phys);
  XePost();
  XeForcewakePut();
  return 0;
}
