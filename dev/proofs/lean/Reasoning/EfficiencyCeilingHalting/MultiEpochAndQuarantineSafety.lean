/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Kontinuum Composable Efficiency Ceiling & Epistemic Halting Safety Proofs —
  Submodule 6: Multi-Epoch Cascading Perturbation, Cleanliness-Stratified
  Quarantined-Anchor Selection & Hardware-Persistent Quarantine Survival
  (`dev/proofs/lean/Reasoning/EfficiencyCeilingHalting/MultiEpochAndQuarantineSafety.lean`).

  Theorems 44-50 (Attacks 35-41):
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
    - Attack 38 / Theorem 47: Evidence-Rank Monotone 4D Silicon-Law Pareto
      Dominance (`silicon-law-registry-add!`).
    - Attack 39 / Theorem 48: Provenance-Isolated Monotonic Silicon-Law
      Quarantine Revocation (`silicon-law-registry-revoke-source-config!` &
      `silicon-law-registry-harvest-session!`).
    - Attack 40 / Theorem 49: Joint Rate-Distortion & Tail-Jitter Contract
      Revision Soundness (`opt-session-revise-constraint!` &
      `glp-select-safe-historical-report`).
    - Attack 41 / Theorem 50: Ranked Multi-Anchor Quarantine Cascade Liveness
      & Priority Preservation (`%cf-find-quarantined-anchors`).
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

-- ============================================================================
-- Attack 39 & Theorem 48: Provenance-Isolated Monotonic Quarantine Law Revocation
-- ============================================================================

/-- Provenance identity for a harvested silicon law witness. -/
structure LawProvenanceEntry where
  backendId : Nat
  sourceCfgId : Nat
  deriving Repr, DecidableEq

/-- Naive registry never revokes witnesses when their source config is quarantined. -/
def naiveLawSurvivesQuarantine (_qBackend _qCfg : Nat) (_e : LawProvenanceEntry) : Bool :=
  true

/-- Sound provenance-isolated revocation removes every witness matching
    `(qBackend, qCfg)` while preserving all distinct-config or distinct-backend laws. -/
def soundLawSurvivesRevocation (qBackend qCfg : Nat) (e : LawProvenanceEntry) : Bool :=
  !(e.backendId == qBackend && e.sourceCfgId == qCfg)

/-- Sound re-admission / re-harvest gate blocks any witness whose source config
    is either permanently revoked in the registry or hardware-quarantined in-session. -/
def soundCanAdmitOrHarvestLaw (isSourceRevoked isHwQuarantined : Bool) : Bool :=
  !isSourceRevoked && !isHwQuarantined

/-- **Attack 39 (Constructive Refutation — S13 Stale Quarantined Law Propagation)**:
    Naive registry leaves a law from quarantined `(backend=1, cfg=7)` alive for
    cross-operator projection, while sound revocation removes it, blocks re-harvest,
    and preserves clean sibling `(backend=1, cfg=9)` and foreign `(backend=2, cfg=7)`. -/
theorem naive_registry_propagates_quarantined_law_refuted :
    let qWitness : LawProvenanceEntry := { backendId := 1, sourceCfgId := 7 }
    let cleanSibling : LawProvenanceEntry := { backendId := 1, sourceCfgId := 9 }
    let otherBackend : LawProvenanceEntry := { backendId := 2, sourceCfgId := 7 }
    naiveLawSurvivesQuarantine 1 7 qWitness = true ∧
    soundLawSurvivesRevocation 1 7 qWitness = false ∧
    soundLawSurvivesRevocation 1 7 cleanSibling = true ∧
    soundLawSurvivesRevocation 1 7 otherBackend = true ∧
    soundCanAdmitOrHarvestLaw true false = false ∧
    soundCanAdmitOrHarvestLaw false true = false := by
  decide

/-- **Theorem 48 (Universal Provenance-Isolated Monotonic Quarantine Revocation)**:
    For ANY quarantined `(qB, qC)` and ANY law provenance `e`:
    1. Exact provenance match is always revoked (`= false`),
    2. Distinct config or backend provenance always survives (`= true`),
    3. Re-admission / re-harvest is blocked whenever the source is revoked or
       hardware-quarantined. -/
theorem quarantine_law_revocation_monotonic_and_provenance_isolated_sound
    (qB qC : Nat) (e : LawProvenanceEntry) (isRev isHwQ : Bool) :
    ((e.backendId = qB ∧ e.sourceCfgId = qC) →
      soundLawSurvivesRevocation qB qC e = false) ∧
    ((e.backendId ≠ qB ∨ e.sourceCfgId ≠ qC) →
      soundLawSurvivesRevocation qB qC e = true) ∧
    ((isRev = true ∨ isHwQ = true) →
      soundCanAdmitOrHarvestLaw isRev isHwQ = false) := by
  unfold soundLawSurvivesRevocation soundCanAdmitOrHarvestLaw
  refine ⟨?_, ?_, ?_⟩
  · rintro ⟨hb, hc⟩
    simp [hb, hc]
  · intro hneq
    rcases hneq with hnb | hnc
    · simp [hnb]
    · by_cases hb : e.backendId = qB
      · simp [hb, hnc]
      · simp [hb]
  · intro hbad
    rcases hbad with hr | hq
    · simp [hr]
    · simp [hq]

-- ============================================================================
-- Attack 40 & Theorem 49: Joint RD & Tail-Jitter Contract Revision Soundness
-- ============================================================================

/-- Candidate report attributes evaluated during live contract revision / fallback. -/
structure ContractRevCandidate where
  compileOk : Bool
  auditOk : Bool
  parityOk : Bool
  obsErrMilli : Nat
  obsJitterMilli : Nat
  deriving Repr, DecidableEq

/-- Active contract envelope bounds (`maxJitterMilli <= 1000` means tail gate inactive). -/
structure ContractSpecBounds where
  rdBudgetMilli : Nat
  maxJitterMilli : Nat
  deriving Repr, DecidableEq

/-- Naive `%cr-report-admissible?`: ignores tightened `max-tail-jitter-ratio`! -/
def naiveContractRevAdmissible (c : ContractRevCandidate) : Bool :=
  c.compileOk && c.auditOk && c.parityOk

/-- Active tail-jitter contract predicate matching `%pf-tail-admissible?`. -/
def tailBudgetAdmissible (maxJitterMilli obsJitterMilli : Nat) : Bool :=
  (maxJitterMilli <= 1000) || (obsJitterMilli <= maxJitterMilli)

/-- Sound joint Rate-Distortion & Tail-Jitter contract admissibility. -/
def soundContractRevAdmissible (b : ContractSpecBounds) (c : ContractRevCandidate) : Bool :=
  c.compileOk && c.auditOk && c.parityOk &&
  (c.obsErrMilli <= b.rdBudgetMilli) &&
  tailBudgetAdmissible b.maxJitterMilli c.obsJitterMilli

/-- **Attack 40 (Constructive Refutation — S14 Tail-Jitter Tightening Bypass)**:
    Under tightened `maxJitterMilli = 1150` (`1.15x`), jittery incumbent `jr = 1400`
    is erroneously retained by naive revision (`true`), while sound joint admissibility
    demotes it (`false`) and admits calm `jr = 1045` (`true`). -/
theorem naive_contract_revision_admits_jittery_incumbent_refuted :
    let tight : ContractSpecBounds := { rdBudgetMilli := 100, maxJitterMilli := 1150 }
    let jittery : ContractRevCandidate :=
      { compileOk := true, auditOk := true, parityOk := true,
        obsErrMilli := 0, obsJitterMilli := 1400 }
    let calm : ContractRevCandidate :=
      { compileOk := true, auditOk := true, parityOk := true,
        obsErrMilli := 0, obsJitterMilli := 1045 }
    naiveContractRevAdmissible jittery = true ∧
    soundContractRevAdmissible tight jittery = false ∧
    soundContractRevAdmissible tight calm = true := by
  decide

/-- **Theorem 49 (Universal Joint RD & Tail-Jitter Contract Revision Soundness)**:
    For ANY contract bounds `b` and candidate `c`:
    1. Admission implies compile, audit, parity, RD budget, and active tail budget,
    2. Any active tail-jitter breach (`maxJitterMilli > 1000 ∧ obsJitterMilli > maxJitterMilli`)
       or RD breach (`obsErrMilli > rdBudgetMilli`) forces rejection. -/
theorem joint_rd_and_tail_jitter_contract_revision_sound
    (b : ContractSpecBounds) (c : ContractRevCandidate) :
    (soundContractRevAdmissible b c = true →
      c.compileOk = true ∧ c.auditOk = true ∧ c.parityOk = true ∧
      c.obsErrMilli ≤ b.rdBudgetMilli ∧
      (b.maxJitterMilli > 1000 → c.obsJitterMilli ≤ b.maxJitterMilli)) ∧
    ((c.obsErrMilli > b.rdBudgetMilli ∨
      (b.maxJitterMilli > 1000 ∧ c.obsJitterMilli > b.maxJitterMilli)) →
      soundContractRevAdmissible b c = false) := by
  unfold soundContractRevAdmissible tailBudgetAdmissible
  constructor
  · intro h
    cases hc : c.compileOk <;> cases ha : c.auditOk <;> cases hp : c.parityOk <;>
      simp [hc, ha, hp] at h ⊢
    rcases h with ⟨herr, htail⟩
    refine ⟨herr, ?_⟩
    intro hact
    rcases htail with hle1000 | hjle
    · omega
    · exact hjle
  · intro hbad
    rcases hbad with herr | ⟨hact, hjgt⟩
    · have hle : ¬ (c.obsErrMilli ≤ b.rdBudgetMilli) := by omega
      simp [hle]
    · have h1 : ¬ (b.maxJitterMilli ≤ 1000) := by omega
      have h2 : ¬ (c.obsJitterMilli ≤ b.maxJitterMilli) := by omega
      simp [h1, h2]

-- ============================================================================
-- Attack 41 & Theorem 50: Ranked Multi-Anchor Quarantine Cascade Liveness
-- ============================================================================

/-- Single-anchor frontier escape count: probes ONLY top anchor `n1`. -/
def singleAnchorEscapeCount (n1 : Nat) : Nat := n1

/-- Ranked multi-anchor cascade escape count across ordered anchors `(n1, n2)`. -/
def cascadeAnchorEscapeCount (n1 n2 : Nat) : Nat :=
  if n1 > 0 then n1 else n2

/-- Selected anchor rank (`1` = primary, `2` = secondary fallback, `0` = none). -/
def cascadeSelectedAnchor (n1 n2 : Nat) : Nat :=
  if n1 > 0 then 1 else if n2 > 0 then 2 else 0

/-- **Attack 41 (Constructive Refutation — S15 Exhausted-Primary-Anchor Starvation)**:
    When primary anchor `cfg0` has `n1 = 0` untried orthogonal neighbors while
    secondary clean anchor `cfg1` retains `n2 = 1`, single-anchor lookup starves
    (`0`) whereas ranked cascade selects `cfg1` (`2`) and emits `1` escape. -/
theorem single_anchor_starves_on_exhausted_primary_refuted :
    singleAnchorEscapeCount 0 = 0 ∧
    cascadeAnchorEscapeCount 0 1 = 1 ∧
    cascadeSelectedAnchor 0 1 = 2 := by
  decide

/-- **Theorem 50 (Universal Ranked Multi-Anchor Cascade Liveness & Priority)**:
    For ANY primary/secondary untried orthogonal neighbor counts `(n1, n2)`:
    1. Priority Preservation: `n1 > 0` ALWAYS selects primary anchor `1`,
    2. Liveness: `(n1 > 0 ∨ n2 > 0)` ALWAYS yields non-zero escapes and a valid anchor,
    3. Monotone Dominance: `singleAnchorEscapeCount n1 ≤ cascadeAnchorEscapeCount n1 n2`. -/
theorem ranked_multi_anchor_cascade_liveness_and_priority_sound (n1 n2 : Nat) :
    (n1 > 0 → cascadeSelectedAnchor n1 n2 = 1) ∧
    ((n1 > 0 ∨ n2 > 0) → cascadeAnchorEscapeCount n1 n2 > 0 ∧ cascadeSelectedAnchor n1 n2 ≠ 0) ∧
    (singleAnchorEscapeCount n1 ≤ cascadeAnchorEscapeCount n1 n2) := by
  unfold singleAnchorEscapeCount cascadeAnchorEscapeCount cascadeSelectedAnchor
  refine ⟨?_, ?_, ?_⟩
  · intro h1
    simp [h1]
  · intro hsome
    by_cases h1 : n1 > 0
    · simp [h1]
    · have h2 : n2 > 0 := by omega
      simp [h1, h2]
  · by_cases h1 : n1 > 0
    · simp [h1]
    · have h0 : n1 = 0 := by omega
      simp [h0]

end Kontinuum.Reasoning.EfficiencyCeilingHaltingSafety
