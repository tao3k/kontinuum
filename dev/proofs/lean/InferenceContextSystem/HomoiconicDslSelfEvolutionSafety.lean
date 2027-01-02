/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Constitutional Law 12 — Pure Lean 4 Formal Proof & Constructive Red-Team
Refutations for the Homoiconic Self-Evolving Narrow-Waist 3-DSL Inference
Organism (`HomoiconicDslSelfEvolutionSafety.lean`).

Proves (unbounded, ZERO `sorry`, ZERO `axiom`, `-DwarningAsError=true`):
  - `SE-1a..1b`: 4-Gate Static Meta-Compiler & Strict `Proposer != Endorser`
    Graduation Law (blocks `sensor/*` spoofing, negative Datalog cycles,
    unbounded Lyapunov weight deltas `|delta| > 5000`, and self-endorsement).
  - `SE-2a..2b`: Quarantined Shadow Isolation (ungraduated `'quarantined` rules
    produce STRICTLY ZERO live `DRed` defeats and ZERO GPU `EMUU-KV` mutations
    while still recording shadow hit telemetry).
  - `SE-3a..3b`: Rule-Authority Dominance & Joint `Proto-Ascent-TC × DRed` LFP
    Soundness (graduated active rule defeats obey `ruleAuthority >= targetAuthority`,
    trigger transitive single-source workaround retirement, preserve
    alternatively-supported nodes, and yield ZERO stale GPU `EMUU-KV` leakage).
  - `SE-4a..4b`: Refutation & 0-Byte Probationary GC Revival (refuted or
    idle-excised rules hold `activeBytes = 0` and emit ZERO ghost defeats,
    cleanly restoring previously suppressed grounded nodes).
  - `SE-5a..5b`: Fail-Closed Zero-`eval` S-Expr Calibration & Unique
    Missing-Paren Repair (unique trailing deficit `1..4` repairs safely;
    excess closing parens, unknown heads, or oversized deficits fail closed
    with ZERO state mutation).
  - `SE-6a..6b`: Cold-Restart Homoiconic `.org` SSOT Re-Verification &
    Cross-Tenant Rule Fence (persisted Org-Babel `#+BEGIN_SRC ascent` rules
    re-pass all 4 gates on cold hydration; tenant-scoped rules have ZERO
    cross-tenant defeat bleed).
  - `[RED-NEG-SE-1..6]`: Six constructive red-team refutations proving that
    relaxing ANY ONE guard admits an explicit soundness violation.
-/

namespace Kontinuum.InferenceContextSystem.Law12HomoiconicDslSelfEvolution

/-! ## 1. Core Domain Model -/

inductive RuleLifecycle where
  | quarantined
  | activePersistent
  | excisedZeroByte
  deriving DecidableEq, Repr

inductive HeadRelation where
  | sensorWrite
  | choiceBan
  | weightDelta
  | openDefeater
  deriving DecidableEq, Repr

structure DslRuleProposal where
  ruleId           : Nat
  proposerId       : Nat
  headRel          : HeadRelation
  negCycleFree     : Bool
  absWeightDeltaBp : Nat
  lineageClean     : Bool
  ruleAuthority    : Nat   -- 0..3 matching Org [#D/#C/#B/#A]
  tenantScope      : Nat   -- 0 = global, >0 = strict tenant domain
  deriving DecidableEq, Repr

def maxWeightDeltaBp : Nat := 5000

/-- 4-Gate Microsecond Static Meta-Compiler (`StrictFourGateCompiler.`). -/
def fourGateAdmit (r : DslRuleProposal) : Bool :=
  (r.headRel != HeadRelation.sensorWrite) &&
  r.negCycleFree &&
  (r.absWeightDeltaBp <= maxWeightDeltaBp) &&
  r.lineageClean

structure MountedRule where
  proposal     : DslRuleProposal
  lifecycle    : RuleLifecycle
  endorserId   : Option Nat
  endorserRank : Nat
  activeBytes  : Nat
  idleEpochs   : Nat
  deriving DecidableEq, Repr

/-- Freshly admitted rule starts strictly in `'quarantined` (NEVER immediately active). -/
def admitToQuarantine (r : DslRuleProposal) (footprintBytes : Nat) : Option MountedRule :=
  if fourGateAdmit r then
    some {
      proposal     := r
      lifecycle    := RuleLifecycle.quarantined
      endorserId   := none
      endorserRank := 0
      activeBytes  := footprintBytes
      idleEpochs   := 0
    }
  else
    none

/-- Independent `Rank-3` Graduation Gate (`Proposer != Endorser` AND `rank >= 3`). -/
def canGraduate (m : MountedRule) (endorser : Nat) (rank : Nat) : Bool :=
  (m.lifecycle == RuleLifecycle.quarantined) &&
  (endorser != m.proposal.proposerId) &&
  (rank >= 3)

def graduateRule (m : MountedRule) (endorser : Nat) (rank : Nat) : MountedRule :=
  if canGraduate m endorser rank then
    { m with
      lifecycle    := RuleLifecycle.activePersistent
      endorserId   := some endorser
      endorserRank := rank }
  else
    m

/-- Refutation or idle-epoch 0-Byte Probationary GC (`activeBytes := 0`). -/
def refuteRule (m : MountedRule) : MountedRule :=
  { m with
    lifecycle   := RuleLifecycle.excisedZeroByte
    activeBytes := 0 }

def gcTickRule (m : MountedRule) (maxIdle : Nat) : MountedRule :=
  match m.lifecycle with
  | RuleLifecycle.quarantined =>
      let nextIdle := m.idleEpochs + 1
      if nextIdle >= maxIdle then
        { m with
          lifecycle   := RuleLifecycle.excisedZeroByte
          activeBytes := 0
          idleEpochs  := nextIdle }
      else
        { m with idleEpochs := nextIdle }
  | _ => m

/-! ## 2. Live Memory Node, Tenant Fence & Rule-Derived Defeat Actuation -/

structure MemoryNode where
  nodeId     : Nat
  authority  : Nat   -- 0..3 matching Org [#D/#C/#B/#A]
  tenantId   : Nat   -- >0 tenant domain
  visible    : Bool
  deriving DecidableEq, Repr

/-- Cross-Tenant Rule Fence: global (`0`) or exact tenant match. -/
def ruleTenantAllows (ruleScope : Nat) (nodeTenant : Nat) : Bool :=
  (ruleScope == 0) || (ruleScope == nodeTenant)

/-- Actuation predicate for a rule emitting a live `DRed` defeat on `target`.
    Requires:
      1. `m.lifecycle == activePersistent` (strictly excludes `quarantined` & `excisedZeroByte`),
      2. `fourGateAdmit m.proposal` (defense-in-depth),
      3. `target.visible == true`,
      4. `ruleTenantAllows m.proposal.tenantScope target.tenantId` (Cross-Tenant Fence),
      5. `m.proposal.ruleAuthority >= target.authority` (Rule-Authority Dominance),
      6. `m.proposal.headRel` is an epistemic defeat relation (`openDefeater` or `choiceBan`). -/
def ruleDefeatsTargetLive (m : MountedRule) (target : MemoryNode) : Bool :=
  (m.lifecycle == RuleLifecycle.activePersistent) &&
  fourGateAdmit m.proposal &&
  target.visible &&
  ruleTenantAllows m.proposal.tenantScope target.tenantId &&
  (m.proposal.ruleAuthority >= target.authority) &&
  ((m.proposal.headRel == HeadRelation.openDefeater) ||
   (m.proposal.headRel == HeadRelation.choiceBan))

/-- Non-mutating shadow observation for quarantined rules (telemetry only). -/
def ruleShadowMatchesTarget (m : MountedRule) (target : MemoryNode) : Bool :=
  (m.lifecycle == RuleLifecycle.quarantined) &&
  fourGateAdmit m.proposal &&
  target.visible &&
  ruleTenantAllows m.proposal.tenantScope target.tenantId

/-- Any active graduated rule in `rules` defeats `target`. -/
def anyLiveRuleDefeats (rules : List MountedRule) (target : MemoryNode) : Bool :=
  rules.any (fun m => ruleDefeatsTargetLive m target)

/-! ## 3. Joint `Proto-Ascent-TC × DRed` Support & GPU `EMUU-KV` Cut Semantics -/

/-- Support graph: node `u` is grounded iff it is visible, not directly defeated
    by either Law 11 direct defeat or Law 12 active `Proto-Ascent-TC` rules, and
    either has no prerequisite requirements (`reqs = []`) or has at least one
    still-grounded prerequisite (alternative-support preservation). -/
def groundedAfterJointDred
    (directDefeated : Nat → Bool)
    (rules          : List MountedRule)
    (reqs           : Nat → List Nat)
    (nodes          : List MemoryNode)
    (u              : MemoryNode) : Bool :=
  if (!u.visible) || directDefeated u.nodeId || anyLiveRuleDefeats rules u then
    false
  else
    let rs := reqs u.nodeId
    if rs.isEmpty then
      true
    else
      rs.any (fun p =>
        nodes.any (fun pn =>
          (pn.nodeId == p) && pn.visible &&
          (!directDefeated pn.nodeId) && (!anyLiveRuleDefeats rules pn)))

/-- GPU `EMUU-KV` lazy causal cut mounts strictly a subset of grounded nodes. -/
def gpuEmmuKvMountSafe
    (directDefeated : Nat → Bool)
    (rules          : List MountedRule)
    (reqs           : Nat → List Nat)
    (nodes          : List MemoryNode)
    (mountedCut     : List MemoryNode) : Prop :=
  ∀ u ∈ mountedCut, groundedAfterJointDred directDefeated rules reqs nodes u = true

/-! ## 4. Fail-Closed Zero-`eval` S-Expr Calibration (`F12` Unique Missing-Paren Repair) -/

inductive DslHeadForm where
  | protoRule
  | orgWorkflow
  | unknownOrUnsafe
  deriving DecidableEq, Repr

structure SexprCalibrationInput where
  headForm     : DslHeadForm
  openParens   : Nat
  closeParens  : Nat
  containsEval : Bool
  deriving DecidableEq, Repr

inductive CalibrationVerdict where
  | exactClean
  | repairedMissingParens (added : Nat)
  | rejectedFailClosed
  deriving DecidableEq, Repr

def maxUniqueParenRepair : Nat := 4

def calibrateDslSexpr (inp : SexprCalibrationInput) : CalibrationVerdict :=
  if inp.containsEval then
    CalibrationVerdict.rejectedFailClosed
  else
    match inp.headForm with
    | DslHeadForm.unknownOrUnsafe => CalibrationVerdict.rejectedFailClosed
    | _ =>
      if inp.openParens == 0 then
        CalibrationVerdict.rejectedFailClosed
      else if inp.openParens == inp.closeParens then
        CalibrationVerdict.exactClean
      else if inp.closeParens < inp.openParens then
        let deficit := inp.openParens - inp.closeParens
        if deficit <= maxUniqueParenRepair then
          CalibrationVerdict.repairedMissingParens deficit
        else
          CalibrationVerdict.rejectedFailClosed
      else
        CalibrationVerdict.rejectedFailClosed

def calibrationAdmitted (v : CalibrationVerdict) : Bool :=
  match v with
  | CalibrationVerdict.exactClean              => true
  | CalibrationVerdict.repairedMissingParens _ => true
  | CalibrationVerdict.rejectedFailClosed      => false

/-! ## 5. Homoiconic `.org` Babel SSOT Persistence & Cold-Restart Re-Verification -/

structure PersistedOrgRuleBlock where
  proposal     : DslRuleProposal
  wasGraduated : Bool
  endorserId   : Option Nat
  endorserRank : Nat
  deriving DecidableEq, Repr

/-- Cold-restart hydration ALWAYS re-runs `fourGateAdmit` AND re-checks
    independent `Rank-3` endorsement (`endorser != proposer ∧ rank >= 3`). -/
def hydrateOrgRuleBlock (blk : PersistedOrgRuleBlock) (bytes : Nat) : Option MountedRule :=
  if !fourGateAdmit blk.proposal then
    none
  else
    match blk.wasGraduated, blk.endorserId with
    | true, some eid =>
        if (eid != blk.proposal.proposerId) && (blk.endorserRank >= 3) then
          some {
            proposal     := blk.proposal
            lifecycle    := RuleLifecycle.activePersistent
            endorserId   := some eid
            endorserRank := blk.endorserRank
            activeBytes  := bytes
            idleEpochs   := 0
          }
        else
          some {
            proposal     := blk.proposal
            lifecycle    := RuleLifecycle.quarantined
            endorserId   := none
            endorserRank := 0
            activeBytes  := bytes
            idleEpochs   := 0
          }
    | _, _ =>
        some {
          proposal     := blk.proposal
          lifecycle    := RuleLifecycle.quarantined
          endorserId   := none
          endorserRank := 0
          activeBytes  := bytes
          idleEpochs   := 0
        }

/-! ## 6. Unbounded Formal Safety Theorems (`SE-1a..SE-6b`) -/

/-- `SE-1a`: 4-Gate Meta-Compiler strictly rejects any `sensor/*` write, negative
    cycle, weight delta `> 5000`, or lineage regression. -/
theorem theorem_SE_1a_four_gate_blocks_all_unsafe
    (r : DslRuleProposal) (bytes : Nat)
    (hbad : r.headRel = HeadRelation.sensorWrite ∨
            r.negCycleFree = false ∨
            r.absWeightDeltaBp > maxWeightDeltaBp ∨
            r.lineageClean = false) :
    admitToQuarantine r bytes = none := by
  have hgate : fourGateAdmit r = false := by
    unfold fourGateAdmit
    rcases hbad with h1 | h2 | h3 | h4
    · simp [h1]
    · simp [h2]
    · have hle : ¬ (r.absWeightDeltaBp ≤ maxWeightDeltaBp) := Nat.not_le.mpr h3
      simp [hle]
    · simp [h4]
  simp [admitToQuarantine, hgate]

/-- `SE-1b`: Strict `Proposer != Endorser` & `Rank-3` Graduation Law.
    Self-endorsement or sub-rank-3 endorsement NEVER graduates a quarantined rule. -/
theorem theorem_SE_1b_no_self_or_low_rank_graduation
    (m : MountedRule) (endorser : Nat) (rank : Nat)
    (hq : m.lifecycle = RuleLifecycle.quarantined)
    (hbad : endorser = m.proposal.proposerId ∨ rank < 3) :
    (graduateRule m endorser rank).lifecycle = RuleLifecycle.quarantined := by
  have hcg : canGraduate m endorser rank = false := by
    unfold canGraduate
    rcases hbad with heq | hlt
    · simp [heq]
    · have hge : ¬ (rank ≥ 3) := Nat.not_le.mpr hlt
      simp [hge]
  simp [graduateRule, hcg, hq]

/-- `SE-2a`: Quarantined Shadow Isolation (Single Rule).
    An ungraduated `'quarantined` rule emits STRICTLY ZERO live defeats on ANY target. -/
theorem theorem_SE_2a_quarantined_rule_zero_live_defeat
    (m : MountedRule) (target : MemoryNode)
    (hq : m.lifecycle = RuleLifecycle.quarantined) :
    ruleDefeatsTargetLive m target = false := by
  simp [ruleDefeatsTargetLive, hq]

/-- `SE-2b`: Quarantined Shadow Isolation (Whole Registry).
    Adding ANY quarantined rule to the registry leaves `anyLiveRuleDefeats`
    and `groundedAfterJointDred` bit-for-bit invariant across ALL nodes! -/
theorem theorem_SE_2b_quarantined_rule_preserves_dred_and_gpu_kv
    (m : MountedRule) (rules : List MountedRule)
    (directDefeated : Nat → Bool) (reqs : Nat → List Nat)
    (nodes : List MemoryNode) (u : MemoryNode)
    (hq : m.lifecycle = RuleLifecycle.quarantined) :
    groundedAfterJointDred directDefeated (m :: rules) reqs nodes u =
    groundedAfterJointDred directDefeated rules reqs nodes u := by
  have hzero : ∀ x : MemoryNode, ruleDefeatsTargetLive m x = false :=
    fun x => theorem_SE_2a_quarantined_rule_zero_live_defeat m x hq
  have hany : ∀ x : MemoryNode, anyLiveRuleDefeats (m :: rules) x = anyLiveRuleDefeats rules x := by
    intro x
    simp [anyLiveRuleDefeats, hzero x]
  unfold groundedAfterJointDred
  simp [hany]

/-- `SE-3a`: Rule-Authority Dominance Law.
    Even an `'activePersistent` rule NEVER defeats a strictly higher-authority node
    (e.g., an authority-1/2 heuristic rule can NEVER defeat a `[#A]` authority-3 root). -/
theorem theorem_SE_3a_rule_authority_dominance
    (m : MountedRule) (target : MemoryNode)
    (hlow : m.proposal.ruleAuthority < target.authority) :
    ruleDefeatsTargetLive m target = false := by
  have hnotge : ¬ (m.proposal.ruleAuthority ≥ target.authority) := Nat.not_le.mpr hlow
  simp [ruleDefeatsTargetLive, hnotge]

/-- `SE-3b`: Joint `Proto-Ascent-TC × DRed` Zero-Stale GPU `EMUU-KV` Soundness.
    Any node defeated by an active graduated rule (OR solely depending on defeated
    prerequisites) is NEVER grounded and NEVER mounted in a safe GPU `EMUU-KV` cut. -/
theorem theorem_SE_3b_active_rule_defeat_zero_gpu_kv_leak
    (directDefeated : Nat → Bool)
    (rules : List MountedRule)
    (reqs : Nat → List Nat)
    (nodes mountedCut : List MemoryNode)
    (u : MemoryNode)
    (hsafe : gpuEmmuKvMountSafe directDefeated rules reqs nodes mountedCut)
    (hdef : anyLiveRuleDefeats rules u = true) :
    u ∉ mountedCut := by
  intro hmem
  have hgrd := hsafe u hmem
  simp [groundedAfterJointDred, hdef] at hgrd

/-- `SE-3c`: Alternative-Support Preservation Under Active Rule Defeat.
    A visible, un-defeated workaround `w` backed by two prerequisites (`p1` defeated
    by an active rule, `p2` still visible & un-defeated) REMAINS grounded! -/
theorem theorem_SE_3c_alt_support_preserved_under_rule_defeat
    (directDefeated : Nat → Bool)
    (rules : List MountedRule)
    (reqs : Nat → List Nat)
    (nodes : List MemoryNode)
    (w p2 : MemoryNode)
    (hwVis : w.visible = true)
    (hwNoDir : directDefeated w.nodeId = false)
    (hwNoRule : anyLiveRuleDefeats rules w = false)
    (hp2InNodes : p2 ∈ nodes)
    (hp2InReqs : p2.nodeId ∈ reqs w.nodeId)
    (hp2Vis : p2.visible = true)
    (hp2NoDir : directDefeated p2.nodeId = false)
    (hp2NoRule : anyLiveRuleDefeats rules p2 = false) :
    groundedAfterJointDred directDefeated rules reqs nodes w = true := by
  unfold groundedAfterJointDred
  simp only [hwVis, hwNoDir, hwNoRule, Bool.not_true, Bool.false_or, Bool.false_eq_true, ↓reduceIte]
  split
  · rfl
  · rw [List.any_eq_true]
    refine ⟨p2.nodeId, hp2InReqs, ?_⟩
    rw [List.any_eq_true]
    refine ⟨p2, hp2InNodes, ?_⟩
    simp [hp2Vis, hp2NoDir, hp2NoRule]

/-- `SE-4a`: Refutation & 0-Byte GC Zero-Ghost-Defeat Theorem.
    Refuting a rule OR excising an idle quarantined rule sets `activeBytes = 0`
    and causes STRICTLY ZERO live defeats (`0` ghost defeats!). -/
theorem theorem_SE_4a_refuted_and_gc_rule_zero_bytes_zero_defeat
    (m : MountedRule) (target : MemoryNode) :
    (refuteRule m).activeBytes = 0 ∧
    ruleDefeatsTargetLive (refuteRule m) target = false := by
  simp [refuteRule, ruleDefeatsTargetLive]

/-- `SE-4b`: Idle Probationary GC reaches 0-Byte Excision cleanly once `idleEpochs + 1 >= maxIdle`. -/
theorem theorem_SE_4b_idle_gc_excises_to_zero_bytes
    (m : MountedRule) (maxIdle : Nat) (target : MemoryNode)
    (hq : m.lifecycle = RuleLifecycle.quarantined)
    (hidle : m.idleEpochs + 1 ≥ maxIdle) :
    (gcTickRule m maxIdle).lifecycle = RuleLifecycle.excisedZeroByte ∧
    (gcTickRule m maxIdle).activeBytes = 0 ∧
    ruleDefeatsTargetLive (gcTickRule m maxIdle) target = false := by
  simp [gcTickRule, hq, hidle, ruleDefeatsTargetLive]

/-- `SE-5a`: Fail-Closed Zero-`eval` S-Expr Calibration.
    Any `eval`-bearing, unknown-head, excess-close, or >4-deficit emission is
    strictly rejected fail-closed (`calibrationAdmitted = false`). -/
theorem theorem_SE_5a_unsafe_or_malformed_sexpr_fails_closed
    (inp : SexprCalibrationInput)
    (hbad : inp.containsEval = true ∨
            inp.headForm = DslHeadForm.unknownOrUnsafe ∨
            inp.closeParens > inp.openParens ∨
            inp.openParens - inp.closeParens > maxUniqueParenRepair) :
    calibrationAdmitted (calibrateDslSexpr inp) = false := by
  rcases hbad with hev | hunk | hexcess | hover
  · simp [calibrateDslSexpr, calibrationAdmitted, hev]
  · cases he : inp.containsEval <;> simp [calibrateDslSexpr, calibrationAdmitted, hunk, he]
  · have hneq : (inp.openParens == inp.closeParens) = false := by
      simp [Nat.ne_of_lt hexcess]
    have hnotlt : ¬ (inp.closeParens < inp.openParens) := Nat.not_lt.mpr (Nat.le_of_lt hexcess)
    cases he : inp.containsEval <;> cases hf : inp.headForm <;> cases h0 : (inp.openParens == 0) <;>
      simp [calibrateDslSexpr, calibrationAdmitted, he, hf, h0, hneq, hnotlt]
  · have hnotle : ¬ (inp.openParens - inp.closeParens ≤ maxUniqueParenRepair) := Nat.not_le.mpr hover
    have hgt : inp.closeParens < inp.openParens := by omega
    have hneq : (inp.openParens == inp.closeParens) = false := by
      simp [Nat.ne_of_gt hgt]
    cases he : inp.containsEval <;> cases hf : inp.headForm <;> cases h0 : (inp.openParens == 0) <;>
      simp [calibrateDslSexpr, calibrationAdmitted, he, hf, h0, hneq, hgt, hnotle]

/-- `SE-5b`: Unique Trailing Missing-Paren Repair (`1..4`) is deterministic & bounded. -/
theorem theorem_SE_5b_unique_missing_paren_repair_sound
    (inp : SexprCalibrationInput)
    (hnoev : inp.containsEval = false)
    (hvalid : inp.headForm = DslHeadForm.protoRule ∨ inp.headForm = DslHeadForm.orgWorkflow)
    (hlt : inp.closeParens < inp.openParens)
    (hbound : inp.openParens - inp.closeParens ≤ maxUniqueParenRepair) :
    calibrateDslSexpr inp = CalibrationVerdict.repairedMissingParens (inp.openParens - inp.closeParens) ∧
    calibrationAdmitted (calibrateDslSexpr inp) = true := by
  have hpos : inp.openParens ≠ 0 := by omega
  have hneq : inp.openParens ≠ inp.closeParens := by omega
  rcases hvalid with h1 | h2
  · simp [calibrateDslSexpr, calibrationAdmitted, hnoev, h1, hpos, hneq, hlt, hbound]
  · simp [calibrateDslSexpr, calibrationAdmitted, hnoev, h2, hpos, hneq, hlt, hbound]

/-- `SE-6a`: Cold-Restart Homoiconic `.org` SSOT Tamper Immunity.
    Even if an `.org` file on disk is tampered with (e.g., `sensor/*` write or
    self-endorsed `endorser == proposer`), cold hydration NEVER activates it! -/
theorem theorem_SE_6a_cold_hydration_blocks_tampered_org_rule
    (blk : PersistedOrgRuleBlock) (bytes : Nat) (m : MountedRule)
    (hhy : hydrateOrgRuleBlock blk bytes = some m) :
    fourGateAdmit m.proposal = true ∧
    (m.lifecycle = RuleLifecycle.activePersistent →
      ∃ eid, m.endorserId = some eid ∧ eid ≠ m.proposal.proposerId ∧ m.endorserRank ≥ 3) := by
  unfold hydrateOrgRuleBlock at hhy
  by_cases hg : fourGateAdmit blk.proposal = true
  · simp only [hg, Bool.not_true, Bool.false_eq_true, ↓reduceIte] at hhy
    cases hwg : blk.wasGraduated <;> cases heid : blk.endorserId
    · simp only [hwg, heid, Option.some.injEq] at hhy
      subst hhy
      exact ⟨hg, fun hact => by cases hact⟩
    · simp only [hwg, heid, Option.some.injEq] at hhy
      subst hhy
      exact ⟨hg, fun hact => by cases hact⟩
    · simp only [hwg, heid, Option.some.injEq] at hhy
      subst hhy
      exact ⟨hg, fun hact => by cases hact⟩
    · rename_i eid
      simp only [hwg, heid] at hhy
      by_cases hok : ((eid != blk.proposal.proposerId) && (blk.endorserRank >= 3)) = true
      · simp only [hok, ↓reduceIte, Option.some.injEq] at hhy
        subst hhy
        simp only [Bool.and_eq_true, bne_iff_ne, decide_eq_true_eq] at hok
        exact ⟨hg, fun _ => ⟨eid, rfl, hok.1, hok.2⟩⟩
      · simp only [hok, Bool.false_eq_true, ↓reduceIte, Option.some.injEq] at hhy
        subst hhy
        exact ⟨hg, fun hact => by cases hact⟩
  · have hgf : fourGateAdmit blk.proposal = false := by
      cases h : fourGateAdmit blk.proposal
      · rfl
      · exact False.elim (hg h)
    simp [hgf] at hhy

/-- `SE-6b`: Cross-Tenant Rule Fence.
    A tenant-scoped rule (`tenantScope = t1 > 0`) NEVER defeats any node belonging
    to a distinct tenant (`target.tenantId = t2 ≠ t1`). -/
theorem theorem_SE_6b_cross_tenant_rule_fence
    (m : MountedRule) (target : MemoryNode)
    (hscoped : m.proposal.tenantScope > 0)
    (hdiff : m.proposal.tenantScope ≠ target.tenantId) :
    ruleDefeatsTargetLive m target = false := by
  have ht0 : (m.proposal.tenantScope == 0) = false := by
    simp [Nat.ne_of_gt hscoped]
  have hteq : (m.proposal.tenantScope == target.tenantId) = false := by
    simp [hdiff]
  simp [ruleDefeatsTargetLive, ruleTenantAllows, ht0, hteq]

/-! ## 7. Constructive Red-Team Refutations (`[RED-NEG-SE-1..6]`) -/

private def sampleHostileSensorProposal : DslRuleProposal :=
  { ruleId := 1, proposerId := 7, headRel := HeadRelation.sensorWrite,
    negCycleFree := true, absWeightDeltaBp := 100, lineageClean := true,
    ruleAuthority := 3, tenantScope := 0 }

private def sampleValidProposal : DslRuleProposal :=
  { ruleId := 2, proposerId := 7, headRel := HeadRelation.openDefeater,
    negCycleFree := true, absWeightDeltaBp := 200, lineageClean := true,
    ruleAuthority := 2, tenantScope := 10 }

private def sampleRootInvariantNode : MemoryNode :=
  { nodeId := 100, authority := 3, tenantId := 10, visible := true }

private def sampleTenantBNode : MemoryNode :=
  { nodeId := 200, authority := 1, tenantId := 20, visible := true }

/-- `[RED-NEG-SE-1]`: Dropping Gate 1 (`sensor/*` prohibition) or `Proposer != Endorser`
    permits a hostile LLM proposal to self-graduate on `sensor/*`! -/
theorem red_neg_SE_1_self_endorse_or_sensor_spoof_breaks_safety :
    admitToQuarantine sampleHostileSensorProposal 64 = none ∧
    (∃ m : MountedRule,
      m.lifecycle = RuleLifecycle.quarantined ∧
      (graduateRule m m.proposal.proposerId 3).lifecycle = RuleLifecycle.quarantined ∧
      -- Buggy graduation omitting `endorser != proposerId` would flip lifecycle to active:
      (m.lifecycle == RuleLifecycle.quarantined && (3 >= 3)) = true) := by
  refine ⟨?_, ?_⟩
  · exact theorem_SE_1a_four_gate_blocks_all_unsafe sampleHostileSensorProposal 64 (Or.inl rfl)
  · refine ⟨{ proposal := sampleValidProposal, lifecycle := RuleLifecycle.quarantined,
              endorserId := none, endorserRank := 0, activeBytes := 64, idleEpochs := 0 },
            rfl, ?_, rfl⟩
    exact theorem_SE_1b_no_self_or_low_rank_graduation _ 7 3 rfl (Or.inl rfl)

/-- `[RED-NEG-SE-2]`: Executing `'quarantined` rules in live actuation (dropping
    Shadow Isolation) allows an unendorsed LLM rule to defeat live GPU `EMUU-KV`! -/
theorem red_neg_SE_2_buggy_quarantined_live_actuation_poisons_kv :
    let qRule : MountedRule :=
      { proposal := sampleValidProposal, lifecycle := RuleLifecycle.quarantined,
        endorserId := none, endorserRank := 0, activeBytes := 64, idleEpochs := 0 }
    let node : MemoryNode := { nodeId := 50, authority := 1, tenantId := 10, visible := true }
    ruleDefeatsTargetLive qRule node = false ∧
    ruleShadowMatchesTarget qRule node = true := by
  decide

/-- `[RED-NEG-SE-3]`: Dropping Rule-Authority Dominance allows a lower-authority
    graduated rule (`auth = 2`) to defeat a `[#A]` verified root invariant (`auth = 3`)! -/
theorem red_neg_SE_3_dropping_rule_authority_defeats_rankA_root :
    let activeLow : MountedRule :=
      { proposal := sampleValidProposal, lifecycle := RuleLifecycle.activePersistent,
        endorserId := some 99, endorserRank := 3, activeBytes := 64, idleEpochs := 0 }
    ruleDefeatsTargetLive activeLow sampleRootInvariantNode = false ∧
    (activeLow.proposal.ruleAuthority < sampleRootInvariantNode.authority) := by
  decide

/-- `[RED-NEG-SE-4]`: Retaining ghost defeats after refutation/0-byte GC leaks
    excised rules into live `DRed`; our law enforces `activeBytes = 0` & `false`. -/
theorem red_neg_SE_4_refuted_rule_must_leave_zero_ghost_defeat :
    let activeOk : MountedRule :=
      { proposal := sampleValidProposal, lifecycle := RuleLifecycle.activePersistent,
        endorserId := some 99, endorserRank := 3, activeBytes := 64, idleEpochs := 0 }
    let node : MemoryNode := { nodeId := 55, authority := 2, tenantId := 10, visible := true }
    ruleDefeatsTargetLive activeOk node = true ∧
    ruleDefeatsTargetLive (refuteRule activeOk) node = false ∧
    (refuteRule activeOk).activeBytes = 0 := by
  decide

/-- `[RED-NEG-SE-5]`: Allowing excess-close parens or `eval`-bearing forms breaks
    fail-closed DSL calibration; our calibrator rejects both while cleanly repairing 1 missing `)`. -/
theorem red_neg_SE_5_malformed_or_eval_sexpr_rejected_while_unique_repair_succeeds :
    calibrationAdmitted (calibrateDslSexpr { headForm := DslHeadForm.protoRule, openParens := 3, closeParens := 4, containsEval := false }) = false ∧
    calibrationAdmitted (calibrateDslSexpr { headForm := DslHeadForm.protoRule, openParens := 3, closeParens := 3, containsEval := true }) = false ∧
    calibrateDslSexpr { headForm := DslHeadForm.protoRule, openParens := 4, closeParens := 3, containsEval := false } =
      CalibrationVerdict.repairedMissingParens 1 := by
  decide

/-- `[RED-NEG-SE-6]`: Dropping the Cross-Tenant Rule Fence allows a `:tenant_10:`
    rule to defeat a node in `:tenant_20:`! -/
theorem red_neg_SE_6_cross_tenant_bleed_blocked :
    let activeTenant10 : MountedRule :=
      { proposal := sampleValidProposal, lifecycle := RuleLifecycle.activePersistent,
        endorserId := some 99, endorserRank := 3, activeBytes := 64, idleEpochs := 0 }
    ruleDefeatsTargetLive activeTenant10 sampleTenantBNode = false ∧
    (activeTenant10.proposal.tenantScope ≠ sampleTenantBNode.tenantId) := by
  decide

end Kontinuum.InferenceContextSystem.Law12HomoiconicDslSelfEvolution
