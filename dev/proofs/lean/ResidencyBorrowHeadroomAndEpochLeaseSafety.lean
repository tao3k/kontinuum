/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Machine-Checked Safety Proofs for Residency Borrow, Headroom Conservation,
  and Epoch/Lease Hardening (`REQ-DELC-12`, `RT-15 .. RT-21`):
    - RT-15: RAII / Lease-Pinned Execution Wave Borrows prevent Use-After-Hibernate,
             Use-After-Condense, and premature release while in-flight borrows > 0.
    - RT-16: Conserved `live_avail_mib` headroom debit/credit prevents back-to-back
             OS-reserve double-spending between host telemetry polls.
    - RT-17: Nominal-only `aux-decision` rehydration gate blocks rehydration under
             both `warn` and `critical` OS pressure plus verifies floor & live RAM.
    - RT-18: Serving-plane fail-closed conjunction (`server_ok && floor_ok`) closes
             split-brain admission between `server/emmu-kv-tiering-plane/memory-governor`
             and `runtime/residency-guard/memory-floor-governor`.
    - RT-19: Two-layer permanent/ephemeral 2-bit superposition join (`perm ||| ephem`)
             guarantees permanent `noneOf` refutation is strictly immune to ephemeral
             cleanup, and acyclic witness registration cannot resurrect refuted nodes.
    - RT-20: Atomic burn-lease + seen-MAC replay firewall + frame-epoch/burn-claim
             validation prevents replay acceptance, epoch mismatch, and burn overrun.
    - RT-21: Per-`(src, dst, sym)` AST Def-Use bridge accounting over validated blocks
             enforces the `< 8%` (`< 800 bps`) bridge ceiling and rejects phantom blocks.

  Zero `sorry`, zero custom `axiom`, compiled with `-DwarningAsError=true`.
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

namespace Kontinuum.ResidencyBorrowHeadroomAndEpochLeaseSafety

-- ============================================================================
-- 1. RT-15: RAII Wave-Borrow Pinning Against Reclamation / Release
-- ============================================================================

structure BorrowedResource where
  hibernated : Bool
  evicted    : Bool
  borrows    : Nat
  deriving DecidableEq, Repr

def BorrowSafe (r : BorrowedResource) : Prop :=
  r.borrows > 0 → r.hibernated = false ∧ r.evicted = false

def tryAcquireBorrow (r : BorrowedResource) : BorrowedResource × Bool :=
  if r.hibernated = false ∧ r.evicted = false then
    ({ r with borrows := r.borrows + 1 }, true)
  else
    (r, false)

def tryReleaseBorrow (r : BorrowedResource) : BorrowedResource × Bool :=
  if r.borrows > 0 then
    ({ r with borrows := r.borrows - 1 }, true)
  else
    (r, false)

def tryReclaimOrHibernate (r : BorrowedResource) (doHibernate : Bool) : BorrowedResource × Bool :=
  if r.borrows = 0 ∧ r.hibernated = false ∧ r.evicted = false then
    if doHibernate then ({ r with hibernated := true }, true)
    else ({ r with evicted := true }, true)
  else
    (r, false)

/-- Theorem 1 (RT-15a): Acquiring a wave borrow preserves `BorrowSafe` and never borrows hibernated/evicted targets. -/
theorem acquire_borrow_preserves_safety (r : BorrowedResource) (h : BorrowSafe r) :
    BorrowSafe (tryAcquireBorrow r).1 ∧
    ((tryAcquireBorrow r).2 = true → r.hibernated = false ∧ r.evicted = false) := by
  unfold tryAcquireBorrow BorrowSafe at *
  split
  · rename_i hok
    exact ⟨fun _ => hok, fun _ => hok⟩
  · exact ⟨h, fun hfalse => Bool.noConfusion hfalse⟩

/-- Theorem 2 (RT-15b): Releasing a wave borrow preserves `BorrowSafe`. -/
theorem release_borrow_preserves_safety (r : BorrowedResource) (h : BorrowSafe r) :
    BorrowSafe (tryReleaseBorrow r).1 := by
  unfold tryReleaseBorrow BorrowSafe at *
  split
  · rename_i hpos
    intro _
    exact h hpos
  · exact h

/-- Theorem 3 (RT-15c): Stage 1..4 reclaim/hibernate NEVER acts while `borrows > 0` and always preserves `BorrowSafe`. -/
theorem reclaim_preserves_borrow_safety (r : BorrowedResource) (doH : Bool) (h : BorrowSafe r) :
    BorrowSafe (tryReclaimOrHibernate r doH).1 ∧
    (r.borrows > 0 → (tryReclaimOrHibernate r doH).2 = false) := by
  unfold tryReclaimOrHibernate BorrowSafe at *
  split
  · rename_i hcond
    rcases hcond with ⟨hz, _, _⟩
    cases doH <;> simp [hz]
  · refine ⟨h, fun _ => rfl⟩

-- ============================================================================
-- 2. RT-16 & RT-17: Conserved Live-Avail Headroom Debit & Nominal Rehydrate Gate
-- ============================================================================

inductive OsPressure where
  | nominal
  | warn
  | critical
  deriving DecidableEq, Repr

structure HeadroomState where
  totalRam    : Nat
  osReserve   : Nat
  effFloor    : Nat
  resident    : Nat
  pinned      : Nat
  maxPinned   : Nat
  liveAvail   : Nat
  pressure    : OsPressure
  auxHibern   : Bool
  auxSpine    : Nat
  auxScratch  : Nat
  deriving DecidableEq, Repr

def HeadroomSafe (s : HeadroomState) : Prop :=
  s.resident ≤ s.effFloor ∧
  s.pinned ≤ s.maxPinned ∧
  s.liveAvail ≥ s.osReserve ∧
  s.liveAvail ≤ s.totalRam ∧
  (s.pressure ≠ OsPressure.nominal → s.auxHibern = true)

def admitWithDebit (s : HeadroomState) (smib spine : Nat) (isAux : Bool) : HeadroomState × Bool :=
  if s.pressure = OsPressure.critical then (s, false)
  else if isAux ∧ s.pressure = OsPressure.warn then (s, false)
  else if s.resident + smib ≤ s.effFloor ∧
          s.pinned + spine ≤ s.maxPinned ∧
          smib + s.osReserve ≤ s.liveAvail then
    ({ s with
         resident  := s.resident + smib,
         pinned    := s.pinned + spine,
         liveAvail := s.liveAvail - smib,
         auxHibern := if isAux then false else s.auxHibern }, true)
  else (s, false)

def rehydrateAuxSafe (s : HeadroomState) : HeadroomState × Bool :=
  let rehy := s.auxSpine + s.auxScratch
  if s.auxHibern = true ∧
     s.pressure = OsPressure.nominal ∧
     s.resident + rehy ≤ s.effFloor ∧
     s.pinned + s.auxSpine ≤ s.maxPinned ∧
     rehy + s.osReserve ≤ s.liveAvail then
    ({ s with
         resident  := s.resident + rehy,
         pinned    := s.pinned + s.auxSpine,
         liveAvail := s.liveAvail - rehy,
         auxHibern := false }, true)
  else (s, false)

/-- Theorem 4 (RT-16): Conserved live-RAM debit prevents double-spending OS reserve on consecutive admissions. -/
theorem admit_with_debit_preserves_headroom
    (s : HeadroomState) (smib spine : Nat) (isAux : Bool)
    (hs : HeadroomSafe s) :
    HeadroomSafe (admitWithDebit s smib spine isAux).1 := by
  unfold admitWithDebit HeadroomSafe at *
  rcases hs with ⟨hres, hpin, hlav, htot, haux⟩
  split
  · exact ⟨hres, hpin, hlav, htot, haux⟩
  · rename_i hnotcrit
    split
    · exact ⟨hres, hpin, hlav, htot, haux⟩
    · rename_i hnotauxwarn
      split
      · rename_i hfit
        rcases hfit with ⟨hr2, hp2, hl2⟩
        dsimp only
        refine ⟨hr2, hp2, ?_, ?_, ?_⟩
        · omega
        · omega
        · intro hnonnom
          cases isAux with
          | false => exact haux hnonnom
          | true =>
            cases hp : s.pressure with
            | nominal => exact absurd hp hnonnom
            | warn => exact absurd ⟨rfl, hp⟩ hnotauxwarn
            | critical => exact absurd hp hnotcrit
      · exact ⟨hres, hpin, hlav, htot, haux⟩

/-- Theorem 5 (RT-16b): Back-to-back admissions whose sum exceeds `(liveAvail - osReserve)` cannot both succeed. -/
theorem consecutive_admits_cannot_double_spend
    (s : HeadroomState) (m1 m2 sp1 sp2 : Nat)
    (hExceed : m1 + m2 + s.osReserve > s.liveAvail) :
    let r1 := admitWithDebit s m1 sp1 false
    r1.2 = true → (admitWithDebit r1.1 m2 sp2 false).2 = false := by
  intro r1 h1
  have hr1 : r1 = admitWithDebit s m1 sp1 false := rfl
  rw [hr1] at h1 ⊢
  unfold admitWithDebit at h1
  split at h1
  · cases h1
  · rename_i hnotc
    split at h1
    · cases h1
    · rename_i hnotw
      split at h1
      · rename_i hfit1
        have heq : admitWithDebit s m1 sp1 false =
            ({ s with resident := s.resident + m1, pinned := s.pinned + sp1, liveAvail := s.liveAvail - m1 }, true) := by
          unfold admitWithDebit
          simp [hnotc, hfit1]
        rw [heq]
        dsimp only [admitWithDebit]
        simp only [hnotc, ↓reduceIte, Bool.false_eq_true, false_and]
        split
        · rename_i hfit2
          omega
        · rfl
      · cases h1

/-- Theorem 6 (RT-17): Aux rehydration is impossible under `warn` or `critical` and preserves `HeadroomSafe`. -/
theorem rehydrate_aux_nominal_only_and_safe (s : HeadroomState) (hs : HeadroomSafe s) :
    HeadroomSafe (rehydrateAuxSafe s).1 ∧
    (s.pressure ≠ OsPressure.nominal → (rehydrateAuxSafe s).2 = false) := by
  unfold rehydrateAuxSafe HeadroomSafe at *
  rcases hs with ⟨hres, hpin, hlav, htot, haux⟩
  dsimp only
  split
  · rename_i hok
    rcases hok with ⟨_, hnom, hr2, hp2, hl2⟩
    dsimp only
    refine ⟨⟨hr2, hp2, ?_, ?_, ?_⟩, fun hne => absurd hnom hne⟩
    · omega
    · omega
    · intro hne; exact absurd hnom hne
  · exact ⟨⟨hres, hpin, hlav, htot, haux⟩, fun _ => rfl⟩

-- ============================================================================
-- 3. RT-18: Serving-Plane Unified Residency Fail-Closed Conjunction
-- ============================================================================

def serverAdmitAllowed (budgetMb lvl : Nat) (floorAttached : Bool) (floorAdmitOk : Bool) : Bool :=
  (decide (budgetMb = 0 ∨ lvl < 3)) && (if floorAttached then floorAdmitOk else true)

/-- Theorem 7 (RT-18): When `MemoryFloorGovernor` is attached and denies admission, server MUST fail closed. -/
theorem serving_plane_no_split_brain (budgetMb lvl : Nat) :
    serverAdmitAllowed budgetMb lvl true false = false := by
  simp [serverAdmitAllowed]

-- ============================================================================
-- 4. RT-19: Two-Layer 2-Bit Superposition Overlay & Acyclic Witness Safety
-- ============================================================================

def supJoin (a b : Nat) : Nat := (a % 4) ||| (b % 4)

structure TwoLayerSlot where
  perm  : Nat
  ephem : Nat
  deriving DecidableEq, Repr

def effectiveState (sl : TwoLayerSlot) : Nat := supJoin sl.perm sl.ephem

def joinEphemeral (sl : TwoLayerSlot) (bits : Nat) : TwoLayerSlot :=
  { sl with ephem := supJoin sl.ephem bits }

def clearEphemeral (sl : TwoLayerSlot) : TwoLayerSlot :=
  { sl with ephem := 0 }

/-- Theorem 8 (RT-19a): Ephemeral asserts followed by `clearEphemeral` NEVER erase permanent `noneOf` (2) or `conflict` (3). -/
theorem ephemeral_clear_preserves_permanent_refutation (sl : TwoLayerSlot) (bits : Nat)
    (hPerm : sl.perm = 2 ∨ sl.perm = 3) :
    let after := clearEphemeral (joinEphemeral sl bits)
    effectiveState after = sl.perm ∧ (effectiveState after = 2 ∨ effectiveState after = 3) := by
  rcases hPerm with hp | hp <;> simp [clearEphemeral, joinEphemeral, effectiveState, supJoin, hp]

/-- Theorem 9 (RT-19b): Self-cyclic witness registration is rejected and refuted nodes cannot be resurrected. -/
def canResurrectNode (selfCyclic clauseAlive : Bool) (effBits : Nat) : Bool :=
  (!selfCyclic) && clauseAlive && decide (effBits ≠ 2 ∧ effBits ≠ 3)

theorem refuted_or_cyclic_node_never_resurrected (selfCyclic clauseAlive : Bool) (effBits : Nat)
    (hBad : selfCyclic = true ∨ effBits = 2 ∨ effBits = 3) :
    canResurrectNode selfCyclic clauseAlive effBits = false := by
  rcases hBad with hc | h2 | h3
  · simp [canResurrectNode, hc]
  · simp [canResurrectNode, h2]
  · simp [canResurrectNode, h3]

-- ============================================================================
-- 5. RT-20: Atomic Burn-Lease, Replay Firewall & Frame-Epoch Fence
-- ============================================================================

structure GraftLeaseState where
  leaseEpoch : Nat
  expiry     : Nat
  burnLimit  : Nat
  burnSpent  : Nat
  revoked    : Bool
  seenMacs   : List Nat
  deriving DecidableEq, Repr

def LeaseSafe (l : GraftLeaseState) : Prop :=
  l.burnSpent ≤ l.burnLimit

def tryConsumeGraft (l : GraftLeaseState) (mac frameEpoch frameBurn nowEpoch cost : Nat) :
    GraftLeaseState × Bool :=
  if l.revoked = false ∧
     nowEpoch ≥ l.leaseEpoch ∧
     nowEpoch ≤ l.expiry ∧
     frameEpoch = l.leaseEpoch ∧
     frameEpoch ≤ nowEpoch ∧
     frameBurn ≤ l.burnLimit ∧
     l.burnSpent + cost ≤ l.burnLimit ∧
     mac ∉ l.seenMacs then
    ({ l with burnSpent := l.burnSpent + cost, seenMacs := mac :: l.seenMacs }, true)
  else
    (l, false)

/-- Theorem 10 (RT-20a): Atomic graft consumption preserves `burnSpent ≤ burnLimit`, rejects epoch mismatch, and blocks replays. -/
theorem graft_consume_safe_and_anti_replay
    (l : GraftLeaseState) (mac fe fb now cost : Nat) (hl : LeaseSafe l) :
    LeaseSafe (tryConsumeGraft l mac fe fb now cost).1 ∧
    (fe ≠ l.leaseEpoch → (tryConsumeGraft l mac fe fb now cost).2 = false) ∧
    (mac ∈ l.seenMacs →
      (tryConsumeGraft l mac fe fb now cost).2 = false ∧
      (tryConsumeGraft l mac fe fb now cost).1 = l) := by
  unfold tryConsumeGraft LeaseSafe at *
  split
  · rename_i hok
    rcases hok with ⟨_, _, _, hfe, _, _, hburn, hnotseen⟩
    exact ⟨hburn, fun hne => absurd hfe hne, fun hseen => absurd hseen hnotseen⟩
  · exact ⟨hl, fun _ => rfl, fun _ => ⟨rfl, rfl⟩⟩

/-- Theorem 11 (RT-20b): Immediate replay of an accepted graft MAC is deterministically rejected with zero burn change. -/
theorem accepted_graft_immediate_replay_rejected
    (l : GraftLeaseState) (mac fe fb now cost : Nat) :
    let r1 := tryConsumeGraft l mac fe fb now cost
    r1.2 = true →
    (tryConsumeGraft r1.1 mac fe fb now cost).2 = false ∧
    (tryConsumeGraft r1.1 mac fe fb now cost).1.burnSpent = r1.1.burnSpent := by
  intro r1 h1
  have hr1 : r1 = tryConsumeGraft l mac fe fb now cost := rfl
  rw [hr1] at h1 ⊢
  unfold tryConsumeGraft at h1
  split at h1
  · rename_i hok
    have heq : tryConsumeGraft l mac fe fb now cost =
        ({ l with burnSpent := l.burnSpent + cost, seenMacs := mac :: l.seenMacs }, true) := by
      unfold tryConsumeGraft
      simp [hok]
    rw [heq]
    simp [tryConsumeGraft]
  · cases h1

-- ============================================================================
-- 6. RT-21: Per-(src, dst, sym) AST Def-Use Bridge `< 8%` Gate & Phantom Block Guard
-- ============================================================================

def astBridgeAdmissible (validBlocks : Bool) (trueBridgeTokens totalTokens : Nat) : Bool :=
  validBlocks && decide (totalTokens > 0) && decide ((trueBridgeTokens * 10000) / totalTokens < 800)

/-- Theorem 12 (RT-21): Bridge admission strictly implies valid blocks AND true cross-block token ratio `< 8%` (`< 800 bps`). -/
theorem ast_bridge_admitted_implies_strict_8pct_and_valid
    (validBlocks : Bool) (trueBridge total : Nat)
    (hAdmit : astBridgeAdmissible validBlocks trueBridge total = true) :
    validBlocks = true ∧ total > 0 ∧ (trueBridge * 10000) / total < 800 := by
  unfold astBridgeAdmissible at hAdmit
  simp [Bool.and_eq_true] at hAdmit
  exact ⟨hAdmit.1.1, hAdmit.1.2, hAdmit.2⟩

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

def residencyHeadroomWarnAuxWitness : Nat × Nat × Bool × Bool :=
  (16384, 2048, true, true)

def residencyHeadroomSafeGuard (w : Nat × Nat × Bool × Bool) : Bool :=
  let (totalRam, osReserve, warnPressure, isAux) := w
  decide (osReserve * 100 ≥ totalRam * 25) && !(warnPressure && isAux)

theorem residency_headroom_naive_warn_aux_and_sub_quarter_reserve_refuted :
    ¬ (∀ w : Nat × Nat × Bool × Bool, (fun _ => true) w = true →
      (if residencyHeadroomSafeGuard w then 0 else 1) ≤ 0) :=
  refuteCostDomination_disproves [residencyHeadroomWarnAuxWitness]
    (fun _ => true)
    (fun w => if residencyHeadroomSafeGuard w then 0 else 1)
    (fun _ => 0)
    residencyHeadroomWarnAuxWitness rfl

bind_code_contract residencyBorrowHeadroomContract
  entry: residencyBorrowHeadroomEntry
  require_probes: [conformanceProbe "residency-borrow-headroom:quint-loader-check",
                   goalAttackProbe "residency-borrow-headroom:goal:residency-borrow-hibernate-and-burn-corner",
                   goalAttackProbe "residency-borrow-headroom:goal:residency-borrow-headroom-master-safety",
                   theoreticalBoundRefuteProbe "residency-borrow-headroom:attack:residency-headroom-naive-warn-aux-counterexample"]
  proves: [graft_consume_safe_and_anti_replay,
           accepted_graft_immediate_replay_rejected,
           ast_bridge_admitted_implies_strict_8pct_and_valid,
           residency_headroom_naive_warn_aux_and_sub_quarter_reserve_refuted]

end RealCodeBinding

end Kontinuum.ResidencyBorrowHeadroomAndEpochLeaseSafety
