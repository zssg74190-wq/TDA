// PersonaTest.HC - determinism replay + behavior sanity checks.

#include "../Neural/RenderBus.HH"
#include "Persona.HH"

public U0 PersonaSelfTest()
{
  NZPersona a, b, calm;
  I64 t, i, pass = 0, total = 0;
  U64 ha = 0, hb = 0;
  I64 outbursts_a = 0, outbursts_calm = 0;

  NZPersonaInit(&a, "Vera", 0xABCD, 0.8, 0.7, 0.3, 0.3);
  NZPersonaInit(&b, "Vera", 0xABCD, 0.8, 0.7, 0.3, 0.3);
  NZPersonaInit(&calm, "Mira", 0xABCD, 0.2, 0.1, 0.9, 0.9);

  for (t = 0; t < 240; t++)
  {
    NZNarrativeTick(&a, t); NZPersonaTick(&a);
    NZNarrativeTick(&b, t); NZPersonaTick(&b);
    NZNarrativeTick(&calm, t); NZPersonaTick(&calm);
    ha = ha * 31 + a.last_action;
    hb = hb * 31 + b.last_action;
    if (a.impulse_valid) { ha ^= a.impulse.seed; outbursts_a++; }
    if (b.impulse_valid) hb ^= b.impulse.seed;
    if (calm.impulse_valid) outbursts_calm++;
    if (t % 60 == 0) NZPersonaPrint(&a);
  }

  // T1: same seed + same events => identical behavior stream
  total++;
  if (ha == hb) pass++;
  else Print("PT1 FAIL: replay diverged\n");

  // T2: impulsive persona produces destructive impulses under the arc
  total++;
  if (outbursts_a > 0) pass++;
  else Print("PT2 FAIL: no outburst under provocation arc\n");

  // T3: empathic/stable persona does not erupt under the same arc
  total++;
  if (outbursts_calm == 0) pass++;
  else Print("PT3 FAIL: calm persona erupted (%d)\n", outbursts_calm);

  // T4: impulses respect the contract bounds
  total++;
  NZPersonaInit(&a, "Vera", 0xABCD, 1.0, 1.0, 0.0, 0.0);
  NZPersonaEvent(&a, NZ_EV_PROVOCATION, 1.0);
  NZPersonaEvent(&a, NZ_EV_THREAT, 1.0);
  for (t = 0; t < 50; t++) NZPersonaTick(&a);
  ok = TRUE;
  if (a.impulse_valid)
  {
    if (a.impulse.mv_impulse < 0 || a.impulse.mv_impulse > 1) ok = FALSE;
    if (a.impulse.deform_amp < 0 || a.impulse.deform_amp > 1) ok = FALSE;
    for (i = 0; i < NZ_LATENT; i++)
      if (NAbsF(a.impulse.latent_delta[i]) > 2.0) ok = FALSE;
  }
  if (ok) pass++;
  else Print("PT4 FAIL: impulse out of contract bounds\n");

  Print("Persona self-test: %d/%d passed (outbursts: impulsive=%d calm=%d)\n",
        pass, total, outbursts_a, outbursts_calm);
}
bursts_calm);
}
