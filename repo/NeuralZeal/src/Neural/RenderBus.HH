// RenderBus.HH - the ONLY contract between Layer C (personas) and Layer A (render).
// Destructive behavior arrives as an impulse, never as direct buffer access.

#ifndef NZ_RENDERBUS_HH
#define NZ_RENDERBUS_HH

#define NZ_LOW_W   960
#define NZ_LOW_H   540
#define NZ_OUT_W   1920
#define NZ_OUT_H   1080
#define NZ_LATENT  8

// Layer C -> Layer A impulse. One per persona event per frame.
public class RenderImpulse
{
  F64 mv_impulse;        // 0..1 chaotic motion-vector amplitude (clamped downstream)
  F64 deform_amp;        // 0..1 vertex displacement amplitude
  F64 latent_delta[NZ_LATENT]; // material shift: tears, dirt, cracks, expression
  F64 disocclusion_hint; // 0..1 how much background reveal to expect
  U64 seed;              // determinism: same seed -> same frame
};

// G-buffer at 540p (Layer A1 output)
public class NZGBuffer
{
  U32 depth[NZ_LOW_W * NZ_LOW_H];   // 24-bit fixed depth, 0xFFFFFF = far
  I16 mvx[NZ_LOW_W * NZ_LOW_H];     // motion vectors, 1/16 px units at low res
  I16 mvy[NZ_LOW_W * NZ_LOW_H];
  U8  matid[NZ_LOW_W * NZ_LOW_H];   // material / latent slot id
  U32 base[NZ_LOW_W * NZ_LOW_H];    // fallback flat color (PFDR CPU path)
};

// Per-vertex data for the sparse geometry pass
public class NZVertex
{
  F64 x, y, z;           // world position (current frame)
  F64 px, py, pz;        // world position (previous frame, for MV)
  F64 u, v;              // latent UV
  F64 nx, ny, nz;        // normal
  U8  matid;
};

// Camera / frame description
public class NZFrameDesc
{
  F64 mvp[16];           // current model-view-projection (row-major)
  F64 prev_mvp[16];      // previous frame MVP
  F64 eye[3];
  F64 light_dir[3];
  U64 frame_no;
  U64 seed;
};

#endif
