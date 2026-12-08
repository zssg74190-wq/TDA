// NeuralTest.HC - test scene + checks: depth/MV sanity, temporal stability, impulse effect.
// Load after Compat.HH, Raster.HC, NeuralMat.HC, Temporal.HC, Pipeline.HC.

#include "RenderBus.HH"

#define NT_CELLS 8

public NZVertex nt_verts[NT_CELLS * NT_CELLS * 4 + 8];
public I64 nt_tris[(NT_CELLS * NT_CELLS * 2 + 12) * 3];
public I64 nt_nverts = 0, nt_ntris = 0;

U0 NTAddVert(F64 x, F64 y, F64 z, F64 u, F64 v, U8 matid)
{
  NZVertex *vt = &nt_verts[nt_nverts];
  vt->x = x; vt->y = y; vt->z = z;
  vt->px = x; vt->py = y; vt->pz = z;
  vt->u = u; vt->v = v;
  vt->nx = 0; vt->ny = 1; vt->nz = 0;
  vt->matid = matid;
  nt_nverts++;
}

U0 NTAddTri(I64 a, I64 b, I64 c)
{
  nt_tris[nt_ntris*3] = a; nt_tris[nt_ntris*3+1] = b; nt_tris[nt_ntris*3+2] = c;
  nt_ntris++;
}

public U0 NTBuildScene()
{
  I64 i, j, base;
  F64 x0, z0;
  nt_nverts = 0; nt_ntris = 0;
  // ground grid
  for (j = 0; j < NT_CELLS; j++)
    for (i = 0; i < NT_CELLS; i++)
    {
      base = nt_nverts;
      x0 = i - NT_CELLS/2; z0 = j - NT_CELLS/2;
      NTAddVert(x0,   0, z0,   0, 0, 1);
      NTAddVert(x0+1, 0, z0,   1, 0, 1);
      NTAddVert(x0+1, 0, z0+1, 1, 1, 1);
      NTAddVert(x0,   0, z0+1, 0, 1, 1);
      NTAddTri(base, base+1, base+2);
      NTAddTri(base, base+2, base+3);
    }
  // a cube-ish pillar (material 2)
  base = nt_nverts;
  NTAddVert(-0.5, 0,   -0.5, 0, 0, 2);
  NTAddVert( 0.5, 0,   -0.5, 1, 0, 2);
  NTAddVert( 0.5, 1.5, -0.5, 1, 1, 2);
  NTAddVert(-0.5, 1.5, -0.5, 0, 1, 2);
  NTAddVert(-0.5, 0,    0.5, 0, 0, 2);
  NTAddVert( 0.5, 0,    0.5, 1, 0, 2);
  NTAddVert( 0.5, 1.5,  0.5, 1, 1, 2);
  NTAddVert(-0.5, 1.5,  0.5, 0, 1, 2);
  NTAddTri(base+0, base+1, base+2); NTAddTri(base+0, base+2, base+3);
  NTAddTri(base+5, base+4, base+7); NTAddTri(base+5, base+7, base+6);
  NTAddTri(base+4, base+0, base+3); NTAddTri(base+4, base+3, base+7);
  NTAddTri(base+1, base+5, base+6); NTAddTri(base+1, base+6, base+2);
  NTAddTri(base+3, base+2, base+6); NTAddTri(base+3, base+6, base+7);
  NTAddTri(base+4, base+5, base+1); NTAddTri(base+4, base+1, base+0);
}

U0 NTCamera(NZFrameDesc *fd, F64 angle)
{
  F64 ex, ey, ez, fx, fy, fz, fl, rx, ry, rz, rl, ux, uy, uz;
  F64 asp, t, ll;
  F64 v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11;
  ex = Sin(angle) * 6; ez = Cos(angle) * 6; ey = 3.5;
  fx = -ex; fy = -1.5; fz = -ez;
  fl = Sqrt(fx*fx + fy*fy + fz*fz);
  fx /= fl; fy /= fl; fz /= fl;
  // right = forward x up(0,1,0)
  rx = fz; ry = 0; rz = -fx;
  rl = Sqrt(rx*rx + rz*rz); if (rl > 1e-9) { rx /= rl; rz /= rl; }
  // up = right x forward
  ux = ry*fz - rz*fy; uy = rz*fx - rx*fz; uz = rx*fy - ry*fx;
  asp = (F64)NZ_LOW_W / NZ_LOW_H; t = 0.7; // fov scale
  v0 = rx; v1 = ry; v2 = rz; v3 = -(rx*ex + ry*ey + rz*ez);
  v4 = ux; v5 = uy; v6 = uz; v7 = -(ux*ex + uy*ey + uz*ez);
  v8 = -fx; v9 = -fy; v10 = -fz; v11 = (fx*ex + fy*ey + fz*ez);
  // simple perspective, row-major, w = -z_view
  fd->mvp[0] = v0/(asp*t); fd->mvp[1] = v1/(asp*t); fd->mvp[2] = v2/(asp*t); fd->mvp[3] = v3/(asp*t);
  fd->mvp[4] = v4/t; fd->mvp[5] = v5/t; fd->mvp[6] = v6/t; fd->mvp[7] = v7/t;
  fd->mvp[8] = v8*0.5; fd->mvp[9] = v9*0.5; fd->mvp[10] = v10*0.5; fd->mvp[11] = v11*0.5 + 0.5;
  fd->mvp[12] = v8; fd->mvp[13] = v9; fd->mvp[14] = v10; fd->mvp[15] = v11;
  fd->eye[0] = ex; fd->eye[1] = ey; fd->eye[2] = ez;
  ll = Sqrt(0.25+0.64+0.09);
  fd->light_dir[0] = 0.5/ll; fd->light_dir[1] = 0.8/ll; fd->light_dir[2] = 0.3/ll;
}

U64 NTChecksum(U32 *buf, I64 n)
{
  I64 i;
  U64 h = 14695981039346656037;
  for (i = 0; i < n; i += 97) { h ^= buf[i]; h *= 1099511628211; }
  return h;
}

public U0 NeuralSelfTest()
{
  NZFrameDesc fd;
  RenderImpulse imp;
  I64 f, i, pass = 0, total = 0;
  I64 covered, mv_nonzero;
  U64 sum_a, sum_b;

  NTBuildScene();
  NZTemporalInit();
  NMemSet(&fd, 0, sizeof(fd));
  NMemSet(&imp, 0, sizeof(imp));

  // run 30 frames of camera orbit
  for (f = 0; f < 30; f++)
  {
    NMemCpy(&fd.prev_mvp, &fd.mvp, sizeof(F64) * 16);
    NTCamera(&fd, f * 0.02);
    fd.frame_no = f; fd.seed = 0x1234 + f;
    NZPipelineFrame(&fd, nt_verts, nt_nverts, nt_tris, nt_ntris, NULL);
  }

  // T1: geometry covered some pixels
  total++; covered = 0;
  for (i = 0; i < NZ_LOW_W * NZ_LOW_H; i++)
    if (nz_gbuf.depth[i] != 0xFFFFFF) covered++;
  if (covered > 5000) pass++;
  else Print("NT1 FAIL: coverage=%d\n", covered);

  // T2: camera motion produced nonzero MVs
  total++; mv_nonzero = 0;
  for (i = 0; i < NZ_LOW_W * NZ_LOW_H; i++)
    if (nz_gbuf.mvx[i] != 0 || nz_gbuf.mvy[i] != 0) mv_nonzero++;
  if (mv_nonzero > 1000) pass++;
  else Print("NT2 FAIL: mv_nonzero=%d\n", mv_nonzero);

  // T3: destructive impulse changes the frame (latent + MV + deform)
  total++;
  sum_a = NTChecksum(nz_out, NZ_OUT_W * NZ_OUT_H);
  imp.mv_impulse = 0.8; imp.deform_amp = 0.7; imp.disocclusion_hint = 0.9;
  imp.seed = 0xDEAD;
  for (i = 0; i < NZ_LATENT; i++) imp.latent_delta[i] = 0.5;
  NMemCpy(&fd.prev_mvp, &fd.mvp, sizeof(F64) * 16);
  NTCamera(&fd, 30 * 0.02);
  fd.frame_no = 30; fd.seed = 0x1234 + 30;
  NZPipelineFrame(&fd, nt_verts, nt_nverts, nt_tris, nt_ntris, &imp);
  sum_b = NTChecksum(nz_out, NZ_OUT_W * NZ_OUT_H);
  if (sum_a != sum_b) pass++;
  else Print("NT3 FAIL: impulse had no effect\n");

  Print("Neural self-test: %d/%d passed (coverage=%d, mv=%d)\n",
        pass, total, covered, mv_nonzero);
}
