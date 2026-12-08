// Persona.HC - appraisal -> drives/mood -> utility action selection -> RenderImpulse.
// Deterministic: same seed + same events => identical behavior (replay tests).

#include "../Neural/RenderBus.HH"
#include "Persona.HH"

public U0 NZPersonaInit(NZPersona *p, U8 *name, U64 seed,
                        F64 impulsivity, F64 aggression, F64 empathy, F64 stability)
{
  I64 i;
  NMemSet(p, 0, sizeof(NZPersona));
  for (i = 0; i < 23 && name[i]; i++) p->name[i] = name[i];
  p->rng = seed;
  p->impulsivity = impulsivity; p->aggression = aggression;
  p->empathy = empathy; p->stability = stability;
  p->control_t = 0.6; p->safety_t = 0.7; p->affiliation_t = 0.5;
  p->control = 0.6; p->safety = 0.7; p->affiliation = 0.5;
  p->valence = 0.2; p->arousal = 0.2; p->stress = 0.1;
  p->last_action = NZ_ACT_IDLE;
}

// Appraisal of an external event (fictional narrative events).
public U0 NZPersonaEvent(NZPersona *p, I64 type, F64 intensity)
{
  F64 k = NClampF(intensity, 0.0, 1.0);
  switch (type)
  {
    case NZ_EV_CALM:
      p->stress = NMaxF(0.0, p->stress - 0.15 * k);
      p->arousal = NMaxF(0.0, p->arousal - 0.1 * k);
      p->valence = NClampF(p->valence + 0.1 * k, -1.0, 1.0);
      break;
    case NZ_EV_THREAT:
      p->safety = NMaxF(0.0, p->safety - 0.4 * k);
      p->stress = NClampF(p->stress + 0.35 * k * (1.2 - p->stability), 0.0, 1.0);
      p->arousal = NClampF(p->arousal + 0.4 * k, 0.0, 1.0);
      p->valence = NClampF(p->valence - 0.3 * k, -1.0, 1.0);
      break;
    case NZ_EV_LOSS:
      p->control = NMaxF(0.0, p->control - 0.35 * k);
      p->valence = NClampF(p->valence - 0.4 * k, -1.0, 1.0);
      p->stress = NClampF(p->stress + 0.25 * k, 0.0, 1.0);
      break;
    case NZ_EV_SUPPORT:
      p->affiliation = NClampF(p->affiliation + 0.3 * k, 0.0, 1.0);
      p->stress = NMaxF(0.0, p->stress - 0.3 * k * (0.5 + p->empathy));
      p->valence = NClampF(p->valence + 0.25 * k, -1.0, 1.0);
      break;
    case NZ_EV_PROVOCATION:
      p->control = NMaxF(0.0, p->control - 0.25 * k);
      p->arousal = NClampF(p->arousal + 0.45 * k * (0.5 + p->impulsivity), 0.0, 1.0);
      p->stress = NClampF(p->stress + 0.3 * k * (1.0 - p->empathy), 0.0, 1.0);
      p->valence = NClampF(p->valence - 0.2 * k, -1.0, 1.0);
      break;
  }
}

// Utility scores over the action set; argmax with seeded noise.
I64 NZPersonaChoose(NZPersona *p)
{
  F64 u[NZ_ACT_COUNT];
  F64 best;
  I64 i, bi;
  u[NZ_ACT_IDLE] = 0.3 + (1.0 - p->arousal) * 0.3;
  u[NZ_ACT_TALK] = 0.2 + p->affiliation * 0.4 + NMaxF(0.0, p->valence) * 0.2;
  u[NZ_ACT_WORK] = 0.2 + p->control * 0.4 + (1.0 - p->stress) * 0.2;
  u[NZ_ACT_FLEE] = p->stress * 0.6 + (1.0 - p->safety) * 0.5 * (1.0 - p->aggression);
  u[NZ_ACT_OUTBURST] = p->stress * p->impulsivity * 1.2
                     + p->arousal * p->aggression * 0.8
                     - p->empathy * 0.5 - p->stability * 0.3;
  best = -1e9; bi = NZ_ACT_IDLE;
  for (i = 0; i < NZ_ACT_COUNT; i++)
  {
    u[i] += (NRandF(&p->rng) - 0.5) * 0.1;
    if (u[i] > best) { best = u[i]; bi = i; }
  }
  return bi;
}

// Emit the destructive RenderImpulse (Layer C -> Layer A contract).
U0 NZPersonaEmitImpulse(NZPersona *p)
{
  I64 i;
  F64 amp = NClampF(p->arousal * (0.4 + p->impulsivity), 0.0, 1.0);
  p->impulse.mv_impulse = amp;
  p->impulse.deform_amp = amp * 0.8;
  p->impulse.disocclusion_hint = NClampF(amp + 0.2, 0.0, 1.0);
  p->impulse.seed = NRand(&p->rng);
  for (i = 0; i < NZ_LATENT; i++)
    p->impulse.latent_delta[i] = (NRandF(&p->rng) - 0.3) * amp; // dirt/tears/cracks bias
  p->impulse_valid = TRUE;
  // catharsis: stress/arousal discharge, remorse dip
  p->stress = NMaxF(0.0, p->stress - 0.4);
  p->arousal = NMaxF(0.0, p->arousal - 0.3);
  p->valence = NClampF(p->valence - 0.15 * p->empathy, -1.0, 1.0);
}

public U0 NZPersonaTick(NZPersona *p)
{
  // homeostasis + decay
  p->control += (p->control_t - p->control) * 0.02;
  p->safety += (p->safety_t - p->safety) * 0.02;
  p->affiliation += (p->affiliation_t - p->affiliation) * 0.02;
  p->stress = NMaxF(0.0, p->stress - 0.005 * p->stability);
  p->arousal = NMaxF(0.0, p->arousal - 0.01);
  p->valence *= 0.995;

  p->impulse_valid = FALSE;
  p->last_action = NZPersonaChoose(p);
  if (p->action_hist_n < 64) p->action_hist[p->action_hist_n++] = p->last_action;

  if (p->last_action == NZ_ACT_OUTBURST)
    NZPersonaEmitImpulse(p);

  // introspection log (narrative-facing psychological report)
  if (p->last_action == NZ_ACT_OUTBURST)
    StrCpy(p->introspect, "OUTBURST: control threatened, arousal peaked, empathy overridden");
  else if (p->last_action == NZ_ACT_FLEE)
    StrCpy(p->introspect, "FLEE: safety drive collapsed, avoidance dominates");
  else if (p->last_action == NZ_ACT_TALK)
    StrCpy(p->introspect, "TALK: affiliation seeking, regulation via contact");
  else if (p->last_action == NZ_ACT_WORK)
    StrCpy(p->introspect, "WORK: control restoration through agency");
  else
    StrCpy(p->introspect, "IDLE: baseline regulation");
}

public U0 NZPersonaPrint(NZPersona *p)
{
  Print("[%s] act=%d stress=%.2f arousal=%.2f valence=%.2f | %s\n",
        p->name, p->last_action, p->stress, p->arousal, p->valence, p->introspect);
}
