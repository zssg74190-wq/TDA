// PFDRTest.HC - unit tests: failure injection, blocking, fallback, hysteresis, recovery.
// Uses a fake clock so tests are deterministic and instant.

#include "PFDR.HH"

U64 pfdrtest_clock = 1000000;

U64 PFDrTestClock()
{
  return pfdrtest_clock;
}

I64 PFDrTestFailPrimary(I64 arg) { return -1; }
I64 PFDrTestOkPrimary(I64 arg)   { return 0; }
I64 PFDrTestFallback(I64 arg)    { return 42; }

public U0 PFDrSelfTest()
{
  I64 i, res, pass = 0, total = 0;
  U64 saved_hz = pfdr_tsc_hz;
  U64 (*saved_fn)() = nz_tsc_fn;

  nz_tsc_fn = &PFDrTestClock;
  pfdr_tsc_hz = 1000000;             // 1 MHz fake clock: 1 tick = 1 us
  pfdrtest_clock = 1000000;
  PFDrInit();
  PFDrConfig(PFDR_OP_GPU_COMMIT, "GPU_COMMIT", 0.5, 0.2, 1, 1000, &PFDrTestFallback);

  // T1: healthy op is allowed
  total++;
  if (PFDrAllow(PFDR_OP_GPU_COMMIT)) pass++;
  else Print("T1 FAIL: healthy op blocked\n");
  PFDrReport(PFDR_OP_GPU_COMMIT, TRUE);

  // T2: inject failures until the breaker trips
  total++;
  for (i = 0; i < 40; i++)
  {
    pfdrtest_clock += 1000;          // 1 ms apart
    PFDrReport(PFDR_OP_GPU_COMMIT, FALSE);
  }
  if (!PFDrAllow(PFDR_OP_GPU_COMMIT)) pass++;
  else Print("T2 FAIL: breaker did not trip\n");

  // T3: blocked Guard runs fallback, not primary
  total++;
  res = PFDrGuard(PFDR_OP_GPU_COMMIT, &PFDrTestFailPrimary, 7);
  if (res == 42) pass++;
  else Print("T3 FAIL: fallback not invoked (res=%d)\n", res);

  // T4: after cooldown the breaker probes; a FAILED probe re-opens immediately
  total++;
  pfdrtest_clock += 2000000;         // 2 s > cooldown
  probe = PFDrAllow(PFDR_OP_GPU_COMMIT);        // half-open probe allowed
  PFDrReport(PFDR_OP_GPU_COMMIT, FALSE);        // probe fails
  if (probe && !PFDrAllow(PFDR_OP_GPU_COMMIT) &&
      pfdr_ops[PFDR_OP_GPU_COMMIT].state == PFDR_OPEN) pass++;
  else Print("T4 FAIL: probe/re-open behavior broken\n");

  // T5: successful probes recover the breaker (HALF_OPEN -> CLOSED)
  total++;
  pfdrtest_clock += 2000000;         // cooldown again
  for (i = 0; i < 10; i++)
  {
    pfdrtest_clock += 1000;
    if (PFDrAllow(PFDR_OP_GPU_COMMIT))
      PFDrReport(PFDR_OP_GPU_COMMIT, TRUE);
  }
  if (pfdr_ops[PFDR_OP_GPU_COMMIT].state == PFDR_CLOSED) pass++;
  else Print("T5 FAIL: breaker did not recover (state=%d)\n",
             pfdr_ops[PFDR_OP_GPU_COMMIT].state);

  // T6: Guard with healthy primary returns primary result
  total++;
  res = PFDrGuard(PFDR_OP_GPU_COMMIT, &PFDrTestOkPrimary, 7);
  if (res == 0) pass++;
  else Print("T6 FAIL: primary result lost (res=%d)\n", res);

  // T7: retry budget then fallback when primary keeps failing from CLOSED
  total++;
  PFDrInit();
  PFDrConfig(PFDR_OP_DMA_XFER, "DMA_XFER", 0.99, 0.5, 2, 1000, &PFDrTestFallback);
  res = PFDrGuard(PFDR_OP_DMA_XFER, &PFDrTestFailPrimary, 0);
  if (res == 42) pass++;
  else Print("T7 FAIL: retry->fallback chain broken (res=%d)\n", res);

  Print("PFDR self-test: %d/%d passed\n", pass, total);
  PFDrDump();

  nz_tsc_fn = saved_fn;
  pfdr_tsc_hz = saved_hz;
}
= saved_hz;
}
= saved_hz;
}
