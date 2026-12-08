// Compat.HH - minimal self-contained helpers. No ZealOS API assumptions beyond Print/MAlloc/Free.
// Everything here is HolyC + asm so it compiles on any ZealOS/TempleOS-lineage snapshot.

#ifndef NZ_COMPAT
#define NZ_COMPAT

// ---- TSC (asm, avoids renamed kernel symbols) ----
public U64 NGetTSC()
{
  Asm {
    RDTSC
    SHL RDX, 32
    OR  RAX, RDX
    RET
  }
}

// TSC source hook: tests can override with a fake clock.
public U64 (*nz_tsc_fn)() = &NGetTSC;

public U64 NTicks()
{
  return nz_tsc_fn();
}

// ---- math helpers (avoid uncertain kernel symbol names) ----
public F64 NMinF(F64 a, F64 b) { if (a < b) return a; else return b; }
public F64 NMaxF(F64 a, F64 b) { if (a > b) return a; else return b; }
public F64 NClampF(F64 x, F64 lo, F64 hi)
{
  if (x < lo) return lo;
  if (x > hi) return hi;
  return x;
}
public I64 NMinI(I64 a, I64 b) { if (a < b) return a; else return b; }
public I64 NMaxI(I64 a, I64 b) { if (a > b) return a; else return b; }
public I64 NClampI(I64 x, I64 lo, I64 hi)
{
  if (x < lo) return lo;
  if (x > hi) return hi;
  return x;
}
public F64 NAbsF(F64 x) { if (x < 0) return -x; else return x; }

// rational decay: no exp/log needed. dt and half_life in same units (TSC ticks).
public F64 NDecay(U64 dt, F64 half_life)
{
  if (half_life <= 0) return 0.0;
  return 1.0 / (1.0 + dt / half_life);
}

// ---- memory ----
public U0 NMemCpy(U8 *dst, U8 *src, I64 n)
{
  I64 i;
  for (i = 0; i < n; i++) dst[i] = src[i];
}
public U0 NMemSet(U8 *dst, U8 v, I64 n)
{
  I64 i;
  for (i = 0; i < n; i++) dst[i] = v;
}

// ---- deterministic PRNG (xorshift64*) ----
public U64 NRand(U64 *state)
{
  U64 x = *state;
  x ^= x >> 12;
  x ^= x << 25;
  x ^= x >> 27;
  *state = x;
  return x * 2685821657736338717;
}
public F64 NRandF(U64 *state) // [0,1)
{
  return (NRand(state) >> 11) * (1.0 / 9007199254740992.0);
}

#endif
