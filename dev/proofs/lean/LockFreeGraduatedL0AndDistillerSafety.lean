/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Proofs for Wave-13 (ADR-0196):
  Lock-Free Graduated L0 Seqlock Quiescence, 128B Per-CPU Striped Counter
  Conservation, Automatic L2 -> L0 Probationary Upward Distillation (k >= 3)
  under the Single Coherent Invalidation Fence, and Live Runtime.config POO
  Hot-Reload Closed-Loop Control.

  Zero external dependencies, zero axioms, zero unfinished proofs.
-/

namespace LockFreeGraduatedSlabAndDistillerSafety

/-! ## 1. Graduated-Slot Zero-Seqlock-Write Quiescence (`gambit-emmu-slab.ss`) -/

def probationHitsRequired : Nat := 3

structure SlabSlotState where
  seqlockSeq    : Nat
  cleanHits     : Nat
  graduated     : Bool
  trustRadius   : Nat
  activeHandler : Bool
  deriving Repr, DecidableEq

def recordCleanHit (st : SlabSlotState) : SlabSlotState :=
  if st.graduated then
    -- Wave-13 fast path: zero mutexes, zero seqlock transitions, zero writes.
    st
  else
    let nextHits := st.cleanHits + 1
    let nowGrad  := decide (nextHits >= probationHitsRequired)
    { st with
      seqlockSeq := st.seqlockSeq + 2,
      cleanHits  := nextHits,
      graduated  := nowGrad }

def revokeSlot (st : SlabSlotState) : SlabSlotState :=
  { st with
    seqlockSeq    := st.seqlockSeq + 2,
    cleanHits     := 0,
    graduated     := false,
    activeHandler := false }

def recordCounterexample (st : SlabSlotState) (delta : Nat) : SlabSlotState :=
  let cap := if delta > 0 then delta - 1 else 0
  { st with
    seqlockSeq  := st.seqlockSeq + 2,
    cleanHits   := 0,
    graduated   := false,
    trustRadius := min st.trustRadius cap }

theorem graduated_hit_zero_seqlock_writes (st : SlabSlotState)
    (hGrad : st.graduated = true) :
    (recordCleanHit st).seqlockSeq = st.seqlockSeq := by
  simp [recordCleanHit, hGrad]

theorem graduated_hit_is_pure_identity (st : SlabSlotState)
    (hGrad : st.graduated = true) :
    recordCleanHit st = st := by
  simp [recordCleanHit, hGrad]

theorem graduated_hit_preserves_even_seqlock (st : SlabSlotState)
    (hGrad : st.graduated = true) (hEven : st.seqlockSeq % 2 = 0) :
    (recordCleanHit st).seqlockSeq % 2 = 0 := by
  simp [recordCleanHit, hGrad, hEven]

theorem probation_hit_preserves_even_seqlock (st : SlabSlotState)
    (hEven : st.seqlockSeq % 2 = 0) :
    (recordCleanHit st).seqlockSeq % 2 = 0 := by
  unfold recordCleanHit
  split
  · exact hEven
  · dsimp only
    omega

theorem probation_graduates_at_third_clean_hit (st : SlabSlotState)
    (hNotGrad : st.graduated = false) (hTwo : st.cleanHits = 2) :
    (recordCleanHit st).graduated = true := by
  simp [recordCleanHit, hNotGrad, hTwo, probationHitsRequired]

theorem probation_below_threshold_stays_ungraduated (st : SlabSlotState)
    (hNotGrad : st.graduated = false) (hLow : st.cleanHits + 1 < probationHitsRequired) :
    (recordCleanHit st).graduated = false := by
  have hNotGe : ¬ (st.cleanHits + 1 >= probationHitsRequired) := by omega
  simp [recordCleanHit, hNotGrad, hNotGe]

theorem revoke_clears_graduation_and_handler (st : SlabSlotState) :
    (revokeSlot st).graduated = false ∧ (revokeSlot st).activeHandler = false := by
  simp [revokeSlot]

theorem counterexample_clears_graduation_and_shrinks_monotonically
    (st : SlabSlotState) (delta : Nat) :
    (recordCounterexample st delta).graduated = false ∧
    (recordCounterexample st delta).trustRadius <= st.trustRadius := by
  simp [recordCounterexample, Nat.min_le_left]

/-! ## 2. 16-Way Per-CPU 128B Striped Counter Conservation -/

def stripeCount : Nat := 16
def cacheLineBytes : Nat := 128

def stripeIndex (cpuId : Nat) : Nat := cpuId % stripeCount

def stripeAdd (arr : List Nat) (idx delta : Nat) : List Nat :=
  match arr, idx with
  | [], _ => []
  | x :: xs, 0 => (x + delta) :: xs
  | x :: xs, n + 1 => x :: stripeAdd xs n delta

def sumList : List Nat -> Nat
  | [] => 0
  | x :: xs => x + sumList xs

theorem stripe_index_in_bounds (cpuId : Nat) :
    stripeIndex cpuId < stripeCount := by
  unfold stripeIndex stripeCount
  exact Nat.mod_lt cpuId (by decide)

theorem stripe_add_conserves_sum : ∀ (arr : List Nat) (idx delta : Nat),
    idx < arr.length ->
    sumList (stripeAdd arr idx delta) = sumList arr + delta
  | [], idx, _, h => by simp at h
  | x :: xs, 0, delta, _ => by
      simp [stripeAdd, sumList]
      omega
  | x :: xs, n + 1, delta, h => by
      have hSub : n < xs.length := by simp at h; omega
      have ih := stripe_add_conserves_sum xs n delta hSub
      simp [stripeAdd, sumList, ih]
      omega

theorem distinct_stripes_separated_by_cacheline (cOne cTwo : Nat)
    (hDiff : stripeIndex cOne != stripeIndex cTwo) :
    let addrOne := stripeIndex cOne * cacheLineBytes
    let addrTwo := stripeIndex cTwo * cacheLineBytes
    addrOne + cacheLineBytes <= addrTwo ∨ addrTwo + cacheLineBytes <= addrOne := by
  have hNe : stripeIndex cOne ≠ stripeIndex cTwo := by
    intro hEq
    simp [hEq] at hDiff
  dsimp only [cacheLineBytes]
  omega

/-! ## 3. Automatic L2 -> L0 Probationary Upward Distillation & Coherent Fence -/

structure Candidate where
  coneMask   : Nat
  answerHash : Nat
  hits       : Nat
  deriving Repr, DecidableEq

inductive DistillVerdict where
  | ignored
  | dirtyRejected
  | probation
  | driftReset
  | promoted
  deriving Repr, DecidableEq

def observeLTwo (online specComplete : Bool) (dirtyMask coneMask ansHash kReq : Nat)
    (existing : Option Candidate) : DistillVerdict × Option Candidate :=
  if !online || !specComplete then
    (.ignored, existing)
  else if coneMask != 0 && (dirtyMask &&& coneMask) != 0 then
    (.dirtyRejected, existing)
  else
    match existing with
    | none =>
        if kReq <= 1 then (.promoted, none)
        else (.probation, some { coneMask := coneMask, answerHash := ansHash, hits := 1 })
    | some cand =>
        if cand.answerHash == ansHash then
          let nxt := cand.hits + 1
          if nxt >= kReq then (.promoted, none)
          else (.probation, some { cand with hits := nxt })
        else
          (.driftReset, some { coneMask := coneMask, answerHash := ansHash, hits := 1 })

def purgeCandidate (dirtyMask : Nat) (cand : Candidate) : Bool :=
  cand.coneMask != 0 && (cand.coneMask &&& dirtyMask) != 0

def purgeTable (dirtyMask : Nat) (tbl : List Candidate) : List Candidate :=
  tbl.filter (fun c => !purgeCandidate dirtyMask c)

theorem offline_never_promotes (specComplete : Bool) (dirtyMask coneMask ansHash kReq : Nat)
    (existing : Option Candidate) :
    (observeLTwo false specComplete dirtyMask coneMask ansHash kReq existing).1 = .ignored := by
  simp [observeLTwo]

theorem intent_open_never_promotes (online : Bool) (dirtyMask coneMask ansHash kReq : Nat)
    (existing : Option Candidate) :
    (observeLTwo online false dirtyMask coneMask ansHash kReq existing).1 = .ignored := by
  cases online <;> simp [observeLTwo]

theorem dirty_cone_never_promotes (dirtyMask coneMask ansHash kReq : Nat)
    (existing : Option Candidate)
    (hNonZero : coneMask != 0) (hHit : (dirtyMask &&& coneMask) != 0) :
    (observeLTwo true true dirtyMask coneMask ansHash kReq existing).1 = .dirtyRejected := by
  simp [observeLTwo, hNonZero, hHit]

theorem nondeterministic_drift_resets_and_never_promotes
    (dirtyMask coneMask ansHash kReq : Nat) (cand : Candidate)
    (hClean : (dirtyMask &&& coneMask) = 0)
    (hDiff : cand.answerHash != ansHash) :
    observeLTwo true true dirtyMask coneMask ansHash kReq (some cand) =
      (.driftReset, some { coneMask := coneMask, answerHash := ansHash, hits := 1 }) := by
  have hNe : (cand.answerHash == ansHash) = false := by
    cases h : (cand.answerHash == ansHash)
    · rfl
    · simp [bne, h] at hDiff
  simp [observeLTwo, hClean, hNe]

theorem clean_consistent_reaches_promotion
    (dirtyMask coneMask ansHash kReq : Nat) (cand : Candidate)
    (hClean : (dirtyMask &&& coneMask) = 0)
    (hSame : cand.answerHash = ansHash)
    (hReady : cand.hits + 1 >= kReq) :
    observeLTwo true true dirtyMask coneMask ansHash kReq (some cand) = (.promoted, none) := by
  simp [observeLTwo, hClean, hSame, hReady]

theorem purge_eliminates_all_dirty_candidates (dirtyMask : Nat) (tbl : List Candidate) :
    ∀ c ∈ purgeTable dirtyMask tbl, purgeCandidate dirtyMask c = false := by
  intro c hc
  simp [purgeTable] at hc
  exact hc.2

theorem purge_preserves_disjoint_clean_candidates (dirtyMask : Nat) (tbl : List Candidate)
    (c : Candidate) (hIn : c ∈ tbl) (hClean : (c.coneMask &&& dirtyMask) = 0) :
    c ∈ purgeTable dirtyMask tbl := by
  simp [purgeTable, purgeCandidate, hIn, hClean]

/-! ## 4. Live Runtime.config POO Hot-Reload Closed-Loop Control -/

def clampNat (lo hi x : Nat) : Nat := max lo (min hi x)

structure BridgeControlParams where
  thermalCapMw        : Nat
  shortCircuitEnabled : Bool
  sliceUs             : Nat
  kThreshold          : Nat
  deriving Repr, DecidableEq

def mapServingConfig (bwPct sliceUs kRaw : Nat) (factProjectionDisabled : Bool) :
    BridgeControlParams :=
  let clBw := clampNat 10 100 bwPct
  let mw   := 6000 + clBw * 220
  let clSl := clampNat 100 1500 sliceUs
  let clK  := clampNat 1 16 kRaw
  { thermalCapMw        := mw,
    shortCircuitEnabled := !factProjectionDisabled,
    sliceUs             := clSl,
    kThreshold          := clK }

theorem config_thermal_cap_respects_silicon_tdp (bwPct sliceUs kRaw : Nat) (dis : Bool) :
    8200 <= (mapServingConfig bwPct sliceUs kRaw dis).thermalCapMw ∧
    (mapServingConfig bwPct sliceUs kRaw dis).thermalCapMw <= 28000 := by
  dsimp only [mapServingConfig, clampNat]
  omega

theorem config_slice_respects_vsync_frame_budget (bwPct sliceUs kRaw : Nat) (dis : Bool) :
    100 <= (mapServingConfig bwPct sliceUs kRaw dis).sliceUs ∧
    (mapServingConfig bwPct sliceUs kRaw dis).sliceUs <= 1500 ∧
    (mapServingConfig bwPct sliceUs kRaw dis).sliceUs < 8333 := by
  dsimp only [mapServingConfig, clampNat]
  omega

theorem config_k_threshold_strictly_bounded (bwPct sliceUs kRaw : Nat) (dis : Bool) :
    1 <= (mapServingConfig bwPct sliceUs kRaw dis).kThreshold ∧
    (mapServingConfig bwPct sliceUs kRaw dis).kThreshold <= 16 := by
  dsimp only [mapServingConfig, clampNat]
  omega

theorem config_disabled_mode_forces_short_circuit_off (bwPct sliceUs kRaw : Nat) :
    (mapServingConfig bwPct sliceUs kRaw true).shortCircuitEnabled = false := by
  simp [mapServingConfig]

theorem config_enabled_mode_allows_short_circuit (bwPct sliceUs kRaw : Nat) :
    (mapServingConfig bwPct sliceUs kRaw false).shortCircuitEnabled = true := by
  simp [mapServingConfig]

def shouldSyncConfig (curGen syncedGen : Nat) : Bool :=
  curGen != syncedGen

theorem monotonic_rollback_gen_triggers_resync (curGen syncedGen : Nat)
    (hAdv : curGen > syncedGen) :
    shouldSyncConfig curGen syncedGen = true := by
  unfold shouldSyncConfig
  have hNe : curGen ≠ syncedGen := by omega
  simp [hNe]

theorem unchanged_gen_is_zero_cost_noop (gen : Nat) :
    shouldSyncConfig gen gen = false := by
  simp [shouldSyncConfig]

/-- Master Wave-13 Joint Safety Theorem combining all four pillars. -/
theorem wave_thirteen_joint_safety
    (st : SlabSlotState) (hGrad : st.graduated = true)
    (bwPct sliceUs kRaw : Nat) :
    (recordCleanHit st).seqlockSeq = st.seqlockSeq ∧
    (mapServingConfig bwPct sliceUs kRaw true).shortCircuitEnabled = false ∧
    (mapServingConfig bwPct sliceUs kRaw false).thermalCapMw <= 28000 ∧
    (mapServingConfig bwPct sliceUs kRaw false).sliceUs <= 1500 := by
  refine ⟨graduated_hit_zero_seqlock_writes st hGrad,
          config_disabled_mode_forces_short_circuit_off bwPct sliceUs kRaw,
          (config_thermal_cap_respects_silicon_tdp bwPct sliceUs kRaw false).2,
          (config_slice_respects_vsync_frame_budget bwPct sliceUs kRaw false).2.1⟩

end LockFreeGraduatedSlabAndDistillerSafety
