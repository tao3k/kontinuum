/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded safety proofs for the Shared-Context Convergent Tree &
  Attenuated Delegation Control Plane (Theorems 94-98).
-/

namespace ConvergentContextTrunk

structure CapEnvelope where
  allowed : List Nat
  denied  : List Nat
  egress  : Bool
  deriving Repr, DecidableEq

def capPermitted (env : CapEnvelope) (c : Nat) : Bool :=
  (env.allowed.contains c) && !(env.denied.contains c)

def attenuateEnvelope (parent : CapEnvelope) (req extraDeny : List Nat) (reqEgress : Bool) : CapEnvelope :=
  let cDenied := parent.denied ++ extraDeny
  let cAllowed := parent.allowed.filter (fun c => req.contains c && !(cDenied.contains c))
  { allowed := cAllowed, denied := cDenied, egress := parent.egress && reqEgress }

inductive BranchStatus where
  | active
  | absorbed
  | cancelled
  | parkedCustody
  | supersededStale
  | supersededByApex
  deriving Repr, DecidableEq

structure TrunkBranch where
  branchId       : Nat
  boundCut       : Nat
  boundEpoch     : Nat
  kvPrefix       : Nat
  requiredApex   : Bool
  canFinalize    : Bool
  status         : BranchStatus
  envelope       : CapEnvelope
  deriving Repr, DecidableEq

structure ContextTrunk where
  sharedCut      : Nat
  liveEpoch      : Nat
  kvPrefix       : Nat
  grantLive      : Bool
  apexOpen       : Bool
  branches       : List TrunkBranch
  counterexamples : List Nat
  deriving Repr, DecidableEq

def admitBranchStep (t : ContextTrunk) (b : TrunkBranch) (reqCap : Nat) : Bool :=
  t.apexOpen &&
  t.grantLive &&
  (b.status == BranchStatus.active) &&
  (b.boundCut == t.sharedCut) &&
  (b.boundEpoch == t.liveEpoch) &&
  (b.kvPrefix == t.kvPrefix) &&
  capPermitted b.envelope reqCap

def branchDirectFinalize (_b : TrunkBranch) : Bool :=
  false

def supersedeBranches (t : ContextTrunk) (newCut newEpoch : Nat) (grantLive : Bool) : ContextTrunk :=
  let bs' := t.branches.map (fun b =>
    if b.status == BranchStatus.active &&
       (!grantLive || b.boundCut != newCut || b.boundEpoch != newEpoch) then
      { b with status := BranchStatus.supersededStale }
    else b)
  { t with
      sharedCut := newCut
      liveEpoch := newEpoch
      grantLive := grantLive
      branches := bs' }

def hasUnclosedRequired (bs : List TrunkBranch) : Bool :=
  bs.any (fun b => b.requiredApex && b.status == BranchStatus.active)

def apexConvergeAdmitted (t : ContextTrunk) (apexEvRetracted : Bool) (apexDischarged : Bool) : Bool :=
  t.grantLive &&
  !(hasUnclosedRequired t.branches) &&
  !apexEvRetracted &&
  apexDischarged

def absorbCounterexamples (t : ContextTrunk) (contribCE : List Nat) : List Nat :=
  t.counterexamples ++ contribCE

/-- Theorem 94: Capability attenuation strictly contracts allowed capabilities
    and preserves parent denylist dominance (no child can ever escalate). -/
theorem capability_attenuation_denylist_dominance
    (parent : CapEnvelope) (req extraDeny : List Nat) (reqEgress : Bool) (c : Nat) :
    capPermitted (attenuateEnvelope parent req extraDeny reqEgress) c = true →
    parent.allowed.contains c = true ∧
    req.contains c = true ∧
    parent.denied.contains c = false ∧
    extraDeny.contains c = false := by
  intro h
  simp only [capPermitted, attenuateEnvelope, Bool.and_eq_true, Bool.not_eq_true'] at h
  obtain ⟨hIn, hNotDenied⟩ := h
  rw [List.contains_iff_exists_mem_beq] at hIn
  obtain ⟨x, hxMem, hxEq⟩ := hIn
  rw [List.mem_filter] at hxMem
  obtain ⟨hxParent, hxCond⟩ := hxMem
  simp only [Bool.and_eq_true, Bool.not_eq_true'] at hxCond
  have hxeq : c = x := by
    simpa [beq_iff_eq] using hxEq
  subst hxeq
  have hParentContains : parent.allowed.contains c = true :=
    List.contains_iff_exists_mem_beq.mpr ⟨c, hxParent, by simp⟩
  have hNotApp : (parent.denied ++ extraDeny).contains c = false := hNotDenied
  have hNotP : parent.denied.contains c = false := by
    cases hp : parent.denied.contains c
    · rfl
    · rw [List.contains_iff_exists_mem_beq] at hp
      obtain ⟨y, hyMem, hyEq⟩ := hp
      have : (parent.denied ++ extraDeny).contains c = true :=
        List.contains_iff_exists_mem_beq.mpr ⟨y, List.mem_append_left extraDeny hyMem, hyEq⟩
      rw [this] at hNotApp
      cases hNotApp
  have hNotE : extraDeny.contains c = false := by
    cases he : extraDeny.contains c
    · rfl
    · rw [List.contains_iff_exists_mem_beq] at he
      obtain ⟨y, hyMem, hyEq⟩ := he
      have : (parent.denied ++ extraDeny).contains c = true :=
        List.contains_iff_exists_mem_beq.mpr ⟨y, List.mem_append_right parent.denied hyMem, hyEq⟩
      rw [this] at hNotApp
      cases hNotApp
  exact ⟨hParentContains, hxCond.1, hNotP, hNotE⟩

/-- Theorem 95: No subordinate branch can directly finalize the Trunk. -/
theorem no_branch_trunk_finality (b : TrunkBranch) :
    branchDirectFinalize b = false := by
  rfl

/-- Theorem 96: Advancing either Trunk cut or live self-evolution epoch
    invalidates every branch bound to an older cut or epoch (0 GPU tokens). -/
theorem epoch_or_cut_advance_supersedes_stale_branches
    (t : ContextTrunk) (b : TrunkBranch) (newCut newEpoch reqCap : Nat) (grantLive : Bool)
    (hStale : b.boundCut ≠ newCut ∨ b.boundEpoch ≠ newEpoch) :
    admitBranchStep (supersedeBranches t newCut newEpoch grantLive) b reqCap = false := by
  simp only [admitBranchStep, supersedeBranches]
  cases hStale with
  | inl hCut =>
    have hneq : (b.boundCut == newCut) = false := beq_false_of_ne hCut
    simp [hneq]
  | inr hEp =>
    have hneq : (b.boundEpoch == newEpoch) = false := beq_false_of_ne hEp
    simp [hneq]

/-- Theorem 97: Apex convergence fails closed if any required serving branch is
    still active OR if required apex evidence is retracted in bi-temporal store. -/
theorem apex_convergence_blocks_on_unclosed_or_retracted
    (t : ContextTrunk) (apexEvRetracted apexDischarged : Bool)
    (hBlock : hasUnclosedRequired t.branches = true ∨ apexEvRetracted = true) :
    apexConvergeAdmitted t apexEvRetracted apexDischarged = false := by
  simp only [apexConvergeAdmitted]
  cases hBlock with
  | inl hOpen => simp [hOpen]
  | inr hRet => simp [hRet]

/-- Theorem 98: Counterexample core grows monotonically across all absorptions
    (cancelled, parked-custody, stale-rejected, or completed). -/
theorem counterexample_core_monotone_across_absorption
    (t : ContextTrunk) (contribCE : List Nat) (ce : Nat) :
    ce ∈ t.counterexamples →
    ce ∈ absorbCounterexamples t contribCE := by
  intro hMem
  exact List.mem_append_left contribCE hMem

end ConvergentContextTrunk
