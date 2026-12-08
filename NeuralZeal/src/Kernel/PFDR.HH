// PFDR.HH - Probabilistic Fault Detection & Recovery: types and constants.
// Load order: PFDR.HC must be loaded before any module that calls PFDr* functions.

#ifndef NZ_PFDR_HH
#define NZ_PFDR_HH

#define PFDR_OP_COUNT        8
#define PFDR_OP_GPU_COMMIT   0
#define PFDR_OP_DMA_XFER     1
#define PFDR_OP_VFS_IO       2
#define PFDR_OP_IRQ_HANDLE   3
#define PFDR_OP_MEM_ALLOC    4
#define PFDR_OP_JIT_COMPILE  5
#define PFDR_OP_IPC_MSG      6
#define PFDR_OP_BLK_IO       7

#define PFDR_CLOSED     0
#define PFDR_OPEN       1
#define PFDR_HALF_OPEN  2

#define PFDR_AUDIT_SIZE 256

#define PFDR_ACT_ALLOW     0
#define PFDR_ACT_BLOCK     1
#define PFDR_ACT_FALLBACK  2
#define PFDR_ACT_RETRY     3
#define PFDR_ACT_PROBE_OK  4
#define PFDR_ACT_PROBE_BAD 5

public class PFDrOp
{
  U8   name[24];
  F64  f;              // EWMA failures
  F64  n;              // EWMA total
  F64  half_life;      // TSC ticks for EWMA half-life
  F64  m_mem, m_load, m_rec;
  F64  rec_boost, rec_tau;
  F64  odds_hi;        // block threshold in odds space  (P = odds/(1+odds))
  F64  odds_lo;        // unblock threshold (hysteresis)
  I64  state;          // CLOSED / OPEN / HALF_OPEN
  I64  retries_max, retries_left;
  I64  probes_max, probes_left;
  U64  opened_tsc, last_fail_tsc, last_sample_tsc;
  U64  open_ticks;     // cooldown before HALF_OPEN
  I64  (*fallback)(I64 arg);
  U64  calls, blocks, fallbacks, failures;
};

public class PFDrAudit
{
  U64 tsc;
  I64 op;
  I64 action;
  F64 odds;
  I64 arg;
};

#endif
