/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Optimality Proofs for Live HTTP Governance Convergence:
    - Pillar S1: Isolated Pure `B=1` GPU Latency (`t1-ms-ewma` Non-Pollution Law)
    - Pillar S2: Hardware-Aligned Monotone Stepped `tau(B)` Buckets
                 (Off-By-One Cross-Tier Poisoning & `B=5..7` Under-Pricing Elimination)
    - Pillar S3: Two-Stage Shannon Pre-Draft Gate (Zero-Waste Prefetch Preservation +
                 Unhidden High-Entropy Suppression + Bounded Canary Liveness)
    - Pillar S4: Single Certificate Authority (`tri-parity` Invariance Across Phase & Finalize)
    - Pillar S5: 1-Wave Full-Vocab Overflow Fast-Lockout for `ExactBitplaneLmHeadPruner`

  Strictly zero `sorry`, zero `axiom`, zero `native_decide`.
-/

namespace ShannonEntropyBpat.LiveGovernanceSunkCostTriParityAndTauStep

/-! ## Pillar S1: Isolated Pure `B=1` GPU Latency (`t1-ms-ewma` Non-Pollution Law) -/

/-- Pure isolated `B=1` GPU step duration in microseconds (clamped to `>= 1000` us = 1 ms),
    sampled strictly around `gpu-prog-run-step!` (`[t_b1_0 .. t_b1_1]`). -/
def isolatedB1WaveUs (tB1StartUs tB1EndUs : Nat) : Nat :=
  let raw := tB1EndUs - tB1StartUs
  if raw < 1000 then 1000 else raw

/-- Legacy outer-`t0` measurement that erroneously includes pre-step DFlash `eblk` draft,
    FIFO prefetch drain, and `pb-session-flush!` latency. -/
def pollutedOuterB1Us (draftWaitUs flushUs gpuB1Us : Nat) : Nat :=
  draftWaitUs + flushUs + gpuB1Us

/-- Theorem 1: Isolated `B=1` measurement is strictly invariant to any pre-step draft,
    `eblk` drain, or flush duration `extraPreUs` shifting both endpoints equally. -/
theorem isolated_b1_invariant_to_pre_step_overhead
    (t0 b1Dur extraPreUs : Nat) :
    isolatedB1WaveUs (t0 + extraPreUs) (t0 + extraPreUs + b1Dur) =
      isolatedB1WaveUs t0 (t0 + b1Dur) := by
  unfold isolatedB1WaveUs
  have h1 : t0 + extraPreUs + b1Dur - (t0 + extraPreUs) = b1Dur := by omega
  have h2 : t0 + b1Dur - t0 = b1Dur := by omega
  rw [h1, h2]

/-- Theorem 2: Isolated `B=1` duration is always strictly positive (`>= 1000` us = 1 ms),
    preventing division-by-zero or sub-millisecond `tau(B)` blowup. -/
theorem isolated_b1_positive_floor (tStart tEnd : Nat) :
    1000 <= isolatedB1WaveUs tStart tEnd := by
  unfold isolatedB1WaveUs
  dsimp only
  split <;> omega

/-- Theorem 3: On an `eblk` wave (`draftWaitUs = 12000`, `flushUs = 3000`, `gpuB1Us = 23100`),
    outer-`t0` polling inflates `t1` to `38100` us (`+64.9%`), which falsely collapses a
    true `60 ms` (`2.60x`) verify ratio below `1.60x`; isolated `B=1` preserves exact `23100` us. -/
theorem isolated_b1_refutes_eblk_tau_collapse :
    isolatedB1WaveUs 15000 (15000 + 23100) = 23100 /\
    pollutedOuterB1Us 12000 3000 23100 = 38100 /\
    (60000 * 1000) / 38100 < 1600 /\
    (60000 * 1000) / 23100 >= 2590 := by
  decide

/-! ## Pillar S2: Hardware-Aligned Monotone Stepped `tau(B)` Buckets -/

/-- Exact hardware kernel tile bucket for verify width `B`:
    - `B <= 1`: `0` (exact `1.0x`)
    - `B == 2`: `2` (`m2` tier)
    - `3 <= B <= 4`: `4` (`m4` tier)
    - `5 <= B <= 8`: `8` (`m8`/`v8` tier)
    - `B >= 9`: `16` (`m16` tier) -/
def dflashHwTauBucket (B : Nat) : Nat :=
  if B <= 1 then 0
  else if B = 2 then 2
  else if B <= 4 then 4
  else if B <= 8 then 8
  else 16

/-- Monotone 4-point projection (milli-units, `1000 = 1.0x`) matching `dflash-monotone-tau-quad`. -/
def monotoneTauQuad (t2 t4 t8 t16 : Nat) : Nat × Nat × Nat × Nat :=
  let e16 := max 1000 t16
  let e8  := min e16 (max 1000 t8)
  let e4  := min e8  (max 1000 t4)
  let e2  := min e4  (max 1000 t2)
  (e2, e4, e8, e16)

/-- Hardware-aligned stepped `tau(B)` lookup (milli-units). -/
def dflashSteppedTauMilli (B t2 t4 t8 t16 : Nat) : Nat :=
  let (e2, e4, e8, e16) := monotoneTauQuad t2 t4 t8 t16
  let bk := dflashHwTauBucket B
  if bk = 0 then 1000
  else if bk <= 2 then e2
  else if bk <= 4 then e4
  else if bk <= 8 then e8
  else e16

/-- Theorem 4: Zero off-by-one cross-tier poisoning: `B=3` maps to bucket `4` (never `2`),
    `B=5` maps to bucket `8` (never `4`), and `B=9` maps to bucket `16` (never `8`). -/
theorem hw_tau_bucket_eliminates_off_by_one_poisoning :
    dflashHwTauBucket 2 = 2 /\
    dflashHwTauBucket 3 = 4 /\
    dflashHwTauBucket 4 = 4 /\
    dflashHwTauBucket 5 = 8 /\
    dflashHwTauBucket 6 = 8 /\
    dflashHwTauBucket 8 = 8 /\
    dflashHwTauBucket 9 = 16 := by
  decide

/-- Theorem 5: `dflashHwTauBucket` is monotonically non-decreasing in `B`. -/
theorem hw_tau_bucket_monotone (b1 b2 : Nat) (h : b1 <= b2) :
    dflashHwTauBucket b1 <= dflashHwTauBucket b2 := by
  unfold dflashHwTauBucket
  repeat (split <;> try omega)

/-- Theorem 6: `monotoneTauQuad` always produces `1000 <= e2 <= e4 <= e8 <= e16`. -/
theorem monotone_tau_quad_ordered (t2 t4 t8 t16 : Nat) :
    let (e2, e4, e8, e16) := monotoneTauQuad t2 t4 t8 t16
    1000 <= e2 /\ e2 <= e4 /\ e4 <= e8 /\ e8 <= e16 := by
  unfold monotoneTauQuad
  dsimp only
  omega

/-- Theorem 7: `dflashSteppedTauMilli` is monotonically non-decreasing in `B` and `>= 1000`. -/
theorem stepped_tau_monotone (b1 b2 t2 t4 t8 t16 : Nat) (h : b1 <= b2) :
    1000 <= dflashSteppedTauMilli b1 t2 t4 t8 t16 /\
    dflashSteppedTauMilli b1 t2 t4 t8 t16 <= dflashSteppedTauMilli b2 t2 t4 t8 t16 := by
  have hord := monotone_tau_quad_ordered t2 t4 t8 t16
  have hbk  := hw_tau_bucket_monotone b1 b2 h
  unfold dflashSteppedTauMilli
  cases hq : monotoneTauQuad t2 t4 t8 t16 with
  | mk e2 r1 =>
    cases r1 with
    | mk e4 r2 =>
      cases r2 with
      | mk e8 e16 =>
        rw [hq] at hord
        rcases hord with ⟨h0, h24, h48, h816⟩
        dsimp only
        repeat (split <;> try omega)

/-- Theorem 8: Stepped pricing prices `B = 6` honestly at full `e8` (refuting linear
    interpolation `(e4 + e8) / 2` that under-prices the `B = 5..8` AMX kernel cliff). -/
theorem stepped_tau_honestly_prices_b6_cliff :
    dflashSteppedTauMilli 6 1510 1980 2460 2900 = 2460 /\
    (1980 + 2460) / 2 < 2460 := by
  decide

/-! ## Pillar S3: Two-Stage Shannon Pre-Draft Gate (Prefetch-Preserving + Canary-Live) -/

def inramUnprefetchedPreDraftHGateMbits : Nat := 2400

/-- Pre-draft admission for In-RAM Strided DFlash:
    1. `forceUnthrottled` or an already-valid `prefetchHit` (`0 ms` marginal GPU cost) ALWAYS admits.
    2. When NO prefetched draft is ready (`!prefetchHit`), if live silicon entropy is fresh and
       strictly above `2400` mbits (`2.40` bits) and `skips < canaryInterval`, skip launching an
       unhidden `4.5 ms` diffusion CB (`0 ms` clean `B=1` instead of `35 ms` `eblk`!).
    3. Guaranteed canary wakeup once `skips >= canaryInterval` (`canaryInterval > 0`). -/
def dflashInramPreDraftAdmissible
    (prefetchHit liveHValid : Bool)
    (liveHMbits skips canaryInterval : Nat)
    (forceUnthrottled : Bool) : Bool :=
  forceUnthrottled ||
  prefetchHit ||
  (!liveHValid) ||
  (canaryInterval > 0 && skips >= canaryInterval) ||
  (liveHMbits <= inramUnprefetchedPreDraftHGateMbits)

/-- Theorem 9: An already-prefetched draft (`prefetchHit = true`) is NEVER discarded pre-draft,
    even under arbitrary entropy spikes (`liveHMbits`). -/
theorem predraft_always_preserves_free_prefetch
    (liveHValid forceUnthrottled : Bool) (liveHMbits skips canary : Nat) :
    dflashInramPreDraftAdmissible true liveHValid liveHMbits skips canary forceUnthrottled = true := by
  unfold dflashInramPreDraftAdmissible
  cases forceUnthrottled <;> rfl

/-- Theorem 10: High-entropy unprefetched wave (`liveHMbits > 2400`, `skips < canary`) skips
    unhidden diffusion at `0 ms` cost. -/
theorem predraft_blocks_unprefetched_high_entropy
    (liveHMbits skips canary : Nat)
    (hHi : liveHMbits > inramUnprefetchedPreDraftHGateMbits)
    (hSkip : skips < canary) :
    dflashInramPreDraftAdmissible false true liveHMbits skips canary false = false := by
  unfold dflashInramPreDraftAdmissible inramUnprefetchedPreDraftHGateMbits at *
  have h1 : decide (liveHMbits <= 2400) = false := by
    cases h : decide (liveHMbits <= 2400) <;> simp_all <;> omega
  have h2 : (decide (canary > 0) && decide (skips >= canary)) = false := by
    cases h : decide (canary > 0) <;> cases h' : decide (skips >= canary) <;> simp_all <;> omega
  simp [h1, h2]

/-- Theorem 11: Guaranteed canary liveness: once `skips >= canary > 0`, pre-draft MUST admit,
    preventing permanent DFlash starvation on any entropy plateau. -/
theorem predraft_canary_liveness
    (liveHValid : Bool) (liveHMbits skips canary : Nat)
    (hPos : canary > 0) (hGe : skips >= canary) :
    dflashInramPreDraftAdmissible false liveHValid liveHMbits skips canary false = true := by
  unfold dflashInramPreDraftAdmissible
  have hCan : (decide (canary > 0) && decide (skips >= canary)) = true := by
    simp [hPos, hGe]
  simp [hCan]

/-- Theorem 12: Calm-entropy unprefetched waves (`liveHMbits <= 2400`) ALWAYS admit immediately. -/
theorem predraft_admits_calm_unprefetched
    (liveHValid : Bool) (liveHMbits skips canary : Nat)
    (hCalm : liveHMbits <= inramUnprefetchedPreDraftHGateMbits) :
    dflashInramPreDraftAdmissible false liveHValid liveHMbits skips canary false = true := by
  unfold dflashInramPreDraftAdmissible inramUnprefetchedPreDraftHGateMbits at *
  simp [hCalm]

/-! ## Pillar S4: Single Certificate Authority (`tri-parity` Invariance) -/

structure TriCertState where
  callerFloor : Nat
  bridgeEff   : Nat
  cs32Rank    : Nat
  holoRank    : Nat
  slabRank    : Nat
  deriving Repr, DecidableEq

def clampRank (r : Nat) : Nat :=
  if r >= 2 then 2 else r

def triParity (s : TriCertState) : Bool :=
  s.cs32Rank == s.bridgeEff && s.holoRank == s.bridgeEff && s.slabRank == s.bridgeEff

/-- Atomic single-authority certificate transition (replaces direct out-of-band `pdrv` writes
    in `think-oopp` `live-stream-adapter` / `finalize!`). -/
def singleAuthoritySync (s : TriCertState) (reqRank : Nat) : TriCertState :=
  let eff := max (clampRank s.callerFloor) (clampRank reqRank)
  { callerFloor := clampRank s.callerFloor
    bridgeEff   := eff
    cs32Rank    := eff
    holoRank    := eff
    slabRank    := eff }

/-- Theorem 13: Single-authority sync ALWAYS preserves exact `triParity = true`. -/
theorem single_authority_preserves_tri_parity (s : TriCertState) (reqRank : Nat) :
    triParity (singleAuthoritySync s reqRank) = true := by
  unfold triParity singleAuthoritySync
  simp

/-- Theorem 14: Single-authority sync NEVER weakens below `callerFloor`. -/
theorem single_authority_preserves_caller_floor (s : TriCertState) (reqRank : Nat) :
    (singleAuthoritySync s reqRank).bridgeEff >= clampRank s.callerFloor := by
  unfold singleAuthoritySync
  dsimp only
  omega

/-- Theorem 15: Direct out-of-band slab mutation (`slabRank := 0` while `bridgeEff = 1`,
    reproducing the live Turn-2/3 `ect-stream-finalize!` bug) provably violates `triParity`. -/
theorem out_of_band_slab_write_breaks_tri_parity :
    let s : TriCertState := { callerFloor := 0, bridgeEff := 1, cs32Rank := 1, holoRank := 1, slabRank := 1 }
    let sBad := { s with slabRank := 0 }
    triParity s = true /\ triParity sBad = false := by
  decide

/-! ## Pillar S5: 1-Wave Full-Vocab Overflow Fast-Lockout for `ExactBitplaneLmHeadPruner` -/

/-- Full-vocab overflow predicate: trips immediately on Probe Wave 1 when hardware overflow
    occurred (`ovf = true`) OR `survivors >= vocabSize` (e.g., `262144 / 262144`). -/
def prunerFullVocabOverflowFastReject (ovf : Bool) (survivors vocabSize : Nat) : Bool :=
  ovf || (vocabSize > 0 && survivors >= vocabSize)

/-- Updated 4-state `ExactBitplaneLmHeadPruner` ROI transition (`state in 0..3`).
    Returns `(nextState, nextRoiOk)`. -/
def prunerRoiNextState
    (state : Nat) (usedPrn ovf : Bool)
    (survivors vocabSize nativeUs prnUs : Nat) : Nat × Bool :=
  if state == 0 && !usedPrn then
    (1, false)
  else if (state == 1 || state == 2) && usedPrn then
    if prunerFullVocabOverflowFastReject ovf survivors vocabSize then
      (3, false)
    else if state == 1 then
      (2, false)
    else
      -- `state == 2`: strictly require pruner latency `< nativeUs` (`>= 2%` net gain)
      (3, prnUs * 100 <= nativeUs * 98)
  else
    (state, false)

/-- Theorem 16: Full-vocab overflow on Probe Wave 1 (`state = 1`) locks out the pruner
    immediately (`state = 3, roiOk = false`), saving all subsequent wasted probe waves. -/
theorem pruner_full_vocab_overflow_locks_out_on_wave1
    (ovf : Bool) (survivors vocabSize nativeUs prnUs : Nat)
    (hOvf : prunerFullVocabOverflowFastReject ovf survivors vocabSize = true) :
    prunerRoiNextState 1 true ovf survivors vocabSize nativeUs prnUs = (3, false) := by
  unfold prunerRoiNextState
  simp [hOvf]

/-- Theorem 17: Healthy low-survivor Probe Wave 1 (`!ovf`, `survivors < vocabSize`) advances
    normally to `state = 2` for full 2-wave ROI confirmation. -/
theorem pruner_healthy_wave1_advances_to_state2
    (survivors vocabSize nativeUs prnUs : Nat)
    (hPos : vocabSize > 0) (hLow : survivors < vocabSize) :
    prunerRoiNextState 1 true false survivors vocabSize nativeUs prnUs = (2, false) := by
  unfold prunerRoiNextState prunerFullVocabOverflowFastReject
  have hNotGe : (decide (survivors >= vocabSize)) = false := by
    cases h : decide (survivors >= vocabSize) <;> simp_all <;> omega
  simp [hPos, hNotGe]

/-- Theorem 18: Concrete Gemma-4-26B witness (`V = 262144, surv = 262144, ovf = true`,
    `native = 23100 us`, `prn = 27190 us`) immediately locks out at Wave 1 (`(3, false)`). -/
theorem gemma26b_pruner_overflow_witness :
    prunerRoiNextState 1 true true 262144 262144 23100 27190 = (3, false) := by
  decide

end ShannonEntropyBpat.LiveGovernanceSunkCostTriParityAndTauStep
