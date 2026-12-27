/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Submodule 24: AGM First-Class Tombstone Non-Substitution, Stratum-2 Query
  Boundary Isolation, and 5-Bit Core Epistemic Ownership Contract Safety
  (Theorems 115-117). Pure zero-Mathlib Lean 4 (`-DwarningAsError=true`).
-/

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting.AgmTombstoneAndCoreOwnership

-- ============================================================================
-- Refutation & Theorem 115: AGM First-Class Tombstone Non-Substitution &
-- Zero-Leakage Secret Redaction (`delLeaks = 0`, `neighborSubst = false`)
-- ============================================================================

structure AgmTombstoneProjection where
  predicateRetracted   : Bool
  tombstoneFirstClass  : Bool
  tombstoneBeforeFacts : Bool
  secretScrubApplied   : Bool
  neighborActiveCount  : Nat
  secretLeaks          : Nat
  deriving DecidableEq, Repr

/-- Predicts whether a reader can mistakenly substitute an active neighbor
    predicate when answering a query about a retracted predicate: possible iff
    the tombstone is NOT first-class / NOT prioritized ahead of active facts
    while neighbor predicates exist. -/
def neighborSubstitutionRisk (p : AgmTombstoneProjection) : Bool :=
  p.predicateRetracted &&
  (!(p.tombstoneFirstClass && p.tombstoneBeforeFacts)) &&
  decide (p.neighborActiveCount ≥ 1)

/-- Fail-closed AGM tombstone projection soundness predicate: requires first-class
    tombstone markers rendered ahead of active facts, secret scrubbing enabled,
    and strictly zero residual secret leaks (`secretLeaks = 0`). -/
def agmTombstoneSafe (p : AgmTombstoneProjection) : Bool :=
  p.tombstoneFirstClass &&
  p.tombstoneBeforeFacts &&
  p.secretScrubApplied &&
  (p.secretLeaks == 0)

/-- Refutation 115: Burying tombstones below active facts while semantically
    similar neighbor predicates remain active creates neighbor-substitution risk
    (`neighborSubstitutionRisk = true`, `agmTombstoneSafe = false`). -/
theorem refutation_115_buried_tombstone_allows_neighbor_substitution :
    ∃ p : AgmTombstoneProjection,
      p.predicateRetracted = true ∧
      p.tombstoneBeforeFacts = false ∧
      neighborSubstitutionRisk p = true ∧
      agmTombstoneSafe p = false := by
  exact ⟨⟨true, false, false, true, 2, 0⟩, rfl, rfl, rfl, rfl⟩

/-- Theorem 115a: Promoting AGM tombstones to first-class markers rendered
    ahead of active facts with active secret scrubbing eliminates neighbor
    substitution (`neighborSubstitutionRisk = false`) and conserves zero
    secret leakage (`secretLeaks = 0`) for any number of active neighbors. -/
theorem theorem_115a_first_class_agm_tombstone_blocks_substitution_and_leaks
    (p : AgmTombstoneProjection)
    (hSafe : agmTombstoneSafe p = true) :
    neighborSubstitutionRisk p = false ∧ p.secretLeaks = 0 := by
  unfold agmTombstoneSafe at hSafe
  cases hF : p.tombstoneFirstClass <;>
    cases hB : p.tombstoneBeforeFacts <;>
    cases hS : p.secretScrubApplied <;>
    simp [hF, hB, hS] at hSafe
  refine ⟨?_, hSafe⟩
  simp [neighborSubstitutionRisk, hF, hB]

-- ============================================================================
-- Refutation & Theorem 116: Stratum-2 Query Boundary Isolation Without
-- Breaking Star-Causal Org Turn-Envelope or Stratum-0 Anchor Digest
-- ============================================================================

structure Stratum2QueryEnvelope where
  hasOrgStrata          : Bool
  singleUserOrg         : Bool
  orgOutlineClosed      : Bool
  explicitAnswerCue     : Bool
  anchorDigestBefore    : Nat
  anchorDigestAfter     : Nat
  deriving DecidableEq, Repr

/-- Predicts Org outline continuation bleed when Stratum-2 leaves the Org
    outline unclosed or omits an explicit plain-text answer cue. -/
def orgHeadingBleedRisk (e : Stratum2QueryEnvelope) : Bool :=
  e.hasOrgStrata && (!(e.orgOutlineClosed && e.explicitAnswerCue))

/-- Admissibility predicate for Stratum-2 query-tail framing: preserves Org
    strata, single-user Org contract, byte-identical Stratum-0 anchor digest,
    and closes the Org outline with an explicit plain-text response boundary. -/
def stratum2BoundarySafe (e : Stratum2QueryEnvelope) : Bool :=
  e.hasOrgStrata &&
  e.singleUserOrg &&
  e.orgOutlineClosed &&
  e.explicitAnswerCue &&
  (e.anchorDigestBefore == e.anchorDigestAfter)

/-- Refutation 116: Appending a raw query directly beneath nested Org headings
    without closing the outline leaves `orgHeadingBleedRisk = true` and fails
    `stratum2BoundarySafe`. -/
theorem refutation_116_unclosed_org_tail_causes_heading_bleed :
    ∃ e : Stratum2QueryEnvelope,
      e.hasOrgStrata = true ∧
      e.orgOutlineClosed = false ∧
      orgHeadingBleedRisk e = true ∧
      stratum2BoundarySafe e = false := by
  exact ⟨⟨true, true, false, false, 42, 42⟩, rfl, rfl, rfl, rfl⟩

/-- Theorem 116a: A boundary-safe Stratum-2 framing eliminates Org heading
    continuation bleed (`orgHeadingBleedRisk = false`) while preserving
    `hasOrgStrata = true`, `singleUserOrg = true`, and exact Stratum-0
    anchor-digest invariance (`anchorDigestAfter = anchorDigestBefore`). -/
theorem theorem_116a_closed_stratum2_boundary_prevents_bleed_and_preserves_kv_anchor
    (e : Stratum2QueryEnvelope)
    (hSafe : stratum2BoundarySafe e = true) :
    orgHeadingBleedRisk e = false ∧
    e.hasOrgStrata = true ∧
    e.singleUserOrg = true ∧
    e.anchorDigestAfter = e.anchorDigestBefore := by
  unfold stratum2BoundarySafe at hSafe
  cases hO : e.hasOrgStrata <;>
    cases hS : e.singleUserOrg <;>
    cases hC : e.orgOutlineClosed <;>
    cases hA : e.explicitAnswerCue <;>
    simp [hO, hS, hC, hA] at hSafe
  exact ⟨by simp [orgHeadingBleedRisk, hO, hC, hA], rfl, rfl, hSafe.symm⟩

-- ============================================================================
-- Refutation & Theorem 117: 5-Bit Core Epistemic Ownership Contract
-- (`fullMask = 31 = #b11111`, Zero Cognitive Modules or Topic Maps in Bench)
-- ============================================================================

structure CoreOwnershipContractState where
  benchHardcodedSignals : Nat
  benchTopicHardcodes   : Nat
  benchCognitiveModules : Nat
  corePolicyDelegated   : Bool
  kvEnvelopeAdmitted    : Bool
  strictlyBlindZeroComp : Bool
  deriving DecidableEq, Repr

/-- Computes the 5-bit obligation discharge mask mirroring
    `memory-architecture-contract.ss` (`FormalProofKernelCap.`):
      bit 0 (1)  : zero benchmark hardcoding & zero topic maps
      bit 1 (2)  : core reasoning policy delegation
      bit 2 (4)  : Star-Causal EMUU-KV Org envelope admission
      bit 3 (8)  : strictly blind ingest + zero lossy compression
      bit 4 (16) : zero epistemic parser / DReD modules in `memory-bench/` -/
def fiveBitDischargedMask (s : CoreOwnershipContractState) : Nat :=
  (if (s.benchHardcodedSignals == 0 && s.benchTopicHardcodes == 0) then 1 else 0) +
  (if s.corePolicyDelegated then 2 else 0) +
  (if s.kvEnvelopeAdmitted then 4 else 0) +
  (if s.strictlyBlindZeroComp then 8 else 0) +
  (if s.benchCognitiveModules == 0 then 16 else 0)

def fiveBitFullMask : Nat := 31

def fiveBitContractAdmitted (s : CoreOwnershipContractState) : Bool :=
  fiveBitDischargedMask s == fiveBitFullMask

/-- Refutation 117: Leaving epistemic parsers or DReD ingestors inside
    `memory-bench/` (`benchCognitiveModules > 0`) or hardcoding dataset topic
    groups (`benchTopicHardcodes > 0`) leaves the 5-bit mask strictly below
    `31` and fails closed (`fiveBitContractAdmitted = false`). -/
theorem refutation_117_bench_cognitive_modules_or_topic_maps_fail_5bit_contract :
    ∃ s : CoreOwnershipContractState,
      s.benchCognitiveModules = 2 ∧
      s.benchTopicHardcodes = 6 ∧
      fiveBitDischargedMask s < fiveBitFullMask ∧
      fiveBitContractAdmitted s = false := by
  exact ⟨⟨0, 6, 2, true, true, true⟩, rfl, rfl, by decide, rfl⟩

/-- Theorem 117a: Full 5-bit contract certification (`mask = 31`) guarantees
    zero benchmark hardcoding, zero dataset topic maps, zero cognitive modules
    inside `memory-bench/`, core policy delegation, KV envelope admission, and
    strictly blind zero-compression execution. -/
theorem theorem_117a_5bit_certified_contract_guarantees_core_epistemic_ownership
    (s : CoreOwnershipContractState)
    (hAdmit : fiveBitContractAdmitted s = true) :
    s.benchHardcodedSignals = 0 ∧
    s.benchTopicHardcodes = 0 ∧
    s.benchCognitiveModules = 0 ∧
    s.corePolicyDelegated = true ∧
    s.kvEnvelopeAdmitted = true ∧
    s.strictlyBlindZeroComp = true := by
  unfold fiveBitContractAdmitted fiveBitDischargedMask fiveBitFullMask at hAdmit
  cases hD : s.corePolicyDelegated <;>
    cases hK : s.kvEnvelopeAdmitted <;>
    cases hB : s.strictlyBlindZeroComp <;>
    simp [hD, hK, hB] at hAdmit
  · split at hAdmit <;> split at hAdmit <;> omega
  · split at hAdmit <;> split at hAdmit <;> omega
  · split at hAdmit <;> split at hAdmit <;> omega
  · split at hAdmit <;> split at hAdmit <;> omega
  · split at hAdmit <;> split at hAdmit <;> omega
  · split at hAdmit <;> split at hAdmit <;> omega
  · split at hAdmit <;> split at hAdmit <;> omega
  · split at hAdmit
    · rename_i hZero
      split at hAdmit
      · rename_i hCog
        exact ⟨hZero.1, hZero.2, hCog, rfl, rfl, rfl⟩
      · omega
    · split at hAdmit <;> omega

/-- Theorem 117b: A consolidated core architecture with zero benchmark hardcodes,
    zero topic maps, and zero cognitive modules in `memory-bench/` unconditionally
    discharges all 5 bits (`fiveBitDischargedMask = 31`) and is certified. -/
theorem theorem_117b_consolidated_core_discharges_full_5bit_mask
    (s : CoreOwnershipContractState)
    (hH : s.benchHardcodedSignals = 0)
    (hT : s.benchTopicHardcodes = 0)
    (hM : s.benchCognitiveModules = 0)
    (hD : s.corePolicyDelegated = true)
    (hK : s.kvEnvelopeAdmitted = true)
    (hB : s.strictlyBlindZeroComp = true) :
    fiveBitDischargedMask s = fiveBitFullMask ∧
    fiveBitContractAdmitted s = true := by
  simp [fiveBitContractAdmitted, fiveBitDischargedMask, fiveBitFullMask, hH, hT, hM, hD, hK, hB]

end Kontinuum.Reasoning.EfficiencyCeilingHalting.AgmTombstoneAndCoreOwnership
