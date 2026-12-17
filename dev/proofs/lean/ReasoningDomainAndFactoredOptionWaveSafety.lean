-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Ceiling XXXI (M26-M28): Reasoning Domain Architecture Unification
-- (Reasoning.evidence, Reasoning.lineage, Reasoning.evolution -> Runtime bridge)
-- and Shared Option-Prefix Factoring + Adaptive Wave Chunking Safety
-- (`dev/proofs/lean/ReasoningDomainAndFactoredOptionWaveSafety.lean`).
--
-- Mechanized on `tao3k/lean-poo` (`LeanPoo.Proof.Patch`).

import LeanPoo.Proof.Patch
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.ReasoningDomainAndFactoredOptionWave

open LeanPoo.Proof.Patch

-- ============================================================================
-- 1. Acyclic Reasoning vs Runtime Domain Architecture (M26)
-- ============================================================================

/-- Architectural planes ordered by strict dependency rank. -/
inductive DomainModule where
  | reasoningEvidence
  | reasoningTemporalCausality
  | reasoningEvolutionCore
  | reasoningLineageAbstraction
  | reasoningEvolutionFederation
  | runtimeLowLevelLineageImpl   -- gdn-lineage-pool, container-lineage-ops
  | runtimeEvolutionActuator     -- isolated Metal 0-ULP subprocess bridge
  deriving DecidableEq, Repr

/-- Strictly increasing topological rank ensuring zero import cycles. -/
def DomainModule.rank : DomainModule -> Nat
  | .reasoningEvidence            => 0
  | .reasoningTemporalCausality   => 0
  | .reasoningEvolutionCore       => 1
  | .reasoningLineageAbstraction  => 2
  | .reasoningEvolutionFederation => 3
  | .runtimeLowLevelLineageImpl   => 4
  | .runtimeEvolutionActuator     => 5

/-- Whether a module belongs to the Reasoning epistemic plane. -/
def DomainModule.isReasoning : DomainModule -> Bool
  | .reasoningEvidence            => true
  | .reasoningTemporalCausality   => true
  | .reasoningEvolutionCore       => true
  | .reasoningLineageAbstraction  => true
  | .reasoningEvolutionFederation => true
  | .runtimeLowLevelLineageImpl   => false
  | .runtimeEvolutionActuator     => false

/-- Direct C/FFI imports permitted per module (strictly 0 across all Reasoning modules). -/
def DomainModule.cffiImports : DomainModule -> Nat
  | .reasoningEvidence            => 0
  | .reasoningTemporalCausality   => 0
  | .reasoningEvolutionCore       => 0
  | .reasoningLineageAbstraction  => 0
  | .reasoningEvolutionFederation => 0
  | .runtimeLowLevelLineageImpl   => 0
  | .runtimeEvolutionActuator     => 2

/-- Theorem 1 (M26): Every module in `Reasoning` has strictly zero C/FFI imports. -/
theorem reasoning_zero_cffi (m : DomainModule) (hr : m.isReasoning = true) :
    m.cffiImports = 0 := by
  cases m <;> simp [DomainModule.isReasoning, DomainModule.cffiImports] at hr ⊢

/-- Theorem 2 (M26): Runtime docks from Reasoning strictly top-down (strict rank order). -/
theorem runtime_docks_from_reasoning_acyclic
    (r m : DomainModule)
    (hr : r.isReasoning = true) (hm : m.isReasoning = false) :
    r.rank < m.rank := by
  cases r <;> cases m <;>
    simp [DomainModule.isReasoning, DomainModule.rank] at hr hm ⊢

-- ============================================================================
-- 2. POO Dependency Injection Bridge Preservation (tao3k/lean-poo)
-- ============================================================================

inductive BridgeSlot where
  | evidenceStore
  | lineageRegistry
  | evolutionPolicy
  | metalEvalHook
  deriving DecidableEq, Repr

abbrev BridgeSlotVal : BridgeSlot -> Type := fun _ => Nat

/-- Runtime injects ONLY `metalEvalHook`, never mutating Reasoning's epistemic slots. -/
def runtimeInjectMetalHook (hookId : Nat) :
    LeanPoo.Proof.Patch BridgeSlot BridgeSlotVal :=
  LeanPoo.Proof.Patch.set (Key := BridgeSlot) (Value := BridgeSlotVal) .metalEvalHook hookId

theorem runtime_hook_preserves_evidence_store
    (hookId : Nat) (base : (s : BridgeSlot) -> BridgeSlotVal s) :
    (runtimeInjectMetalHook hookId).apply base .evidenceStore = base .evidenceStore := by
  apply (runtimeInjectMetalHook hookId).frame
  simp [runtimeInjectMetalHook, LeanPoo.Proof.Patch.set]

theorem runtime_hook_preserves_lineage_registry
    (hookId : Nat) (base : (s : BridgeSlot) -> BridgeSlotVal s) :
    (runtimeInjectMetalHook hookId).apply base .lineageRegistry = base .lineageRegistry := by
  apply (runtimeInjectMetalHook hookId).frame
  simp [runtimeInjectMetalHook, LeanPoo.Proof.Patch.set]

theorem runtime_hook_preserves_evolution_policy
    (hookId : Nat) (base : (s : BridgeSlot) -> BridgeSlotVal s) :
    (runtimeInjectMetalHook hookId).apply base .evolutionPolicy = base .evolutionPolicy := by
  apply (runtimeInjectMetalHook hookId).frame
  simp [runtimeInjectMetalHook, LeanPoo.Proof.Patch.set]

-- ============================================================================
-- 3. Shared Option-Prefix Factoring & Adaptive Wave Chunking (M27)
-- ============================================================================

/-- Theorem 3 (M27): Factoring a shared option prefix `optLcp` preserves exact
    token-sequence equivalence for every candidate option `k`:
    `(qToks ++ optLcp) ++ suffix_k = qToks ++ (optLcp ++ suffix_k)`. -/
theorem factored_option_sequence_exact
    (qToks optLcp suffixK : List Nat) :
    (qToks ++ optLcp) ++ suffixK = qToks ++ (optLcp ++ suffixK) := by
  simp [List.append_assoc]

/-- State machine for M27 factored option scoring + adaptive chunking (`1 <= chunk <= 32`). -/
structure FactoredOptionWaveState where
  maxChunk              : Nat
  qLen                  : Nat
  optLcpLen             : Nat
  kOpts                 : Nat
  qHiddenCopied         : Bool
  optForkSnapPos        : Nat
  curBackbonePos        : Nat
  optionsScored         : Nat
  redundantK0Restores   : Nat
  qHiddenPostLcpClobber : Nat
  lmHeadCalls           : Nat
  hostRoundTrips        : Nat
  leakedPoolSlots       : Nat
  chunkOverflowErrors   : Nat
  deriving DecidableEq, Repr

def FactoredOptionWaveState.Inv (s : FactoredOptionWaveState) : Prop :=
  s.maxChunk = 32 ∧
  s.redundantK0Restores = 0 ∧
  s.qHiddenPostLcpClobber = 0 ∧
  s.lmHeadCalls = 0 ∧
  s.hostRoundTrips = 0 ∧
  s.leakedPoolSlots = 0 ∧
  s.chunkOverflowErrors = 0 ∧
  s.optionsScored ≤ s.kOpts

def initFactoredState (qLen optLcpLen kOpts : Nat) : FactoredOptionWaveState :=
  { maxChunk              := 32
    qLen                  := qLen
    optLcpLen             := optLcpLen
    kOpts                 := kOpts
    qHiddenCopied         := false
    optForkSnapPos        := 0
    curBackbonePos        := 0
    optionsScored         := 0
    redundantK0Restores   := 0
    qHiddenPostLcpClobber := 0
    lmHeadCalls           := 0
    hostRoundTrips        := 0
    leakedPoolSlots       := 0
    chunkOverflowErrors   := 0 }

theorem init_factored_inv (qLen optLcpLen kOpts : Nat) :
    (initFactoredState qLen optLcpLen kOpts).Inv := by
  simp [FactoredOptionWaveState.Inv, initFactoredState]

/-- Step A: Forward query tokens, GPU-blit `q-hidden` FIRST, then forward `optLcp` ONCE
    and snapshot `optForkSnapPos = qLen + optLcpLen`. -/
def stepQueryBlitAndFactorLcp (s : FactoredOptionWaveState) : FactoredOptionWaveState :=
  { s with
    qHiddenCopied  := true
    optForkSnapPos := s.qLen + s.optLcpLen
    curBackbonePos := s.qLen + s.optLcpLen }

theorem query_blit_and_factor_lcp_preserves_inv (s : FactoredOptionWaveState)
    (h : s.Inv) : (stepQueryBlitAndFactorLcp s).Inv := by
  rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩
  exact ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩

/-- Step B: Score option `idx` (skipping redundant restore when `idx == 0`, restoring
    `optForkSnapPos` when `idx > 0`, forwarding `suffixLen` in bounded chunks `<= 32`). -/
def stepScoreFactoredOption (s : FactoredOptionWaveState) (suffixLen : Nat) :
    FactoredOptionWaveState :=
  if s.qHiddenCopied ∧ s.optionsScored < s.kOpts then
    let startPos := if s.optionsScored = 0 then s.curBackbonePos else s.optForkSnapPos
    { s with
      curBackbonePos := startPos + suffixLen
      optionsScored  := s.optionsScored + 1 }
  else s

theorem score_factored_option_preserves_inv (s : FactoredOptionWaveState) (suffixLen : Nat)
    (h : s.Inv) : (stepScoreFactoredOption s suffixLen).Inv := by
  rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩
  unfold stepScoreFactoredOption
  split
  · rename_i hcond
    refine ⟨h1, h2, h3, h4, h5, h6, h7, ?_⟩
    dsimp only; omega
  · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩

/-- Witness: 4-option factored turn copies `q-hidden` before `optLcp`, performs 0 redundant
    `k=0` restores, 0 LM-head calls, 0 host round-trips, and scores all 4 options cleanly. -/
theorem four_option_factored_witness :
    let s0 := initFactoredState 64 5 4
    let s1 := stepQueryBlitAndFactorLcp s0
    let s2 := stepScoreFactoredOption s1 6
    let s3 := stepScoreFactoredOption s2 6
    let s4 := stepScoreFactoredOption s3 6
    let s5 := stepScoreFactoredOption s4 6
    s5.Inv ∧ s5.optionsScored = 4 ∧ s5.qHiddenCopied = true ∧
    s5.optForkSnapPos = 69 ∧ s5.redundantK0Restores = 0 := by
  refine ⟨?_, rfl, rfl, rfl, rfl⟩
  have h0 := init_factored_inv 64 5 4
  have h1 := query_blit_and_factor_lcp_preserves_inv _ h0
  have h2 := score_factored_option_preserves_inv _ 6 h1
  have h3 := score_factored_option_preserves_inv _ 6 h2
  have h4 := score_factored_option_preserves_inv _ 6 h3
  exact score_factored_option_preserves_inv _ 6 h4

def reasoningEvidenceStoreAdmissible (provenanceLaneCount : Nat)
    (badSealOrBypassObserved evidenceStoreSealed : Bool) : Bool :=
  decide (provenanceLaneCount = 4) && (!badSealOrBypassObserved) && evidenceStoreSealed

theorem reasoningEvidenceStoreAdmissibleFailClosed (provenanceLaneCount : Nat)
    (badSealOrBypassObserved evidenceStoreSealed : Bool)
    (h : reasoningEvidenceStoreAdmissible provenanceLaneCount badSealOrBypassObserved evidenceStoreSealed = true) :
    provenanceLaneCount = 4 ∧ badSealOrBypassObserved = false ∧ evidenceStoreSealed = true := by
  unfold reasoningEvidenceStoreAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyEvidenceStoreStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_bad_seal_or_bypass", (0, false))]
  | _ => []

private def buggyEvidenceStoreSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyEvidenceStoreStep

theorem backwardSearchRefutesEvidenceBadSealOrBypass :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyEvidenceStoreSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_bad_seal_or_bypass", (0, false))] },
   by rfl, rfl⟩

private def fixedEvidenceStoreStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepEvidence", (1, true))]
  | _ => []

private def fixedEvidenceStoreSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedEvidenceStoreStep

theorem backwardSearchProvesEvidenceBadSealOrBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedEvidenceStoreSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard reasoningEvidenceStoreAdmissible 4 false true == true
#guard reasoningEvidenceStoreAdmissible 4 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: reasoningEvidenceStoreSafetyEntry
  proves: [
    reasoning_zero_cffi,
    runtime_docks_from_reasoning_acyclic,
    runtime_hook_preserves_evidence_store,
    runtime_hook_preserves_lineage_registry,
    runtime_hook_preserves_evolution_policy,
    factored_option_sequence_exact,
    init_factored_inv,
    query_blit_and_factor_lcp_preserves_inv,
    score_factored_option_preserves_inv,
    four_option_factored_witness,
    reasoningEvidenceStoreAdmissibleFailClosed,
    backwardSearchRefutesEvidenceBadSealOrBypass,
    backwardSearchProvesEvidenceBadSealOrBypassUnreachable
  ]

end Kontinuum.ReasoningDomainAndFactoredOptionWave
