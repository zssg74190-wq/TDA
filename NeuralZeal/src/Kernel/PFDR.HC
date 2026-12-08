// PFDR.HC - Probabilistic Fault Detection & Recovery.
// Probabilistic circuit breaker for ring-0 ZealOS: block risky ops, run fallbacks, never panic.
//
// Math (odds space, no exp/log):
//   odds = (f+1)/(n-f+1) * M_mem * M_load * M_recency
//   block when odds >= odds_hi ; unblock when odds <= odds_lo (hysteresis)
//   P = odds/(1+odds) is reported for logs only.
//
// Concurrency model: one writer per op type (each subsystem owns its op).
// Counters are plain F64/U64; on SMP the worst case is a slightly stale estimate,
// which is acceptable for a probabilistic guard. No locks in the hot path.

#include "PFDR.HH"

public PFDrOp    pfdr_ops[PFDR_OP_COUNT];
public PFDrAudit pfdr_audit[PFDR_AUDIT_SIZE];
public I64       pfdr_audit_head = 0;
public F64       pfdr_env_mem  = 1.0;
public F64       pfdr_env_load = 1.0;
public U64       pfdr_tsc_hz   = 2000000000; // integrator: set to real TSC Hz

// ---------- internals ----------

U0 PFDrAuditAdd(I64 op, I64 action, F64 odds, I64 arg)
{
  PFDrAudit *a = &pfdr_audit[pfdr_audit_head];
  a->tsc = NTicks();
  a->op = op;
  a->action = action;
  a->odds = odds;
  a->arg = arg;
  pfdr_audit_head = (pfdr_audit_head + 1) & (PFDR_AUDIT_SIZE - 1);
}

F64 PFDrOddsRaw(PFDrOp *o)
{
  F64 base = (o->f + 1.0) / (o->n - o->f + 1.0);
  return base * o->m_mem * o->m_load * o->m_rec;
}

U0 PFDrUpdateRecency(PFDrOp *o, U64 now)
{
  if (o->last_fail_tsc == 0)
    o->m_rec = 1.0;
  else
    o->m_rec = 1.0 + o->rec_boost / (1.0 + (now - o->last_fail_tsc) / o->rec_tau);
}

// ---------- public API ----------

public U0 PFDrInit()
{
  I64 i;
  NMemSet(&pfdr_ops, 0, sizeof(PFDrOp) * PFDR_OP_COUNT);
  NMemSet(&pfdr_audit, 0, sizeof(PFDrAudit) * PFDR_AUDIT_SIZE);
  pfdr_audit_head = 0;
  for (i = 0; i < PFDR_OP_COUNT; i++)
  {
    PFDrOp *o = &pfdr_ops[i];
    o->state = PFDR_CLOSED;
    o->half_life = pfdr_tsc_hz * 10;      // 10 s
    o->rec_tau   = pfdr_tsc_hz * 5;       // 5 s
    o->rec_boost = 2.0;
    o->odds_hi   = 1.0;                   // P >= 0.50 blocks
    o->odds_lo   = 0.25;                  // P <= 0.20 unblocks
    o->retries_max = 2;
    o->probes_max  = 3;
    o->open_ticks  = pfdr_tsc_hz * 2;     // 2 s cooldown
    o->m_mem = o->m_load = o->m_rec = 1.0;
    o->fallback = NULL;
  }
}

public U0 PFDrConfig(I64 op, U8 *name, F64 p_hi, F64 p_lo,
                     I64 retries, U64 open_ms, I64 (*fallback)(I64))
{
  PFDrOp *o = &pfdr_ops[op];
  I64 i;
  for (i = 0; i < 23 && name[i]; i++) o->name[i] = name[i];
  o->name[i] = 0;
  o->odds_hi = p_hi / (1.0 - p_hi);
  o->odds_lo = p_lo / (1.0 - p_lo);
  o->retries_max = retries;
  o->open_ticks = pfdr_tsc_hz * open_ms / 1000;
  o->fallback = fallback;
}

public U0 PFDrSetEnv(F64 m_mem, F64 m_load)
{
  pfdr_env_mem = m_mem;
  pfdr_env_load = m_load;
}

// Record one operation outcome. success=TRUE/FALSE.
public U0 PFDrReport(I64 op, Bool success)
{
  PFDrOp *o = &pfdr_ops[op];
  U64 now = NTicks();
  F64 df = 1.0;
  if (o->last_sample_tsc != 0)
    df = NDecay(now - o->last_sample_tsc, o->half_life);
  o->f = o->f * df;
  o->n = o->n * df;
  if (success) o->n += 1.0;
  else { o->f += 1.0; o->n += 1.0; o->last_fail_tsc = now; o->failures++; }
  o->last_sample_tsc = now;
  PFDrUpdateRecency(o, now);
  o->m_mem = pfdr_env_mem;
  o->m_load = pfdr_env_load;

  if (o->state == PFDR_HALF_OPEN)
  {
    if (success)
    {
      o->probes_left--;
      if (o->probes_left <= 0)
      {
        o->state = PFDR_CLOSED;
        o->retries_left = o->retries_max;
        PFDrAuditAdd(op, PFDR_ACT_PROBE_OK, PFDrOddsRaw(o), 0);
      }
    }
    else
    {
      o->state = PFDR_OPEN;
      o->opened_tsc = now;
      PFDrAuditAdd(op, PFDR_ACT_PROBE_BAD, PFDrOddsRaw(o), 0);
    }
  }
}

// May this operation proceed? Implements CLOSED/OPEN/HALF_OPEN with hysteresis.
// Blocking is estimate-driven (odds >= odds_hi). Recovery is probe-driven:
// after cooldown the breaker half-opens unconditionally and lets real probes decide.
public Bool PFDrAllow(I64 op)
{
  PFDrOp *o = &pfdr_ops[op];
  U64 now = NTicks();
  F64 odds, df;
  // time-decay the estimate even while no samples arrive (no news -> drift to prior)
  if (o->last_sample_tsc != 0 && now > o->last_sample_tsc)
  {
    df = NDecay(now - o->last_sample_tsc, o->half_life);
    o->f *= df;
    o->n *= df;
    o->last_sample_tsc = now;
  }
  PFDrUpdateRecency(o, now);
  odds = PFDrOddsRaw(o);
  o->calls++;

  if (o->state == PFDR_OPEN)
  {
    if (now - o->opened_tsc >= o->open_ticks)
    {
      o->state = PFDR_HALF_OPEN;
      o->probes_left = o->probes_max;
    }
    else
    {
      o->blocks++;
      PFDrAuditAdd(op, PFDR_ACT_BLOCK, odds, 0);
      return FALSE;
    }
  }

  if (o->state == PFDR_CLOSED && odds >= o->odds_hi)
  {
    o->state = PFDR_OPEN;
    o->opened_tsc = now;
    o->blocks++;
    PFDrAuditAdd(op, PFDR_ACT_BLOCK, odds, 0);
    return FALSE;
  }

  PFDrAuditAdd(op, PFDR_ACT_ALLOW, odds, 0);
  return TRUE;
}

public F64 PFDrP(I64 op)
{
  F64 odds = PFDrOddsRaw(&pfdr_ops[op]);
  return odds / (1.0 + odds);
}

// Guarded execution: primary with retry budget, fallback on block/exhaustion.
// Returns operation result (primary's or fallback's). arg is opaque.
public I64 PFDrGuard(I64 op, I64 (*primary)(I64), I64 arg)
{
  PFDrOp *o = &pfdr_ops[op];
  I64 res;
  if (!PFDrAllow(op))
  {
    if (o->fallback)
    {
      o->fallbacks++;
      PFDrAuditAdd(op, PFDR_ACT_FALLBACK, PFDrOddsRaw(o), arg);
      return o->fallback(arg);
    }
    return -1;
  }
  o->retries_left = o->retries_max;
  while (TRUE)
  {
    res = primary(arg);
    if (res >= 0)
    {
      PFDrReport(op, TRUE);
      return res;
    }
    PFDrReport(op, FALSE);
    if (o->state != PFDR_CLOSED) break;   // tripped mid-flight
    if (o->retries_left > 0)
    {
      o->retries_left--;
      PFDrAuditAdd(op, PFDR_ACT_RETRY, PFDrOddsRaw(o), arg);
      continue;
    }
    break;
  }
  if (o->fallback)
  {
    o->fallbacks++;
    PFDrAuditAdd(op, PFDR_ACT_FALLBACK, PFDrOddsRaw(o), arg);
    return o->fallback(arg);
  }
  return -1;
}

public U0 PFDrDump()
{
  I64 i;
  Print("PFDR dump (P = odds/(1+odds)):\n");
  for (i = 0; i < PFDR_OP_COUNT; i++)
  {
    PFDrOp *o = &pfdr_ops[i];
    Print("  %-12s state=%d P=%.3f f=%.2f n=%.2f calls=%d blocks=%d fb=%d\n",
          o->name, o->state, PFDrP(i), o->f, o->n,
          o->calls, o->blocks, o->fallbacks);
  }
}

public U0 PFDrAuditDump(I64 last_n)
{
  I64 i, idx;
  if (last_n > PFDR_AUDIT_SIZE) last_n = PFDR_AUDIT_SIZE;
  for (i = 0; i < last_n; i++)
  {
    idx = (pfdr_audit_head - last_n + i) & (PFDR_AUDIT_SIZE - 1);
    PFDrAudit *a = &pfdr_audit[idx];
    Print("  audit tsc=%d op=%d act=%d odds=%.3f arg=%d\n",
          a->tsc, a->op, a->action, a->odds, a->arg);
  }
}
