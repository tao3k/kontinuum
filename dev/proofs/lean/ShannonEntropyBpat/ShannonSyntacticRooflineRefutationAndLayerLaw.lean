/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Kontinuum.ShannonEntropyBpat.SyntacticRooflineRefutation
  Domain:    Core Shannon Refutation of Syntactic Roofline, Architectural Layer Law, & Zero-Hardcode Adaptivity

  Object-modular `LeanPoo` formalization (`C3` prototype hierarchy, `SlotSpec`
  open recursion, and `ProofObject` / `Certificate` / `closePending` selective
  invalidation). Decomposed from the former monolithic 29-section file into
  cohesive domain modules.

  Zero `sorry`, zero custom axioms.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.ShannonEntropyBpat.SyntacticRooflineRefutation

open LeanPoo.Prototype
open LeanPoo.Proof

-- ============================================================================
-- 1. Formal Refutation of Syntactic Roofline by Shannon Counterexamples
-- ============================================================================

/-- Syntactic Roofline lower-bound hypothesis: claims every token requires
    unconditional transfer of `activeWeightBytes > 0` and linear state
    `ctxLen * kvBytesPerToken`. -/
def syntacticRooflineTokenBytes (activeWeightBytes : Nat) : Nat :=
  activeWeightBytes

def syntacticRooflineStateBytes (ctxLen kvBytesPerToken : Nat) : Nat :=
  ctxLen * kvBytesPerToken

/-- Shannon information-theoretic transfer cost:
    when conditional entropy `condEntropyMilliNats = 0` and draft KL divergence
    `draftKlMilliNats = 0` (Tier-0 deterministic grammar / exact sufficient-statistic
    collapse), ZERO neural weight bytes are information-theoretically required. -/
def shannonRequiredTokenBytes
    (condEntropyMilliNats draftKlMilliNats activeWeightBytes : Nat) : Nat :=
  if condEntropyMilliNats == 0 && draftKlMilliNats == 0 then 0 else activeWeightBytes

/-- Shannon sufficient-statistic folded state (`EMUU-KV + OOPP + GDN Tree-WY`):
    clamped strictly by constant budget `emuuCapBytes` independent of `ctxLen`. -/
def shannonFoldedStateBytes (ctxLen kvBytesPerToken emuuCapBytes : Nat) : Nat :=
  min (ctxLen * kvBytesPerToken) emuuCapBytes

/-- Concurrency capacity `k* = floor(poolBytes / max(1, statePerReqBytes))`. -/
def concurrencyCapacity (poolBytes statePerReqBytes : Nat) : Nat :=
  poolBytes / max 1 statePerReqBytes

/-- Residency-aware Shannon BPAT marginal cold-byte admission (exact cross-multiplied
    inequality, preserving `0-ULP` depth-0 target anchor). -/
def shannonBpatMarginalColdAdmissible
    (depth piBps baseBytes deltaComputeBytes deltaColdExperts expBytes rhoTierBps minGainBps : Nat) : Bool :=
  if depth == 0 then true
  else
    minGainBps * (deltaComputeBytes * 10000 + deltaColdExperts * expBytes * rhoTierBps)
      ≤ piBps * baseBytes * 10000

/-- Counterexample 1: Zero-entropy span strictly refutes Syntactic Roofline's
    `bytes >= activeWeightBytes > 0` assumption. -/
theorem syntactic_roofline_refuted_by_zero_entropy_span
    (activeWeightBytes : Nat) (hActive : 0 < activeWeightBytes) :
    shannonRequiredTokenBytes 0 0 activeWeightBytes = 0 ∧
    shannonRequiredTokenBytes 0 0 activeWeightBytes < syntacticRooflineTokenBytes activeWeightBytes := by
  unfold shannonRequiredTokenBytes syntacticRooflineTokenBytes
  simp [hActive]

/-- Counterexample 2: For ANY finite memory pool `poolBytes` and linear KV slope
    `kvBytesPerToken > 0`, there exists a context length `L` where Syntactic Roofline
    collapses concurrency to `0`, whereas Shannon sufficient-statistic folding
    (`1 <= emuuCapBytes <= poolBytes`) maintains `concurrency >= 1` for ALL `L`. -/
theorem syntactic_roofline_refuted_by_sufficient_statistic_folding
    (poolBytes kvBytesPerToken emuuCapBytes : Nat)
    (hKv : 0 < kvBytesPerToken)
    (hEmuuPos : 0 < emuuCapBytes)
    (hEmuuFits : emuuCapBytes ≤ poolBytes) :
    (∃ ctxLen : Nat,
      poolBytes < syntacticRooflineStateBytes ctxLen kvBytesPerToken ∧
      concurrencyCapacity poolBytes (syntacticRooflineStateBytes ctxLen kvBytesPerToken) = 0) ∧
    (∀ ctxLen : Nat,
      shannonFoldedStateBytes ctxLen kvBytesPerToken emuuCapBytes ≤ emuuCapBytes ∧
      1 ≤ concurrencyCapacity poolBytes (shannonFoldedStateBytes ctxLen kvBytesPerToken emuuCapBytes)) := by
  constructor
  · refine ⟨poolBytes + 1, ?_, ?_⟩
    · unfold syntacticRooflineStateBytes
      have h1 : (poolBytes + 1) * 1 ≤ (poolBytes + 1) * kvBytesPerToken :=
        Nat.mul_le_mul_left (poolBytes + 1) hKv
      omega
    · unfold concurrencyCapacity syntacticRooflineStateBytes
      have h1 : (poolBytes + 1) * 1 ≤ (poolBytes + 1) * kvBytesPerToken :=
        Nat.mul_le_mul_left (poolBytes + 1) hKv
      have hGt : poolBytes < max 1 ((poolBytes + 1) * kvBytesPerToken) := by omega
      exact Nat.div_eq_of_lt hGt
  · intro ctxLen
    have hBound : shannonFoldedStateBytes ctxLen kvBytesPerToken emuuCapBytes ≤ emuuCapBytes := by
      unfold shannonFoldedStateBytes; exact Nat.min_le_right _ _
    refine ⟨hBound, ?_⟩
    unfold concurrencyCapacity
    have hDenLe : max 1 (shannonFoldedStateBytes ctxLen kvBytesPerToken emuuCapBytes) ≤ poolBytes := by
      omega
    have hDenPos : 0 < max 1 (shannonFoldedStateBytes ctxLen kvBytesPerToken emuuCapBytes) := by
      omega
    exact (Nat.le_div_iff_mul_le hDenPos).2 (by omega)

/-- Counterexample 3: Blind syntactic speculation width scaling (`sglang#50336` anti-pattern)
    is refuted when a non-root speculative fork incurs cold-expert DMA exceeding its
    Shannon expected gain, while depth-0 `0-ULP` anchoring remains unconditional. -/
theorem syntactic_roofline_refuted_by_shannon_cold_byte_pruning :
    shannonBpatMarginalColdAdmissible 0 100 2000 200 100 2 500000 10300 = true ∧
    shannonBpatMarginalColdAdmissible 1 2500 2000 200 0 2 500000 10300 = true ∧
    shannonBpatMarginalColdAdmissible 1 2500 2000 200 10 2 500000 10300 = false := by
  decide

-- ============================================================================
-- 2. Universal Quantified Architectural Layer Law (ZERO Hardcoded Filenames!)
-- ============================================================================

/-- Abstract architectural layers (strict DAG, zero concrete filenames in proofs). -/
inductive ArchLayer where
  | stdCore
  | profilesSpec
  | runtimeDomain
  | serverFeatureAdapter
  | serverHttpCore
  deriving DecidableEq, Repr

/-- Directed dependency admissibility between architectural layers:
    - `stdCore`: pure foundation (cannot import `profilesSpec`, `runtimeDomain`, or `server*`).
    - `profilesSpec`: declarative specs (may import `stdCore`, `profilesSpec`).
    - `runtimeDomain`: transport-agnostic runtime (cannot import ANY `server*`).
    - `serverFeatureAdapter`: thin bridge under `server/*/features/*` (may import `runtimeDomain`).
    - `serverHttpCore`: pure HTTP transport/routing/lifecycle (FORBIDS `runtimeDomain`!). -/
def layerEdgeAllowed (src dst : ArchLayer) : Bool :=
  match src, dst with
  | .stdCore, .stdCore => true
  | .stdCore, _ => false
  | .profilesSpec, .stdCore => true
  | .profilesSpec, .profilesSpec => true
  | .profilesSpec, _ => false
  | .runtimeDomain, .serverHttpCore => false
  | .runtimeDomain, .serverFeatureAdapter => false
  | .runtimeDomain, _ => true
  | .serverFeatureAdapter, _ => true
  | .serverHttpCore, .runtimeDomain => false
  | .serverHttpCore, _ => true

structure ModuleDecl where
  layer : ArchLayer
  deps  : List ArchLayer
  deriving DecidableEq, Repr

def moduleLayerValid (m : ModuleDecl) : Bool :=
  m.deps.all (fun d => layerEdgeAllowed m.layer d)

/-- Universal Layer Purity Theorem (quantified over EVERY module `m`, ZERO filenames!):
    1. Every valid `serverHttpCore` module has ZERO `runtimeDomain` dependencies.
    2. Every valid `runtimeDomain` module has ZERO `serverHttpCore` / `serverFeatureAdapter` dependencies.
    3. Every valid `stdCore` module depends ONLY on `stdCore`. -/
theorem universal_layer_purity_law (m : ModuleDecl) (hValid : moduleLayerValid m = true) :
    (m.layer = .serverHttpCore → ∀ d ∈ m.deps, d ≠ .runtimeDomain) ∧
    (m.layer = .runtimeDomain → ∀ d ∈ m.deps, d ≠ .serverHttpCore ∧ d ≠ .serverFeatureAdapter) ∧
    (m.layer = .stdCore → ∀ d ∈ m.deps, d = .stdCore) := by
  have hAll : ∀ d ∈ m.deps, layerEdgeAllowed m.layer d = true := by
    unfold moduleLayerValid at hValid
    simpa [List.all_eq_true] using hValid
  refine ⟨?_, ?_, ?_⟩
  · intro hSrc d hMem hBad
    have hEdge := hAll d hMem
    rw [hSrc, hBad] at hEdge
    cases hEdge
  · intro hSrc d hMem
    have hEdge := hAll d hMem
    rw [hSrc] at hEdge
    constructor
    · intro hBad; rw [hBad] at hEdge; cases hEdge
    · intro hBad; rw [hBad] at hEdge; cases hEdge
  · intro hSrc d hMem
    have hEdge := hAll d hMem
    rw [hSrc] at hEdge
    cases d <;> simp [layerEdgeAllowed] at hEdge ⊢

-- ============================================================================
-- 3. Universal Adaptive Host-Budget Law & Refutation of Hardcoded Constants
-- ============================================================================

/-- Proportional adaptive arena headroom floor: `25%` of live host UMA (`>= 1024 MiB`),
    scale-invariant across 8 GiB .. 512+ GiB hosts. -/
def adaptiveArenaFloorMib (hostRamMib : Nat) : Nat :=
  max 1024 ((hostRamMib * 2500) / 10000)

/-- Any hardcoded constant `C` is formally refuted as a universal host budget:
    there ALWAYS exists a valid host RAM tier `hostRamMib >= 2048` where `C != adaptiveArenaFloorMib hostRamMib`. -/
theorem hardcoded_constant_budget_always_refuted (hardcodedMib : Nat) :
    ∃ hostRamMib : Nat, 2048 ≤ hostRamMib ∧ adaptiveArenaFloorMib hostRamMib ≠ hardcodedMib := by
  by_cases h : hardcodedMib = 2048
  · refine ⟨16384, by omega, ?_⟩
    rw [h]; decide
  · refine ⟨8192, by omega, ?_⟩
    unfold adaptiveArenaFloorMib
    omega

/-- Monotonicity and strict upper bound (`adaptiveArenaFloorMib < hostRamMib`) for all `hostRamMib >= 2048`. -/
theorem adaptive_arena_floor_universal_scale_invariance
    (ram1 ram2 : Nat) (hLo : 2048 ≤ ram1) (hLe : ram1 ≤ ram2) :
    1024 ≤ adaptiveArenaFloorMib ram1 ∧
    adaptiveArenaFloorMib ram1 ≤ adaptiveArenaFloorMib ram2 ∧
    adaptiveArenaFloorMib ram1 < ram1 ∧
    adaptiveArenaFloorMib 8192 = 2048 ∧
    adaptiveArenaFloorMib 16384 = 4096 ∧
    adaptiveArenaFloorMib 32768 = 8192 ∧
    adaptiveArenaFloorMib 65536 = 16384 := by
  unfold adaptiveArenaFloorMib
  have hMul : ram1 * 2500 ≤ ram2 * 2500 := Nat.mul_le_mul_right 2500 hLe
  have hDiv : (ram1 * 2500) / 10000 ≤ (ram2 * 2500) / 10000 := Nat.div_le_div_right hMul
  refine ⟨by omega, by omega, by omega, by decide, by decide, by decide, by decide⟩

/-! ## `LeanPoo` Core ProofObject & Modular Suite Hierarchy (`C3` + `SlotSpec` + `Invalidation`) -/

def shannonRooflineSuiteHierarchy : List (String × List String) :=
  [ ("shannon-first-principles-base",       [])
  , ("syntactic-roofline-refutation",       ["shannon-first-principles-base"])
  , ("universal-layer-purity",              ["shannon-first-principles-base"])
  , ("adaptive-host-budget-invariance",     ["shannon-first-principles-base"])
  , ("elastic-residency-and-bpat-solver",   ["adaptive-host-budget-invariance"])
  , ("dflash-observer-governance",          ["syntactic-roofline-refutation"])
  , ("prefill-safety-and-posthook-closure", ["universal-layer-purity"])
  , ("coalesced-moe-hoisted-kernel",        ["syntactic-roofline-refutation"])
  , ("recurrent-overram-and-indcache",      ["adaptive-host-budget-invariance"])
  , ("shannon-bpat-modular-suite",
      [ "elastic-residency-and-bpat-solver"
      , "dflash-observer-governance"
      , "prefill-safety-and-posthook-closure"
      , "coalesced-moe-hoisted-kernel"
      , "recurrent-overram-and-indcache" ]) ]

#guard (LeanPoo.Prototype.C3.linearize shannonRooflineSuiteHierarchy "shannon-bpat-modular-suite").toOption.isSome

def coreSlotMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

theorem core_slot_spec_open_recursion
    (baseSpec : SlotSpec Self α) (modifier : Self → Next α → α)
    (self : Self) (fallback : Next α) :
    Method.compose (coreSlotMethod (some (.computed modifier))) baseSpec.toMethod self fallback =
      modifier self (fun _ => baseSpec.toMethod self fallback) ∧
    Method.compose (coreSlotMethod (Self := Self) (α := α) none) baseSpec.toMethod =
      baseSpec.toMethod :=
  ⟨rfl, Method.compose_identity_left baseSpec.toMethod⟩

inductive CoreLawSlot where
  | activeWeightBytes
  | moduleLayer
  | hostRamMib
  deriving DecidableEq, Repr

@[reducible] def CoreLawVal : CoreLawSlot → Type
  | .activeWeightBytes => Nat
  | .moduleLayer       => ArchLayer
  | .hostRamMib        => Nat

abbrev CoreLawState := LeanPoo.Proof.State CoreLawSlot CoreLawVal
abbrev CoreLawPatch := LeanPoo.Proof.Patch CoreLawSlot CoreLawVal

def oblCoreRooflineRefutation : Obligation CoreLawSlot CoreLawVal where
  dependencies := [.activeWeightBytes]
  holds := fun st =>
    0 < st .activeWeightBytes →
      shannonRequiredTokenBytes 0 0 (st .activeWeightBytes) <
        syntacticRooflineTokenBytes (st .activeWeightBytes)
  stable := by
    intro before after hAgree hHolds hPos
    have hW : before .activeWeightBytes = after .activeWeightBytes :=
      hAgree .activeWeightBytes (by simp)
    rw [← hW]
    exact hHolds (by rw [hW]; exact hPos)

def oblCoreLayerPurity : Obligation CoreLawSlot CoreLawVal where
  dependencies := [.moduleLayer]
  holds := fun st => layerEdgeAllowed (st .moduleLayer) (st .moduleLayer) = true
  stable := by
    intro before after hAgree hHolds
    have hL : before .moduleLayer = after .moduleLayer := hAgree .moduleLayer (by simp)
    rw [← hL]
    exact hHolds

def oblCoreAdaptiveBudget : Obligation CoreLawSlot CoreLawVal where
  dependencies := [.hostRamMib]
  holds := fun st =>
    adaptiveArenaFloorMib (st .hostRamMib) ≤ adaptiveArenaFloorMib (2 * st .hostRamMib)
  stable := by
    intro before after hAgree hHolds
    have hR : before .hostRamMib = after .hostRamMib := hAgree .hostRamMib (by simp)
    rw [← hR]
    exact hHolds

def canonicalCoreLawObligations : List (Obligation CoreLawSlot CoreLawVal) :=
  [oblCoreRooflineRefutation, oblCoreLayerPurity, oblCoreAdaptiveBudget]

def coreBudgetHotPatch (newHostRamMib : Nat) : CoreLawPatch :=
  Patch.set (Key := CoreLawSlot) (Value := CoreLawVal) .hostRamMib newHostRamMib

theorem core_law_patch_selective_recertification
    (st : CoreLawState) (newHostRamMib : Nat)
    (hCert : Certificate ⟨st, canonicalCoreLawObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, canonicalCoreLawObligations⟩ (coreBudgetHotPatch newHostRamMib)) := by
  apply LeanPoo.Proof.closePending ⟨st, canonicalCoreLawObligations⟩ (coreBudgetHotPatch newHostRamMib) hCert
  intro obl hPending
  have hElem : obl ∈ canonicalCoreLawObligations.filter (fun o =>
      !(changedDependencies o (coreBudgetHotPatch newHostRamMib)).isEmpty) := by
    simpa [pending, coreBudgetHotPatch, Patch.set] using hPending
  have hOnly : obl = oblCoreAdaptiveBudget := by
    simp [canonicalCoreLawObligations, changedDependencies, coreBudgetHotPatch, Patch.set,
          oblCoreRooflineRefutation, oblCoreLayerPurity, oblCoreAdaptiveBudget] at hElem
    exact hElem
  subst hOnly
  show adaptiveArenaFloorMib newHostRamMib ≤ adaptiveArenaFloorMib (2 * newHostRamMib)
  unfold adaptiveArenaFloorMib
  omega

end Kontinuum.ShannonEntropyBpat.SyntacticRooflineRefutation
