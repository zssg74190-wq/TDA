// Temporal.HC - Layer A3: temporal reconstruction (classical core, neural-ready).
// 540p -> 1080p: MV reprojection, neighborhood AABB clamp, depth disocclusion, history blend.
// The clamp/reprojection scaffold is exactly what a learned reconstruction net replaces later.
// Load after Compat.HH, RenderBus.HH users.

#include "RenderBus.HH"

public U32 nz_hist[NZ_OUT_W * NZ_OUT_H];       // reconstructed history (color)
public U32 nz_hist_depth[NZ_OUT_W * NZ_OUT_H]; // history depth (upscaled)
public U32 nz_low_color[NZ_LOW_W * NZ_LOW_H];  // shaded low-res input from Pipeline
public Bool nz_temporal_ready = FALSE;

public U0 NZTemporalInit()
{
  NMemSet(&nz_hist, 0, sizeof(nz_hist));
  NMemSet(&nz_hist_depth, 0xFF, sizeof(nz_hist_depth));
  nz_temporal_ready = FALSE;
}

U32 NZSampleBilinear(U32 *buf, I64 w, I64 h, F64 x, F64 y)
{
  I64 x0, y0, x1, y1;
  F64 fx, fy;
  U32 c00, c10, c01, c11;
  U32 r, g, b;
  x = NClampF(x, 0.0, w - 1.001);
  y = NClampF(y, 0.0, h - 1.001);
  x0 = (I64)x; y0 = (I64)y;
  x1 = NMinI(x0 + 1, w - 1); y1 = NMinI(y0 + 1, h - 1);
  fx = x - x0; fy = y - y0;
  c00 = buf[y0*w+x0]; c10 = buf[y0*w+x1];
  c01 = buf[y1*w+x0]; c11 = buf[y1*w+x1];
  r = (U32)(((c00>>16&255)*(1-fx)*(1-fy) + (c10>>16&255)*fx*(1-fy)
           + (c01>>16&255)*(1-fx)*fy + (c11>>16&255)*fx*fy));
  g = (U32)(((c00>>8&255)*(1-fx)*(1-fy) + (c10>>8&255)*fx*(1-fy)
           + (c01>>8&255)*(1-fx)*fy + (c11>>8&255)*fx*fy));
  b = (U32)(((c00&255)*(1-fx)*(1-fy) + (c10&255)*fx*(1-fy)
           + (c01&255)*(1-fx)*fy + (c11&255)*fx*fy));
  return (r << 16) | (g << 8) | b;
}

U0 NZClampAABB(U32 *c, U32 lo, U32 hi)
{
  I64 ch, shift;
  U32 cv = *c;
  U8 v, l, h;
  for (ch = 0; ch < 3; ch++)
  {
    shift = ch * 8;
    v = (cv >> shift) & 255;
    l = (lo >> shift) & 255;
    h = (hi >> shift) & 255;
    if (v < l) v = l;
    if (v > h) v = h;
    cv = (cv & ~(255 << shift)) | (v << shift);
  }
  *c = cv;
}

// Resolve one frame. nz_low_color must be filled by Pipeline (neural or fallback shading).
public U0 NZTemporalResolve(NZGBuffer *gb, RenderImpulse *imp, U32 *out)
{
  I64 x, y, lx, ly, pidx, hidx, ni, nj, sx, sy, ch, shift;
  F64 mvx, mvy, hx, hy, alpha, mv_mag, depth_diff;
  U32 cur, hist, lo, hi, c, cur_d, hist_d, r, g, b;
  U8 v;

  for (y = 0; y < NZ_OUT_H; y++)
    for (x = 0; x < NZ_OUT_W; x++)
    {
      pidx = y * NZ_OUT_W + x;
      lx = x >> 1; ly = y >> 1;
      cur = NZSampleBilinear(nz_low_color, NZ_LOW_W, NZ_LOW_H, x * 0.5, y * 0.5);
      cur_d = gb->depth[ly * NZ_LOW_W + lx];

      if (!nz_temporal_ready)
      {
        out[pidx] = cur;
        nz_hist[pidx] = cur;
        nz_hist_depth[pidx] = cur_d;
        continue;
      }

      // reproject history using low-res MV (scaled to output)
      mvx = gb->mvx[ly * NZ_LOW_W + lx] / 16.0 * 2.0;
      mvy = gb->mvy[ly * NZ_LOW_W + lx] / 16.0 * 2.0;
      hx = x - mvx; hy = y - mvy;
      hist = NZSampleBilinear(nz_hist, NZ_OUT_W, NZ_OUT_H, hx, hy);
      hidx = NClampI((I64)hy, 0, NZ_OUT_H-1) * NZ_OUT_W + NClampI((I64)hx, 0, NZ_OUT_W-1);
      hist_d = nz_hist_depth[hidx];

      // neighborhood AABB clamp in low-res (anti-ghosting)
      lo = 0xFFFFFF; hi = 0;
      for (nj = -1; nj <= 1; nj++)
        for (ni = -1; ni <= 1; ni++)
        {
          sx = NClampI(lx + ni, 0, NZ_LOW_W-1);
          sy = NClampI(ly + nj, 0, NZ_LOW_H-1);
          c = nz_low_color[sy * NZ_LOW_W + sx];
          for (ch = 0; ch < 3; ch++)
          {
            shift = ch * 8;
            v = (c >> shift) & 255;
            if (v < ((lo >> shift) & 255)) lo = (lo & ~(255 << shift)) | (v << shift);
            if (v > ((hi >> shift) & 255)) hi = (hi & ~(255 << shift)) | (v << shift);
          }
        }
      NZClampAABB(&hist, lo, hi);

      // disocclusion: depth mismatch -> trust current only
      depth_diff = NAbsF((F64)cur_d - (F64)hist_d) / 0xFFFFFF;
      mv_mag = Sqrt(mvx*mvx + mvy*mvy);
      alpha = 0.12 + NClampF(mv_mag / 64.0, 0.0, 0.5);
      if (depth_diff > 0.02) alpha = 1.0;
      if (imp && imp->disocclusion_hint > 0.5) alpha = NMaxF(alpha, 0.7);

      r = (U32)(((hist>>16&255)*(1-alpha) + (cur>>16&255)*alpha));
      g = (U32)(((hist>>8&255)*(1-alpha) + (cur>>8&255)*alpha));
      b = (U32)(((hist&255)*(1-alpha) + (cur&255)*alpha));
      out[pidx] = (r << 16) | (g << 8) | b;
      nz_hist[pidx] = out[pidx];
      nz_hist_depth[pidx] = cur_d;
    }
  nz_temporal_ready = TRUE;
}

// Draft frame generation: half-MV interpolation between previous and current output.
// Real FG (phase 4) replaces this with a learned net + shader optical flow (no OFA on Alchemist).
public U0 NZFrameGen(U32 *prev_out, U32 *cur_out, NZGBuffer *gb, U32 *mid_out)
{
  I64 x, y, lx, ly, i, idx;
  F64 hx, hy;
  U32 a, b, r, g, bl;
  for (y = 0; y < NZ_OUT_H; y++)
    for (x = 0; x < NZ_OUT_W; x++)
    {
      idx = y * NZ_OUT_W + x;
      lx = x >> 1; ly = y >> 1;
      i = ly * NZ_LOW_W + lx;
      hx = x - gb->mvx[i] / 16.0;
      hy = y - gb->mvy[i] / 16.0;
      a = NZSampleBilinear(prev_out, NZ_OUT_W, NZ_OUT_H, hx, hy);
      b = NZSampleBilinear(cur_out, NZ_OUT_W, NZ_OUT_H, x + gb->mvx[i] / 32.0,
                           y + gb->mvy[i] / 32.0);
      r = (((a>>16&255) + (b>>16&255)) >> 1);
      g = (((a>>8&255) + (b>>8&255)) >> 1);
      bl = (((a&255) + (b&255)) >> 1);
      mid_out[idx] = (r << 16) | (g << 8) | bl;
    }
}
