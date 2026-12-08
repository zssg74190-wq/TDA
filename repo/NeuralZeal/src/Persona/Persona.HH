// Persona.HH - Layer C: psychological state model for fictional characters.
// Output to the render stack is ONLY RenderImpulse (see RenderBus.HH).

#ifndef NZ_PERSONA_HH
#define NZ_PERSONA_HH

#define NZ_ACT_IDLE     0
#define NZ_ACT_TALK     1
#define NZ_ACT_WORK     2
#define NZ_ACT_FLEE     3
#define NZ_ACT_OUTBURST 4
#define NZ_ACT_COUNT    5

#define NZ_EV_CALM        0
#define NZ_EV_THREAT      1
#define NZ_EV_LOSS        2
#define NZ_EV_SUPPORT     3
#define NZ_EV_PROVOCATION 4

public class NZPersona
{
  U8  name[24];
  // traits 0..1
  F64 impulsivity, aggression, empathy, stability;
  // homeostatic drives 0..1 (current, target)
  F64 control, control_t;
  F64 safety, safety_t;
  F64 affiliation, affiliation_t;
  // mood / stress
  F64 valence;    // -1..1
  F64 arousal;    // 0..1
  F64 stress;     // 0..1
  U64 rng;
  I64 last_action;
  I64 action_hist[64];
  I64 action_hist_n;
  RenderImpulse impulse;   // emitted on destructive actions
  Bool impulse_valid;
  U8  introspect[160];     // psychological self-report (narrative log)
};

public class NZEvent
{
  I64 tick;
  I64 type;
  F64 intensity;
};

#endif
