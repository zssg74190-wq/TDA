// Pipeline.HC - Layer A orchestration: raster -> neural materials -> temporal -> present.
// Every risky stage is PFDR-guarded; GPU path plugs in via hooks, CPU path is the fallback.
// Load after Compat.HH, PFDR.HC, Raster.HC, NeuralMat.HC, Temporal.HC.

#include "RenderBus.HH"
#include "../Kernel/PFDR.HH"

public U32 nz_out[NZ_OUT_W * NZ_OUT_H];
public RenderImpulse *nz_cur_imp = NULL;

// Integrator hooks (wire to ZealOS VBE framebuffer / Xe driver):
public U0 (*nz_present_fn)(U32 *fb, I64 w, I64 h) = NULL;  // software present (VBE blit)
public I64 (*nz_gpu_present_fn)(I64 arg) = NULL;           // Xe display flip, -1 on fail

U64 nz_pipe_frames = 0;
U64 nz_pipe_tsc_acc = 0;

I64 NZPresentPrimary(I64 arg)
{
  if (nz_gpu_present_fn) return nz_gpu_present_fn(arg);
  return -1; // no GPU path yet -> PFDR routes to fallback
}

I64 NZPresentFallback(I64 arg)
{
  if (nz_present_fn) nz_present_fn(nz_out, NZ_OUT_W, NZ_OUT_H);
  return 0;
}

// Shade low-res G-buffer with neural materials (or flat fallback if neural blocked).
U0 NZShadeLowRes(NZFrameDesc *fd, NZGBuffer *gb, Bool neural_ok)
{
  I64 i, x, y;
  F64 m[NM_OUT];
  F64 u, v, nx, ny, nz, vx, vy, vz, vl;
  F64 *ld;
  U32 g;
  ld = nz_cur_imp ? nz_cur_imp->latent_delta : NULL;
  for (y = 0; y < NZ_LOW_H; y++)
    for (x = 0; x < NZ_LOW_W; x++)
    {
      i = y * NZ_LOW_W + x;
      if (gb->depth[i] == 0xFFFFFF)
      {
        // sky gradient
        g = (U32)(40 + y * 60 / NZ_LOW_H);
        nz_low_color[i] = (g << 16) | (g << 8) | (g + 30);
        continue;
      }
      if (!neural_ok)
      {
        nz_low_color[i] = gb->base[i];
        continue;
      }
      u = (x % 64) / 64.0; v = (y % 64) / 64.0;
      nx = 0; ny = 1; nz = 0;
      vx = fd->eye[0]; vy = fd->eye[1]; vz = fd->eye[2];
      vl = Sqrt(vx*vx + vy*vy + vz*vz);
      if (vl > 1e-9) { vx /= vl; vy /= vl; vz /= vl; }
      NMEval(gb->matid[i], u, v, nx, ny, nz, vx, vy, vz, ld, m);
      nz_low_color[i] = NZShade(m, fd->light_dir, nx, ny, nz, vx, vy, vz);
    }
}

I64 NZNeuralPrimary(I64 arg)
{
  NZShadeLowRes((NZFrameDesc *)arg, &nz_gbuf, TRUE);
  return 0;
}
public I64 NZNeuralFallback(I64 arg)
{
  NZShadeLowRes((NZFrameDesc *)arg, &nz_gbuf, FALSE);
  return 0;
}

public U0 NZPipelineFrame(NZFrameDesc *fd, NZVertex *verts, I64 nverts,
                          I64 *tris, I64 ntris, RenderImpulse *imp)
{
  U64 t0 = NTicks();
  nz_cur_imp = imp;

  if (imp) NZDeform(verts, nverts, imp, fd->seed);
  NZRasterFrame(fd, verts, nverts, tris, ntris, imp);

  // neural materials under PFDR (JIT_COMPILE stands in for shader/module health)
  PFDrGuard(PFDR_OP_JIT_COMPILE, &NZNeuralPrimary, (I64)fd);

  NZTemporalResolve(&nz_gbuf, imp, nz_out);

  // present: GPU flip under PFDR, fallback to software VBE blit
  PFDrGuard(PFDR_OP_GPU_COMMIT, &NZPresentPrimary, 0);

  nz_pipe_frames++;
  nz_pipe_tsc_acc += NTicks() - t0;
  if (nz_pipe_frames % 60 == 0)
  {
    Print("frame %d: avg %.2f ms/frame (TSC-based), PFDR P(gpu)=%.3f\n",
          nz_pipe_frames,
          nz_pipe_tsc_acc * 1000.0 / 60 / pfdr_tsc_hz,
          PFDrP(PFDR_OP_GPU_COMMIT));
    nz_pipe_tsc_acc = 0;
  }
}
