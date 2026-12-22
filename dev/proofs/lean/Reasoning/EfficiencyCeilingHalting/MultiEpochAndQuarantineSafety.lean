/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Kontinuum Composable Efficiency Ceiling & Epistemic Halting Safety Proofs —
  Submodule 6: Multi-Epoch Cascading Perturbation, Cleanliness-Stratified
  Quarantined-Anchor Selection & Hardware-Persistent Quarantine Survival
  (`dev/proofs/lean/Reasoning/EfficiencyCeilingHalting/MultiEpochAndQuarantineSafety.lean`).

  Theorems 44-46 (Attacks 35-37):
    - Attack 35 / Theorem 44: Multi-Epoch Admissible & Quarantine-Disjoint
      Historical Fallback Selection (`glp-select-safe-historical-report`).
      Refutes naive fallback selection that only excludes the latest
      quarantined config and trusts historical `parity-ok?`, allowing
      resurrection of either (a) an RD-violating prior-epoch config after
      contract tightening or (b) an earlier runtime-quarantined config on
      chained double quarantine.
    - Attack 36 / Theorem 45: Cleanliness-Stratified Lexicographic
      Quarantined-Anchor Selection (`%cf-find-quarantined-anchor`).
      Refutes latency-only anchor selection where a faster tabooed/RD-violating
      prior-epoch config shadows a clean runtime-quarantined champion.
    - Attack 37 / Theorem 46: Hardware-Persistent Runtime Quarantine Survival
      vs. Contract-Scoped RD Unlocking on Bitemporal Relaxation
      (`opt-session-revise-constraint!` & `causal-opt-config-tried?`).
      Refutes naive revision re-evaluation that resurrects runtime-quarantined
      faults when an orthogonal RD budget relaxes, while proving purely
      contract-scoped RD configs cleanly unlock when `err <= newBudget`.
-/
import Reasoning.EfficiencyCeilingHalting.CoreBoundsAndCircuitBreaker

namespace Kontinuum.Reasoning.EfficiencyCeilingHaltingSafety

-- ============================================================================
-- Attack 35 & Theorem 44: Multi-Epoch Admissible & Quarantine-Disjoint Fallback
-- ============================================================================

/-- Historical candidate report summary for circuit-breaker fallback selection. -/
structure FallbackCandidate where
  histClean : Bool
  isLatestQuarantined : Bool
  isPreviouslyBanned : Bool
  isHwQuarantined : Bool
  hasActiveTaboo : Bool
  obsErrMilli : Nat
  latUs : Nat
  deriving Repr, DecidableEq

/-- Naive `glp-select-safe-historical-report`: checks ONLY historical cleanliness
    and inequality with the single latest quarantined config. -/
def naiveFallbackAdmissible (c : FallbackCandidate) : Bool :=
  c.histClean && !c.isLatestQuarantined

/-- Sound multi-epoch fallback admissibility: requires historical cleanliness,
    disjointness from latest AND all prior/hardware quarantines, zero active
    taboos, and Rate-Distortion admissibility under the CURRENT spec budget. -/
def safeHistoricalFallbackAdmissible (curRdBudgetMilli : Nat) (c : FallbackCandidate) : Bool :=
  c.histClean &&
  !c.isLatestQuarantined &&
  !c.isPreviouslyBanned &&
  !c.isHwQuarantined &&
  !c.hasActiveTaboo &&
  (c.obsErrMilli <= curRdBudgetMilli)

/-- **Attack 35a (Constructive Refutation — S8A Cross-Epoch RD Resurrection)**:
    Under `StrictRd 0.02` (`20m`), prior-epoch `q4-block32` (`540m > 20m`,
    banned under `crev=1`, active RD taboo) is erroneously admitted by naive
    fallback and cleanly rejected by `safeHistoricalFallbackAdmissible`. -/
theorem naive_fallback_resurrects_rd_violating_config_refuted :
    let q4Prior : FallbackCandidate :=
      { histClean := true, isLatestQuarantined := false,
        isPreviouslyBanned := true, isHwQuarantined := false,
        hasActiveTaboo := true, obsErrMilli := 540, latUs := 150 }
    naiveFallbackAdmissible q4Prior = true ∧
    safeHistoricalFallbackAdmissible 20 q4Prior = false := by
  decide

/-- **Attack 35b (Constructive Refutation — S9 Double Quarantine Resurrection)**:
    On the second circuit-breaker trip (`cfg1` quarantined), earlier hardware-
    quarantined `cfg0` (`isHwQuarantined = true`, `isLatestQuarantined = false`)
    is erroneously resurrected by naive fallback and blocked by sound fallback. -/
theorem naive_fallback_resurrects_prior_quarantine_refuted :
    let cfg0Prior : FallbackCandidate :=
      { histClean := true, isLatestQuarantined := false,
        isPreviouslyBanned := true, isHwQuarantined := true,
        hasActiveTaboo := false, obsErrMilli := 10, latUs := 84 }
    naiveFallbackAdmissible cfg0Prior = true ∧
    safeHistoricalFallbackAdmissible 120 cfg0Prior = false := by
  decide

/-- **Theorem 44 (Universal Multi-Epoch Fallback Disjointness & RD Safety)**:
    For ANY historical candidate `c` and ANY current RD budget `budget`,
    `safeHistoricalFallbackAdmissible budget c = true` implies `c` is clean,
    disjoint from latest/prior/hardware quarantines, free of active taboos,
    and strictly within `budget`; conversely, any RD breach, active taboo,
    or prior/hardware quarantine forces rejection. -/
theorem safe_historical_fallback_disjoint_and_rd_admissible_sound
    (budget : Nat) (c : FallbackCandidate) :
    (safeHistoricalFallbackAdmissible budget c = true →
      c.histClean = true ∧
      c.isLatestQuarantined = false ∧
      c.isPreviouslyBanned = false ∧
      c.isHwQuarantined = false ∧
      c.hasActiveTaboo = false ∧
      c.obsErrMilli ≤ budget) ∧
    ((c.obsErrMilli > budget ∨ c.isPreviouslyBanned = true ∨
      c.isHwQuarantined = true ∨ c.hasActiveTaboo = true) →
      safeHistoricalFallbackAdmissible budget c = false) := by
  unfold safeHistoricalFallbackAdmissible
  constructor
  · intro h
    cases hc : c.histClean <;> cases hl : c.isLatestQuarantined <;>
      cases hp : c.isPreviouslyBanned <;> cases hq : c.isHwQuarantined <;>
      cases ht : c.hasActiveTaboo <;> simp [hc, hl, hp, hq, ht] at h ⊢
    exact h
  · intro hbad
    rcases hbad with hgt | hp | hq | ht
    · have hle : ¬ (c.obsErrMilli ≤ budget) := by omega
      simp [hle]
    · simp [hp]
    · simp [hq]
    · simp [ht]

-- ============================================================================
-- Attack 36 & Theorem 45: Cleanliness-Stratified Quarantined-Anchor Selection
-- ============================================================================

/-- Quarantined/demoted anchor candidate for `%cf-find-quarantined-anchor`. -/
structure AnchorCandidate where
  tabooCount : Nat
  obsErrMilli : Nat
  isRuntimeQuarantine : Bool
  latUs : Nat
  deriving Repr, DecidableEq

/-- Anchor cleanliness tier:
    - `0`: Clean runtime-quarantined champion (`tabooCount = 0`, RD-admissible,
           runtime quarantine ban — highest priority for orthogonal escape).
    - `1`: Single-tabooed repairable anchor (`tabooCount = 1`, e.g., contract-
           tightened Shannon anchor when no Tier-0 anchor exists).
    - `2`: Unrepairable / multi-tabooed anchor (`tabooCount >= 2` or
           non-runtime RD-violating zero-taboo anomaly). -/
def quarantinedAnchorTier (curRdBudgetMilli : Nat) (a : AnchorCandidate) : Nat :=
  if a.tabooCount == 0 && a.obsErrMilli <= curRdBudgetMilli && a.isRuntimeQuarantine then 0
  else if a.tabooCount == 1 then 1
  else 2

/-- Naive latency-only preference: ignores anchor cleanliness tier. -/
def naiveAnchorBeats (a b : AnchorCandidate) : Bool :=
  a.latUs < b.latUs

/-- Sound cleanliness-stratified lexicographic anchor preference:
    strictly prefers lower tier (`0 < 1 < 2`), breaking ties by latency. -/
def stratifiedAnchorBeats (curRdBudgetMilli : Nat) (a b : AnchorCandidate) : Bool :=
  let ta := quarantinedAnchorTier curRdBudgetMilli a
  let tb := quarantinedAnchorTier curRdBudgetMilli b
  if ta != tb then ta < tb else a.latUs < b.latUs

/-- **Attack 36 (Constructive Refutation — S8A Taboo Anchor Shadowing)**:
    Under `StrictRd 0.02` (`20m`), prior-epoch `q4-block32` (`lat=150us`,
    `tabooCount=1`, `err=540m`) is faster than clean runtime-quarantined
    `fp16-packed` (`lat=168us`, `tabooCount=0`, `err=10m`), so naive latency-
    only selection lets `q4-block32` shadow `fp16-packed`, whereas
    `stratifiedAnchorBeats` strictly prefers clean `fp16-packed`. -/
theorem latency_only_anchor_shadows_clean_quarantined_refuted :
    let q4Taboo : AnchorCandidate :=
      { tabooCount := 1, obsErrMilli := 540, isRuntimeQuarantine := false, latUs := 150 }
    let fp16Clean : AnchorCandidate :=
      { tabooCount := 0, obsErrMilli := 10, isRuntimeQuarantine := true, latUs := 168 }
    naiveAnchorBeats q4Taboo fp16Clean = true ∧
    stratifiedAnchorBeats 20 fp16Clean q4Taboo = true ∧
    stratifiedAnchorBeats 20 q4Taboo fp16Clean = false := by
  decide

/-- **Theorem 45 (Universal Clean-Anchor Dominance & Single-Taboo Preservation)**:
    For ANY current RD budget `budget`, ANY Tier-0 clean runtime-quarantined
    anchor `clean`, and ANY Tier-1/Tier-2 tabooed or RD-violating anchor `dirty`,
    `clean` strictly beats `dirty` regardless of latency, and `dirty` can NEVER
    beat `clean`; moreover, between two Tier-1 anchors (pure contract-tightening
    with no Tier-0 anchor), lower latency still wins. -/
theorem cleanliness_stratified_anchor_selection_sound
    (budget : Nat) (clean dirty t1a t1b : AnchorCandidate)
    (hClean : quarantinedAnchorTier budget clean = 0)
    (hDirty : quarantinedAnchorTier budget dirty ≥ 1)
    (hT1a : quarantinedAnchorTier budget t1a = 1)
    (hT1b : quarantinedAnchorTier budget t1b = 1)
    (hLat : t1a.latUs < t1b.latUs) :
    stratifiedAnchorBeats budget clean dirty = true ∧
    stratifiedAnchorBeats budget dirty clean = false ∧
    stratifiedAnchorBeats budget t1a t1b = true := by
  unfold stratifiedAnchorBeats
  dsimp only
  rw [hClean, hT1a, hT1b]
  refine ⟨?_, ?_, ?_⟩
  · have hne : (0 != quarantinedAnchorTier budget dirty) = true := by
      simp; omega
    have hlt : (0 < quarantinedAnchorTier budget dirty) = true := by
      simp; omega
    simp [hne, hlt]
  · have hne : (quarantinedAnchorTier budget dirty != 0) = true := by
      simp; omega
    have hlt : (quarantinedAnchorTier budget dirty < 0) = false := by
      simp
    simp [hne, hlt]
  · simp [hLat]

-- ============================================================================
-- Attack 37 & Theorem 46: Hardware Quarantine Survival vs. RD Relaxation Unlock
-- ============================================================================

/-- Naive contract-revision re-evaluation eligibility: checks ONLY whether the
    candidate satisfies the new RD budget, erasing prior runtime quarantines. -/
def naiveEligibleAfterContractRev (obsErrMilli newRdBudgetMilli : Nat) : Bool :=
  obsErrMilli <= newRdBudgetMilli

/-- Sound contract-revision eligibility: hardware-persistent runtime quarantines
    survive ALL contract revisions (tightening or relaxation), while purely
    contract-scoped RD configs unlock iff `obsErrMilli <= newRdBudgetMilli`. -/
def soundEligibleAfterContractRev
    (isHwQuarantined : Bool) (obsErrMilli newRdBudgetMilli : Nat) : Bool :=
  !isHwQuarantined && (obsErrMilli <= newRdBudgetMilli)

/-- **Attack 37 (Constructive Refutation — S8B Hardware Quarantine Resurrection)**:
    When RD relaxes `0.02 -> 0.10` (`100m`), Epoch-2 hardware-quarantined
    `fp16-packed` (`err=10m <= 100m`, `isHwQuarantined=true`) is resurrected by
    naive re-evaluation, while sound eligibility keeps it quarantined AND
    cleanly unlocks contract-scoped `int8-affine` (`err=50m <= 100m`,
    `isHwQuarantined=false`). -/
theorem naive_contract_relaxation_resurrects_hw_quarantine_refuted :
    naiveEligibleAfterContractRev 10 100 = true ∧
    soundEligibleAfterContractRev true 10 100 = false ∧
    soundEligibleAfterContractRev false 50 100 = true ∧
    soundEligibleAfterContractRev false 540 100 = false := by
  decide

/-- **Theorem 46 (Universal Hardware-Quarantine Persistence & RD Unlock Soundness)**:
    Under ANY contract revision to `newBudget`:
    1. Any hardware-quarantined config remains permanently excluded regardless of
       how loosely `newBudget` is relaxed,
    2. Any non-hardware-quarantined config is admitted iff `obsErr <= newBudget`. -/
theorem hw_quarantine_persists_and_rd_unlocks_on_relaxation_sound
    (isHwQuarantined : Bool) (obsErr newBudget : Nat) :
    (isHwQuarantined = true →
      soundEligibleAfterContractRev isHwQuarantined obsErr newBudget = false) ∧
    (isHwQuarantined = false →
      (soundEligibleAfterContractRev isHwQuarantined obsErr newBudget = true ↔
        obsErr ≤ newBudget)) := by
  unfold soundEligibleAfterContractRev
  constructor
  · intro hq
    simp [hq]
  · intro hnq
    simp [hnq]

-- ============================================================================
-- Attack 38 & Theorem 47: Evidence-Rank Monotone 4D Silicon-Law Pareto Dominance
-- ============================================================================

/-- Silicon law witness summary for `silicon-law-registry-add!` Pareto bucket dominance. -/
structure LawDominanceWitness where
  evidenceRank : Nat
  hasSealDigest : Bool
  obsErrMilli : Nat
  obsJitterMilli : Nat
  gainMilli : Nat
  deriving Repr, DecidableEq

/-- A silicon law is cryptographically Rank-3 sealed iff `rank >= 3` and digest is non-empty. -/
def lawIsRank3Sealed (w : LawDominanceWitness) : Bool :=
  (w.evidenceRank >= 3) && w.hasSealDigest

/-- Naive 3D Pareto dominance (`err, jitter, gain` only): ignores evidence rank & seal! -/
def naive3dLawDominates (a b : LawDominanceWitness) : Bool :=
  (a.obsErrMilli <= b.obsErrMilli) &&
  (a.obsJitterMilli <= b.obsJitterMilli) &&
  (a.gainMilli >= b.gainMilli)

/-- Sound 4D Trust-Monotone Pareto dominance: `a` dominates `b` ONLY if `a` is
    at least as trustworthy as `b` (`sealed(b) -> sealed(a)` and `rank(a) >= rank(b)`)
    in addition to 3D performance/accuracy/jitter dominance. -/
def sound4dLawDominates (a b : LawDominanceWitness) : Bool :=
  (!lawIsRank3Sealed b || lawIsRank3Sealed a) &&
  (a.evidenceRank >= b.evidenceRank) &&
  (a.obsErrMilli <= b.obsErrMilli) &&
  (a.obsJitterMilli <= b.obsJitterMilli) &&
  (a.gainMilli >= b.gainMilli)

/-- **Attack 38 (Constructive Refutation — S10 Unsealed Poison DoS Erasure)**:
    An unsealed low-rank poison law (`rank=2`, `hasSealDigest=false`, claimed `9.0x`)
    dominates and drops an authentic Rank-3 SHA-256 sealed law (`rank=3`, `3.4x`)
    under naive 3D dominance, whereas 4D trust-monotone dominance blocks erasure. -/
theorem naive_3d_law_dominance_allows_unsealed_poison_dos_refuted :
    let poison : LawDominanceWitness :=
      { evidenceRank := 2, hasSealDigest := false, obsErrMilli := 0, obsJitterMilli := 1050, gainMilli := 9000 }
    let clean : LawDominanceWitness :=
      { evidenceRank := 3, hasSealDigest := true, obsErrMilli := 0, obsJitterMilli := 1050, gainMilli := 3400 }
    naive3dLawDominates poison clean = true ∧
    sound4dLawDominates poison clean = false := by
  decide

/-- **Theorem 47 (Universal Evidence-Rank Monotone Law Pareto Safety)**:
    For ANY poison law `p` that is either unsealed (`lawIsRank3Sealed p = false`)
    or strictly lower-rank (`p.evidenceRank < c.evidenceRank`), and ANY Rank-3
    sealed law `c`, `sound4dLawDominates p c = false` regardless of `p`'s claimed
    gain, error, or jitter. -/
theorem evidence_rank_monotone_law_pareto_dominance_sound
    (p c : LawDominanceWitness)
    (hClean : lawIsRank3Sealed c = true)
    (hUntrusted : lawIsRank3Sealed p = false ∨ p.evidenceRank < c.evidenceRank) :
    sound4dLawDominates p c = false := by
  unfold sound4dLawDominates
  rcases hUntrusted with hUnsealed | hLowRank
  · simp [hClean, hUnsealed]
  · have hge : ¬ (p.evidenceRank ≥ c.evidenceRank) := by omega
    simp [hge]

end Kontinuum.Reasoning.EfficiencyCeilingHaltingSafety
