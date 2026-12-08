// Narrative.HC - scripted scenario timeline driving persona events.
// Fictional destructive arc: calm -> provocation -> outburst -> support -> remorse.

#include "../Neural/RenderBus.HH"
#include "Persona.HH"

#define NZ_NARR_LEN 12

public NZEvent nz_narrative[NZ_NARR_LEN] = {
  {  10, NZ_EV_CALM,        0.5 },
  {  30, NZ_EV_PROVOCATION, 0.4 },
  {  50, NZ_EV_PROVOCATION, 0.6 },
  {  70, NZ_EV_THREAT,      0.5 },
  {  90, NZ_EV_PROVOCATION, 0.9 },
  { 110, NZ_EV_LOSS,        0.7 },
  { 130, NZ_EV_PROVOCATION, 1.0 },
  { 150, NZ_EV_SUPPORT,     0.6 },
  { 170, NZ_EV_SUPPORT,     0.8 },
  { 190, NZ_EV_CALM,        0.8 },
  { 210, NZ_EV_CALM,        0.9 },
  { 230, NZ_EV_SUPPORT,     0.5 }
};

// Apply due events for this tick; returns TRUE if any event fired.
public Bool NZNarrativeTick(NZPersona *p, I64 tick)
{
  I64 i;
  Bool fired = FALSE;
  for (i = 0; i < NZ_NARR_LEN; i++)
    if (nz_narrative[i].tick == tick)
    {
      NZPersonaEvent(p, nz_narrative[i].type, nz_narrative[i].intensity);
      fired = TRUE;
    }
  return fired;
}
