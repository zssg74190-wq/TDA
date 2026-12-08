// Raster.HC - Layer A1: sparse geometry -> 540p G-buffer (Depth + Motion Vectors + MatID).
// Software path (CPU). The GPU path (Xe driver) produces the same G-buffer layout.
// PFDR: GPU_COMMIT fallback lands here. Load after Compat.HH.

#include "RenderBus.HH"

public NZGBuffer nz_gbuf;

U0 NZRasterClear()
{
  I64 i;
  for (i = 0; i < NZ_LOW_W * NZ_LOW_H; i++)
  {
    nz_gbuf.depth[i] = 0xFFFFFF;
    nz_gbuf.mvx[i] = 0;
    nz_gbuf.mvy[i] = 0;
    nz_gbuf.matid[i] = 0;
    nz_gbuf.base[i] = 0x000000;
  }
}

// row-major 4x4 * vec4
U0 NZMul4(F64 *m, F64 x, F64 y, F64 z, F64 *ox, F64 *oy, F64 *oz, F64 *ow)
{
  *ox = m[0]*x + m[1]*y + m[2]*z  + m[3];
  *oy = m[4]*x + m[5]*y + m[6]*z  + m[7];
  *oz = m[8]*x + m[9]*y + m[10]*z + m[11];
  *ow = m[12]*x + m[13]*y + m[14]*z + m[15];
}

U0 NZProject(F64 *mvp, F64 x, F64 y, F64 z, F64 *sx, F64 *sy, F64 *d)
{
  F64 cx, cy, cz, cw;
  NZMul4(mvp, x, y, z, &cx, &cy, &cz, &cw);
  if (NAbsF(cw) < 1e-9) cw = 1e-9;
  *sx = (cx / cw * 0.5 + 0.5) * NZ_LOW_W;
  *sy = (1.0 - (cy / cw * 0.5 + 0.5)) * NZ_LOW_H;
  *d  = NClampF(cz / cw * 0.5 + 0.5, 0.0, 1.0);
}

F64 NZEdge(F64 ax, F64 ay, F64 bx, F64 by, F64 px, F64 py)
{
  return (px - ax) * (by - ay) - (py - ay) * (bx - ax);
}

U0 NZRasterTri(NZFrameDesc *fd, NZVertex *v0, NZVertex *v1, NZVertex *v2,
               RenderImpulse *imp, U64 *rng)
{
  F64 s0x, s0y, d0, s1x, s1y, d1, s2x, s2y, d2;
  F64 p0x, p0y, pd0, p1x, p1y, pd1, p2x, p2y, pd2;
  F64 area, w0, w1, w2, depth, px, py;
  I64 minx, maxx, miny, maxy, x, y, idx;
  I64 mvx, mvy, jx, jy;
  U32 dz;
  U8 cu, cv;

  NZProject(fd->mvp, v0->x, v0->y, v0->z, &s0x, &s0y, &d0);
  NZProject(fd->mvp, v1->x, v1->y, v1->z, &s1x, &s1y, &d1);
  NZProject(fd->mvp, v2->x, v2->y, v2->z, &s2x, &s2y, &d2);
  NZProject(fd->prev_mvp, v0->px, v0->py, v0->pz, &p0x, &p0y, &pd0);
  NZProject(fd->prev_mvp, v1->px, v1->py, v1->pz, &p1x, &p1y, &pd1);
  NZProject(fd->prev_mvp, v2->px, v2->py, v2->pz, &p2x, &p2y, &pd2);

  area = NZEdge(s0x, s0y, s1x, s1y, s2x, s2y);
  if (NAbsF(area) < 1e-9) return;

  minx = NMaxI(0, (I64)NMinF(s0x, NMinF(s1x, s2x)));
  maxx = NMinI(NZ_LOW_W - 1, (I64)NMaxF(s0x, NMaxF(s1x, s2x)) + 1);
  miny = NMaxI(0, (I64)NMinF(s0y, NMinF(s1y, s2y)));
  maxy = NMinI(NZ_LOW_H - 1, (I64)NMaxF(s0y, NMaxF(s1y, s2y)) + 1);

  for (y = miny; y <= maxy; y++)
    for (x = minx; x <= maxx; x++)
    {
      px = x + 0.5; py = y + 0.5;
      w0 = NZEdge(s1x, s1y, s2x, s2y, px, py) / area;
      w1 = NZEdge(s2x, s2y, s0x, s0y, px, py) / area;
      w2 = 1.0 - w0 - w1;
      if (w0 < 0 || w1 < 0 || w2 < 0) continue;

      depth = w0*d0 + w1*d1 + w2*d2;
      idx = y * NZ_LOW_W + x;
      dz = (U32)(depth * 0xFFFFFF);
      if (dz >= nz_gbuf.depth[idx]) continue;
      nz_gbuf.depth[idx] = dz;
      nz_gbuf.matid[idx] = v0->matid;

      // motion vector: current screen - previous screen, 1/16 px units
      mvx = (I64)(((w0*s0x + w1*s1x + w2*s2x) - (w0*p0x + w1*p1x + w2*p2x)) * 16.0);
      mvy = (I64)(((w0*s0y + w1*s1y + w2*s2y) - (w0*p0y + w1*p1y + w2*p2y)) * 16.0);

      // Layer C destructive impulse: chaotic MV jitter, clamped (temporal stability)
      if (imp && imp->mv_impulse > 0.001)
      {
        jx = (I64)((NRandF(rng) - 0.5) * imp->mv_impulse * 512.0);
        jy = (I64)((NRandF(rng) - 0.5) * imp->mv_impulse * 512.0);
        mvx = NClampI(mvx + jx, -1024, 1024);
        mvy = NClampI(mvy + jy, -1024, 1024);
      }
      nz_gbuf.mvx[idx] = (I16)mvx;
      nz_gbuf.mvy[idx] = (I16)mvy;

      // fallback flat color from barycentric UV (used if neural path is blocked)
      cu = (U8)(NClampF(w0*v0->u + w1*v1->u + w2*v2->u, 0.0, 1.0) * 255);
      cv = (U8)(NClampF(w0*v0->v + w1*v1->v + w2*v2->v, 0.0, 1.0) * 255);
      nz_gbuf.base[idx] = (cu << 16) | (cv << 8) | (v0->matid * 16);
    }
}

// Apply persona deformation to vertices (world space, seeded noise).
public U0 NZDeform(NZVertex *verts, I64 n, RenderImpulse *imp, U64 seed)
{
  I64 i;
  U64 rng = seed ^ 0x9E3779B97F4A7C15;
  if (!imp || imp->deform_amp < 0.001) return;
  for (i = 0; i < n; i++)
  {
    verts[i].x += (NRandF(&rng) - 0.5) * imp->deform_amp * 0.6;
    verts[i].y += (NRandF(&rng) - 0.5) * imp->deform_amp * 0.6;
    verts[i].z += (NRandF(&rng) - 0.5) * imp->deform_amp * 0.6;
  }
}

public U0 NZRasterFrame(NZFrameDesc *fd, NZVertex *verts, I64 nverts,
                        I64 *tris, I64 ntris, RenderImpulse *imp)
{
  I64 t;
  U64 rng = fd->seed;
  NZRasterClear();
  for (t = 0; t < ntris; t++)
    NZRasterTri(fd, &verts[tris[t*3]], &verts[tris[t*3+1]], &verts[tris[t*3+2]], imp, &rng);
}
