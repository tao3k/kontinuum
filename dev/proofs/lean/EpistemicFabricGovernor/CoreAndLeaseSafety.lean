/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  EpistemicFabricGovernor Submodule 1: Core Algebraic Models, Red-Team Counterexamples,
  and Conserved Burn-Lease / Replay / Epoch Firewall Safety (Parts I-II).
-/

namespace Kontinuum.EpistemicFabricGovernor

-- ============================================================================
-- Core Algebraic Models
-- ============================================================================

def compactGraftWireBytes : Nat := 284
def sinkTailRatioScale : Nat := 100
def sinkTailRatioFloorScaled : Nat := 395

structure BurnLease where
  domainTag    : Nat
  leaseEpoch   : Nat
  expiryEpoch  : Nat
  burnLimit    : Nat
  burnSpent    : Nat
  revoked      : Bool
  rewindFloor  : Nat
  deriving DecidableEq, Repr

structure GraftEnvelope where
  wireBytes    : Nat
  macValid     : Bool
  domainTag    : Nat
  frameEpoch   : Nat
  digest       : Nat
  acyclic      : Bool
  stepCost     : Nat
  rawKvBytes   : Nat
  deriving DecidableEq, Repr

structure SinkTailPlan where
  totalPages    : Nat
  sinkPages     : Nat
  tailPages     : Nat
  bridgePages   : Nat
  retainedPages : Nat
  evictedPages  : Nat
  deriving DecidableEq, Repr

structure ChannelTxState where
  closed         : Bool
  inflightEnq    : Nat
  queuedSlabs    : Nat
  recycledSlabs  : Nat
  orphanedSlabs  : Nat
  deriving DecidableEq, Repr

structure CoordinatorState where
  closed         : Bool
  admittedCount  : Nat
  closeCount     : Nat
  postCloseUaf   : Nat
  deriving DecidableEq, Repr

structure FabricState where
  lease              : BurnLease
  replayRing         : List Nat
  nowEpoch           : Nat
  fabricClosed       : Bool
  graftsAdmitted     : Nat
  graftsRejected     : Nat
  replaysBlocked     : Nat
  staleEpochBlocked  : Nat
  overdrawsBlocked   : Nat
  avoidedWireBytes   : Nat
  channel            : ChannelTxState
  coordinator        : CoordinatorState
  deriving DecidableEq, Repr

-- ============================================================================
-- Part I: Red-Team Counterexamples (Exposing Unfenced Concurrency & Wire Bugs)
-- ============================================================================

def unsafeDualThreadDebit (lease : BurnLease) (costA costB : Nat) : BurnLease :=
  let passA := lease.burnSpent + costA <= lease.burnLimit
  let passB := lease.burnSpent + costB <= lease.burnLimit
  if passA && passB then
    { lease with burnSpent := lease.burnSpent + costA + costB }
  else
    lease

theorem unsafeNonAtomicBurnLeaseOverdraws :
    ∃ (l : BurnLease) (cA cB : Nat),
      l.burnSpent <= l.burnLimit ∧
      (unsafeDualThreadDebit l cA cB).burnSpent > l.burnLimit := by
  refine ⟨{ domainTag := 1, leaseEpoch := 1, expiryEpoch := 10,
            burnLimit := 10, burnSpent := 6, revoked := false, rewindFloor := 1 }, 4, 4, ?_, ?_⟩
  · decide
  · decide

def unsafeUnfencedEpochAdmit (lease : BurnLease) (env : GraftEnvelope) : Bool :=
  env.wireBytes == compactGraftWireBytes && env.macValid &&
  env.domainTag == lease.domainTag && env.acyclic && !lease.revoked

theorem unsafeUnfencedFrameEpochAdmitsStaleGraft :
    ∃ (l : BurnLease) (env : GraftEnvelope),
      env.frameEpoch < l.rewindFloor ∧
      unsafeUnfencedEpochAdmit l env = true := by
  refine ⟨{ domainTag := 7, leaseEpoch := 5, expiryEpoch := 20,
            burnLimit := 100, burnSpent := 0, revoked := false, rewindFloor := 5 },
          { wireBytes := compactGraftWireBytes, macValid := true, domainTag := 7,
            frameEpoch := 2, digest := 42, acyclic := true, stepCost := 1, rawKvBytes := 65536 },
          ?_, ?_⟩
  · decide
  · decide

def unsafeUnfencedReplayPair (l : BurnLease) (env : GraftEnvelope) : BurnLease :=
  if unsafeUnfencedEpochAdmit l env then
    { l with burnSpent := l.burnSpent + env.stepCost + env.stepCost }
  else
    l

theorem unsafeUnfencedReplayAdmitsDuplicateCapsule :
    ∃ (l : BurnLease) (env : GraftEnvelope),
      env.stepCost > 0 ∧
      (unsafeUnfencedReplayPair l env).burnSpent = l.burnSpent + env.stepCost + env.stepCost := by
  refine ⟨{ domainTag := 7, leaseEpoch := 5, expiryEpoch := 20,
            burnLimit := 100, burnSpent := 0, revoked := false, rewindFloor := 5 },
          { wireBytes := compactGraftWireBytes, macValid := true, domainTag := 7,
            frameEpoch := 5, digest := 99, acyclic := true, stepCost := 3, rawKvBytes := 65536 },
          ?_, ?_⟩
  · decide
  · decide

def unsafeChannelCloseThenDelayedEnqueue (ch : ChannelTxState) : ChannelTxState :=
  let observedOpen := !ch.closed
  let closedAndDrained : ChannelTxState :=
    { closed := true
    , inflightEnq := 0
    , queuedSlabs := 0
    , recycledSlabs := ch.recycledSlabs + ch.queuedSlabs
    , orphanedSlabs := ch.orphanedSlabs }
  if observedOpen then
    { closedAndDrained with
      queuedSlabs := closedAndDrained.queuedSlabs + 1
      orphanedSlabs := closedAndDrained.orphanedSlabs + 1 }
  else
    closedAndDrained

theorem unsafeUnfencedChannelCloseLeaksInflightSlab :
    ∃ (ch : ChannelTxState),
      ch.closed = false ∧ ch.orphanedSlabs = 0 ∧
      (unsafeChannelCloseThenDelayedEnqueue ch).orphanedSlabs > 0 := by
  refine ⟨{ closed := false, inflightEnq := 0, queuedSlabs := 0,
            recycledSlabs := 0, orphanedSlabs := 0 }, rfl, rfl, ?_⟩
  decide

def unsafeCoordinatorPostCloseAdmit (c : CoordinatorState) : CoordinatorState :=
  let cClosed := { c with closed := true, closeCount := c.closeCount + 1 }
  { cClosed with
    admittedCount := cClosed.admittedCount + 1
    postCloseUaf := cClosed.postCloseUaf + 1 }

theorem unsafeUnfencedCoordinatorCloseAllowsPostCloseAdmit :
    ∃ (c : CoordinatorState),
      c.closed = false ∧ c.postCloseUaf = 0 ∧
      (unsafeCoordinatorPostCloseAdmit c).postCloseUaf > 0 := by
  refine ⟨{ closed := false, admittedCount := 0, closeCount := 0, postCloseUaf := 0 }, rfl, rfl, ?_⟩
  decide

-- ============================================================================
-- Part II: Blue-Team Conserved Burn-Lease, Replay & Epoch Firewall
-- ============================================================================

def leaseConserved (l : BurnLease) : Prop :=
  l.burnSpent <= l.burnLimit ∧ l.leaseEpoch <= l.expiryEpoch

def leaseEpochAdmissible (l : BurnLease) (reqDom nowEpoch frameEpoch : Nat) : Bool :=
  (!l.revoked) &&
  (l.domainTag == reqDom) &&
  (l.leaseEpoch <= nowEpoch) &&
  (nowEpoch <= l.expiryEpoch) &&
  (frameEpoch == l.leaseEpoch) &&
  (l.rewindFloor <= frameEpoch)

def leaseDebitAtomic (l : BurnLease) (reqDom nowEpoch frameEpoch cost : Nat) : Option BurnLease :=
  if leaseEpochAdmissible l reqDom nowEpoch frameEpoch &&
     (l.burnSpent + cost <= l.burnLimit) then
    some { l with burnSpent := l.burnSpent + cost }
  else
    none

theorem atomicLeaseDebitConservesBudget
    (l lNext : BurnLease) (reqDom nowEpoch frameEpoch cost : Nat)
    (hCons : leaseConserved l)
    (hOk : leaseDebitAtomic l reqDom nowEpoch frameEpoch cost = some lNext) :
    leaseConserved lNext ∧ lNext.burnSpent = l.burnSpent + cost := by
  unfold leaseDebitAtomic at hOk
  split at hOk
  · rename_i hCond
    injection hOk with hEq
    subst hEq
    have hBound : l.burnSpent + cost <= l.burnLimit := by
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hCond
      exact hCond.2
    exact ⟨⟨hBound, hCons.2⟩, rfl⟩
  · cases hOk

theorem revokedLeaseRejectsAllDebits
    (l : BurnLease) (reqDom nowEpoch frameEpoch cost : Nat)
    (hRev : l.revoked = true) :
    leaseDebitAtomic l reqDom nowEpoch frameEpoch cost = none := by
  simp [leaseDebitAtomic, leaseEpochAdmissible, hRev]

def advanceRewindFloor (l : BurnLease) (delta : Nat) : BurnLease :=
  { l with
    rewindFloor := l.rewindFloor + delta
    leaseEpoch  := if l.leaseEpoch < l.rewindFloor + delta then l.rewindFloor + delta else l.leaseEpoch }

theorem rewindAdvanceMonotonicAndBlocksPriorEpochs
    (l : BurnLease) (delta oldFrameEpoch reqDom nowEpoch cost : Nat)
    (hDelta : delta > 0)
    (hOld : oldFrameEpoch <= l.rewindFloor) :
    let lNext := advanceRewindFloor l delta
    lNext.rewindFloor > l.rewindFloor ∧
    leaseDebitAtomic lNext reqDom nowEpoch oldFrameEpoch cost = none := by
  dsimp only
  have hGt : l.rewindFloor + delta > l.rewindFloor := Nat.lt_add_of_pos_right hDelta
  have hNotLe : ¬ (l.rewindFloor + delta <= oldFrameEpoch) := by
    intro hLe
    have hContra : l.rewindFloor + delta <= l.rewindFloor := Nat.le_trans hLe hOld
    exact Nat.not_lt_of_ge hContra hGt
  constructor
  · exact hGt
  · simp [leaseDebitAtomic, leaseEpochAdmissible, advanceRewindFloor, hNotLe]

def digestInReplayRing (ring : List Nat) (d : Nat) : Bool :=
  ring.contains d

def admitCompactGraft (st : FabricState) (env : GraftEnvelope) : FabricState × Bool :=
  if st.fabricClosed then
    ({ st with graftsRejected := st.graftsRejected + 1 }, false)
  else if env.wireBytes != compactGraftWireBytes || !env.macValid || !env.acyclic then
    ({ st with graftsRejected := st.graftsRejected + 1 }, false)
  else if digestInReplayRing st.replayRing env.digest then
    ({ st with
       graftsRejected := st.graftsRejected + 1
       replaysBlocked := st.replaysBlocked + 1 }, false)
  else if !leaseEpochAdmissible st.lease env.domainTag st.nowEpoch env.frameEpoch then
    ({ st with
       graftsRejected := st.graftsRejected + 1
       staleEpochBlocked := st.staleEpochBlocked + 1 }, false)
  else
    match leaseDebitAtomic st.lease env.domainTag st.nowEpoch env.frameEpoch env.stepCost with
    | none =>
      ({ st with
         graftsRejected := st.graftsRejected + 1
         overdrawsBlocked := st.overdrawsBlocked + 1 }, false)
    | some lNext =>
      let saved := if env.rawKvBytes > compactGraftWireBytes then
                     env.rawKvBytes - compactGraftWireBytes
                   else 0
      ({ st with
         lease := lNext
         replayRing := env.digest :: st.replayRing
         graftsAdmitted := st.graftsAdmitted + 1
         avoidedWireBytes := st.avoidedWireBytes + saved }, true)

theorem epochFenceRejectsStaleOrRewoundGraft
    (st : FabricState) (env : GraftEnvelope)
    (hBad : leaseEpochAdmissible st.lease env.domainTag st.nowEpoch env.frameEpoch = false) :
    (admitCompactGraft st env).2 = false ∧
    (admitCompactGraft st env).1.lease = st.lease ∧
    (admitCompactGraft st env).1.replayRing = st.replayRing := by
  unfold admitCompactGraft
  split
  · exact ⟨rfl, rfl, rfl⟩
  · split
    · exact ⟨rfl, rfl, rfl⟩
    · split
      · exact ⟨rfl, rfl, rfl⟩
      · simp [hBad]

theorem replayRingBlocksDuplicateDigest
    (st : FabricState) (env : GraftEnvelope)
    (hSeen : digestInReplayRing st.replayRing env.digest = true) :
    (admitCompactGraft st env).2 = false ∧
    (admitCompactGraft st env).1.lease = st.lease ∧
    (admitCompactGraft st env).1.replayRing = st.replayRing := by
  unfold admitCompactGraft
  split
  · exact ⟨rfl, rfl, rfl⟩
  · split
    · exact ⟨rfl, rfl, rfl⟩
    · simp

theorem admittedGraftInsertsDigestAndRejectsImmediateReplay
    (st stNext : FabricState) (env : GraftEnvelope)
    (hOk : admitCompactGraft st env = (stNext, true)) :
    digestInReplayRing stNext.replayRing env.digest = true ∧
    (admitCompactGraft stNext env).2 = false := by
  have hHead : stNext.replayRing = env.digest :: st.replayRing := by
    unfold admitCompactGraft at hOk
    split at hOk
    · simp at hOk
    · split at hOk
      · simp at hOk
      · split at hOk
        · simp at hOk
        · split at hOk
          · simp at hOk
          · cases hMatch : leaseDebitAtomic st.lease env.domainTag st.nowEpoch env.frameEpoch env.stepCost with
            | none => simp [hMatch] at hOk
            | some lNext =>
              simp [hMatch] at hOk
              rcases hOk with rfl
              rfl
  have hSeen : digestInReplayRing stNext.replayRing env.digest = true := by
    simp [digestInReplayRing, hHead]
  exact ⟨hSeen, (replayRingBlocksDuplicateDigest stNext env hSeen).1⟩

theorem compactGraftStrictlyBeatsRawKvTraffic
    (rawKvBytes : Nat) (hBig : rawKvBytes > compactGraftWireBytes) :
    let saved := rawKvBytes - compactGraftWireBytes
    saved > 0 ∧ compactGraftWireBytes + saved = rawKvBytes := by
  dsimp only
  constructor
  · exact Nat.sub_pos_of_lt hBig
  · exact Nat.add_sub_of_le (Nat.le_of_lt hBig)

end Kontinuum.EpistemicFabricGovernor
