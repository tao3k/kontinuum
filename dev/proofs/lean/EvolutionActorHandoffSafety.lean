-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Srfi230AtomicPairCasAndOrderRefinement
import GambitActorHandoff

/-!
Formal verification of Gambit-Multicore (SRFI-230 atomic pair CAS + SRFI-226
lock-free one-shot continuations + Dekker cross-scheduler wake) handed off
to Gerbil Scheme Actors across a Live Evolution epoch switch.

Scope:
1. SRFI-230 zero-tax EpochHandle publication (`PairCell` holding
   `(epochId, revisionDigest)`):
   - Contested / mismatched CAS performs zero heap allocations
     (`epoch_cas_mismatch_zero_alloc`).
   - Matching CAS is linearizable and SATB-shades the overwritten handle
     (`epoch_cas_publish_linearizable`).
   - Hot-path acquire/speculative loads and release/seqCst publications obey
     the exact SRFI-230 memory-order lattice (`epoch_memory_orders_exact`).
2. Cross-scheduler wake + SRFI-226 one-shot + Gerbil Actor turn across epochs:
   - Dekker seqCst synchronization never loses a wakeup during epoch switch
     (`epoch_wake_never_lost`).
   - A reply with a mismatched epoch, a non-migratable Parser/ASCENT ClauseCut,
     or a tripped hardware-fault latch (`broken = true`) is rejected without
     consuming the branch's live one-shot (`skew_or_broken_rejected`).
   - An authenticated same-epoch or certified-migratable turn consumes the
     one-shot cell atomically and absorbs every subsequent replay
     (`epoch_handoff_consumes_oneshot`).
   - A hardware-fault latch (`broken = true`) is fail-closed and absorbing
     across all subsequent actor turns (`broken_latch_fail_closed`).
-/

namespace Kontinuum.LiveEvolutionActorHandoff
open Srfi230AtomicPairCasAndOrder
open Srfi226LockFreeOneShot (CellState stepInvoke consumed_is_absorbing)
open FiberChannelDekkerCrossSchedNursery (ScOrder)
open ComposableAndEffectResumeDynwindBarrier (CtrlState ComposedDelta transactionalCompose composeState)
open Kontinuum.GambitActorHandoff

/-! ### 1. SRFI-230 Atomic Pair EpochHandle Publication -/

/-- An immutable hot-path EpochHandle stored in a Gambit SRFI-230 atomic pair:
    `car = epochId`, `cdr = revisionDigest` (hashing GraphIR, Parser,
    ASCENT policy, KernelCatalog, and Marlin envelope receipt). -/
abbrev EpochPairCell := PairCell

def publishEpoch (cell : EpochPairCell) (expectedEpoch expectedDigest nextEpoch nextDigest : Nat) :
    EpochPairCell × (Nat × Nat) :=
  pairCas cell expectedEpoch expectedDigest nextEpoch nextDigest

theorem epoch_cas_mismatch_zero_alloc (cell : EpochPairCell)
    (expectedEpoch expectedDigest nextEpoch nextDigest : Nat)
    (stale : cell.car ≠ expectedEpoch) :
    let (cell', observed) := publishEpoch cell expectedEpoch expectedDigest nextEpoch nextDigest
    cell'.allocs = cell.allocs ∧ cell' = cell ∧ observed = (cell.car, cell.cdr) :=
  pair_cas_mismatch_zero_alloc cell expectedEpoch expectedDigest nextEpoch nextDigest stale

theorem epoch_cas_publish_linearizable (cell : EpochPairCell) (nextEpoch nextDigest : Nat) :
    let (cell', prev) := publishEpoch cell cell.car cell.cdr nextEpoch nextDigest
    cell'.car = nextEpoch ∧ cell'.cdr = nextDigest ∧
    cell'.satbShaded = true ∧ prev = (cell.car, cell.cdr) :=
  pair_cas_match_linearizable_and_satb_shaded cell nextEpoch nextDigest

theorem epoch_memory_orders_exact (o : MemOrder) :
    validLoadOrder (specLoadOrder o) = true ∧
    validLoadOrder .release = false ∧
    validLoadOrder .acqRel = false ∧
    validStoreOrder .acquire = false ∧
    validStoreOrder .acqRel = false :=
  load_store_order_guards_exact o

/-! ### 2. Epoch-Scoped Gerbil Actor Turn with SRFI-226 One-Shot & Cut Migration -/

/-- Runtime epoch & trust-domain fence seen by a Gerbil branch actor at a
    safe point (`ClauseCut` / effect resumption boundary). -/
structure EpochGuard where
  activeEpoch     : Nat
  activeDigest    : Nat
  cutMigratable   : Bool   -- certified by ASCENT for `(parked.epoch -> activeEpoch)`
  workerBroken    : Bool   -- fail-closed hardware/weight-integrity latch
  deriving DecidableEq, Repr

/-- An epoch-aware reply carries both the `GambitActorHandoff.Binding`
    (actor, branch, incarnation, cut, waitId, row origin) and the epoch
    metadata under which the device/worker produced it. -/
structure EpochReply where
  binding : Binding
  epoch   : Nat
  digest  : Nat
  deriving DecidableEq

/-- Compatibility predicate preventing cross-layer version skew (Adversary 4)
    and hardware-fault continuation (Adversary 3):
    - `workerBroken` MUST be `false`.
    - Either the reply belongs to the exact epoch and digest that parked the
      continuation (`reply.epoch = guard.activeEpoch ∧ reply.digest = guard.activeDigest`),
      OR ASCENT explicitly certified `guard.cutMigratable = true` for migrating
      the cut to `guard.activeEpoch`. -/
def epochCompatible (guard : EpochGuard) (reply : EpochReply) : Bool :=
  !guard.workerBroken &&
    (decide (reply.epoch = guard.activeEpoch ∧ reply.digest = guard.activeDigest) ||
     guard.cutMigratable)

/-- Serialized Gerbil Actor turn guarded by:
    1. `epochCompatible guard reply` (epoch integrity, cut migration, fail-closed latch)
    2. `GambitActorHandoff.actorTurn` (actor identity, exact binding, non-revoked,
       SRFI-226 `.live` one-shot CAS, and transactional dynamic-wind barrier). -/
def actorEpochTurn (guard : EpochGuard) (p : Parked) (self : Nat) (reply : EpochReply)
    (ctx : CtrlState) (d : ComposedDelta) (sameWind afterThrows : Bool) :
    CellState × Option CtrlState :=
  if epochCompatible guard reply then
    actorTurn p self reply.binding ctx d sameWind afterThrows
  else
    (p.cell, none)

/-- Zero lost wakeups across fan-out schedulers even while a live epoch transition
    is in flight (inherited directly from Dekker seqCst proof). -/
theorem epoch_wake_never_lost (order : ScOrder) (carrier : Option Nat) (p : Parked) :
    (notice order carrier p).map noticeTarget = some p.home :=
  notice_reaches_home order carrier p

/-- Fail-closed hardware/weight-integrity latch:
    Once `workerBroken = true`, every actor turn is rejected without mutating
    or consuming the continuation's SRFI-226 one-shot cell. -/
theorem broken_latch_fail_closed (guard : EpochGuard) (p : Parked) (self : Nat)
    (reply : EpochReply) (ctx : CtrlState) (d : ComposedDelta) (w ex : Bool)
    (hBroken : guard.workerBroken = true) :
    actorEpochTurn guard p self reply ctx d w ex = (p.cell, none) := by
  simp [actorEpochTurn, epochCompatible, hBroken]

/-- Cross-layer version skew guard (Adversary 4):
    If a reply comes from a different epoch/digest AND ASCENT has not certified
    the branch's `ClauseCut` as migratable (`cutMigratable = false`), the actor
    rejects adoption and leaves the SRFI-226 cell untouched. -/
theorem skew_without_migration_rejected (guard : EpochGuard) (p : Parked) (self : Nat)
    (reply : EpochReply) (ctx : CtrlState) (d : ComposedDelta) (w ex : Bool)
    (hDiff : reply.epoch ≠ guard.activeEpoch ∨ reply.digest ≠ guard.activeDigest)
    (hNoMig : guard.cutMigratable = false) :
    actorEpochTurn guard p self reply ctx d w ex = (p.cell, none) := by
  have hnot : ¬ (reply.epoch = guard.activeEpoch ∧ reply.digest = guard.activeDigest) := by
    intro ⟨he, hd⟩
    rcases hDiff with hne | hnd
    · exact hne he
    · exact hnd hd
  simp [actorEpochTurn, epochCompatible, hNoMig, hnot]

/-- Foreign, stale, or revoked binding is rejected regardless of epoch state. -/
theorem foreign_or_revoked_rejected (guard : EpochGuard) (p : Parked) (self : Nat)
    (reply : EpochReply) (ctx : CtrlState) (d : ComposedDelta) (w ex : Bool)
    (reject : self ≠ p.current.key.actor ∨ reply.binding ≠ p.current ∨ p.revoked = true) :
    actorEpochTurn guard p self reply ctx d w ex = (p.cell, none) := by
  unfold actorEpochTurn
  split
  · exact foreign_stale_or_revoked p self reply.binding ctx d w ex reject
  · rfl

/-- Promoted multi-shot continuations have no branch adoption authority under
    any epoch guard. -/
theorem promoted_multishot_no_epoch_authority (guard : EpochGuard) (p : Parked)
    (reply : EpochReply) (ctx : CtrlState) (d : ComposedDelta) (w ex : Bool)
    (promoted : p.cell.st = .multishot) :
    actorEpochTurn guard p p.current.key.actor reply ctx d w ex = (p.cell, none) := by
  unfold actorEpochTurn
  split
  · by_cases hbind : reply.binding = p.current
    · rw [hbind]
      exact (promoted_replay_has_no_branch_authority p ctx d w ex promoted).2
    · exact foreign_stale_or_revoked p p.current.key.actor reply.binding ctx d w ex
        (Or.inr (Or.inl hbind))
  · rfl

/-- Successful authenticated epoch handoff:
    1. Wake reaches the owning home scheduler.
    2. Matching epoch (or certified migration) on a healthy worker adopts the
       target control state preserving dynamic-wind barriers.
    3. The SRFI-226 one-shot cell transitions to `.consumed` and absorbs every
       subsequent replay attempt (`consumed_is_absorbing`). -/
theorem epoch_handoff_consumes_oneshot (order : ScOrder) (carrier : Option Nat)
    (guard : EpochGuard) (p : Parked) (reply : EpochReply)
    (ctx : CtrlState) (d : ComposedDelta) (wind : Bool)
    (healthy : guard.workerBroken = false)
    (compat : (reply.epoch = guard.activeEpoch ∧ reply.digest = guard.activeDigest) ∨
              guard.cutMigratable = true)
    (sameBind : reply.binding = p.current)
    (live : p.cell.st = .live) (active : p.revoked = false) :
    let turn := actorEpochTurn guard p p.current.key.actor reply ctx d wind false
    (notice order carrier p).map noticeTarget = some p.home ∧
    turn.2 = some (composeState ctx d) ∧
    turn.1.st = .consumed ∧
    (stepInvoke turn.1).2 = false ∧
    (composeState ctx d).barriers = ctx.barriers := by
  have hCompat : epochCompatible guard reply = true := by
    unfold epochCompatible
    rw [healthy]
    rcases compat with hSame | hMig
    · simp [hSame]
    · simp [hMig]
  have hBase := successful_wake_and_replay order carrier p ctx d wind live active
  have hTurn : actorEpochTurn guard p p.current.key.actor reply ctx d wind false =
      actorTurn p p.current.key.actor p.current ctx d wind false := by
    simp [actorEpochTurn, hCompat, sameBind]
  have hSpent : (actorTurn p p.current.key.actor p.current ctx d wind false).1.st = .consumed := by
    simp [actorTurn, live, active, stepInvoke]
    cases htr : transactionalCompose ctx d wind false <;> rfl
  refine ⟨hBase.1, ?_, ?_, ?_, hBase.2.2.2⟩
  · simpa [hTurn] using hBase.2.1
  · simpa [hTurn] using hSpent
  · simpa [hTurn] using hBase.2.2.1

/-- Once consumed by an epoch handoff, a second turn with any reply or epoch
    guard can never re-enter or adopt another result. -/
theorem consumed_oneshot_absorbs_later_epoch (guard : EpochGuard) (p : Parked)
    (self : Nat) (reply : EpochReply) (ctx : CtrlState) (d : ComposedDelta) (w ex : Bool)
    (hSpent : p.cell.st = .consumed) :
    actorEpochTurn guard p self reply ctx d w ex = (p.cell, none) := by
  unfold actorEpochTurn
  split
  · simp [actorTurn, hSpent]
  · rfl

end Kontinuum.LiveEvolutionActorHandoff
