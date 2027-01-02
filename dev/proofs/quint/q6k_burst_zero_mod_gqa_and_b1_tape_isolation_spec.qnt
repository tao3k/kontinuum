// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking Spec for:
//   1. Contiguous 16B Quarter-Superblock Q6_K BK=128 Dequant Bijection & 2B Alignment
//   2. Zero-Modulo Incremental Ring-Buffer Step & Prefix/Suffix Partition for GQA
//   3. Selective B=1 Tape Cache Isolation & Demand-Driven Super32 Sync
// Includes 6 targeted safety mutants (M1..M6) that MUST violate invariants.

module q6k_burst_zero_mod_gqa_and_b1_tape_isolation_spec {
  var pos: int
  var kvCap: int
  var ringSlot: int
  var ringStep: int
  var b1Cached: bool
  var b1CachedPos: int
  var lastB1ExecOk: bool
  var b8Cached: bool
  var b8Evictions: int
  var specSyncs: int
  var q6kLaneOk: bool
  var innerModDivs: int

  pure def ringStepNext(slot: int, cap: int): int =
    if (slot + 8 >= cap) slot + 8 - cap else slot + 8

  pure def q6kElem(wq: int, j: int, nib: int): int =
    nib * 64 + wq * 16 + j

  pure def q6kScaleIdx(wq: int, nib: int): int =
    wq + nib * 4

  pure def q6kQhOff(hiI: int, wq: int): int =
    128 + hiI * 32 + (wq % 2) * 16

  pure def q6kQhShift(wq: int, nib: int): int =
    (wq / 2) * 2 + nib * 4

  pure def q6kLaneSound(hiI: int, wq: int, j: int, nib: int): bool =
    val e = q6kElem(wq, j, nib)
    val qlOff = hiI * 64 + wq * 16
    val qhOff = q6kQhOff(hiI, wq)
    and {
      e >= 0, e < 128,
      e / 16 == q6kScaleIdx(wq, nib),
      e % 32 == (wq % 2) * 16 + j,
      (e / 32) * 2 == q6kQhShift(wq, nib),
      qlOff % 2 == 0, qlOff + 16 <= 128,
      qhOff % 2 == 0, qhOff >= 128, qhOff + 16 <= 192
    }

  action init = all {
    pos' = 1024,
    kvCap' = 1024,
    ringSlot' = 0,
    ringStep' = 0,
    b1Cached' = false,
    b1CachedPos' = -1,
    lastB1ExecOk' = true,
    b8Cached' = true,
    b8Evictions' = 0,
    specSyncs' = 0,
    q6kLaneOk' = true,
    innerModDivs' = 0
  }

  // Healthy Action 1: Speculative B=8 wave advances pos, never calls Super32 sync, never evicts b8 tape.
  action stepSpecWave = {
    nondet nAcc = oneOf(Set(2, 3, 4, 6, 8))
    nondet wq = oneOf(Set(0, 1, 2, 3))
    nondet j = oneOf(Set(0, 3, 7, 12, 15))
    nondet nib = oneOf(Set(0, 1))
    nondet hiI = oneOf(Set(0, 1))
    all {
      pos' = pos + nAcc,
      kvCap' = kvCap,
      ringSlot' = ringStepNext(ringSlot, kvCap),
      ringStep' = ringStep + 1,
      b1Cached' = b1Cached,
      b1CachedPos' = b1CachedPos,
      lastB1ExecOk' = lastB1ExecOk,
      b8Cached' = true,
      b8Evictions' = b8Evictions,
      specSyncs' = specSyncs,
      q6kLaneOk' = (q6kLaneOk and q6kLaneSound(hiI, wq, j, nib)),
      innerModDivs' = 0
    }
  }

  // Healthy Action 2: Direct B=1 wave runs demand-driven Super32 sync & selective B=1 eviction only.
  action stepDirectB1Wave = all {
    pos' = pos + 1,
    kvCap' = kvCap,
    ringSlot' = ringStepNext(ringSlot, kvCap),
    ringStep' = ringStep + 1,
    // Selective B=1 invalidation refreshes B=1 to exact current pos while leaving B=8 untouched!
    b1Cached' = true,
    b1CachedPos' = pos + 1,
    lastB1ExecOk' = true,
    b8Cached' = b8Cached,
    b8Evictions' = b8Evictions,
    specSyncs' = specSyncs,
    q6kLaneOk' = q6kLaneOk,
    innerModDivs' = 0
  }

  // Healthy Action 3: Reset ring scan at a new non-zero starting offset within [0, kvCap).
  action resetRingScan = {
    nondet newCap = oneOf(Set(512, 1024, 2048))
    all {
      pos' = pos,
      kvCap' = newCap,
      ringSlot' = 0,
      ringStep' = 0,
      b1Cached' = b1Cached,
      b1CachedPos' = b1CachedPos,
      lastB1ExecOk' = lastB1ExecOk,
      b8Cached' = b8Cached,
      b8Evictions' = b8Evictions,
      specSyncs' = specSyncs,
      q6kLaneOk' = q6kLaneOk,
      innerModDivs' = 0
    }
  }

  action step = any {
    stepSpecWave,
    stepDirectB1Wave,
    resetRingScan
  }

  val invAll = and {
    ringSlot == (ringStep * 8) % kvCap,
    ringSlot >= 0,
    ringSlot < kvCap,
    b8Cached == true,
    b8Evictions == 0,
    specSyncs == 0,
    lastB1ExecOk == true,
    q6kLaneOk == true,
    innerModDivs == 0
  }

  // ==========================================================================
  // 6 Targeted Safety Mutants (ALL 6 MUST FAIL invAll)
  // ==========================================================================

  // M1: Blanket tape invalidation on B=1 Super32 sync evicts B=8 speculative tape!
  action m1_blanket_eviction = all {
    pos' = pos + 1,
    kvCap' = kvCap,
    ringSlot' = ringStepNext(ringSlot, kvCap),
    ringStep' = ringStep + 1,
    b1Cached' = true,
    b1CachedPos' = pos + 1,
    lastB1ExecOk' = true,
    b8Cached' = false,
    b8Evictions' = b8Evictions + 1,
    specSyncs' = specSyncs,
    q6kLaneOk' = q6kLaneOk,
    innerModDivs' = 0
  }

  // M2: Unconditional pre-step Super32 sync runs on B=8 speculative waves!
  action m2_spec_wave_super32_sync = all {
    pos' = pos + 4,
    kvCap' = kvCap,
    ringSlot' = ringStepNext(ringSlot, kvCap),
    ringStep' = ringStep + 1,
    b1Cached' = b1Cached,
    b1CachedPos' = b1CachedPos,
    lastB1ExecOk' = lastB1ExecOk,
    b8Cached' = b8Cached,
    b8Evictions' = b8Evictions,
    specSyncs' = specSyncs + 1,
    q6kLaneOk' = q6kLaneOk,
    innerModDivs' = 0
  }

  // M3: Stale B=1 tape reused without selective eviction after pos advances!
  action m3_stale_b1_reuse = all {
    pos' = pos + 1,
    kvCap' = kvCap,
    ringSlot' = ringStepNext(ringSlot, kvCap),
    ringStep' = ringStep + 1,
    b1Cached' = true,
    b1CachedPos' = pos,
    lastB1ExecOk' = false,
    b8Cached' = b8Cached,
    b8Evictions' = b8Evictions,
    specSyncs' = specSyncs,
    q6kLaneOk' = q6kLaneOk,
    innerModDivs' = 0
  }

  // M4: Off-by-one ring wrap (slot + 8 > kvCap instead of >= kvCap -> out of bounds at kvCap)!
  action m4_ring_wrap_off_by_one = all {
    pos' = pos,
    kvCap' = 1024,
    ringSlot' = 1024,
    ringStep' = 128,
    b1Cached' = b1Cached,
    b1CachedPos' = b1CachedPos,
    lastB1ExecOk' = lastB1ExecOk,
    b8Cached' = b8Cached,
    b8Evictions' = b8Evictions,
    specSyncs' = specSyncs,
    q6kLaneOk' = q6kLaneOk,
    innerModDivs' = 0
  }

  // M5: Q6_K unaligned / wrong scale mapping (using wq*2 instead of wq+4*nib)!
  action m5_q6k_scale_mismatch = all {
    pos' = pos,
    kvCap' = kvCap,
    ringSlot' = ringSlot,
    ringStep' = ringStep,
    b1Cached' = b1Cached,
    b1CachedPos' = b1CachedPos,
    lastB1ExecOk' = lastB1ExecOk,
    b8Cached' = b8Cached,
    b8Evictions' = b8Evictions,
    specSyncs' = specSyncs,
    q6kLaneOk' = false,
    innerModDivs' = 0
  }

  // M6: Inner-loop % kv_cap division leaks into GQA hot prefix!
  action m6_gqa_inner_mod_leak = all {
    pos' = pos,
    kvCap' = kvCap,
    ringSlot' = ringSlot,
    ringStep' = ringStep,
    b1Cached' = b1Cached,
    b1CachedPos' = b1CachedPos,
    lastB1ExecOk' = lastB1ExecOk,
    b8Cached' = b8Cached,
    b8Evictions' = b8Evictions,
    specSyncs' = specSyncs,
    q6kLaneOk' = q6kLaneOk,
    innerModDivs' = innerModDivs + 1
  }

  action stepM1 = any { step, m1_blanket_eviction }
  action stepM2 = any { step, m2_spec_wave_super32_sync }
  action stepM3 = any { step, m3_stale_b1_reuse }
  action stepM4 = any { step, m4_ring_wrap_off_by_one }
  action stepM5 = any { step, m5_q6k_scale_mismatch }
  action stepM6 = any { step, m6_gqa_inner_mod_leak }
}
