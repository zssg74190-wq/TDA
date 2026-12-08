// NMTrain.HC - in-OS SGD trainer for the material MLP. No Python, no C++: HolyC only.
// Trains float master weights against a procedural ground-truth material function,
// then requantizes to int8 for inference. Demonstrates the full self-contained loop.

#include "RenderBus.HH"

#define NMT_LR    0.005
#define NMT_STEPS 2000

// ground truth: procedural material (checker albedo + roughness waves)
U0 NMTTarget(F64 u, F64 v, I64 matid, F64 *t)
{
  F64 chk = 0.0;
  if (((I64)(u * 8) + (I64)(v * 8)) & 1) chk = 1.0;
  t[0] = 0.25 + 0.5 * chk + 0.1 * matid / NM_MAT;
  t[1] = 0.30 + 0.3 * v;
  t[2] = 0.35 + 0.3 * u;
  t[3] = 0.3 + 0.4 * NAbsF(Sin(u * 12.0 + matid));
  t[4] = 0.1 * chk;
  t[5] = 0.2 * Sin(u * 20.0);
  t[6] = 0.2 * Cos(v * 20.0);
  t[7] = 0.0;
}

// float forward (training only)
U0 NMTForward(F64 *in, F64 *h1, F64 *h2, F64 *out)
{
  I64 i, j;
  F64 a;
  for (i = 0; i < NM_HID; i++)
  {
    a = 0;
    for (j = 0; j < NM_IN; j++) a += nm_f1[i * NM_IN + j] * in[j];
    h1[i] = NMaxF(0.0, a);
  }
  for (i = 0; i < NM_HID; i++)
  {
    a = 0;
    for (j = 0; j < NM_HID; j++) a += nm_f2[i * NM_HID + j] * h1[j];
    h2[i] = NMaxF(0.0, a);
  }
  for (i = 0; i < NM_OUT; i++)
  {
    a = 0;
    for (j = 0; j < NM_HID; j++) a += nm_f3[i * NM_HID + j] * h2[j];
    out[i] = a * 0.5 + 0.5;
  }
}

public F64 NMTrain(I64 steps)
{
  I64 s, i, j, matid;
  F64 u, v, in[NM_IN], h1[NM_HID], h2[NM_HID], out[NM_OUT], t[NM_OUT];
  F64 d3[NM_OUT], d2[NM_HID], d1[NM_HID], loss, err;
  U64 rng = 0xC0FFEE;
  if (steps <= 0) steps = NMT_STEPS;
  loss = 0;
  for (s = 0; s < steps; s++)
  {
    u = NRandF(&rng); v = NRandF(&rng); matid = (I64)(NRandF(&rng) * NM_MAT);
    in[0] = u * 2 - 1; in[1] = v * 2 - 1;
    in[2] = 0; in[3] = 0; in[4] = 1;
    in[5] = 0; in[6] = 0; in[7] = 1;
    for (i = 0; i < NZ_LATENT; i++) in[8 + i] = nm_embed[matid][i];
    NMTTarget(u, v, matid, t);
    NMTForward(in, h1, h2, out);

    for (i = 0; i < NM_OUT; i++)
    {
      err = out[i] - t[i];
      loss += err * err;
      d3[i] = err * 0.5;
    }
    for (j = 0; j < NM_HID; j++)
    {
      F64 a = 0;
      for (i = 0; i < NM_OUT; i++) a += d3[i] * nm_f3[i * NM_HID + j];
      d2[j] = (h2[j] > 0) ? a : 0.0;
    }
    for (j = 0; j < NM_HID; j++)
    {
      F64 a = 0;
      for (i = 0; i < NM_HID; i++) a += d2[i] * nm_f2[i * NM_HID + j];
      d1[j] = (h1[j] > 0) ? a : 0.0;
    }
    for (i = 0; i < NM_OUT; i++)
      for (j = 0; j < NM_HID; j++)
        nm_f3[i * NM_HID + j] -= NMT_LR * d3[i] * h2[j];
    for (i = 0; i < NM_HID; i++)
      for (j = 0; j < NM_HID; j++)
        nm_f2[i * NM_HID + j] -= NMT_LR * d2[i] * h1[j];
    for (i = 0; i < NM_HID; i++)
      for (j = 0; j < NM_IN; j++)
        nm_f1[i * NM_IN + j] -= NMT_LR * d1[i] * in[j];
  }
  NMQuantize();
  return loss / steps;
}
