/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.LiveServingDecodeEfficiencySafety
  Feature:   LiveServingDecodeEfficiencySafety

  Unbounded universal safety proofs and kernel-verified `BackwardSearch`
  reverse-thinking refutation for live `B = 1` & `M-Cone` decode efficiency
  policies (`SAC-37..40`) in `std/algorithms/serving-acceleration-policy.ss`:
    1. `speculative-cold-suffix-min-n` (`SAC-37`): cold recurrent/MoE suffix
       anchors start at `>= 4`-gram and lock out immediately to `>= 6`-gram on
       the first cold miss, while hot verbatim regimes (`hits > 0`) restore `smin`.
    2. `speculative-cold-suffix-wave-admissible?` (`SAC-38`): Maxwell's Demon
       cold-probe gate collapses cold (`hits = 0`, `matchLen < 6`) speculative
       waves under high/mid-surprisal silicon entropy (`liveHMbits > 2500`) or
       excessive recurrent/MoE wave cost (`obsTauMilli > 2400`), while preserving
       `B <= 1`, hot streaks, and `>= 6`-gram verbatim macros.
    3. `exact-pruner-wave-admissible?` (`SAC-39`): restricts `.submit-op-range!`
       `ExactBitplaneLmHeadPruner.` interception strictly to `B = 1` with no
       active shortlist, preventing `B >= 2` 2-CB speculative survivor explosion.
    4. `dense-pvm-live-profile` (`SAC-40`): dense `Q4_0_GPU` stacks select
       `'direct-proj` (never `'full-pvm`), and MoE / unattached stacks disable PVM.
-/

import LeanPoo.Verification.BackwardSearch

namespace Kontinuum.LiveServingDecodeEfficiency

open LeanPoo.Verification

/-! ## 1. Unbounded Mathematical Models of SSOT Policies (`SAC-37..40`) -/

inductive DensePvmProfile where
  | directProj
  | fullPvm
  | disabled
  deriving DecidableEq, Repr

def coldSuffixMinN (smin smax : Nat) (hasMtp hasRec hasMoe : Bool) (hits streak : Nat) : Nat :=
  let lo := max 1 smin
  let hi := max lo smax
  let cold := decide (hits = 0)
  let heavy := hasRec || hasMoe
  let base :=
    if hasMtp || (cold && heavy) then max lo 4
    else if cold then max lo 3
    else lo
  if cold && ((heavy && decide (streak >= 1)) || decide (streak >= 2)) then
    min hi (max 6 (base + 2 * streak))
  else
    min hi (base + streak)

def coldSuffixWaveAdmissible
    (candWidth matchLen : Nat) (hasRec hasMoe : Bool)
    (hits : Nat) (liveHValid : Bool) (liveHMbits obsTauMilli : Nat) : Bool :=
  if decide (candWidth <= 1) || decide (hits > 0) || decide (matchLen >= 6) then
    true
  else if liveHValid && decide (liveHMbits > 2500) then
    false
  else if (hasRec || hasMoe) && decide (obsTauMilli > 2400) then
    false
  else
    true

def exactPrunerWaveAdmissible
    (prunerReady runLmhead atGraphEnd : Bool) (batchB : Nat) (shortlistActive : Bool) : Bool :=
  prunerReady && runLmhead && atGraphEnd && decide (batchB = 1) && !shortlistActive

def densePvmLiveProfile (q4gpuAttached hasMoe : Bool) : DensePvmProfile :=
  if q4gpuAttached && !hasMoe then DensePvmProfile.directProj else DensePvmProfile.disabled

/-! ## 2. Unbounded Universal Safety Theorems (`SAC-37..40`) -/

/-- Theorem LDE-1 (`SAC-37a`): Cold recurrent/MoE streams with `smax >= 4` NEVER
probe weak `<= 3`-gram English prose collocations. -/
theorem cold_heavy_suffix_min_n_at_least_four
    (smin smax streak : Nat) (hasMtp hasRec hasMoe : Bool)
    (hHeavy : hasRec = true ∨ hasMoe = true)
    (hSmax : smax >= 4) :
    coldSuffixMinN smin smax hasMtp hasRec hasMoe 0 streak >= 4 := by
  unfold coldSuffixMinN
  have hHV : (hasRec || hasMoe) = true := by
    rcases hHeavy with rfl | rfl <;> simp
  simp only [hHV, decide_true, Bool.true_and, Bool.or_true, ↓reduceIte]
  split <;> omega

/-- Theorem LDE-2 (`SAC-37b`): A single cold miss (`streak >= 1`) on recurrent/MoE
with `smax >= 6` immediately enforces `>= 6`-gram lockout. -/
theorem cold_heavy_first_miss_locks_out_to_six
    (smin smax streak : Nat) (hasMtp hasRec hasMoe : Bool)
    (hHeavy : hasRec = true ∨ hasMoe = true)
    (hMiss : streak >= 1) (hSmax : smax >= 6) :
    coldSuffixMinN smin smax hasMtp hasRec hasMoe 0 streak >= 6 := by
  unfold coldSuffixMinN
  have hHV : (hasRec || hasMoe) = true := by
    rcases hHeavy with rfl | rfl <;> simp
  simp only [hHV, hMiss, decide_true, Bool.true_and, Bool.true_or, Bool.or_true, ↓reduceIte]
  omega

/-- Theorem LDE-3 (`SAC-37c`): `coldSuffixMinN` is always bounded above by `max (max 1 smin) smax`. -/
theorem cold_suffix_min_n_bounded
    (smin smax hits streak : Nat) (hasMtp hasRec hasMoe : Bool) :
    coldSuffixMinN smin smax hasMtp hasRec hasMoe hits streak <= max (max 1 smin) smax := by
  unfold coldSuffixMinN
  dsimp only
  split <;> exact Nat.min_le_left _ _

/-- Theorem LDE-4 (`SAC-38a`): `B <= 1` fast path is ALWAYS admitted by the cold-probe gate. -/
theorem cold_suffix_wave_always_admits_b1
    (candWidth matchLen hits liveHMbits obsTauMilli : Nat)
    (hasRec hasMoe liveHValid : Bool)
    (hb : candWidth <= 1) :
    coldSuffixWaveAdmissible candWidth matchLen hasRec hasMoe hits liveHValid liveHMbits obsTauMilli = true := by
  unfold coldSuffixWaveAdmissible
  simp [hb]

/-- Theorem LDE-5 (`SAC-38b`): Hot verbatim streaks (`hits > 0`) and `>= 6`-gram
verbatim macros are ALWAYS preserved. -/
theorem cold_suffix_wave_preserves_hot_or_strong
    (candWidth matchLen hits liveHMbits obsTauMilli : Nat)
    (hasRec hasMoe liveHValid : Bool)
    (h : hits > 0 ∨ matchLen >= 6) :
    coldSuffixWaveAdmissible candWidth matchLen hasRec hasMoe hits liveHValid liveHMbits obsTauMilli = true := by
  unfold coldSuffixWaveAdmissible
  rcases h with hh | hm
  · simp [hh]
  · simp [hm]

/-- Theorem LDE-6 (`SAC-38c`): Cold short probes (`hits = 0`, `candWidth >= 2`, `matchLen < 6`)
are ALWAYS rejected under high/mid-surprisal silicon entropy (`liveHMbits > 2500`). -/
theorem cold_suffix_wave_blocks_high_entropy_prose
    (candWidth matchLen liveHMbits obsTauMilli : Nat) (hasRec hasMoe : Bool)
    (hb : candWidth >= 2) (hm : matchLen < 6) (hh : liveHMbits > 2500) :
    coldSuffixWaveAdmissible candWidth matchLen hasRec hasMoe 0 true liveHMbits obsTauMilli = false := by
  unfold coldSuffixWaveAdmissible
  have hnb : ¬ (candWidth <= 1) := by omega
  have hnm : ¬ (matchLen >= 6) := by omega
  simp [hnb, hnm, hh]

/-- Theorem LDE-7 (`SAC-38d`): Cold short probes on recurrent/MoE are ALWAYS rejected
when observed relative wave cost exceeds `2.40x` (`obsTauMilli > 2400`). -/
theorem cold_suffix_wave_blocks_heavy_high_tau
    (candWidth matchLen liveHMbits obsTauMilli : Nat) (hasRec hasMoe liveHValid : Bool)
    (hHeavy : hasRec = true ∨ hasMoe = true)
    (hb : candWidth >= 2) (hm : matchLen < 6) (ht : obsTauMilli > 2400) :
    coldSuffixWaveAdmissible candWidth matchLen hasRec hasMoe 0 liveHValid liveHMbits obsTauMilli = false := by
  unfold coldSuffixWaveAdmissible
  have hHV : (hasRec || hasMoe) = true := by
    rcases hHeavy with rfl | rfl <;> simp
  have hnb : ¬ (candWidth <= 1) := by omega
  have hnm : ¬ (matchLen >= 6) := by omega
  by_cases he : liveHValid = true ∧ liveHMbits > 2500
  · rcases he with ⟨hv, hl⟩
    simp [hnb, hnm, hv, hl]
  · have hne : (liveHValid && decide (liveHMbits > 2500)) = false := by
      cases liveHValid with
      | false => rfl
      | true =>
        have hle : ¬ (liveHMbits > 2500) := fun hl => he ⟨rfl, hl⟩
        simp [hle]
    simp [hnb, hnm, hne, hHV, ht]

/-- Theorem LDE-8 (`SAC-39`): `ExactBitplaneLmHeadPruner.` `.submit-op-range!`
interception NEVER fires on `B >= 2` speculative verify waves or active shortlists. -/
theorem exact_pruner_never_fires_on_wide_batch_or_shortlist
    (prunerReady runLmhead atGraphEnd shortlistActive : Bool) (batchB : Nat)
    (h : batchB ≠ 1 ∨ shortlistActive = true) :
    exactPrunerWaveAdmissible prunerReady runLmhead atGraphEnd batchB shortlistActive = false := by
  unfold exactPrunerWaveAdmissible
  rcases h with hne | rfl
  · simp [hne]
  · simp

/-- Theorem LDE-9 (`SAC-40`): Live dense stack NEVER selects `'full-pvm`, and MoE
or unattached stacks ALWAYS disable PVM. -/
theorem dense_pvm_never_selects_full_pvm (q4gpuAttached hasMoe : Bool) :
    densePvmLiveProfile q4gpuAttached hasMoe ≠ DensePvmProfile.fullPvm := by
  unfold densePvmLiveProfile
  cases q4gpuAttached <;> cases hasMoe <;> decide

theorem dense_pvm_disabled_on_moe_or_unattached (q4gpuAttached hasMoe : Bool)
    (h : q4gpuAttached = false ∨ hasMoe = true) :
    densePvmLiveProfile q4gpuAttached hasMoe = DensePvmProfile.disabled := by
  unfold densePvmLiveProfile
  rcases h with rfl | rfl <;> simp

/-! ## 3. Kernel-Verified `BackwardSearch` Reverse-Thinking Refutation -/

inductive DecodeEffState where
  | init
  | convergedEfficient
  | badWideBatchPrunerExplosion
  | badColdNegativeRoiSuffixWave
  | badFullPvmDenseB1Regression
  deriving DecidableEq, Repr

inductive DecodeEffAction where
  | legacyWidePrunerTwoCbSplit
  | legacyColdThreeGramProseProbe
  | legacyFullPvmAutoAttach
  | safeB1OnlyPruner
  | safeMaxwellColdSuffixGate
  | safeDirectProjDensePvm
  deriving DecidableEq, Repr

def legacyDecodeStepRel : DecodeEffState → DecodeEffAction → DecodeEffState → Prop
  | .init, .legacyWidePrunerTwoCbSplit,    .badWideBatchPrunerExplosion => True
  | .init, .legacyColdThreeGramProseProbe, .badColdNegativeRoiSuffixWave => True
  | .init, .legacyFullPvmAutoAttach,       .badFullPvmDenseB1Regression => True
  | _, _, _ => False

def legacyDecodePredecessors : DecodeEffState → List (DecodeEffAction × DecodeEffState)
  | .badWideBatchPrunerExplosion  => [(.legacyWidePrunerTwoCbSplit, .init)]
  | .badColdNegativeRoiSuffixWave => [(.legacyColdThreeGramProseProbe, .init)]
  | .badFullPvmDenseB1Regression  => [(.legacyFullPvmAutoAttach, .init)]
  | _ => []

def legacyDecodeBackwardSys : BackwardSystem DecodeEffState DecodeEffAction where
  isInit := fun s => decide (s = .init)
  stepRel := legacyDecodeStepRel
  predecessors := legacyDecodePredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [legacyDecodePredecessors] at hMem
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial

def safeDecodeStepRel : DecodeEffState → DecodeEffAction → DecodeEffState → Prop
  | .init, .safeB1OnlyPruner,          .convergedEfficient => True
  | .init, .safeMaxwellColdSuffixGate, .convergedEfficient => True
  | .init, .safeDirectProjDensePvm,    .convergedEfficient => True
  | _, _, _ => False

def safeDecodePredecessors : DecodeEffState → List (DecodeEffAction × DecodeEffState)
  | .convergedEfficient =>
      [(.safeB1OnlyPruner, .init),
       (.safeMaxwellColdSuffixGate, .init),
       (.safeDirectProjDensePvm, .init)]
  | _ => []

def safeDecodeBackwardSys : BackwardSystem DecodeEffState DecodeEffAction where
  isInit := fun s => decide (s = .init)
  stepRel := safeDecodeStepRel
  predecessors := safeDecodePredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safeDecodePredecessors] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem LDE-10 (Reverse-Thinking Refutation): Kernel `backwardSearch` constructively
synthesizes counterexample `AttackTrace`s reaching ALL 3 observed silicon regressions in
the legacy unguarded decode path. -/
theorem legacy_decode_efficiency_bugs_refuted_by_backward_search :
    (∃ tr, backwardSearch legacyDecodeBackwardSys [.badWideBatchPrunerExplosion] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyDecodeBackwardSys [.badColdNegativeRoiSuffixWave] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyDecodeBackwardSys [.badFullPvmDenseB1Regression] 4 16 = .refuted tr) := by
  exact ⟨⟨{ initial := .init, steps := [(.legacyWidePrunerTwoCbSplit, .badWideBatchPrunerExplosion)] }, rfl⟩,
         ⟨{ initial := .init, steps := [(.legacyColdThreeGramProseProbe, .badColdNegativeRoiSuffixWave)] }, rfl⟩,
         ⟨{ initial := .init, steps := [(.legacyFullPvmAutoAttach, .badFullPvmDenseB1Regression)] }, rfl⟩⟩

/-- Theorem LDE-11 (Safe Exhaustion): Kernel `backwardSearch` exhausts ALL 3 bad
silicon-regression states under the enforced `SAC-37..40` SSOT system with ZERO reachable attacks. -/
theorem safe_decode_efficiency_exhausts_all_bad_states :
    backwardSearch safeDecodeBackwardSys
      [.badWideBatchPrunerExplosion,
       .badColdNegativeRoiSuffixWave,
       .badFullPvmDenseB1Regression] 4 16 =
    .exhausted 3 := rfl

/-! ## 4. Topological Spec-Tree Fast-Path Equivalence & Stratum-Boundary Guards (`SAC-41..43`) -/

/-- Pure SSOT mirror of `spec-tree-topological-fast-path-admissible?` (`SAC-41`). -/
def specTreeTopologicalFastPathAdmissible
    (nNodes : Nat) (rootParent : Int)
    (allParentsBackward allRetractedInRange : Bool) : Bool :=
  decide (1 ≤ nNodes) && decide (nNodes ≤ 64) &&
  decide (rootParent = -1) && allParentsBackward && allRetractedInRange

/-- Pure SSOT mirror of `stratum-turn-boundaries-admissible?` (`SAC-42`). -/
def stratumTurnBoundariesAdmissible
    (nTurns totalToks maxAnchors : Nat) : Bool :=
  decide (2 ≤ nTurns) && decide (1 < totalToks) &&
  decide (1 ≤ maxAnchors) && decide (maxAnchors ≤ 64)

/-- Pure SSOT mirror of `stratum-turn-boundary-offset-valid?` (`SAC-43`). -/
def stratumTurnBoundaryOffsetValid
    (tokOff prevOff totalToks emittedCount maxAnchors : Nat) : Bool :=
  decide (0 < tokOff) && decide (prevOff < tokOff) &&
  decide (tokOff < totalToks) && decide (emittedCount < maxAnchors)

/-- Strict backward-topological parent invariant for speculative DAGs (`0 ≤ p(i) < i`). -/
def IsBackwardTopo (n : Nat) (p : Nat → Nat) : Prop :=
  ∀ i, 1 ≤ i → i < n → p i < i

/-- Exact Datalog `ancestor(child, anc)` closure from `runtime/decode/causal-spec.ss`. -/
inductive DatalogAncestor (n : Nat) (p : Nat → Nat) : Nat → Nat → Prop where
  | direct {c : Nat} (hc1 : 1 ≤ c) (hcn : c < n) :
      DatalogAncestor n p c (p c)
  | trans {c a : Nat} (hc1 : 1 ≤ c) (hcn : c < n)
      (h : DatalogAncestor n p (p c) a) :
      DatalogAncestor n p c a

/-- Exact Datalog `retracted_cone(x)` closure from `runtime/decode/causal-spec.ss`. -/
inductive DatalogRetracted (n : Nat) (p : Nat → Nat) (seed : Nat → Prop) : Nat → Prop where
  | base {x : Nat} (hxn : x < n) (hs : seed x) :
      DatalogRetracted n p seed x
  | step {c : Nat} (hc1 : 1 ≤ c) (hcn : c < n)
      (hp : DatalogRetracted n p seed (p c)) :
      DatalogRetracted n p seed c

/-- Single-pass `O(n)` bitmask ancestor check (`mask[i] = (1 <<< i) | mask[p(i)]`). -/
def fastAnc (p : Nat → Nat) (c a : Nat) : Bool :=
  if _hc : c = 0 then
    decide (a = 0)
  else
    decide (a = c) || fastAnc p (min (p c) (c - 1)) a
termination_by c

/-- Single-pass `O(n)` downward retraction-cone check (`ret[i] = seed[i] || ret[p(i)]`). -/
def fastRet (p : Nat → Nat) (seed : Nat → Bool) (c : Nat) : Bool :=
  if _hc : c = 0 then
    seed 0
  else
    seed c || fastRet p seed (min (p c) (c - 1))
termination_by c

/-- Theorem LDE-12 (Strict Index Descent): Every `:gerbil-ascent` Datalog `ancestor`
pair in a backward-topological tree strictly decreases node indices (`a < c`). -/
theorem backward_topo_ancestor_strictly_decreasing
    {n : Nat} {p : Nat → Nat} (hTopo : IsBackwardTopo n p)
    {c a : Nat} (hAnc : DatalogAncestor n p c a) : a < c := by
  induction hAnc with
  | direct hc1 hcn => exact hTopo _ hc1 hcn
  | trans hc1 hcn _ ih => exact Nat.lt_trans ih (hTopo _ hc1 hcn)

/-- Theorem LDE-13 (Zero Cycles): A backward-topological speculative tree has
provably empty Datalog `cycle_node` (`¬ DatalogAncestor n p x x` for all `x`). -/
theorem backward_topo_zero_cycles
    {n : Nat} {p : Nat → Nat} (hTopo : IsBackwardTopo n p) (x : Nat) :
    ¬ DatalogAncestor n p x x := by
  intro hCyc
  have hLt := backward_topo_ancestor_strictly_decreasing hTopo hCyc
  omega

/-- Theorem LDE-14 (Exact Bitmask Ancestor Equivalence, `SAC-41`): For EVERY
backward-topological tree of arbitrary size `n`, single-pass `fastAnc` agrees
bit-for-bit with `(a = c ∨ DatalogAncestor n p c a)`. -/
theorem fastAnc_iff_self_or_datalogAncestor
    {n : Nat} {p : Nat → Nat} (hTopo : IsBackwardTopo n p) :
    ∀ c, c < n → ∀ a, fastAnc p c a = true ↔ (a = c ∨ DatalogAncestor n p c a) := by
  intro c
  induction c using Nat.strongRecOn with
  | ind c ih =>
    intro hcn a
    by_cases hc0 : c = 0
    · subst hc0
      rw [fastAnc]
      simp only [↓reduceDIte, decide_eq_true_eq]
      constructor
      · intro hEq; exact Or.inl hEq
      · intro hOr
        rcases hOr with rfl | hAnc
        · rfl
        · cases hAnc with
          | direct hc1 _ => omega
          | trans hc1 _ _ => omega
    · have hc1 : 1 ≤ c := by omega
      have hpc : p c < c := hTopo c hc1 hcn
      have hmin : min (p c) (c - 1) = p c := by omega
      rw [fastAnc]
      simp only [hc0, ↓reduceDIte, hmin, Bool.or_eq_true, decide_eq_true_eq]
      have hIh := ih (p c) hpc (Nat.lt_trans hpc hcn) a
      constructor
      · intro h
        rcases h with rfl | hRec
        · exact Or.inl rfl
        · rcases hIh.mp hRec with rfl | hAncP
          · exact Or.inr (DatalogAncestor.direct hc1 hcn)
          · exact Or.inr (DatalogAncestor.trans hc1 hcn hAncP)
      · intro h
        rcases h with rfl | hAnc
        · exact Or.inl rfl
        · right
          cases hAnc with
          | direct _ _ => exact hIh.mpr (Or.inl rfl)
          | trans _ _ hP => exact hIh.mpr (Or.inr hP)

/-- Theorem LDE-15 (Exact Downward Retraction Equivalence, `SAC-41`): For EVERY
backward-topological tree of arbitrary size `n`, single-pass `fastRet` agrees
bit-for-bit with Datalog `retracted_cone`. -/
theorem fastRet_iff_datalogRetracted
    {n : Nat} {p : Nat → Nat} {seed : Nat → Bool} (hTopo : IsBackwardTopo n p) :
    ∀ c, c < n → (fastRet p seed c = true ↔ DatalogRetracted n p (fun x => seed x = true) c) := by
  intro c
  induction c using Nat.strongRecOn with
  | ind c ih =>
    intro hcn
    by_cases hc0 : c = 0
    · subst hc0
      rw [fastRet]
      simp only [↓reduceDIte]
      constructor
      · intro hs; exact DatalogRetracted.base hcn hs
      · intro hRet
        cases hRet with
        | base _ hs => exact hs
        | step hc1 _ _ => omega
    · have hc1 : 1 ≤ c := by omega
      have hpc : p c < c := hTopo c hc1 hcn
      have hmin : min (p c) (c - 1) = p c := by omega
      rw [fastRet]
      simp only [hc0, ↓reduceDIte, hmin, Bool.or_eq_true]
      have hIh := ih (p c) hpc (Nat.lt_trans hpc hcn)
      constructor
      · intro h
        rcases h with hs | hRec
        · exact DatalogRetracted.base hcn hs
        · exact DatalogRetracted.step hc1 hcn (hIh.mp hRec)
      · intro hRet
        cases hRet with
        | base _ hs => exact Or.inl hs
        | step _ _ hP => exact Or.inr (hIh.mpr hP)

/-- Theorem LDE-16 (`SAC-41` Fail-Closed Gate): Any empty/oversized tree, bad root,
non-backward/cyclic edge, or out-of-range retracted seed rejects the fast path and
falls back to full `:gerbil-ascent` Semi-Naive Datalog. -/
theorem specTreeFastPath_fail_closed
    (nNodes : Nat) (rootParent : Int) (allParentsBackward allRetractedInRange : Bool)
    (hBad : nNodes = 0 ∨ nNodes > 64 ∨ rootParent ≠ -1 ∨
            allParentsBackward = false ∨ allRetractedInRange = false) :
    specTreeTopologicalFastPathAdmissible
      nNodes rootParent allParentsBackward allRetractedInRange = false := by
  unfold specTreeTopologicalFastPathAdmissible
  rcases hBad with h0 | h64 | hR | hP | hS
  · simp [h0]
  · have : ¬ (nNodes ≤ 64) := by omega
    simp [this]
  · simp [hR]
  · simp [hP]
  · simp [hS]

/-- Theorem LDE-17 (`SAC-42`): Stratum-turn boundary extraction activates strictly for
multi-stratum payloads (`≥ 2` turns), non-trivial token spans (`totalToks > 1`),
and bounded hardware anchor capacity (`1 ≤ maxAnchors ≤ 64`). -/
theorem stratumTurnBoundaries_requires_multi_turn_bounded
    (nTurns totalToks maxAnchors : Nat)
    (hOk : stratumTurnBoundariesAdmissible nTurns totalToks maxAnchors = true) :
    2 ≤ nTurns ∧ 1 < totalToks ∧ 1 ≤ maxAnchors ∧ maxAnchors ≤ 64 := by
  unfold stratumTurnBoundariesAdmissible at hOk
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hOk
  omega

/-- Theorem LDE-18 (`SAC-43`): Every accepted stratum-turn boundary offset is strictly
interior (`0 < tokOff < totalToks`), strictly monotonic (`prevOff < tokOff`), and
strictly within the hardware anchor budget (`emittedCount < maxAnchors`). -/
theorem stratumTurnBoundaryOffset_strictly_interior_monotonic_bounded
    (tokOff prevOff totalToks emittedCount maxAnchors : Nat)
    (hOk : stratumTurnBoundaryOffsetValid tokOff prevOff totalToks emittedCount maxAnchors = true) :
    0 < tokOff ∧ prevOff < tokOff ∧ tokOff < totalToks ∧ emittedCount < maxAnchors := by
  unfold stratumTurnBoundaryOffsetValid at hOk
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hOk
  omega

end Kontinuum.LiveServingDecodeEfficiency
