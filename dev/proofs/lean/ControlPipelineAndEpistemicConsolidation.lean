-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal invariants for the sequential fail-closed control-plane pipeline,
-- bounded epistemic projection & security branch admission, 3-way SoD
-- temporal quotient consolidation, live retraction invalidation, and
-- DeterministicAuditCapsule cold/hot replay verification (Theorems 118-122).

namespace Kontinuum.ControlPipelineAndEpistemicConsolidation

structure PipelineResult where
  admitted          : Bool
  haltedAtStage     : Nat
  downstreamMutated : Bool
  deriving DecidableEq, Repr

/-- Sequential fail-closed pipeline evaluator over an ordered list of stage outcomes. -/
def runFailClosedPipeline (stages : List Bool) (idx : Nat := 0) : PipelineResult :=
  match stages with
  | [] => { admitted := true, haltedAtStage := idx, downstreamMutated := false }
  | ok :: rest =>
      if ok then
        runFailClosedPipeline rest (idx + 1)
      else
        { admitted := false, haltedAtStage := idx, downstreamMutated := false }

/-- Theorem 118: Sequential fail-closed pipeline halts on denial without mutating downstream stages. -/
theorem fail_closed_pipeline_halts_before_downstream_mutation
    (prefixOk : List Bool) (suffixStages : List Bool) (idx : Nat)
    (hPrefix : ∀ b ∈ prefixOk, b = true) :
    let res := runFailClosedPipeline (prefixOk ++ (false :: suffixStages)) idx
    res.admitted = false ∧ res.haltedAtStage = idx + prefixOk.length ∧ res.downstreamMutated = false := by
  induction prefixOk generalizing idx with
  | nil =>
      simp [runFailClosedPipeline]
  | cons b bs ih =>
      have hb : b = true := hPrefix b (by simp)
      have hbs : ∀ x ∈ bs, x = true := fun x hx => hPrefix x (by simp [hx])
      subst hb
      simp only [List.cons_append, runFailClosedPipeline, ↓reduceIte]
      have hrec := ih (idx + 1) hbs
      rcases hrec with ⟨hAdm, hStage, hMut⟩
      refine ⟨hAdm, ?_, hMut⟩
      simp [hStage]
      omega

inductive BranchKind where
  | readDiscriminator
  | destructiveRemediation
  deriving DecidableEq, Repr

structure SecurityBranchReq where
  projectionAdmitted      : Bool
  claimsExhaustive        : Bool
  branchKind              : BranchKind
  missingClaimShortcut    : Bool
  hypotheticalFitShortcut : Bool
  matrixComplete          : Bool
  scopeGrantActive        : Bool
  deriving DecidableEq, Repr

def admitSecurityBranch (r : SecurityBranchReq) : Bool :=
  r.projectionAdmitted &&
  (!r.missingClaimShortcut) &&
  (!r.hypotheticalFitShortcut) &&
  r.matrixComplete &&
  r.scopeGrantActive &&
  (match r.branchKind with
   | .readDiscriminator => true
   | .destructiveRemediation => r.claimsExhaustive)

/-- Theorem 119: Non-exhaustive epistemic projection always blocks destructive remediation branches. -/
theorem omitted_alternatives_block_destructive_branch
    (r : SecurityBranchReq)
    (hDestr : r.branchKind = .destructiveRemediation)
    (hNotExh : r.claimsExhaustive = false) :
    admitSecurityBranch r = false := by
  simp [admitSecurityBranch, hDestr, hNotExh]

structure ConsolidationReq where
  proposer         : Nat
  evidenceOwner    : Nat
  approver         : Nat
  outcomeSupported : Bool
  hasDefeats       : Bool
  hasCited         : Bool
  rawCost          : Nat
  quotientCost     : Nat
  hasAuditHook     : Bool
  usesWhyNot       : Bool
  watermarkCovered : Bool
  promoteToOrg     : Bool
  orgWriteGrant    : Bool
  deriving DecidableEq, Repr

def threeWayDistinct (p e a : Nat) : Bool :=
  (p != e) && (p != a) && (e != a)

def admitConsolidation (r : ConsolidationReq) : Bool :=
  r.outcomeSupported &&
  threeWayDistinct r.proposer r.evidenceOwner r.approver &&
  r.hasDefeats &&
  r.hasCited &&
  (0 < r.quotientCost) &&
  (r.quotientCost < r.rawCost) &&
  r.hasAuditHook &&
  ((!r.usesWhyNot) || r.watermarkCovered) &&
  ((!r.promoteToOrg) || r.orgWriteGrant)

/-- Theorem 120: Consolidation admission enforces 3-way separation of duties and strict entropy compression. -/
theorem consolidation_requires_three_way_sod_and_strict_compression
    (r : ConsolidationReq)
    (hAdm : admitConsolidation r = true) :
    r.proposer ≠ r.evidenceOwner ∧
    r.proposer ≠ r.approver ∧
    r.evidenceOwner ≠ r.approver ∧
    0 < r.quotientCost ∧
    r.quotientCost < r.rawCost := by
  unfold admitConsolidation threeWayDistinct at hAdm
  simp only [Bool.and_eq_true, bne_iff_ne, decide_eq_true_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨⟨⟨⟨_, ⟨⟨hpe, hpa⟩, hea⟩⟩, _⟩, _⟩, hPos⟩, hLt⟩, _⟩, _⟩, _⟩
  exact ⟨hpe, hpa, hea, hPos, hLt⟩

structure QuotientSurvivalResult where
  survives                : Bool
  historicalAuditRetained : Bool
  deriving DecidableEq, Repr

def checkQuotientSurvival
    (admitted consumerGrant outcomeLive citationsUnchanged allCitedActive : Bool) :
    QuotientSurvivalResult :=
  { survives := admitted && consumerGrant && outcomeLive && citationsUnchanged && allCitedActive
  , historicalAuditRetained := true }

/-- Theorem 121: Retracting any cited premise invalidates quotient survival while retaining historical audit. -/
theorem retracted_cited_premise_invalidates_quotient_survival
    (admitted consumerGrant outcomeLive citationsUnchanged : Bool) :
    let res := checkQuotientSurvival admitted consumerGrant outcomeLive citationsUnchanged false
    res.survives = false ∧ res.historicalAuditRetained = true := by
  simp [checkQuotientSurvival]

structure AuditCapsuleReplay where
  coldForensicVerified : Bool
  hotApplicable        : Bool
  deriving DecidableEq, Repr

def replayAuditCapsule (expectedDigest recomputedDigest boundCut liveCut : Nat) : AuditCapsuleReplay :=
  let coldOk := (expectedDigest == recomputedDigest)
  { coldForensicVerified := coldOk
  , hotApplicable := coldOk && (boundCut == liveCut) }

/-- Theorem 122: AuditCapsule hot applicability holds iff cryptographic digest matches and cut is live. -/
theorem audit_capsule_hot_applicability_requires_live_cut_and_digest
    (expectedDigest recomputedDigest boundCut liveCut : Nat) :
    (replayAuditCapsule expectedDigest recomputedDigest boundCut liveCut).hotApplicable = true ↔
      (expectedDigest = recomputedDigest ∧ boundCut = liveCut) := by
  simp [replayAuditCapsule, Bool.and_eq_true, beq_iff_eq]

end Kontinuum.ControlPipelineAndEpistemicConsolidation
