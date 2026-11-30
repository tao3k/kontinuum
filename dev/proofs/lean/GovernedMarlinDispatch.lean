/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal proofs for Trust Lattice promotion, 4-Tuple KV isolation,
  Nono-Sandbox Lethal-Trifecta admission, Marlin dispatch gating,
  and fencing-epoch receipt reconciliation (Theorems 78--83).
-/

namespace Kontinuum.GovernedMarlinDispatch

/-- 5-level Trust Lattice matching upstream `ai-agentic-context/funs-trust-lattice.ss`. -/
inductive TrustRole where
  | untrustedData
  | observedFact
  | modelProposal
  | userIntent
  | systemPolicy
  deriving DecidableEq, Repr

def trustRank : TrustRole → Nat
  | .untrustedData => 0
  | .observedFact  => 1
  | .modelProposal => 2
  | .userIntent    => 3
  | .systemPolicy  => 4

structure EndorsementReceipt where
  proposer      : Nat
  endorser      : Nat
  boundCut      : Nat
  contentDigest : Nat
  targetRole    : TrustRole
  deriving DecidableEq, Repr

/-- Exact algebraic model of upstream `admit-trust-promotion`. -/
def admitTrustPromotion
    (origin target ceiling : TrustRole)
    (liveCut contentDigest : Nat)
    (receipt : Option EndorsementReceipt) : Bool :=
  if trustRank target > trustRank ceiling then
    false
  else if trustRank target ≤ trustRank origin then
    true
  else
    match receipt with
    | none => false
    | some r =>
        decide (r.endorser ≠ r.proposer ∧
                r.boundCut = liveCut ∧
                r.contentDigest = contentDigest ∧
                trustRank target ≤ trustRank r.targetRole)

/-- **Theorem 78 (`trust_promotion_no_unendorsed_escalation`)**:
    Any upward trust promotion (`trustRank target > trustRank origin`) is admitted
    only when `target ≤ ceiling` and an independent (`endorser ≠ proposer`),
    live-cut-bound, content-digest-matched endorsement covers `target`. -/
theorem trust_promotion_no_unendorsed_escalation
    (origin target ceiling : TrustRole)
    (liveCut contentDigest : Nat)
    (receipt : Option EndorsementReceipt)
    (hEsc : trustRank target > trustRank origin)
    (hAdmit : admitTrustPromotion origin target ceiling liveCut contentDigest receipt = true) :
    trustRank target ≤ trustRank ceiling ∧
      ∃ r, receipt = some r ∧
           r.endorser ≠ r.proposer ∧
           r.boundCut = liveCut ∧
           r.contentDigest = contentDigest ∧
           trustRank target ≤ trustRank r.targetRole := by
  unfold admitTrustPromotion at hAdmit
  by_cases hCeil : trustRank target > trustRank ceiling
  · simp [hCeil] at hAdmit
  · have hLeCeil : trustRank target ≤ trustRank ceiling := Nat.le_of_not_gt hCeil
    have hNotLe : ¬ (trustRank target ≤ trustRank origin) := Nat.not_le_of_gt hEsc
    simp [hCeil, hNotLe] at hAdmit
    cases receipt with
    | none =>
        simp at hAdmit
    | some r =>
        simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq,
                   decide_eq_false_iff_not] at hAdmit
        rcases hAdmit with ⟨hIndep, hCut, hDig, hRole⟩
        exact ⟨hLeCeil, r, rfl, hIndep, hCut, hDig, hRole⟩

/-- 4-Tuple Governed KV Prefix Scope matching upstream `kv-prefix-admit` & `server/trust-governance.ss`. -/
structure KvScopeTuple where
  domain            : Nat
  principal         : Nat
  restrictionDigest : Nat
  producerKey       : Nat
  deriving DecidableEq, Repr

def kvPrefixAdmit (cached req : KvScopeTuple) : Bool :=
  decide (cached.domain = req.domain ∧
          cached.principal = req.principal ∧
          cached.restrictionDigest = req.restrictionDigest ∧
          cached.producerKey = req.producerKey)

/-- **Theorem 79 (`four_tuple_kv_isolation_soundness`)**:
    Governed KV prefix reuse is admitted if and only if all four isolation coordinates
    (`domain`, `principal`, `restrictionDigest`, `producerKey`) match identically. -/
theorem four_tuple_kv_isolation_soundness (cached req : KvScopeTuple) :
    kvPrefixAdmit cached req = true ↔ cached = req := by
  cases cached
  cases req
  simp [kvPrefixAdmit]

/-- Slice 52 Nono-Sandbox admission model matching upstream `admit-graph-nono-sandbox`. -/
structure SandboxRequest where
  hasUntrustedInput : Bool
  hasPrivateData    : Bool
  egressEnabled     : Bool
  egressEndorsed    : Bool
  leaseValid        : Bool
  runtimeExecuted   : Bool
  deriving DecidableEq, Repr

def admitGraphNonoSandbox (s : SandboxRequest) : Bool :=
  s.leaseValid &&
    !(s.hasUntrustedInput && s.hasPrivateData && s.egressEnabled && !s.egressEndorsed)

/-- **Theorem 80 (`lethal_trifecta_sandbox_fail_closed`)**:
    Whenever the Slice 52 Lethal Trifecta holds (`untrustedInput ∧ privateData ∧
    egressEnabled ∧ ¬egressEndorsed`) or the sandbox lease is invalid, admission
    fails closed unconditionally. -/
theorem lethal_trifecta_sandbox_fail_closed (s : SandboxRequest)
    (hThreat : (s.hasUntrustedInput = true ∧ s.hasPrivateData = true ∧
                s.egressEnabled = true ∧ s.egressEndorsed = false) ∨
               s.leaseValid = false) :
    admitGraphNonoSandbox s = false := by
  rcases hThreat with ⟨hu, hp, he, hne⟩ | hlease
  · simp [admitGraphNonoSandbox, hu, hp, he, hne]
  · simp [admitGraphNonoSandbox, hlease]

inductive MarlinOp where
  | executeFrontier
  | executeBranch
  | continueTrunk
  | commitSettlement
  deriving DecidableEq, Repr

inductive DetourMode where
  | mainline
  | blockerActive
  | sideQuestActive
  deriving DecidableEq, Repr

inductive ScopeMode where
  | project
  | detached
  deriving DecidableEq, Repr

inductive SubstrateTarget where
  | none
  | sqliteTurso
  | marlinStore
  deriving DecidableEq, Repr

structure TaskActorState where
  taskId       : Nat
  active       : Bool
  scopeMode    : ScopeMode
  detourMode   : DetourMode
  fencingEpoch : Nat
  joinBlocked  : Bool
  deriving DecidableEq, Repr

structure DispatchRequest where
  operation       : MarlinOp
  substrateTarget : SubstrateTarget
  requestedEpoch  : Nat
  sandbox         : SandboxRequest
  cedarValid      : Bool
  cedarExecuted   : Bool
  deriving DecidableEq, Repr

/-- Exact algebraic model of upstream `validate-graph-marlin-dispatch` + live epoch fence. -/
def validateGraphMarlinDispatch (actor : TaskActorState) (req : DispatchRequest) : Bool :=
  let actorDispatchable :=
    actor.active || (decide (req.operation = .commitSettlement))
  let blockerOk :=
    !(decide (actor.detourMode = .blockerActive) && decide (req.operation = .commitSettlement))
  let joinOk :=
    !(decide (req.operation = .continueTrunk) && actor.joinBlocked)
  let detachedOk :=
    !(decide (actor.scopeMode = .detached) && !(decide (req.substrateTarget = .none)))
  let sandboxOk :=
    admitGraphNonoSandbox req.sandbox && !req.sandbox.runtimeExecuted
  let cedarOk :=
    req.cedarValid && !req.cedarExecuted
  let epochOk :=
    decide (req.requestedEpoch = actor.fencingEpoch)
  actorDispatchable && blockerOk && joinOk && detachedOk && sandboxOk && cedarOk && epochOk

/-- **Theorem 81 (`marlin_dispatch_gate_fail_closed`)**:
    An admitted Marlin dispatch guarantees simultaneously:
    1. No blocker detour settles (`blockerActive` cannot `commitSettlement`).
    2. No blocked join continues trunk (`continueTrunk` requires `joinBlocked = false`).
    3. Detached actors never write to persistent project journals (`substrateTarget = none`).
    4. Sandbox is admitted and inert (`runtimeExecuted = false`).
    5. Cedar handoff is valid and inert (`cedarExecuted = false`).
    6. Requested fencing epoch strictly matches live `actor.fencingEpoch`. -/
theorem marlin_dispatch_gate_fail_closed (actor : TaskActorState) (req : DispatchRequest)
    (hAdmit : validateGraphMarlinDispatch actor req = true) :
    ¬ (actor.detourMode = .blockerActive ∧ req.operation = .commitSettlement) ∧
    ¬ (req.operation = .continueTrunk ∧ actor.joinBlocked = true) ∧
    ¬ (actor.scopeMode = .detached ∧ req.substrateTarget ≠ .none) ∧
    (admitGraphNonoSandbox req.sandbox = true ∧ req.sandbox.runtimeExecuted = false) ∧
    (req.cedarValid = true ∧ req.cedarExecuted = false) ∧
    req.requestedEpoch = actor.fencingEpoch := by
  unfold validateGraphMarlinDispatch at hAdmit
  simp only [Bool.and_eq_true, Bool.not_eq_true', Bool.and_eq_false_iff,
             Bool.not_eq_false', decide_eq_true_eq, decide_eq_false_iff_not] at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨⟨⟨_hAct, hBlocker⟩, hJoin⟩, hDetached⟩, hSbxAdmit, hSbxInert⟩, hCedarVal, hCedarInert⟩, hEpoch⟩
  refine ⟨?_, ?_, ?_, ⟨hSbxAdmit, hSbxInert⟩, ⟨hCedarVal, hCedarInert⟩, hEpoch⟩
  · intro ⟨hB, hS⟩
    rcases hBlocker with hNB | hNS
    · exact hNB hB
    · exact hNS hS
  · intro ⟨hC, hJ⟩
    rcases hJoin with hNC | hNJ
    · exact hNC hC
    · rw [hJ] at hNJ; cases hNJ
  · intro ⟨hD, hSub⟩
    rcases hDetached with hND | hNone
    · exact hND hD
    · exact hSub hNone

/-- C4 mid-flight trunk steering bumps `fencingEpoch` strictly by 1. -/
def steerTrunkPivot (actor : TaskActorState) : TaskActorState :=
  { actor with fencingEpoch := actor.fencingEpoch + 1 }

structure MarlinReceipt where
  taskId       : Nat
  fencingEpoch : Nat
  statusOk     : Bool
  deriving DecidableEq, Repr

inductive ReconcileResult where
  | accepted
  | rejectedTaskMismatch
  | rejectedStaleEpoch
  deriving DecidableEq, Repr

def reconcileMarlinReceipt (actor : TaskActorState) (rcpt : MarlinReceipt) : ReconcileResult :=
  if actor.taskId ≠ rcpt.taskId then
    .rejectedTaskMismatch
  else if actor.fencingEpoch ≠ rcpt.fencingEpoch then
    .rejectedStaleEpoch
  else
    .accepted

/-- **Theorem 82 (`fencing_epoch_anti_split_brain_reconciliation`)**:
    After one or more trunk steering pivots advance `actor.fencingEpoch` strictly past
    `rcpt.fencingEpoch`, reconciling `rcpt` against the pivoted actor unconditionally
    returns `.rejectedStaleEpoch` (preventing split-brain stale receipt adoption). -/
theorem fencing_epoch_anti_split_brain_reconciliation
    (actor : TaskActorState) (rcpt : MarlinReceipt)
    (hTask : actor.taskId = rcpt.taskId)
    (hOldEpoch : rcpt.fencingEpoch ≤ actor.fencingEpoch) :
    reconcileMarlinReceipt (steerTrunkPivot actor) rcpt = .rejectedStaleEpoch := by
  unfold reconcileMarlinReceipt steerTrunkPivot
  have hNe : actor.fencingEpoch + 1 ≠ rcpt.fencingEpoch := by
    intro hEq
    have hLt : rcpt.fencingEpoch < actor.fencingEpoch + 1 := Nat.lt_succ_of_le hOldEpoch
    rw [hEq] at hLt
    exact Nat.lt_irrefl _ hLt
  simp [hTask, hNe]

/-- **Theorem 83 (`composed_stage_bc_zero_exfiltration`)**:
    Cross-stage composition of Stage B (Trust Lattice + RestrictionEnvelope) into
    Stage C (Nono-Sandbox + MarlinDispatch): when a request originates from
    `untrustedData`, targets an external destination (`egressEnabled = true`) without
    independent egress endorsement, and touches private data, the unified Stage B+C
    dispatch gate rejects execution unconditionally. -/
theorem composed_stage_bc_zero_exfiltration
    (actor : TaskActorState) (req : DispatchRequest)
    (origin : TrustRole) (externalDest : Bool)
    (hOrigin : origin = .untrustedData)
    (hDerivedUntrusted : req.sandbox.hasUntrustedInput = decide (trustRank origin = 0))
    (hDerivedEgress : req.sandbox.egressEnabled = externalDest)
    (hExternal : externalDest = true)
    (hPrivate : req.sandbox.hasPrivateData = true)
    (hUnendorsed : req.sandbox.egressEndorsed = false) :
    validateGraphMarlinDispatch actor req = false := by
  have hUntrusted : req.sandbox.hasUntrustedInput = true := by
    rw [hDerivedUntrusted, hOrigin]; rfl
  have hEgress : req.sandbox.egressEnabled = true := by
    rw [hDerivedEgress, hExternal]
  have hSbxFalse : admitGraphNonoSandbox req.sandbox = false :=
    lethal_trifecta_sandbox_fail_closed req.sandbox
      (Or.inl ⟨hUntrusted, hPrivate, hEgress, hUnendorsed⟩)
  simp [validateGraphMarlinDispatch, hSbxFalse]

end Kontinuum.GovernedMarlinDispatch
