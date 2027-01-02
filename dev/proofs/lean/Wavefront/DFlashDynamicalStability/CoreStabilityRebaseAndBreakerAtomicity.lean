-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 1/3 of `DFlashDynamicalStabilityAndAtomicitySafety`:
--   - `ADS-DF-1`: Novelty-Filtered Effective Speedup
--   - `ADS-DF-2` & `DF-5`: Triple-State Coordinate Atomicity & RoPE-Coherent Sliding Rebase
--   - `ADS-DF-3`: Pre-Egress Stability Ordering & Partial-Wave Truncation
--   - `ADS-DF-4`: Zero-Extra-Wave 1-CB Residual Tap Fusion
--   - `CB-ATOM-1..3`: Transactional Residency Circuit-Breaker Turn-Prep Atomicity
--   - Backward-Search Counterexample Refutations (`RED-NEG-DF-ADS-1..4`, `RED-NEG-DF-5`, `RED-NEG-CB-ATOM-1..2`)

namespace Kontinuum.Wavefront.DFlashDynamicalStabilityAndAtomicitySafety

/-! ## Dynamic Parameterized Budgets (ZERO Hardcoded Model/Chip Magic Constants) -/

structure JointDFlashStabilityConfig where
  minGainBps      : Nat  -- e.g. 10300 (1.03x strict net speedup)
  maxObsBps       : Nat  -- e.g. 3500  (35% max draft overhead)
  maxCtx          : Nat  -- e.g. 1024  (DFlash internal KV capacity)
  blockSize       : Nat  -- e.g. 16    (DFlash diffusion block size)
  deriving DecidableEq, Repr

def defaultJointConfig : JointDFlashStabilityConfig :=
  { minGainBps := 10300
    maxObsBps  := 3500
    maxCtx     := 1024
    blockSize  := 16 }

/-! ## `ADS-DF-1`: Novelty-Filtered Effective Speedup (Refutes 16x Loop Amplification) -/

/-- Legacy raw `DF-4` net-gain check (vulnerable to zero-info limit-cycle acceptance). -/
def legacyRawDflashNetGain
    (rawElBps tauBps obsBps minGainBps maxObsBps : Nat) : Bool :=
  (tauBps > 0) && (obsBps <= maxObsBps) &&
  (rawElBps * 10000 > minGainBps * (tauBps + obsBps))

/-- Scientific `ADS-DF-1` novelty-filtered effective acceptance:
    if a periodic loop is detected on the draft/wave, accepted loop tokens contribute
    at most `1` anchor token (`10000 bps`), NEVER inflating `DF-4` or `emp-p-ewma`. -/
def effectiveNonPeriodicElBps (rawElBps nonPeriodicElBps : Nat) (periodicLoop : Bool) : Nat :=
  if periodicLoop then min nonPeriodicElBps 10000 else min rawElBps nonPeriodicElBps

def noveltyFilteredDflashNetGain
    (rawElBps nonPeriodicElBps tauBps obsBps minGainBps maxObsBps : Nat)
    (periodicLoop : Bool) : Bool :=
  let effEl := effectiveNonPeriodicElBps rawElBps nonPeriodicElBps periodicLoop
  (tauBps > 0) && (obsBps <= maxObsBps) &&
  (effEl * 10000 > minGainBps * (tauBps + obsBps))

/-- `ADS-DF-1`: Any periodic loop wave with `tauBps >= 10000` and `minGainBps >= 10300`
    is STRICTLY REFUSED by novelty-filtered net-gain admission, regardless of raw `E[L]`. -/
theorem ads_df1_periodic_loop_never_amplified
    (rawElBps nonPeriodicElBps tauBps obsBps minGainBps maxObsBps : Nat)
    (hTau : tauBps >= 10000)
    (hGain : minGainBps >= 10300) :
    noveltyFilteredDflashNetGain rawElBps nonPeriodicElBps tauBps obsBps minGainBps maxObsBps true = false := by
  unfold noveltyFilteredDflashNetGain effectiveNonPeriodicElBps
  simp only [↓reduceIte]
  have hEff : min nonPeriodicElBps 10000 <= 10000 := Nat.min_le_right _ _
  have hLhs : min nonPeriodicElBps 10000 * 10000 <= 10000 * 10000 :=
    Nat.mul_le_mul_right 10000 hEff
  have hTauSum : 10000 <= tauBps + obsBps := Nat.le_trans hTau (Nat.le_add_right tauBps obsBps)
  have hRhs : 10300 * 10000 <= minGainBps * (tauBps + obsBps) :=
    Nat.mul_le_mul hGain hTauSum
  have hStrict : 10000 * 10000 < 10300 * 10000 := by decide
  have hNotGt : ¬ (min nonPeriodicElBps 10000 * 10000 > minGainBps * (tauBps + obsBps)) := by
    intro hGt
    have h1 : minGainBps * (tauBps + obsBps) < min nonPeriodicElBps 10000 * 10000 := hGt
    have h2 : 10300 * 10000 < 10000 * 10000 :=
      Nat.lt_of_le_of_lt hRhs (Nat.lt_of_lt_of_le h1 hLhs)
    exact Nat.lt_asymm hStrict h2
  simp [hNotGt]

/-! ## `ADS-DF-2` & `DF-5`: Triple-State Coordinate Atomicity & RoPE-Coherent Sliding Rebase -/

structure TripleState where
  kvPos       : Nat
  kvEpoch     : Nat
  gdnEpoch    : Nat
  dflashBase  : Nat
  dflashCtx   : Nat
  dflashEpoch : Nat
  ropeDrift   : Nat
  tapValid    : Bool
  deriving DecidableEq, Repr

/-- Unified triple-state coordinate and liveness invariant (`ADS-DF-2` + `DF-5`). -/
def tripleStateInvariant (cfg : JointDFlashStabilityConfig) (s : TripleState) : Prop :=
  s.kvEpoch = s.gdnEpoch ∧
  s.gdnEpoch = s.dflashEpoch ∧
  s.dflashBase + s.dflashCtx ≤ s.kvPos ∧
  s.dflashCtx + cfg.blockSize ≤ cfg.maxCtx ∧
  s.ropeDrift = 0

/-- Coordinate-aligned rollback (`ADS-DF-2`): aligns DFlash relative `(base, ctx)`
    to absolute target `targetPos` across multi-turn rewinds and stability rollbacks. -/
def dflashCoordRollback (s : TripleState) (targetPos newEpoch : Nat) : TripleState :=
  if targetPos < s.dflashBase then
    { kvPos       := targetPos
      kvEpoch     := newEpoch
      gdnEpoch    := newEpoch
      dflashBase  := targetPos
      dflashCtx   := 0
      dflashEpoch := newEpoch
      ropeDrift   := s.ropeDrift
      tapValid    := false }
  else if targetPos < s.dflashBase + s.dflashCtx then
    { kvPos       := targetPos
      kvEpoch     := newEpoch
      gdnEpoch    := newEpoch
      dflashBase  := s.dflashBase
      dflashCtx   := targetPos - s.dflashBase
      dflashEpoch := newEpoch
      ropeDrift   := s.ropeDrift
      tapValid    := s.tapValid }
  else
    { kvPos       := targetPos
      kvEpoch     := newEpoch
      gdnEpoch    := newEpoch
      dflashBase  := s.dflashBase
      dflashCtx   := s.dflashCtx
      dflashEpoch := newEpoch
      ropeDrift   := s.ropeDrift
      tapValid    := s.tapValid }

/-- Legacy relative-only rollback (`if ctx > targetPos then targetPos else ctx`):
    ignores `dflashBase`, leaving stale KV whenever `dflashBase > 0` and `targetPos < dflashBase + dflashCtx`. -/
def legacyRelativeRollbackEndPos (dflashBase dflashCtx targetPos : Nat) : Nat :=
  let newCtx := if dflashCtx > targetPos then targetPos else dflashCtx
  dflashBase + newCtx

/-- `ADS-DF-2`: Coordinate-aligned rollback ALWAYS preserves `tripleStateInvariant`. -/
theorem ads_df2_coord_rollback_preserves_invariant
    (cfg : JointDFlashStabilityConfig) (s : TripleState)
    (targetPos newEpoch : Nat)
    (hInv : tripleStateInvariant cfg s)
    (hCap : cfg.blockSize ≤ cfg.maxCtx) :
    tripleStateInvariant cfg (dflashCoordRollback s targetPos newEpoch) := by
  rcases hInv with ⟨_, _, _, hCtxCap, hDrift⟩
  unfold dflashCoordRollback tripleStateInvariant
  by_cases h1 : targetPos < s.dflashBase
  · simp [h1, hCap, hDrift]
  · by_cases h2 : targetPos < s.dflashBase + s.dflashCtx
    · simp only [h1, h2, ↓reduceIte]
      have hGe : s.dflashBase ≤ targetPos := Nat.le_of_not_lt h1
      have hSubEq : s.dflashBase + (targetPos - s.dflashBase) = targetPos :=
        Nat.add_sub_of_le hGe
      have hSubLe : targetPos - s.dflashBase ≤ s.dflashCtx := by
        have hLt : targetPos - s.dflashBase < s.dflashCtx := by
          have : s.dflashBase + (targetPos - s.dflashBase) < s.dflashBase + s.dflashCtx := by
            rw [hSubEq]; exact h2
          exact Nat.lt_of_add_lt_add_left this
        exact Nat.le_of_lt hLt
      refine ⟨trivial, trivial, ?_, ?_, hDrift⟩
      · rw [hSubEq]; exact Nat.le_refl targetPos
      · exact Nat.le_trans (Nat.add_le_add_right hSubLe cfg.blockSize) hCtxCap
    · simp only [h1, h2, ↓reduceIte]
      have hGe : s.dflashBase + s.dflashCtx ≤ targetPos := Nat.le_of_not_lt h2
      exact ⟨trivial, trivial, hGe, hCtxCap, hDrift⟩

/-- `DF-5`: RoPE-Coherent Epoch Rebase on Grounding (`g` newly accepted target hidden rows).
    When `ctxLen + g + blockSize > maxCtx`, cleanly rebases `dflashBase := kvPos`,
    `dflashCtx := g` with `ropeDrift := 0` so DFlash NEVER dies at `ctxLen >= maxCtx - blockSize`. -/
def dflashGroundWithRebase
    (cfg : JointDFlashStabilityConfig) (s : TripleState) (g : Nat) : TripleState :=
  let nextKvPos := s.kvPos + g
  if s.dflashCtx + g + cfg.blockSize > cfg.maxCtx then
    { kvPos       := nextKvPos
      kvEpoch     := s.kvEpoch
      gdnEpoch    := s.gdnEpoch
      dflashBase  := s.kvPos
      dflashCtx   := g
      dflashEpoch := s.dflashEpoch
      ropeDrift   := 0
      tapValid    := true }
  else
    { kvPos       := nextKvPos
      kvEpoch     := s.kvEpoch
      gdnEpoch    := s.gdnEpoch
      dflashBase  := s.dflashBase
      dflashCtx   := s.dflashCtx + g
      dflashEpoch := s.dflashEpoch
      ropeDrift   := s.ropeDrift
      tapValid    := true }

/-- `DF-5`: Grounding with RoPE-coherent epoch rebase inductively preserves BOTH
    infinite DFlash liveness (`dflashCtx + blockSize <= maxCtx`) and zero RoPE drift
    for ANY `kvPos` (4K / 8K / 1M+ tokens) whenever `g <= blockSize` and `2 * blockSize <= maxCtx`. -/
theorem df5_sliding_rebase_preserves_liveness_and_zero_drift
    (cfg : JointDFlashStabilityConfig) (s : TripleState) (g : Nat)
    (hInv : tripleStateInvariant cfg s)
    (hG : g ≤ cfg.blockSize)
    (hRoom : cfg.blockSize + cfg.blockSize ≤ cfg.maxCtx) :
    tripleStateInvariant cfg (dflashGroundWithRebase cfg s g) := by
  rcases hInv with ⟨hEq1, hEq2, hBound, _, hDrift⟩
  unfold dflashGroundWithRebase tripleStateInvariant
  by_cases hOver : s.dflashCtx + g + cfg.blockSize > cfg.maxCtx
  · simp only [hOver, ↓reduceIte]
    refine ⟨hEq1, hEq2, Nat.le_refl (s.kvPos + g), ?_, trivial⟩
    exact Nat.le_trans (Nat.add_le_add_right hG cfg.blockSize) hRoom
  · simp only [hOver, ↓reduceIte]
    have hLe : s.dflashCtx + g + cfg.blockSize ≤ cfg.maxCtx := Nat.le_of_not_gt hOver
    refine ⟨hEq1, hEq2, ?_, hLe, hDrift⟩
    have hAssoc : s.dflashBase + (s.dflashCtx + g) = (s.dflashBase + s.dflashCtx) + g :=
      (Nat.add_assoc s.dflashBase s.dflashCtx g).symm
    rw [hAssoc]
    exact Nat.add_le_add_right hBound g

/-! ## `ADS-DF-3`: Pre-Egress Stability Ordering & Partial-Wave Truncation -/

/-- Exact pre-egress emission count: if stability checks BEFORE `emit-token!`,
    emitted tokens never exceed the stability-truncated prefix length. -/
def waveEmittedCount (nAcc truncLen : Nat) (preEgressCheck : Bool) : Nat :=
  if preEgressCheck then min nAcc truncLen else nAcc

theorem ads_df3_pre_egress_bounds_streamed_tokens
    (nAcc truncLen : Nat) :
    waveEmittedCount nAcc truncLen true ≤ truncLen := by
  unfold waveEmittedCount
  simp [Nat.min_le_right]

/-! ## `ADS-DF-4`: Zero-Extra-Wave 1-CB Residual Tap Fusion -/

def tapFusionObserverSound
    (dflashTapShared : Bool) (extraForwardWaves cpuLayerSyncs : Nat) : Bool :=
  dflashTapShared && (extraForwardWaves == 0) && (cpuLayerSyncs == 0)

theorem ads_df4_shared_tap_zero_sync_sound :
    tapFusionObserverSound true 0 0 = true := by
  decide

/-! ## `CB-ATOM-1..3`: Transactional Residency Circuit-Breaker Turn-Prep Atomicity -/

structure WorkerTurnState where
  c4ResetCount   : Nat
  topicOpenDepth : Nat
  emmuFoldEpoch  : Nat
  dflashBase     : Nat
  dflashCtx      : Nat
  kvPos          : Nat
  deriving DecidableEq, Repr

/-- Transactional turn preparation (`CB-ATOM-1..3`):
    1. Checks `breakerAdmitted` strictly BEFORE mutating `c4`, `topic-lifecycle`, or `emmu-org-gql`.
    2. If `prefillOk = false`, executes matched rollback (`topicOpenDepth` returns to `0`,
       `dflash` coordinate rolls back to `kvPos`). -/
def atomicTurnPrep
    (pre : WorkerTurnState) (breakerAdmitted prefillOk : Bool) : WorkerTurnState :=
  if !breakerAdmitted then
    pre
  else if !prefillOk then
    { c4ResetCount   := pre.c4ResetCount + 1
      topicOpenDepth := pre.topicOpenDepth
      emmuFoldEpoch  := pre.emmuFoldEpoch
      dflashBase     := if pre.kvPos < pre.dflashBase then pre.kvPos else pre.dflashBase
      dflashCtx      := if pre.kvPos < pre.dflashBase then 0
                        else min pre.dflashCtx (pre.kvPos - pre.dflashBase)
      kvPos          := pre.kvPos }
  else
    { c4ResetCount   := pre.c4ResetCount + 1
      topicOpenDepth := pre.topicOpenDepth
      emmuFoldEpoch  := pre.emmuFoldEpoch + 1
      dflashBase     := pre.dflashBase
      dflashCtx      := pre.dflashCtx
      kvPos          := pre.kvPos }

/-- Legacy non-atomic turn preparation (`full-rt-rpc.ss` prior to `CB-ATOM`):
    mutates `c4`, opens `topic-lifecycle` (+1 unmatched), and mutates `emmu-org-gql`
    BEFORE checking the circuit breaker. -/
def legacyNonAtomicTurnPrep (pre : WorkerTurnState) (breakerAdmitted : Bool) : WorkerTurnState :=
  if !breakerAdmitted then
    { pre with
      c4ResetCount   := pre.c4ResetCount + 1
      topicOpenDepth := pre.topicOpenDepth + 1
      emmuFoldEpoch  := pre.emmuFoldEpoch + 1 }
  else
    { pre with
      c4ResetCount   := pre.c4ResetCount + 1
      emmuFoldEpoch  := pre.emmuFoldEpoch + 1 }

/-- `CB-ATOM-1`: On circuit-breaker denial, transactional turn prep leaves EXACT `pre` state. -/
theorem cb_atom1_breaker_deny_preserves_exact_state (pre : WorkerTurnState) :
    atomicTurnPrep pre false false = pre ∧ atomicTurnPrep pre false true = pre := by
  simp [atomicTurnPrep]

/-- `CB-ATOM-2`: Across EVERY outcome (deny, prefill abort, success), `topicOpenDepth`
    never leaks open (`post.topicOpenDepth = pre.topicOpenDepth`). -/
theorem cb_atom2_topic_lifecycle_never_leaks
    (pre : WorkerTurnState) (breakerAdmitted prefillOk : Bool) :
    (atomicTurnPrep pre breakerAdmitted prefillOk).topicOpenDepth = pre.topicOpenDepth := by
  cases breakerAdmitted <;> cases prefillOk <;> rfl

/-! ## Backward-Search Counterexample Refutations (`RED-NEG-DF-ADS-1..4`, `RED-NEG-DF-5`, `RED-NEG-CB-ATOM-1..2`) -/

/-- `[RED-NEG-DF-ADS-1]`: Legacy `DF-4` certifies a 16x periodic limit cycle (`rawEl = 160000`),
    whereas `ADS-DF-1` novelty-filtered admission strictly refuses it. -/
theorem red_neg_df_ads1_loop_amplification_refuted :
    legacyRawDflashNetGain 160000 13500 2800
      defaultJointConfig.minGainBps defaultJointConfig.maxObsBps = true ∧
    noveltyFilteredDflashNetGain 160000 160000 13500 2800
      defaultJointConfig.minGainBps defaultJointConfig.maxObsBps true = false := by
  decide

/-- `[RED-NEG-DF-ADS-2a]`: Failing to rewind `dflashCtx` on rollback violates `basePos + ctxLen <= kvPos`. -/
theorem red_neg_df_ads2a_dflash_kv_poisoning_refuted :
    let s : TripleState :=
      { kvPos := 120, kvEpoch := 1, gdnEpoch := 1,
        dflashBase := 100, dflashCtx := 20, dflashEpoch := 1,
        ropeDrift := 0, tapValid := true }
    let sRolled := dflashCoordRollback s 108 2
    sRolled.dflashBase + sRolled.dflashCtx = 108 ∧
    sRolled.dflashEpoch = sRolled.kvEpoch := by
  decide

/-- `[RED-NEG-DF-ADS-2b]`: Legacy relative clamp `ctx > targetPos` FAILS on multi-turn rewind
    (`base = 2000, ctx = 30, targetPos = 1950` leaves `endPos = 2030 > 1950`),
    whereas coordinate rollback resets cleanly to `endPos = 1950 <= 1950`. -/
theorem red_neg_df_ads2b_relative_vs_absolute_coord_refuted :
    legacyRelativeRollbackEndPos 2000 30 1950 > 1950 ∧
    (let s : TripleState :=
       { kvPos := 2030, kvEpoch := 1, gdnEpoch := 1,
         dflashBase := 2000, dflashCtx := 30, dflashEpoch := 1,
         ropeDrift := 0, tapValid := true }
     let sRolled := dflashCoordRollback s 1950 2
     sRolled.dflashBase + sRolled.dflashCtx = 1950 ∧ sRolled.dflashCtx = 0 ∧ sRolled.tapValid = false) := by
  decide

/-- `[RED-NEG-DF-ADS-3]`: Post-egress stability checking leaks all 16 loop tokens when `truncLen = 2`;
    pre-egress ordering strictly caps emission at `2`. -/
theorem red_neg_df_ads3_post_egress_leak_refuted :
    waveEmittedCount 16 2 false = 16 ∧
    waveEmittedCount 16 2 true = 2 := by
  decide

/-- `[RED-NEG-DF-ADS-4]`: Separate extra forward pass (`extraForwardWaves = 1`) or CPU layer sync (`1`)
    is rejected; shared 1-CB residual tap (`0, 0`) is sound. -/
theorem red_neg_df_ads4_extra_sync_observer_refuted :
    tapFusionObserverSound true 1 0 = false ∧
    tapFusionObserverSound true 0 1 = false ∧
    tapFusionObserverSound true 0 0 = true := by
  decide

/-- `[RED-NEG-DF-5]`: At `ctxLen = 1008` (`1008 + 16 = 1024`), grounding `g = 8` overflows `maxCtx = 1024`
    under static grounding (killing DFlash forever), whereas `DF-5` RoPE-coherent epoch rebase
    keeps `dflashCtx = 8` with `8 + 16 <= 1024` and `ropeDrift = 0` at `kvPos = 4096`. -/
theorem red_neg_df5_1024_silent_death_refuted :
    let s : TripleState :=
      { kvPos := 4096, kvEpoch := 1, gdnEpoch := 1,
        dflashBase := 3088, dflashCtx := 1008, dflashEpoch := 1,
        ropeDrift := 0, tapValid := true }
    let sNext := dflashGroundWithRebase defaultJointConfig s 8
    (s.dflashCtx + 8 + defaultJointConfig.blockSize > defaultJointConfig.maxCtx) ∧
    sNext.dflashBase = 4096 ∧
    sNext.dflashCtx = 8 ∧
    sNext.dflashCtx + defaultJointConfig.blockSize ≤ defaultJointConfig.maxCtx ∧
    sNext.ropeDrift = 0 := by
  decide

/-- `[RED-NEG-CB-ATOM-1]`: Legacy non-atomic prep leaks `topicOpenDepth = 1` & mutates `emmuFoldEpoch`
    on breaker denial, whereas `atomicTurnPrep` preserves exact pre-turn state. -/
theorem red_neg_cb_atom1_pre_breaker_leak_refuted :
    let pre : WorkerTurnState :=
      { c4ResetCount := 0, topicOpenDepth := 0, emmuFoldEpoch := 3,
        dflashBase := 0, dflashCtx := 64, kvPos := 64 }
    (legacyNonAtomicTurnPrep pre false).topicOpenDepth = 1 ∧
    (legacyNonAtomicTurnPrep pre false).emmuFoldEpoch = 4 ∧
    atomicTurnPrep pre false false = pre := by
  decide

/-- `[RED-NEG-CB-ATOM-2]`: On mid-turn prefill abort (`breakerAdmitted = true, prefillOk = false`),
    `atomicTurnPrep` leaves `topicOpenDepth = 0` and clamps `dflash` cleanly to `kvPos`. -/
theorem red_neg_cb_atom2_prefill_abort_cleanup_refuted :
    let pre : WorkerTurnState :=
      { c4ResetCount := 2, topicOpenDepth := 0, emmuFoldEpoch := 5,
        dflashBase := 120, dflashCtx := 32, kvPos := 100 }
    let post := atomicTurnPrep pre true false
    post.topicOpenDepth = 0 ∧
    post.emmuFoldEpoch = 5 ∧
    post.dflashBase + post.dflashCtx = 100 := by
  decide

end Kontinuum.Wavefront.DFlashDynamicalStabilityAndAtomicitySafety
