/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded C4-Linearization, Inductive Budget Conservation, and Micro-Wave
  Partitioning Completeness Proofs for SparseExpertResidency & Unbounded Dynamic
  Wave Execution (`REQ-DELC-59`).

  Strict Division of Labor:
    - Lean 4 (this file, built on `tao3k/lean-poo`): UNBOUNDED C4 tier ordering,
      inductive budget conservation over arbitrary trace lengths, greedy
      micro-wave partitioning completeness & feasibility for arbitrary `Nat`
      batch size `B` (explicitly covering `B > 64`!), and dynamic scratch trim
      monotonicity.
    - Quint + Apalache BMC (`sparse_expert_residency_spec.qnt`): BOUNDED
      concurrent multi-thread interleavings ONLY (zero duplication).
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.SparseExpertResidencySafety

open LeanPoo.C4
open LeanPoo.Proof

-- ---------------------------------------------------------------------------
-- 1. C4 Precedence Hierarchy for Multi-Platform Sparse Expert Residency
-- ---------------------------------------------------------------------------

inductive ExpertResidencyTier where
  | spineLocked
  | wavePinnedActive
  | hotRegimeResident
  | warmPrefetched
  | coldMmapBacked
  deriving DecidableEq, Repr

def tierRank : ExpertResidencyTier → Nat
  | .spineLocked       => 5
  | .wavePinnedActive  => 4
  | .hotRegimeResident => 3
  | .warmPrefetched    => 2
  | .coldMmapBacked    => 1

def c4PrecedenceList : List ExpertResidencyTier :=
  [.spineLocked, .wavePinnedActive, .hotRegimeResident, .warmPrefetched, .coldMmapBacked]

def evictableTier (t : ExpertResidencyTier) : Bool :=
  match t with
  | .hotRegimeResident => true
  | .warmPrefetched    => true
  | _                  => false

theorem spine_and_wave_pinned_strictly_dominate_evictable
    (prot vict : ExpertResidencyTier)
    (hProt : prot = .spineLocked ∨ prot = .wavePinnedActive)
    (hVict : evictableTier vict = true) :
    tierRank vict < tierRank prot := by
  rcases hProt with rfl | rfl <;> cases vict <;> simp [evictableTier, tierRank] at hVict ⊢

theorem spine_never_evictable : evictableTier .spineLocked = false := rfl
theorem wave_pinned_never_evictable : evictableTier .wavePinnedActive = false := rfl

theorem warm_prefetched_evicted_before_hot :
    tierRank .warmPrefetched < tierRank .hotRegimeResident := by
  decide

-- ---------------------------------------------------------------------------
-- 2. Unbounded Inductive Budget Conservation Across Arbitrary Action Traces
-- ---------------------------------------------------------------------------

structure ResidencyBudgetState where
  spineBytes    : Nat
  expertBytes   : Nat
  pinnedBytes   : Nat
  expertBudget  : Nat
  deriving DecidableEq, Repr

def budgetInvariant (s : ResidencyBudgetState) : Prop :=
  s.pinnedBytes <= s.expertBytes ∧ s.expertBytes <= s.expertBudget

inductive ResidencyStep where
  | loadAndPin (delta : Nat)
  | unpin (delta : Nat)
  | evictUnpinned (delta : Nat)
  | speculativePrefetch (delta : Nat)
  deriving DecidableEq, Repr

def applyStep (s : ResidencyBudgetState) (st : ResidencyStep) : ResidencyBudgetState :=
  match st with
  | .loadAndPin d =>
    if s.expertBytes + d <= s.expertBudget then
      { s with expertBytes := s.expertBytes + d, pinnedBytes := s.pinnedBytes + d }
    else s
  | .unpin d =>
    { s with pinnedBytes := s.pinnedBytes - d }
  | .evictUnpinned d =>
    if d <= s.expertBytes - s.pinnedBytes then
      { s with expertBytes := s.expertBytes - d }
    else s
  | .speculativePrefetch d =>
    if s.expertBytes + d <= s.expertBudget then
      { s with expertBytes := s.expertBytes + d }
    else s

theorem step_preserves_budget_invariant (s : ResidencyBudgetState) (st : ResidencyStep)
    (hInv : budgetInvariant s) :
    budgetInvariant (applyStep s st) := by
  rcases hInv with ⟨hPinLe, hExpLe⟩
  cases st with
  | loadAndPin d =>
    simp only [applyStep]
    split
    · rename_i hFit
      simp only [budgetInvariant]
      exact ⟨by omega, hFit⟩
    · exact ⟨hPinLe, hExpLe⟩
  | unpin d =>
    simp only [applyStep, budgetInvariant]
    exact ⟨by omega, hExpLe⟩
  | evictUnpinned d =>
    simp only [applyStep]
    split
    · rename_i hSafe
      simp only [budgetInvariant]
      exact ⟨by omega, by omega⟩
    · exact ⟨hPinLe, hExpLe⟩
  | speculativePrefetch d =>
    simp only [applyStep]
    split
    · rename_i hFit
      simp only [budgetInvariant]
      exact ⟨by omega, hFit⟩
    · exact ⟨hPinLe, hExpLe⟩

-- Unbounded induction over arbitrary-length trace `List ResidencyStep`!
def applyTrace (s : ResidencyBudgetState) (tr : List ResidencyStep) : ResidencyBudgetState :=
  tr.foldl applyStep s

theorem trace_preserves_budget_invariant (tr : List ResidencyStep) :
    ∀ s : ResidencyBudgetState, budgetInvariant s → budgetInvariant (applyTrace s tr) := by
  induction tr with
  | nil =>
    intro s h
    simpa [applyTrace] using h
  | cons st rest ih =>
    intro s h
    simpa [applyTrace] using ih (applyStep s st) (step_preserves_budget_invariant s st h)

-- ---------------------------------------------------------------------------
-- 3. Greedy Micro-Wave Partitioning: Completeness & Feasibility for ANY B
--    (Specifically removes the static `B <= 64` ceiling with zero deadlock!)
-- ---------------------------------------------------------------------------

-- Partition a list of per-token expert byte demands into disjoint micro-waves,
-- each fitting within `budget`.
def partitionGo (budget curSum : Nat) (curWave : List Nat) : List Nat → List (List Nat)
  | [] => if curWave.isEmpty then [] else [curWave]
  | d :: ds =>
    if curSum + d <= budget then
      partitionGo budget (curSum + d) (d :: curWave) ds
    else if curWave.isEmpty then
      [d] :: partitionGo budget 0 [] ds
    else
      curWave :: partitionGo budget d [d] ds

def partitionMicroWaves (budget : Nat) (demands : List Nat) : List (List Nat) :=
  partitionGo budget 0 [] demands

def listSum : List Nat → Nat
  | [] => 0
  | x :: xs => x + listSum xs

def totalTokenCount : List (List Nat) → Nat
  | [] => 0
  | w :: ws => w.length + totalTokenCount ws

-- Completeness: ZERO tokens are ever dropped across arbitrary B (including B = 128, 512, ...)
theorem partition_go_preserves_token_count (budget : Nat) :
    ∀ (ds curWave : List Nat) (curSum : Nat),
      totalTokenCount (partitionGo budget curSum curWave ds) = curWave.length + ds.length
  | [], curWave, curSum => by
    cases curWave with
    | nil => simp [partitionGo, totalTokenCount]
    | cons x xs => simp [partitionGo, totalTokenCount]
  | d :: ds, curWave, curSum => by
    simp only [partitionGo]
    split
    · have ih := partition_go_preserves_token_count budget ds (d :: curWave) (curSum + d)
      simp only [List.length_cons] at ih ⊢
      omega
    · split
      · rename_i hEmpty
        have hNil : curWave = [] := List.isEmpty_iff.mp hEmpty
        subst hNil
        have ih := partition_go_preserves_token_count budget ds [] 0
        simp only [totalTokenCount, List.length_cons, List.length_nil] at ih ⊢
        omega
      · have ih := partition_go_preserves_token_count budget ds [d] d
        simp only [totalTokenCount, List.length_cons, List.length_nil] at ih ⊢
        omega

theorem micro_wave_partition_complete (budget : Nat) (demands : List Nat) :
    totalTokenCount (partitionMicroWaves budget demands) = demands.length := by
  have h := partition_go_preserves_token_count budget demands [] 0
  simpa [partitionMicroWaves] using h

-- Feasibility: if every individual token demand <= budget, EVERY produced
-- micro-wave fits strictly within `budget` (ZERO deadlock for any unbounded B!).
theorem partition_go_every_wave_within_budget (budget : Nat) :
    ∀ (ds curWave : List Nat) (curSum : Nat),
      listSum curWave = curSum →
      curSum <= budget →
      (∀ d ∈ ds, d <= budget) →
      ∀ w ∈ partitionGo budget curSum curWave ds, listSum w <= budget
  | [], curWave, curSum, hSum, hCurLe, _, w, hw => by
    cases curWave with
    | nil => simp [partitionGo] at hw
    | cons x xs =>
      simp [partitionGo] at hw
      subst hw
      omega
  | d :: ds, curWave, curSum, hSum, hCurLe, hAll, w, hw => by
    have hd : d <= budget := hAll d (by simp)
    have hRest : ∀ x ∈ ds, x <= budget := fun x hx => hAll x (by simp [hx])
    simp only [partitionGo] at hw
    split at hw
    · rename_i hFit
      exact partition_go_every_wave_within_budget budget ds (d :: curWave) (curSum + d)
        (by simp [listSum, hSum]; omega) hFit hRest w hw
    · split at hw
      · simp only [List.mem_cons] at hw
        rcases hw with rfl | hw'
        · simpa [listSum] using hd
        · exact partition_go_every_wave_within_budget budget ds [] 0
            rfl (Nat.zero_le budget) hRest w hw'
      · simp only [List.mem_cons] at hw
        rcases hw with rfl | hw'
        · omega
        · exact partition_go_every_wave_within_budget budget ds [d] d
            (by simp [listSum]) hd hRest w hw'

theorem micro_wave_partition_feasible (budget : Nat) (demands : List Nat)
    (hEach : ∀ d ∈ demands, d <= budget) :
    ∀ w ∈ partitionMicroWaves budget demands, listSum w <= budget :=
  partition_go_every_wave_within_budget budget demands [] 0 rfl (Nat.zero_le budget) hEach

-- Explicit witness: unbounded dynamic batch `B = 128` (> legacy 64 cap) is
-- completely and feasibly partitioned under a tight expert budget!
theorem dynamic_batch_exceeds_legacy_64_admissible :
    let demands := List.replicate 128 2
    totalTokenCount (partitionMicroWaves 6 demands) = 128 ∧
    ∀ w ∈ partitionMicroWaves 6 demands, listSum w <= 6 := by
  refine ⟨micro_wave_partition_complete 6 (List.replicate 128 2), ?_⟩
  apply micro_wave_partition_feasible
  intro d hd
  have : d = 2 := List.eq_of_mem_replicate hd
  omega

-- ---------------------------------------------------------------------------
-- 4. Dynamic Scratch High-Water, Pressure Trim & Native `tao3k/lean-poo` C4/Patch
-- ---------------------------------------------------------------------------

structure ScratchState where
  allocBatchCap   : Nat
  activePinnedB   : Nat
  baselineLeanCap : Nat
  deriving DecidableEq, Repr

def trimScratch (s : ScratchState) : ScratchState :=
  let target := max s.activePinnedB s.baselineLeanCap
  { s with allocBatchCap := min s.allocBatchCap target }

theorem trim_scratch_monotonic_and_preserves_active_pin (s : ScratchState)
    (hValid : s.activePinnedB <= s.allocBatchCap) :
    let s' := trimScratch s
    s'.allocBatchCap <= s.allocBatchCap ∧ s.activePinnedB <= s'.allocBatchCap := by
  simp only [trimScratch]
  omega

def sparseExpertC4Graph : Graph :=
  ⟨[
    ⟨"SparseExpertResidencyGovernor", [["WavePinnedResidencyMixin", "HotRegimeLfuMixin", "WarmPrefetchMixin"]], false⟩,
    ⟨"WavePinnedResidencyMixin",      [["SpineLockedResidencyBase"]], false⟩,
    ⟨"HotRegimeLfuMixin",             [["SpineLockedResidencyBase"]], false⟩,
    ⟨"WarmPrefetchMixin",             [["SpineLockedResidencyBase"]], false⟩,
    ⟨"SpineLockedResidencyBase",      [],                             true⟩
  ]⟩

theorem sparse_expert_c4_hierarchy_linearizes :
    (linearizeVerified sparseExpertC4Graph "SparseExpertResidencyGovernor").toOption.map (·.output) =
      some [ "SparseExpertResidencyGovernor"
           , "WavePinnedResidencyMixin"
           , "HotRegimeLfuMixin"
           , "WarmPrefetchMixin"
           , "SpineLockedResidencyBase" ] := by
  native_decide

inductive SparseResidencySlot where
  | expertBudget
  | residentBytes
  | pinnedBytes
  | allocBatchCap
  | prefetchCooldown
  deriving Repr, DecidableEq

abbrev SparseResidencySlotType : SparseResidencySlot → Type
  | .expertBudget     => Nat
  | .residentBytes    => Nat
  | .pinnedBytes      => Nat
  | .allocBatchCap    => Nat
  | .prefetchCooldown => Nat

abbrev SparseResidencyState := (s : SparseResidencySlot) → SparseResidencySlotType s

def recordSparseResidencyPatch (eb rb pb abc pc : Nat) :
    Patch SparseResidencySlot SparseResidencySlotType :=
  Patch.setMany
    [ ⟨.expertBudget, eb⟩
    , ⟨.residentBytes, rb⟩
    , ⟨.pinnedBytes, pb⟩
    , ⟨.allocBatchCap, abc⟩
    , ⟨.prefetchCooldown, pc⟩ ]

theorem sparse_residency_patch_exact_unbounded
    (st : SparseResidencyState) (eb rb pb abc pc : Nat) :
    let st' := (recordSparseResidencyPatch eb rb pb abc pc).apply st
    st' .expertBudget = eb ∧
    st' .residentBytes = rb ∧
    st' .pinnedBytes = pb ∧
    st' .allocBatchCap = abc ∧
    st' .prefetchCooldown = pc := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;>
    simp [recordSparseResidencyPatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

theorem sparse_residency_patch_batch_fold_sound
    (obj : ProofObject SparseResidencySlot SparseResidencySlotType)
    (patches : List (Patch SparseResidencySlot SparseResidencySlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

/-! ## 5. Constructive `AlgorithmicRefutation` & Real-Code POO Contract Binding -/

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

def sparsePinnedTierWitness : ExpertResidencyTier :=
  .wavePinnedActive

def naiveFlatAlwaysEvictable (_t : ExpertResidencyTier) : Bool :=
  true

theorem sparse_expert_naive_flat_eviction_refuted_constructively :
    ¬ (∀ t : ExpertResidencyTier,
      (evictableTier t == naiveFlatAlwaysEvictable t) = true) :=
  refuteOptimization_disproves [sparsePinnedTierWitness]
    evictableTier
    naiveFlatAlwaysEvictable
    (fun _ a b => a == b)
    sparsePinnedTierWitness rfl

bind_code_contract sparseExpertResidencyContract
  entry: sparseExpertResidencyEntry
  require_probes: [conformanceProbe "sparse-expert-residency:quint-loader-check",
                   goalAttackProbe "sparse-expert-residency:goal:sparse-expert-wave-pin-and-pressure-shift-corner",
                   goalAttackProbe "sparse-expert-residency:goal:sparse-expert-residency-master-safety",
                   theoreticalBoundRefuteProbe "sparse-expert-residency:attack:sparse-expert-naive-pinned-evict-counterexample"]
  proves: [spine_never_evictable,
           wave_pinned_never_evictable,
           trace_preserves_budget_invariant,
           micro_wave_partition_complete,
           micro_wave_partition_feasible,
           trim_scratch_monotonic_and_preserves_active_pin,
           sparse_expert_naive_flat_eviction_refuted_constructively]

end RealCodeBinding

end Kontinuum.SparseExpertResidencySafety
