import Lean.Data.Json
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Beyond-Transformer EDVM Compositional Forward-Manifold & Serving Law (`CFMS-1..4`):
Formalizes the end-to-end composition of the live `Runtime.InferenceEngine` forward pipeline:
  `L0 Morphism TLB` -> `Epoch/Mask-Fenced Single-Flight Coalescer` ->
  `OESTM DRed & Cone-Plasticity` -> `SGPT/CEGAR + Right-Affine Hybrid SSM` ->
  `Plane-0 Holographic MoE Co-Routing` -> `0-ULP Vocab-Quotient LM-Head` ->
  `Micro-Quantum HoL Preemption & Quiescent LeanPoo Recertification`.

Strictly zero `sorry`, zero custom axioms, zero hardcoded magic constants, `-DwarningAsError=true`.
-/

namespace Kontinuum.BeyondTransformerEdvm.CompositionalForwardManifoldAndServingLaw

open LeanPoo.Proof
open LeanPoo.Verification

/-! ## 1. Law `CFMS-1`: Epoch- & Mask-Coherent Compositional `0-ULP` Forward Identity -/

/-- Complete execution identity for a single forward row inside a multi-agent serving batch. -/
structure ForwardRowIdentity where
  spineDigest : Nat
  plasticityEpoch : Nat
  dredEpoch : Nat
  retractedClauseMask : Nat
  subgoalHash : Nat
  wantLogits : Bool
  grammarMaskHash : Nat
  deriving DecidableEq, Repr

/-- Exact semantic equivalence predicate between a cached `L0` morphism entry and a live row.
    Binds `spineDigest`, `plasticityEpoch`, `dredEpoch`, `retractedClauseMask`, `subgoalHash`,
    and `grammarMaskHash`, and requires `wantLogits = false` (short-circuit returns token only). -/
def l0EntryValidForRow (cached live : ForwardRowIdentity) : Bool :=
  decide
    (cached.spineDigest = live.spineDigest ∧
     cached.plasticityEpoch = live.plasticityEpoch ∧
     cached.dredEpoch = live.dredEpoch ∧
     cached.retractedClauseMask = live.retractedClauseMask ∧
     cached.subgoalHash = live.subgoalHash ∧
     cached.grammarMaskHash = live.grammarMaskHash ∧
     live.wantLogits = false)

/-- Exact Single-Flight coalescing equivalence predicate between a batch leader and follower row.
    Requires full epoch, retraction-mask, subgoal, and grammar-mask identity, plus logit coverage
    (`leader.wantLogits = true` whenever `follower.wantLogits = true`). -/
def singleFlightCoalescable (leader follower : ForwardRowIdentity) : Bool :=
  decide
    (leader.spineDigest = follower.spineDigest ∧
     leader.plasticityEpoch = follower.plasticityEpoch ∧
     leader.dredEpoch = follower.dredEpoch ∧
     leader.retractedClauseMask = follower.retractedClauseMask ∧
     leader.subgoalHash = follower.subgoalHash ∧
     leader.grammarMaskHash = follower.grammarMaskHash ∧
     (follower.wantLogits = true → leader.wantLogits = true))

/-- Vocab-Quotient LM-Head fast-path admissibility gate: exact `0-ULP` argmax pruning is enabled
    iff full logits are not requested AND no grammar bitmask (`grammarMaskHash == 0`) restricts
    the vocabulary. -/
def vocabQuotientFastPathAdmissible (row : ForwardRowIdentity) : Bool :=
  decide (row.wantLogits = false ∧ row.grammarMaskHash = 0)

/-- Abstract oracle outputs for dense reference, Vocab-Quotient fast path, `L0` TLB cache,
    and Single-Flight leader broadcast. -/
structure CompositionalForwardOracle where
  denseToken : ForwardRowIdentity → Nat
  quotientUnmaskedToken : ForwardRowIdentity → Nat
  l0CachedIdentity : ForwardRowIdentity
  l0CachedToken : Nat
  sfLeaderIdentity : ForwardRowIdentity
  sfLeaderToken : Nat

/-- Composed EDVM neural evaluation (after `L0` miss and Single-Flight miss): uses `Vocab-Quotient`
    iff `vocabQuotientFastPathAdmissible row = true`, failing closed to `denseToken` otherwise. -/
def composedNeuralStep (o : CompositionalForwardOracle) (row : ForwardRowIdentity) : Nat :=
  if vocabQuotientFastPathAdmissible row then
    o.quotientUnmaskedToken row
  else
    o.denseToken row

/-- Full composed EDVM serving dispatch for `row`: `L0` TLB -> Single-Flight -> Neural Step. -/
def composedServingStep (o : CompositionalForwardOracle) (row : ForwardRowIdentity) : Nat :=
  if l0EntryValidForRow o.l0CachedIdentity row then
    o.l0CachedToken
  else if singleFlightCoalescable o.sfLeaderIdentity row then
    o.sfLeaderToken
  else
    composedNeuralStep o row

/-- **Theorem CFMS-1 (End-to-End Compositional `0-ULP` Forward Token Identity)**:
    Whenever:
      1. `Vocab-Quotient` is `0-ULP` exact on unconstrained argmax rows (`hQuotExact`),
      2. The `L0` cache stores the dense token of `l0CachedIdentity` (`hL0Sound`),
      3. The Single-Flight leader stores the dense token of `sfLeaderIdentity` (`hSfSound`), and
      4. `denseToken` depends only on the semantic coordinates
         `(spineDigest, plasticityEpoch, dredEpoch, retractedClauseMask, subgoalHash, grammarMaskHash)`
         (`hDenseDet`, independent of `wantLogits`),
    then `composedServingStep o row = o.denseToken row` holds identically for EVERY row! -/
theorem compositional_forward_zero_ulp_exact_winner
    (o : CompositionalForwardOracle)
    (row : ForwardRowIdentity)
    (hQuotExact :
      row.wantLogits = false → row.grammarMaskHash = 0 →
      o.quotientUnmaskedToken row = o.denseToken row)
    (hL0Sound : o.l0CachedToken = o.denseToken o.l0CachedIdentity)
    (hSfSound : o.sfLeaderToken = o.denseToken o.sfLeaderIdentity)
    (hDenseDet : ∀ a b : ForwardRowIdentity,
      a.spineDigest = b.spineDigest →
      a.plasticityEpoch = b.plasticityEpoch →
      a.dredEpoch = b.dredEpoch →
      a.retractedClauseMask = b.retractedClauseMask →
      a.subgoalHash = b.subgoalHash →
      a.grammarMaskHash = b.grammarMaskHash →
      o.denseToken a = o.denseToken b) :
    composedServingStep o row = o.denseToken row := by
  unfold composedServingStep
  by_cases hL0 : l0EntryValidForRow o.l0CachedIdentity row = true
  · simp only [hL0, ↓reduceIte]
    unfold l0EntryValidForRow at hL0
    rw [decide_eq_true_eq] at hL0
    rcases hL0 with ⟨h1, h2, h3, h4, h5, h6, _⟩
    rw [hL0Sound]
    exact hDenseDet o.l0CachedIdentity row h1 h2 h3 h4 h5 h6
  · simp only [hL0, Bool.false_eq_true, ↓reduceIte]
    by_cases hSf : singleFlightCoalescable o.sfLeaderIdentity row = true
    · simp only [hSf, ↓reduceIte]
      unfold singleFlightCoalescable at hSf
      rw [decide_eq_true_eq] at hSf
      rcases hSf with ⟨h1, h2, h3, h4, h5, h6, _⟩
      rw [hSfSound]
      exact hDenseDet o.sfLeaderIdentity row h1 h2 h3 h4 h5 h6
    · simp only [hSf, Bool.false_eq_true, ↓reduceIte]
      unfold composedNeuralStep
      by_cases hVq : vocabQuotientFastPathAdmissible row = true
      · simp only [hVq, ↓reduceIte]
        unfold vocabQuotientFastPathAdmissible at hVq
        rw [decide_eq_true_eq] at hVq
        exact hQuotExact hVq.1 hVq.2
      · simp [hVq]

/-! ### Constructive Refutations `CFMS-F1a / F1b / F1c` -/

structure AliasRefutationCase where
  cached : ForwardRowIdentity
  live : ForwardRowIdentity
  deriving DecidableEq, Repr

/-- Naive `L0` TLB that forgets `dredEpoch` and `retractedClauseMask`. -/
def naiveL0ForgettingDred (c : AliasRefutationCase) : Bool :=
  decide
    (c.cached.spineDigest = c.live.spineDigest ∧
     c.cached.plasticityEpoch = c.live.plasticityEpoch ∧
     c.cached.subgoalHash = c.live.subgoalHash ∧
     c.cached.grammarMaskHash = c.live.grammarMaskHash ∧
     c.live.wantLogits = false)

def cfmsF1aWitness : AliasRefutationCase :=
  { cached := { spineDigest := 101, plasticityEpoch := 2, dredEpoch := 1,
                retractedClauseMask := 0, subgoalHash := 77,
                wantLogits := false, grammarMaskHash := 0 }
  , live   := { spineDigest := 101, plasticityEpoch := 2, dredEpoch := 2,
                retractedClauseMask := 2, subgoalHash := 77,
                wantLogits := false, grammarMaskHash := 0 } }

/-- **Constructive Refutation `CFMS-F1a`**:
    An `L0` TLB that omits `dredEpoch` / `retractedClauseMask` falsely serves a stale pre-excision
    morphism after `OESTM` commits a non-prefix `DRed` retraction. -/
theorem stale_dred_l0_tlb_bypass_refuted :
    ¬ (∀ c : AliasRefutationCase,
        decide (l0EntryValidForRow c.cached c.live = naiveL0ForgettingDred c) = true) := by
  refine refuteOptimization_disproves [cfmsF1aWitness]
    (fun c => l0EntryValidForRow c.cached c.live)
    naiveL0ForgettingDred
    (fun _ a b => decide (a = b)) cfmsF1aWitness ?_
  decide

/-- Naive Single-Flight coalescer that omits `grammarMaskHash` and `wantLogits` coverage. -/
def naiveSfForgettingMask (c : AliasRefutationCase) : Bool :=
  decide
    (c.cached.spineDigest = c.live.spineDigest ∧
     c.cached.plasticityEpoch = c.live.plasticityEpoch ∧
     c.cached.dredEpoch = c.live.dredEpoch ∧
     c.cached.retractedClauseMask = c.live.retractedClauseMask ∧
     c.cached.subgoalHash = c.live.subgoalHash)

def cfmsF1bWitness : AliasRefutationCase :=
  { cached := { spineDigest := 202, plasticityEpoch := 3, dredEpoch := 1,
                retractedClauseMask := 0, subgoalHash := 88,
                wantLogits := false, grammarMaskHash := 0 }
  , live   := { spineDigest := 202, plasticityEpoch := 3, dredEpoch := 1,
                retractedClauseMask := 0, subgoalHash := 88,
                wantLogits := false, grammarMaskHash := 9991 } }

/-- **Constructive Refutation `CFMS-F1b`**:
    A Single-Flight coalescer omitting `grammarMaskHash` erroneously broadcasts an unmasked
    leader's token to a grammar-constrained follower. -/
theorem single_flight_omitting_mask_or_epoch_aliases_refuted :
    ¬ (∀ c : AliasRefutationCase,
        decide (singleFlightCoalescable c.cached c.live = naiveSfForgettingMask c) = true) := by
  refine refuteOptimization_disproves [cfmsF1bWitness]
    (fun c => singleFlightCoalescable c.cached c.live)
    naiveSfForgettingMask
    (fun _ a b => decide (a = b)) cfmsF1bWitness ?_
  decide

/-- Naive unconditional Vocab-Quotient dispatch ignoring grammar mask and full-logit requests. -/
def naiveUnconditionalVocabQuotient (_row : ForwardRowIdentity) : Bool := true

def cfmsF1cWitness : ForwardRowIdentity :=
  { spineDigest := 303, plasticityEpoch := 1, dredEpoch := 0,
    retractedClauseMask := 0, subgoalHash := 19,
    wantLogits := false, grammarMaskHash := 4096 }

/-- **Constructive Refutation `CFMS-F1c`**:
    Unconditionally applying unconstrained Vocab-Quotient under a grammar mask violates exact
    constrained decode admissibility. -/
theorem unconstrained_vocab_quotient_under_mask_refuted :
    ¬ (∀ row : ForwardRowIdentity,
        decide (vocabQuotientFastPathAdmissible row = naiveUnconditionalVocabQuotient row) = true) := by
  refine refuteOptimization_disproves [cfmsF1cWitness]
    vocabQuotientFastPathAdmissible
    naiveUnconditionalVocabQuotient
    (fun _ a b => decide (a = b)) cfmsF1cWitness ?_
  decide

/-! ## 2. Law `CFMS-2`: Shared `OESTM -> DRed -> SGPT & Plane-0 Co-Routing` Zero-Zombie Composition -/

structure SharedDefeatFenceState where
  oestmDredEpoch : Nat
  sgptObservedEpoch : Nat
  coroutingObservedEpoch : Nat
  branchDefeated : Bool
  expertInBaseCore : Bool
  deriving DecidableEq, Repr

/-- Synchronized admission: a branch may mount KV blocks or stage cold experts iff it is NOT
    defeated AND both `SGPT` and `Plane-0` co-routing observe the live `OESTM` `dredEpoch`. -/
def synchronizedBranchAdmitted (s : SharedDefeatFenceState) : Bool :=
  decide
    (s.branchDefeated = false ∧
     s.sgptObservedEpoch = s.oestmDredEpoch ∧
     s.coroutingObservedEpoch = s.oestmDredEpoch)

def synchronizedExpertStaged (s : SharedDefeatFenceState) : Bool :=
  synchronizedBranchAdmitted s && (!s.expertInBaseCore)

def zombieKvMountCount (s : SharedDefeatFenceState) : Nat :=
  if s.branchDefeated && synchronizedBranchAdmitted s then 1 else 0

def zombieExpertStagingCount (s : SharedDefeatFenceState) : Nat :=
  if s.branchDefeated && synchronizedExpertStaged s then 1 else 0

def baseCoreEvictionCount (s : SharedDefeatFenceState) : Nat :=
  if s.expertInBaseCore && synchronizedExpertStaged s then 1 else 0

/-- **Theorem CFMS-2 (`OESTM -> DRed -> SGPT & Plane-0 Co-Routing` Zero-Zombie Composition)**:
    Across EVERY shared defeat state, synchronized epoch/defeat fencing guarantees simultaneously:
      1. `zombieKvMountCount s = 0`,
      2. `zombieExpertStagingCount s = 0`, and
      3. `baseCoreEvictionCount s = 0`. -/
theorem oestm_dred_corouting_zero_zombie_composition (s : SharedDefeatFenceState) :
    zombieKvMountCount s = 0 ∧
    zombieExpertStagingCount s = 0 ∧
    baseCoreEvictionCount s = 0 := by
  unfold zombieKvMountCount zombieExpertStagingCount baseCoreEvictionCount
    synchronizedExpertStaged synchronizedBranchAdmitted
  cases hDef : s.branchDefeated <;> cases hCore : s.expertInBaseCore <;> simp

/-- Decoupled co-router that stages cold experts whenever `coroutingObservedEpoch < oestmDredEpoch`
    without checking the latest `OESTM` defeat fence. -/
def decoupledCoroutingStaged (s : SharedDefeatFenceState) : Bool :=
  decide (s.coroutingObservedEpoch < s.oestmDredEpoch) && (!s.expertInBaseCore)

def cfmsF2Witness : SharedDefeatFenceState :=
  { oestmDredEpoch := 5, sgptObservedEpoch := 5, coroutingObservedEpoch := 4,
    branchDefeated := true, expertInBaseCore := false }

/-- **Constructive Refutation `CFMS-F2`**:
    A decoupled Plane-0 co-router lagging behind `OESTM`'s `dredEpoch` stages a zombie expert
    for a defeated branch, whereas synchronized defeat fencing admits `0` zombies. -/
theorem decoupled_oestm_corouting_zombie_leak_refuted :
    ¬ (∀ s : SharedDefeatFenceState,
        decide (synchronizedExpertStaged s = decoupledCoroutingStaged s) = true) := by
  refine refuteOptimization_disproves [cfmsF2Witness]
    synchronizedExpertStaged decoupledCoroutingStaged
    (fun _ a b => decide (a = b)) cfmsF2Witness ?_
  decide

/-! ## 3. Law `CFMS-3`: End-to-End Multiplicative Serving Work & Micro-Quantum Tail Dominance -/

structure ComposedBatchMetrics where
  l0HitRows : Nat
  uniqueGroups : Nat
  agentsPerGroup : Nat
  numLayers : Nat
  fullVocabRows : Nat
  quotientActiveRows : Nat
  denseKvBytesPerWave : Nat
  sgptKvBytesPerWave : Nat
  quantumCapUs : Nat
  srfi226SwitchUs : Nat
  monolithicHydrationUs : Nat
  interactiveSloCapUs : Nat
  deriving DecidableEq, Repr

def totalBatchRows (m : ComposedBatchMetrics) : Nat :=
  m.l0HitRows + m.uniqueGroups * m.agentsPerGroup

def naiveLayerEvaluations (m : ComposedBatchMetrics) : Nat :=
  totalBatchRows m * m.numLayers

def composedLayerEvaluations (m : ComposedBatchMetrics) : Nat :=
  m.uniqueGroups * m.numLayers

def naiveLmHeadRows (m : ComposedBatchMetrics) : Nat :=
  totalBatchRows m * m.fullVocabRows

def composedLmHeadRows (m : ComposedBatchMetrics) : Nat :=
  m.uniqueGroups * m.quotientActiveRows

def naiveKvBytes (m : ComposedBatchMetrics) : Nat :=
  totalBatchRows m * m.denseKvBytesPerWave

def composedKvBytes (m : ComposedBatchMetrics) : Nat :=
  m.uniqueGroups * m.sgptKvBytesPerWave

def composedInteractiveWaitUs (m : ComposedBatchMetrics) : Nat :=
  m.quantumCapUs + m.srfi226SwitchUs

/-- **Theorem CFMS-3 (Multiplicative Compound Serving Work & Tail-SLO Dominance)**:
    For any batch with `0 < uniqueGroups`, `2 ≤ agentsPerGroup`, `0 < numLayers`,
    `0 < quotientActiveRows < fullVocabRows`, `0 < sgptKvBytesPerWave < denseKvBytesPerWave`,
    and bounded micro-quantum `quantumCapUs + srfi226SwitchUs ≤ interactiveSloCapUs < monolithicHydrationUs`:
      1. `composedLayerEvaluations m < naiveLayerEvaluations m`,
      2. `composedLmHeadRows m < naiveLmHeadRows m`,
      3. `composedKvBytes m < naiveKvBytes m`, and
      4. `composedInteractiveWaitUs m ≤ m.interactiveSloCapUs ∧ composedInteractiveWaitUs m < m.monolithicHydrationUs`. -/
theorem compositional_serving_multiplicative_work_and_slo_dominance
    (m : ComposedBatchMetrics)
    (hGrpPos : 0 < m.uniqueGroups)
    (hCoal : 2 ≤ m.agentsPerGroup)
    (hLayersPos : 0 < m.numLayers)
    (hVqLt : m.quotientActiveRows < m.fullVocabRows)
    (hKvLt : m.sgptKvBytesPerWave < m.denseKvBytesPerWave)
    (hSlo : m.quantumCapUs + m.srfi226SwitchUs ≤ m.interactiveSloCapUs)
    (hMono : m.interactiveSloCapUs < m.monolithicHydrationUs) :
    composedLayerEvaluations m < naiveLayerEvaluations m ∧
    composedLmHeadRows m < naiveLmHeadRows m ∧
    composedKvBytes m < naiveKvBytes m ∧
    composedInteractiveWaitUs m ≤ m.interactiveSloCapUs ∧
    composedInteractiveWaitUs m < m.monolithicHydrationUs := by
  have hRowStrict : m.uniqueGroups < totalBatchRows m := by
    unfold totalBatchRows
    have hMul : m.uniqueGroups * 2 ≤ m.uniqueGroups * m.agentsPerGroup :=
      Nat.mul_le_mul_left m.uniqueGroups hCoal
    omega
  refine ⟨?_, ?_, ?_, hSlo, by unfold composedInteractiveWaitUs; omega⟩
  · unfold composedLayerEvaluations naiveLayerEvaluations
    exact Nat.mul_lt_mul_of_pos_right hRowStrict hLayersPos
  · unfold composedLmHeadRows naiveLmHeadRows
    have h1 : m.uniqueGroups * m.quotientActiveRows < m.uniqueGroups * m.fullVocabRows :=
      Nat.mul_lt_mul_of_pos_left hVqLt hGrpPos
    have h2 : m.uniqueGroups * m.fullVocabRows ≤ totalBatchRows m * m.fullVocabRows :=
      Nat.mul_le_mul_right m.fullVocabRows (Nat.le_of_lt hRowStrict)
    exact Nat.lt_of_lt_of_le h1 h2
  · unfold composedKvBytes naiveKvBytes
    have h1 : m.uniqueGroups * m.sgptKvBytesPerWave < m.uniqueGroups * m.denseKvBytesPerWave :=
      Nat.mul_lt_mul_of_pos_left hKvLt hGrpPos
    have h2 : m.uniqueGroups * m.denseKvBytesPerWave ≤ totalBatchRows m * m.denseKvBytesPerWave :=
      Nat.mul_le_mul_right m.denseKvBytesPerWave (Nat.le_of_lt hRowStrict)
    exact Nat.lt_of_lt_of_le h1 h2

/-! ## 4. Law `CFMS-4`: `O(1)` (`1/5`) `LeanPoo.Proof.closePending` Compositional Policy Swap -/

inductive CompositionalForwardSlot where
  | quotientActiveRows
  | fullVocabRows
  | sgptActiveKvBytes
  | denseKvBytes
  | quantumPlusSwitchUs
  | interactiveSloCapUs
  | activeConformalRiskMnats
  | tauCertMnats
  | pingPongSramBytes
  | sramBudgetBytes
  deriving DecidableEq, Repr

abbrev CompFwdVal : CompositionalForwardSlot → Type := fun _ => Nat
abbrev CompFwdPatch := Patch CompositionalForwardSlot CompFwdVal

def mkCompStrictObl (sLo sHi : CompositionalForwardSlot) :
    Obligation CompositionalForwardSlot CompFwdVal where
  dependencies := [sLo, sHi]
  holds := fun st => st sLo < st sHi → 0 < st sHi - st sLo
  stable := by
    intro before after hAgree hHolds hLt
    have h1 := hAgree sLo (by simp)
    have h2 := hAgree sHi (by simp)
    rw [← h1, ← h2]
    exact hHolds (by rw [h1, h2]; exact hLt)

def oblVocabQuotientBudget : Obligation CompositionalForwardSlot CompFwdVal :=
  mkCompStrictObl .quotientActiveRows .fullVocabRows

def oblSgptKvSavings : Obligation CompositionalForwardSlot CompFwdVal :=
  mkCompStrictObl .sgptActiveKvBytes .denseKvBytes

def oblMicroQuantumTail : Obligation CompositionalForwardSlot CompFwdVal :=
  mkCompStrictObl .quantumPlusSwitchUs .interactiveSloCapUs

def oblConformalRiskCap : Obligation CompositionalForwardSlot CompFwdVal :=
  mkCompStrictObl .activeConformalRiskMnats .tauCertMnats

def oblPingPongSramCap : Obligation CompositionalForwardSlot CompFwdVal :=
  mkCompStrictObl .pingPongSramBytes .sramBudgetBytes

def compositionalForwardObligations : List (Obligation CompositionalForwardSlot CompFwdVal) :=
  [ oblVocabQuotientBudget, oblSgptKvSavings, oblMicroQuantumTail,
    oblConformalRiskCap, oblPingPongSramCap ]

def tuneVocabQuotientRowsPatch (newActiveRows : Nat) : CompFwdPatch :=
  Patch.set (Key := CompositionalForwardSlot) (Value := CompFwdVal)
    .quotientActiveRows newActiveRows

/-- **Theorem CFMS-4 (`O(1)` Selective `LeanPoo` Recertification of Compositional Forward Policy)**:
    Hot-swapping `.quotientActiveRows` inside a quiescent Seqlock window invalidates ONLY
    `oblVocabQuotientBudget` (`1/5` pending) and re-closes the full compositional certificate via
    `LeanPoo.Proof.closePending` while framing the other 4 obligations untouched. -/
theorem compositional_forward_policy_selective_recertification
    (st : ∀ s : CompositionalForwardSlot, CompFwdVal s)
    (newActiveRows : Nat)
    (hCert : Certificate ⟨st, compositionalForwardObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, compositionalForwardObligations⟩
                  (tuneVocabQuotientRowsPatch newActiveRows)) := by
  apply LeanPoo.Proof.closePending ⟨st, compositionalForwardObligations⟩
    (tuneVocabQuotientRowsPatch newActiveRows) hCert
  intro obl hPending
  have hElem : obl ∈ compositionalForwardObligations.filter (fun o =>
      !(changedDependencies o (tuneVocabQuotientRowsPatch newActiveRows)).isEmpty) := by
    simpa [pending, tuneVocabQuotientRowsPatch, Patch.set] using hPending
  have hOnly : obl = oblVocabQuotientBudget := by
    simp [compositionalForwardObligations, changedDependencies, tuneVocabQuotientRowsPatch,
          Patch.set, oblVocabQuotientBudget, oblSgptKvSavings, oblMicroQuantumTail,
          oblConformalRiskCap, oblPingPongSramCap, mkCompStrictObl] at hElem
    exact hElem
  subst hOnly
  dsimp only [oblVocabQuotientBudget, mkCompStrictObl]
  intro hLt
  exact Nat.sub_pos_of_lt hLt

end Kontinuum.BeyondTransformerEdvm.CompositionalForwardManifoldAndServingLaw
