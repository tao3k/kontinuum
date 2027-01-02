/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.CertificateMorphAndSwapGuard
  Feature:   CertificateMorphAndSwapGuardSafety

  Unbounded universal safety proofs and kernel-verified `BackwardSearch`
  reverse-thinking refutation for:
    1. Closed-loop entropy-to-certificate rank transitions (`certificate-morph-next-rank`):
       immediate 0-wave snap-back to `ZeroUlpExact` (rank 2) on stale readings,
       surprisal spikes (`h > 3500 mbits`), or narrow top1-top2 logit margins
       (`< 250 milli`), hysteresis + dwell anti-thrash guard on relaxation, and
       immutable caller floor (`eff >= floor`);
    2. Dual-accelerator parity (`certificate-morph-sync-pair?`): attached
       `CertifiedSuper32` and `HolographicMoeCoRouter` never diverge in rank;
    3. Swap-pressure-aware residency admission (`swap-guard-admit-arena-pack?`,
       `swap-guard-admit-wiring?`): blocks double-resident `Q4_0_GPU` arena
       packing under high host swap (`>= 4096 MiB`) or OS pressure (`>= 1`),
       and pauses background PTE wiring under critical pressure (`>= 2`) or
       elevated pressure with heavy swap (`>= 6144 MiB`);
    4. Sound Trace-JIT hit commit accounting (`trace-jit-stage-commit-decision`)
       covering both tree-graft and linear paths without false hits or drops.
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.CertificateMorphAndSwapGuard

open LeanPoo.Verification

/-! ## 1. Unbounded Mathematical Models of SSOT Policy -/

def certBoundedKl : Nat := 0
def certArgmax : Nat := 1
def certZeroUlp : Nat := 2
def minMarginMilli : Nat := 250
def hLoMbits : Nat := 1000
def hHiMbits : Nat := 3500
def hystMbits : Nat := 250
def minDwell : Nat := 2
def swapArenaMaxMb : Nat := 4096
def swapWiringMaxMb : Nat := 6144

def clampRank (r : Nat) : Nat := min certZeroUlp r

def morphNextGovRank (curRank calmDwell : Nat) (fresh : Bool) (hMbits marginMilli : Nat) : Nat :=
  let c := clampRank curRank
  if !fresh || hMbits > hHiMbits || marginMilli < minMarginMilli then
    certZeroUlp
  else if hMbits > hLoMbits then
    if c < certArgmax then certArgmax
    else if c = certZeroUlp && hMbits + hystMbits <= hHiMbits then
      if calmDwell >= minDwell then certArgmax else certZeroUlp
    else c
  else
    if c = certBoundedKl then certBoundedKl
    else if hMbits + hystMbits <= hLoMbits then
      if calmDwell >= minDwell then c - 1 else c
    else c

def morphEffectiveRank (floorRank govRank : Nat) : Nat :=
  max (clampRank floorRank) (clampRank govRank)

def syncPairValid (effRank cs32Rank holoRank : Nat) (cs32On holoOn : Bool) : Bool :=
  (!cs32On || decide (cs32Rank = effRank)) && (!holoOn || decide (holoRank = effRank))

def swapGuardAdmitArena (availMb estPackMb floorMb swapUsedMb pressure : Nat) : Bool :=
  decide (estPackMb > 0) &&
  decide (availMb >= estPackMb + floorMb) &&
  decide (pressure = 0) &&
  decide (swapUsedMb < swapArenaMaxMb)

def swapGuardAdmitWiring (availMb floorMb swapUsedMb pressure : Nat) : Bool :=
  decide (availMb >= floorMb) &&
  decide (pressure < 2) &&
  (decide (pressure = 0) || decide (swapUsedMb < swapWiringMaxMb))

def traceJitStageCommit (peekHit useTree treeGrew linearUsed : Bool) : Bool :=
  peekHit && (if useTree then treeGrew else linearUsed)

/-! ## 2. Unbounded Universal Safety Theorems -/

/-- Theorem CMS-1: Effective certificate rank NEVER weakens the caller's floor. -/
theorem effective_rank_preserves_caller_floor (floorRank govRank : Nat) :
    clampRank floorRank <= morphEffectiveRank floorRank govRank := by
  unfold morphEffectiveRank
  exact Nat.le_max_left _ _

/-- Theorem CMS-2: Stale readings, surprisal spikes (`h > 3500 mbits`), or narrow
top1-top2 margins (`margin < 250 milli`) ALWAYS snap immediately to `ZeroUlpExact` (rank 2). -/
theorem unsafe_sensor_snaps_immediately_to_zero_ulp
    (curRank dwell hMbits marginMilli : Nat) (fresh : Bool)
    (h : fresh = false ∨ hMbits > hHiMbits ∨ marginMilli < minMarginMilli) :
    morphNextGovRank curRank dwell fresh hMbits marginMilli = certZeroUlp := by
  unfold morphNextGovRank
  rcases h with rfl | hhi | hmg
  · simp
  · simp [hhi]
  · simp [hmg]

/-- Theorem CMS-3: A single calm wave (`dwell < minDwell`) NEVER relaxes `ZeroUlpExact`
downward (anti-thrash dwell guard). -/
theorem zero_ulp_never_relaxes_before_min_dwell
    (dwell hMbits marginMilli : Nat) (fresh : Bool)
    (hdw : dwell < minDwell) :
    morphNextGovRank certZeroUlp dwell fresh hMbits marginMilli = certZeroUlp := by
  unfold morphNextGovRank
  have hge : ¬ (dwell >= minDwell) := Nat.not_le.mpr hdw
  simp [clampRank, certZeroUlp, certArgmax, certBoundedKl, hge]

/-- Theorem CMS-4: Attached `CertifiedSuper32` and `HolographicMoeCoRouter` with
divergent ranks strictly fail `syncPairValid`. -/
theorem divergent_dual_accelerators_fail_parity
    (eff r1 r2 : Nat) (h : r1 ≠ eff ∨ r2 ≠ eff) :
    syncPairValid eff r1 r2 true true = false := by
  unfold syncPairValid
  rcases h with h1 | h2
  · simp [h1]
  · simp [h2]

/-- Theorem CMS-5: Heavy dense `Q4_0_GPU` arena packing is ALWAYS blocked under
elevated host swap (`>= 4096 MiB`) or any non-zero OS memory pressure. -/
theorem swap_guard_blocks_arena_under_swap_or_pressure
    (avail est floor swapUsed pres : Nat)
    (h : swapUsed >= swapArenaMaxMb ∨ pres > 0) :
    swapGuardAdmitArena avail est floor swapUsed pres = false := by
  unfold swapGuardAdmitArena
  rcases h with hsw | hpr
  · have hnl : ¬ (swapUsed < swapArenaMaxMb) := Nat.not_lt.mpr hsw
    simp [hnl]
  · have hne : pres ≠ 0 := Nat.ne_of_gt hpr
    simp [hne]

/-- Theorem CMS-6: Background PTE wiring pauses cleanly under critical OS pressure
(`>= 2`) or elevated pressure (`>= 1`) combined with heavy swap (`>= 6144 MiB`). -/
theorem swap_guard_pauses_wiring_under_critical_or_heavy_swap
    (avail floor swapUsed pres : Nat)
    (h : pres >= 2 ∨ (pres > 0 ∧ swapUsed >= swapWiringMaxMb)) :
    swapGuardAdmitWiring avail floor swapUsed pres = false := by
  unfold swapGuardAdmitWiring
  rcases h with hcrit | ⟨hpos, hsw⟩
  · have hnl : ¬ (pres < 2) := Nat.not_lt.mpr hcrit
    simp [hnl]
  · have hne : pres ≠ 0 := Nat.ne_of_gt hpos
    have hns : ¬ (swapUsed < swapWiringMaxMb) := Nat.not_lt.mpr hsw
    simp [hne, hns]

/-- Theorem CMS-7: Linear non-tree Trace-JIT proposals commit iff `peekHit ∧ linearUsed`. -/
theorem linear_trace_jit_commits_iff_used (peekHit treeGrew linearUsed : Bool) :
    traceJitStageCommit peekHit false treeGrew linearUsed = (peekHit && linearUsed) := rfl

/-- Theorem CMS-8: Tree-mode Trace-JIT proposals NEVER commit when `treeGrew = false`. -/
theorem tree_trace_jit_never_commits_without_growth (peekHit linearUsed : Bool) :
    traceJitStageCommit peekHit true false linearUsed = false := by
  cases peekHit <;> rfl

/-! ## 3. Kernel-Verified `BackwardSearch` Reverse-Thinking Refutation -/

inductive MorphGuardState where
  | init
  | convergedSafe
  | badRelaxOnSpikeOrLowMargin
  | badFloorWeakened
  | badArenaPackUnderSwap
  | badSplitBrainOrDroppedTjitHit
  deriving DecidableEq, Repr

inductive MorphGuardAction where
  | legacyMorphWithoutMarginGate
  | legacyMorphIgnoringFloor
  | legacyArenaPackIgnoringSwap
  | legacyPeekOnlyWithoutCommit
  | safeClosedLoopMorph
  | safeSwapGuardedAdmission
  | safeDualCommitTjit
  deriving DecidableEq, Repr

def legacyStepRel : MorphGuardState → MorphGuardAction → MorphGuardState → Prop
  | .init, .legacyMorphWithoutMarginGate, .badRelaxOnSpikeOrLowMargin => True
  | .init, .legacyMorphIgnoringFloor,     .badFloorWeakened => True
  | .init, .legacyArenaPackIgnoringSwap,  .badArenaPackUnderSwap => True
  | .init, .legacyPeekOnlyWithoutCommit,  .badSplitBrainOrDroppedTjitHit => True
  | _, _, _ => False

def legacyPredecessors : MorphGuardState → List (MorphGuardAction × MorphGuardState)
  | .badRelaxOnSpikeOrLowMargin     => [(.legacyMorphWithoutMarginGate, .init)]
  | .badFloorWeakened               => [(.legacyMorphIgnoringFloor, .init)]
  | .badArenaPackUnderSwap          => [(.legacyArenaPackIgnoringSwap, .init)]
  | .badSplitBrainOrDroppedTjitHit  => [(.legacyPeekOnlyWithoutCommit, .init)]
  | _ => []

def legacyBackwardSys : BackwardSystem MorphGuardState MorphGuardAction where
  isInit := fun s => decide (s = .init)
  stepRel := legacyStepRel
  predecessors := legacyPredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [legacyPredecessors] at hMem
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial

def safeStepRel : MorphGuardState → MorphGuardAction → MorphGuardState → Prop
  | .init, .safeClosedLoopMorph,      .convergedSafe => True
  | .init, .safeSwapGuardedAdmission, .convergedSafe => True
  | .init, .safeDualCommitTjit,       .convergedSafe => True
  | _, _, _ => False

def safePredecessors : MorphGuardState → List (MorphGuardAction × MorphGuardState)
  | .convergedSafe =>
      [(.safeClosedLoopMorph, .init),
       (.safeSwapGuardedAdmission, .init),
       (.safeDualCommitTjit, .init)]
  | _ => []

def safeBackwardSys : BackwardSystem MorphGuardState MorphGuardAction where
  isInit := fun s => decide (s = .init)
  stepRel := safeStepRel
  predecessors := safePredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safePredecessors] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem CMS-9 (Reverse-Thinking Refutation): Kernel `backwardSearch` constructively
synthesizes counterexample `AttackTrace`s reaching BOTH `badArenaPackUnderSwap` and
`badSplitBrainOrDroppedTjitHit` in the legacy unguarded system. -/
theorem legacy_morph_and_swap_refuted_by_backward_search :
    (∃ tr, backwardSearch legacyBackwardSys [.badArenaPackUnderSwap] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyBackwardSys [.badSplitBrainOrDroppedTjitHit] 4 16 = .refuted tr) := by
  exact ⟨⟨{ initial := .init, steps := [(.legacyArenaPackIgnoringSwap, .badArenaPackUnderSwap)] }, rfl⟩,
         ⟨{ initial := .init, steps := [(.legacyPeekOnlyWithoutCommit, .badSplitBrainOrDroppedTjitHit)] }, rfl⟩⟩

/-- Theorem CMS-10 (Safe Exhaustion): Kernel `backwardSearch` exhausts ALL 4 bad states
under the enforced SSOT safe system with ZERO reachable attacks. -/
theorem safe_morph_and_swap_exhausts_all_bad_states :
    backwardSearch safeBackwardSys
      [.badRelaxOnSpikeOrLowMargin, .badFloorWeakened,
       .badArenaPackUnderSwap, .badSplitBrainOrDroppedTjitHit] 4 16 =
    .exhausted 4 := rfl

/-! ## 4. Machine-Audited Refutation Receipt Binding -/

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract certificateMorphAndSwapGuardContract
  entry:  certificateMorphAndSwapGuardEntry
  proves: [effective_rank_preserves_caller_floor,
           unsafe_sensor_snaps_immediately_to_zero_ulp,
           zero_ulp_never_relaxes_before_min_dwell,
           divergent_dual_accelerators_fail_parity,
           swap_guard_blocks_arena_under_swap_or_pressure,
           swap_guard_pauses_wiring_under_critical_or_heavy_swap,
           linear_trace_jit_commits_iff_used,
           tree_trace_jit_never_commits_without_growth,
           legacy_morph_and_swap_refuted_by_backward_search,
           safe_morph_and_swap_exhausts_all_bad_states]
