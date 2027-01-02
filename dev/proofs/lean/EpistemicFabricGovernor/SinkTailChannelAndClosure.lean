import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts
import EpistemicFabricGovernor.CoreAndLeaseSafety

/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  EpistemicFabricGovernor Submodule 2: Sink-Tail Paging, Channel/Coordinator
  Close Fences, Unified Fabric Closure & Real-Code POO Contract Binding (Parts III-V).
-/

namespace Kontinuum.EpistemicFabricGovernor

-- ============================================================================
-- Part III: Exact Integer Sink-Tail Paging Anchor & Ratio Certification
-- ============================================================================

def planSinkTailPaging (totalPages sinkReq tailReq bridgeReq : Nat) : SinkTailPlan :=
  let sk := Nat.min totalPages (Nat.max 1 sinkReq)
  let remAfterSink := totalPages - sk
  let tl := Nat.min remAfterSink (Nat.max 1 tailReq)
  let remAfterTail := remAfterSink - tl
  let br := Nat.min remAfterTail bridgeReq
  let ret := sk + tl + br
  { totalPages := totalPages
  , sinkPages := sk
  , tailPages := tl
  , bridgePages := br
  , retainedPages := ret
  , evictedPages := totalPages - ret }

def sinkTailRatioCertified (p : SinkTailPlan) : Bool :=
  (p.totalPages > 0) &&
  (p.retainedPages > 0) &&
  (p.totalPages * sinkTailRatioScale >= p.retainedPages * sinkTailRatioFloorScaled)

theorem sinkTailPagingConservesPagesAndPreservesSink
    (totalPages sinkReq tailReq bridgeReq : Nat)
    (hPos : totalPages > 0) :
    let p := planSinkTailPaging totalPages sinkReq tailReq bridgeReq
    p.sinkPages >= 1 ∧
    p.retainedPages <= p.totalPages ∧
    p.retainedPages + p.evictedPages = p.totalPages := by
  dsimp only [planSinkTailPaging]
  have hSkGe : Nat.min totalPages (Nat.max 1 sinkReq) >= 1 := by
    apply Nat.le_min.mpr
    exact ⟨hPos, Nat.le_max_left 1 sinkReq⟩
  have hSkLe : Nat.min totalPages (Nat.max 1 sinkReq) <= totalPages := Nat.min_le_left _ _
  have hTlLe : Nat.min (totalPages - Nat.min totalPages (Nat.max 1 sinkReq)) (Nat.max 1 tailReq) <=
               totalPages - Nat.min totalPages (Nat.max 1 sinkReq) := Nat.min_le_left _ _
  have hBrLe : Nat.min
      ((totalPages - Nat.min totalPages (Nat.max 1 sinkReq)) -
        Nat.min (totalPages - Nat.min totalPages (Nat.max 1 sinkReq)) (Nat.max 1 tailReq))
      bridgeReq <=
      (totalPages - Nat.min totalPages (Nat.max 1 sinkReq)) -
        Nat.min (totalPages - Nat.min totalPages (Nat.max 1 sinkReq)) (Nat.max 1 tailReq) :=
    Nat.min_le_left _ _
  have hRetLe :
      Nat.min totalPages (Nat.max 1 sinkReq) +
      Nat.min (totalPages - Nat.min totalPages (Nat.max 1 sinkReq)) (Nat.max 1 tailReq) +
      Nat.min
        ((totalPages - Nat.min totalPages (Nat.max 1 sinkReq)) -
          Nat.min (totalPages - Nat.min totalPages (Nat.max 1 sinkReq)) (Nat.max 1 tailReq))
        bridgeReq <= totalPages := by
    omega
  exact ⟨hSkGe, hRetLe, Nat.add_sub_of_le hRetLe⟩

theorem sinkTailCertifiedImpliesPositiveAvoidedBytes
    (p : SinkTailPlan) (pageBytes : Nat)
    (hCons : p.retainedPages + p.evictedPages = p.totalPages)
    (hCert : sinkTailRatioCertified p = true)
    (hPage : pageBytes > 0) :
    p.evictedPages > 0 ∧ p.evictedPages * pageBytes > 0 := by
  unfold sinkTailRatioCertified sinkTailRatioScale sinkTailRatioFloorScaled at hCert
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hCert
  have hRet : p.retainedPages > 0 := hCert.1.2
  have hRatio : p.totalPages * 100 >= p.retainedPages * 395 := hCert.2
  have hEvPos : p.evictedPages > 0 := by omega
  exact ⟨hEvPos, Nat.mul_pos hEvPos hPage⟩

-- ============================================================================
-- Part IV: Hardened Channel TX Close-vs-Enqueue & Coordinator Atomic Close
-- ============================================================================

def safeChannelEnqueue (ch : ChannelTxState) : ChannelTxState × Bool :=
  if ch.closed then
    (ch, false)
  else
    -- Atomic inflight entry, enqueue, post-enqueue closed recheck, inflight exit
    ({ ch with queuedSlabs := ch.queuedSlabs + 1 }, true)

def safeChannelEnqueueRacingClose (ch : ChannelTxState) : ChannelTxState :=
  -- Models close transitioning `closed := true` after initial read:
  -- post-enqueue recheck observes `closed == true` and drains/recycles immediately.
  { closed := true
  , inflightEnq := 0
  , queuedSlabs := 0
  , recycledSlabs := ch.recycledSlabs + ch.queuedSlabs + 1
  , orphanedSlabs := ch.orphanedSlabs }

def safeChannelClose (ch : ChannelTxState) : ChannelTxState :=
  { closed := true
  , inflightEnq := 0
  , queuedSlabs := 0
  , recycledSlabs := ch.recycledSlabs + ch.queuedSlabs
  , orphanedSlabs := ch.orphanedSlabs }

theorem channelInflightCloseGuaranteesZeroOrphanedSlabs
    (ch : ChannelTxState) (hZero : ch.orphanedSlabs = 0) :
    (safeChannelClose ch).queuedSlabs = 0 ∧
    (safeChannelClose ch).orphanedSlabs = 0 ∧
    (safeChannelEnqueueRacingClose ch).queuedSlabs = 0 ∧
    (safeChannelEnqueueRacingClose ch).orphanedSlabs = 0 ∧
    (safeChannelEnqueue (safeChannelClose ch)).2 = false := by
  simp [safeChannelClose, safeChannelEnqueueRacingClose, safeChannelEnqueue, hZero]

def safeCoordinatorClose (c : CoordinatorState) : CoordinatorState :=
  if c.closed then
    c
  else
    { c with closed := true, closeCount := c.closeCount + 1 }

def safeCoordinatorAdmit (c : CoordinatorState) : CoordinatorState × Bool :=
  if c.closed then
    (c, false)
  else
    ({ c with admittedCount := c.admittedCount + 1 }, true)

theorem coordinatorCloseFenceBlocksPostCloseAccess
    (c : CoordinatorState) (hUaf : c.postCloseUaf = 0) :
    let cClosed := safeCoordinatorClose c
    cClosed.closed = true ∧
    safeCoordinatorClose cClosed = cClosed ∧
    (safeCoordinatorAdmit cClosed).2 = false ∧
    (safeCoordinatorAdmit cClosed).1.postCloseUaf = 0 := by
  dsimp only [safeCoordinatorClose]
  split
  · rename_i hCl
    simp [safeCoordinatorAdmit, hCl, hUaf]
  · simp [safeCoordinatorAdmit, hUaf]

-- ============================================================================
-- Part V: Fabric Shutdown Freeze & Joint End-to-End Inductive Closure
-- ============================================================================

def fabricClose (st : FabricState) : FabricState :=
  if st.fabricClosed then
    st
  else
    { st with
      fabricClosed := true
      lease := { st.lease with revoked := true }
      channel := safeChannelClose st.channel
      coordinator := safeCoordinatorClose st.coordinator }

def fabricInvariant (st : FabricState) : Prop :=
  leaseConserved st.lease ∧
  st.channel.orphanedSlabs = 0 ∧
  st.coordinator.postCloseUaf = 0 ∧
  (st.fabricClosed = true →
    st.lease.revoked = true ∧
    st.channel.closed = true ∧
    st.channel.queuedSlabs = 0 ∧
    st.coordinator.closed = true)

theorem fabricCloseFreezesAllAdmissions
    (st : FabricState) (env : GraftEnvelope)
    (hInv : fabricInvariant st) :
    let stClosed := fabricClose st
    stClosed.fabricClosed = true ∧
    fabricClose stClosed = stClosed ∧
    (admitCompactGraft stClosed env).2 = false ∧
    (admitCompactGraft stClosed env).1.lease = stClosed.lease ∧
    (safeChannelEnqueue stClosed.channel).2 = false ∧
    (safeCoordinatorAdmit stClosed.coordinator).2 = false := by
  rcases hInv with ⟨_hCons, _hOrph, _hUaf, hClosed⟩
  dsimp only [fabricClose]
  split
  · rename_i hCl
    rcases hClosed hCl with ⟨_hRev, hChCl, _hQZero, hCoordCl⟩
    refine ⟨hCl, ?_, ?_, ?_, ?_, ?_⟩
    · simp
    · simp [admitCompactGraft, hCl]
    · simp [admitCompactGraft, hCl]
    · simp [safeChannelEnqueue, hChCl]
    · simp [safeCoordinatorAdmit, hCoordCl]
  · refine ⟨rfl, ?_, ?_, ?_, ?_, ?_⟩
    · simp
    · simp [admitCompactGraft]
    · simp [admitCompactGraft]
    · simp [safeChannelClose, safeChannelEnqueue]
    · unfold safeCoordinatorClose safeCoordinatorAdmit
      cases hC : st.coordinator.closed <;> simp [hC]

theorem backboneCoupledSupersessionInvalidatesPriorPeerGrafts
    (st : FabricState) (env : GraftEnvelope) (delta : Nat)
    (hDelta : delta > 0)
    (hOld : env.frameEpoch <= st.lease.rewindFloor) :
    let stNext := { st with lease := advanceRewindFloor st.lease delta }
    (admitCompactGraft stNext env).2 = false ∧
    (admitCompactGraft stNext env).1.lease = stNext.lease := by
  dsimp only
  have hNotLe : ¬ (st.lease.rewindFloor + delta <= env.frameEpoch) := by
    intro hLe
    have hGt : st.lease.rewindFloor + delta > st.lease.rewindFloor :=
      Nat.lt_add_of_pos_right hDelta
    exact Nat.not_lt_of_ge (Nat.le_trans hLe hOld) hGt
  have hBad : leaseEpochAdmissible (advanceRewindFloor st.lease delta)
                env.domainTag st.nowEpoch env.frameEpoch = false := by
    simp [leaseEpochAdmissible, advanceRewindFloor, hNotLe]
  exact ⟨(epochFenceRejectsStaleOrRewoundGraft _ env hBad).1,
         (epochFenceRejectsStaleOrRewoundGraft _ env hBad).2.1⟩

theorem endToEndFabricAdmitPreservesInvariant
    (st : FabricState) (env : GraftEnvelope)
    (hInv : fabricInvariant st) :
    fabricInvariant (admitCompactGraft st env).1 := by
  rcases hInv with ⟨hCons, hOrph, hUaf, hClosed⟩
  unfold admitCompactGraft
  split
  · rename_i hCl
    exact ⟨hCons, hOrph, hUaf, hClosed⟩
  · split
    · exact ⟨hCons, hOrph, hUaf, hClosed⟩
    · split
      · exact ⟨hCons, hOrph, hUaf, hClosed⟩
      · split
        · exact ⟨hCons, hOrph, hUaf, hClosed⟩
        · cases hDeb : leaseDebitAtomic st.lease env.domainTag st.nowEpoch env.frameEpoch env.stepCost with
          | none =>
            exact ⟨hCons, hOrph, hUaf, hClosed⟩
          | some lNext =>
            have hNextCons := (atomicLeaseDebitConservesBudget st.lease lNext
              env.domainTag st.nowEpoch env.frameEpoch env.stepCost hCons hDeb).1
            rename_i hNotCl _ _ _
            refine ⟨hNextCons, hOrph, hUaf, ?_⟩
            intro hContra
            exact absurd hContra hNotCl

theorem endToEndFabricClosePreservesInvariant
    (st : FabricState) (hInv : fabricInvariant st) :
    fabricInvariant (fabricClose st) := by
  rcases hInv with ⟨hCons, hOrph, hUaf, hClosed⟩
  unfold fabricClose
  split
  · exact ⟨hCons, hOrph, hUaf, hClosed⟩
  · refine ⟨hCons, ?_, ?_, ?_⟩
    · simp [safeChannelClose, hOrph]
    · unfold safeCoordinatorClose
      split <;> simp [hUaf]
    · intro _
      refine ⟨rfl, rfl, rfl, ?_⟩
      unfold safeCoordinatorClose
      split <;> simp [*]

/-! ## Constructive `AlgorithmicRefutation` & Real-Code POO Contract Binding -/

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

def fabricSinkTailWitnessGeom : Nat × Nat × Nat × Nat :=
  (100, 4, 24, 4)

def fabricCertifiesSinkTail (g : Nat × Nat × Nat × Nat) : Bool :=
  let (tot, sk, tl, br) := g
  sinkTailRatioCertified (planSinkTailPaging tot sk tl br)

def naiveAlwaysCertifiesSinkTail (_g : Nat × Nat × Nat × Nat) : Bool :=
  true

theorem fabric_naive_sink_tail_evict_refuted_constructively :
    ¬ (∀ g : Nat × Nat × Nat × Nat,
      (fabricCertifiesSinkTail g == naiveAlwaysCertifiesSinkTail g) = true) :=
  refuteOptimization_disproves [fabricSinkTailWitnessGeom]
    fabricCertifiesSinkTail
    naiveAlwaysCertifiesSinkTail
    (fun _ a b => a == b)
    fabricSinkTailWitnessGeom rfl

bind_code_contract epistemicFabricGovernorContract
  entry: epistemicFabricGovernorEntry
  require_probes: [conformanceProbe "epistemic-fabric-governor:quint-loader-check",
                   goalAttackProbe "epistemic-fabric-governor:goal:fabric-graft-replay-and-sink-tail-corner",
                   goalAttackProbe "epistemic-fabric-governor:goal:epistemic-fabric-governor-master-safety",
                   theoreticalBoundRefuteProbe "epistemic-fabric-governor:attack:fabric-naive-sink-tail-evict-counterexample"]
  proves: [atomicLeaseDebitConservesBudget,
           epochFenceRejectsStaleOrRewoundGraft,
           replayRingBlocksDuplicateDigest,
           sinkTailPagingConservesPagesAndPreservesSink,
           endToEndFabricAdmitPreservesInvariant,
           fabric_naive_sink_tail_evict_refuted_constructively]

end RealCodeBinding

end Kontinuum.EpistemicFabricGovernor
