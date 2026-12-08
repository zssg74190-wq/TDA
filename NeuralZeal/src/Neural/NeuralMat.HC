// NeuralMat.HC - Layer A2: neural materials. Latent vectors + int8 MLP instead of textures.
// MLP 16 -> 64 -> 64 -> 8, int8 weights, int32 accumulators, ReLU, per-layer requant.
// Output: albedo.rgb, roughness, metal, normal.dx, normal.dy, emissive.

#include "RenderBus.HH"

#define NM_IN   16
#define NM_HID  64
#define NM_OUT  8
#define NM_MAT  16   // material slots

public I8  nm_w1[NM_HID * NM_IN];
public I32 nm_b1[NM_HID];
public I8  nm_w2[NM_HID * NM_HID];
public I32 nm_b2[NM_HID];
public I8  nm_w3[NM_OUT * NM_HID];
public I32 nm_b3[NM_OUT];
public F64 nm_s1 = 0.01, nm_s2 = 0.01, nm_s3 = 0.01; // dequant scales
public F64 nm_embed[NM_MAT][NZ_LATENT];               // latent embedding per material

// master float weights (used by NMTrain.HC; inference uses quantized copies)
public F64 nm_f1[NM_HID * NM_IN], nm_f2[NM_HID * NM_HID], nm_f3[NM_OUT * NM_HID];

U0 NMQuantize()
{
  I64 i;
  for (i = 0; i < NM_HID * NM_IN; i++)
    nm_w1[i] = (I8)NClampI((I64)(nm_f1[i] / nm_s1), -127, 127);
  for (i = 0; i < NM_HID * NM_HID; i++)
    nm_w2[i] = (I8)NClampI((I64)(nm_f2[i] / nm_s2), -127, 127);
  for (i = 0; i < NM_OUT * NM_HID; i++)
    nm_w3[i] = (I8)NClampI((I64)(nm_f3[i] / nm_s3), -127, 127);
}

public U0 NMInit(U64 seed)
{
  I64 i, m, k;
  U64 rng = seed;
  for (i = 0; i < NM_HID * NM_IN; i++)   nm_f1[i] = (NRandF(&rng) - 0.5) * 0.4;
  for (i = 0; i < NM_HID * NM_HID; i++)  nm_f2[i] = (NRandF(&rng) - 0.5) * 0.3;
  for (i = 0; i < NM_OUT * NM_HID; i++)  nm_f3[i] = (NRandF(&rng) - 0.5) * 0.4;
  for (i = 0; i < NM_HID; i++) nm_b1[i] = 0;
  for (i = 0; i < NM_HID; i++) nm_b2[i] = 0;
  for (i = 0; i < NM_OUT; i++) nm_b3[i] = 0;
  for (m = 0; m < NM_MAT; m++)
    for (k = 0; k < NZ_LATENT; k++)
      nm_embed[m][k] = (NRandF(&rng) - 0.5) * 2.0;
  NMQuantize();
}

// Build 16-dim int8 input: uv(2) + normal(3) + viewdir(3) + latent(8)
U0 NMInput(I64 matid, F64 u, F64 v, F64 nx, F64 ny, F64 nz,
           F64 vx, F64 vy, F64 vz, F64 *latent_delta, I8 *in)
{
  F64 tmp[NM_IN];
  I64 i;
  tmp[0] = u * 2 - 1; tmp[1] = v * 2 - 1;
  tmp[2] = nx; tmp[3] = ny; tmp[4] = nz;
  tmp[5] = vx; tmp[6] = vy; tmp[7] = vz;
  for (i = 0; i < NZ_LATENT; i++)
  {
    tmp[8 + i] = nm_embed[matid & (NM_MAT - 1)][i];
    if (latent_delta) tmp[8 + i] += latent_delta[i];
  }
  for (i = 0; i < NM_IN; i++)
    in[i] = (I8)NClampI((I64)(tmp[i] * 127.0), -127, 127);
}

I32 NMRelu(I32 x) { if (x > 0) return x; else return 0; }

// int8 forward. out: 8 dequantized F64 values.
public U0 NMEval(I64 matid, F64 u, F64 v, F64 nx, F64 ny, F64 nz,
                 F64 vx, F64 vy, F64 vz, F64 *latent_delta, F64 *out)
{
  I8 in[NM_IN];
  I32 h1[NM_HID], h2[NM_HID];
  I64 i, j;
  I32 acc;
  NMInput(matid, u, v, nx, ny, nz, vx, vy, vz, latent_delta, in);

  for (i = 0; i < NM_HID; i++)
  {
    acc = nm_b1[i];
    for (j = 0; j < NM_IN; j++) acc += nm_w1[i * NM_IN + j] * in[j];
    h1[i] = NMRelu(acc >> 7);
  }
  for (i = 0; i < NM_HID; i++)
  {
    acc = nm_b2[i];
    for (j = 0; j < NM_HID; j++) acc += nm_w2[i * NM_HID + j] * h1[j];
    h2[i] = NMRelu(acc >> 7);
  }
  for (i = 0; i < NM_OUT; i++)
  {
    acc = nm_b3[i];
    for (j = 0; j < NM_HID; j++) acc += nm_w3[i * NM_HID + j] * h2[j];
    out[i] = acc * nm_s3;
  }
  // albedo to [0,1], roughness/metal to [0,1]
  for (i = 0; i < 5; i++) out[i] = NClampF(out[i] * 0.5 + 0.5, 0.0, 1.0);
}

// Simple lighting: Lambert + Blinn-Phong spec from MLP outputs -> 0xRRGGBB.
public U32 NZShade(F64 *m, F64 *light_dir, F64 nx, F64 ny, F64 nz,
                   F64 vx, F64 vy, F64 vz)
{
  F64 ndl, hx, hy, hz, ndh, spec, diff, r, g, b, rough, hl;
  // perturb normal with MLP detail
  nx = NClampF(nx + m[5] * 0.3, -1.0, 1.0);
  ny = NClampF(ny + m[6] * 0.3, -1.0, 1.0);
  ndl = NMaxF(0.0, nx*light_dir[0] + ny*light_dir[1] + nz*light_dir[2]);
  hx = light_dir[0] + vx; hy = light_dir[1] + vy; hz = light_dir[2] + vz;
  hl = Sqrt(hx*hx + hy*hy + hz*hz);
  if (hl > 1e-9) { hx /= hl; hy /= hl; hz /= hl; }
  ndh = NMaxF(0.0, nx*hx + ny*hy + nz*hz);
  rough = NClampF(m[3], 0.05, 1.0);
  spec = Pow(ndh, 2.0 / (rough * rough)) * (1.0 - rough) * 0.6;
  diff = 0.15 + 0.85 * ndl;
  r = NClampF(m[0] * diff + spec + m[7], 0.0, 1.0);
  g = NClampF(m[1] * diff + spec + m[7], 0.0, 1.0);
  b = NClampF(m[2] * diff + spec + m[7], 0.0, 1.0);
  return ((U32)(r * 255) << 16) | ((U32)(g * 255) << 8) | (U32)(b * 255);
}
