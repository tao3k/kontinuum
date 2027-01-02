// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Transition-Rule Mutants for 4-Reader Multi-Slot
// `epistemic_mmu_dual_plane_fanout.qnt` (Red-Line B compliant).

module epistemic_mmu_dual_plane_fanout_adversarial {
  import epistemic_mmu_dual_plane_fanout.* from "./epistemic_mmu_dual_plane_fanout"

  // Mutant M1: P-core reader `r` commits WITHOUT checking Seqlock version equality.
  action buggyPCommitSkipSeqCheck(r: int): bool = all {
    READERS.contains(r),
    rActive.get(r),
    val s = rSlot.get(r)
    all {
      rSnapDomain.get(r) == rReqDomain.get(r),
      rSnapDigest.get(r) == 0,
      rSnapSpine.get(r) > 0,
      rActive' = rActive.set(r, false),
      rSlot' = rSlot.set(r, -1),
      rReqDomain' = rReqDomain.set(r, 0),
      rSeq0' = rSeq0.set(r, 0),
      rSnapSpine' = rSnapSpine.set(r, 0),
      rSnapDomain' = rSnapDomain.set(r, 0),
      rSnapGen' = rSnapGen.set(r, 0),
      rSnapDigest' = rSnapDigest.set(r, 1),
      tornRead' = (tornRead or planeASpine.get(s) != rSnapSpine.get(r) or planeACapGen.get(s) != rSnapGen.get(r)),
      staleDredHit' = (staleDredHit or not(planeBDredAlive.get(s))),
      crossTenantLeak' = (crossTenantLeak or planeADomain.get(s) != rReqDomain.get(r)),
      planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
      planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBDredAlive' = planeBDredAlive,
      planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified, planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
      contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
      nextGen' = nextGen, abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
      recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
    }
  }

  // Mutant M2: E-core invalidates DRed WITHOUT setting one-sided filter=1 or bumping seqVer.
  action buggyDredInvalidateDropFilter(s: int): bool = all {
    SLOTS.contains(s),
    planeBDredAlive.get(s),
    slotWriterMode.get(s) == 0,
    planeBDredAlive' = planeBDredAlive.set(s, false),
    planeBFilterDigest' = planeBFilterDigest,
    planeASeqVer' = planeASeqVer,
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen,
    planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBVerified' = planeBVerified,
    planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // Mutant M3: P-core reader `r` commits WITHOUT checking Weaver tenant domain tag.
  action buggyPCommitSkipTenantCheck(r: int): bool = all {
    READERS.contains(r),
    rActive.get(r),
    val s = rSlot.get(r)
    all {
      planeASeqVer.get(s) == rSeq0.get(r),
      rSnapDigest.get(r) == 0,
      rSnapSpine.get(r) > 0,
      rActive' = rActive.set(r, false),
      rSlot' = rSlot.set(r, -1),
      rReqDomain' = rReqDomain.set(r, 0),
      rSeq0' = rSeq0.set(r, 0),
      rSnapSpine' = rSnapSpine.set(r, 0),
      rSnapDomain' = rSnapDomain.set(r, 0),
      rSnapGen' = rSnapGen.set(r, 0),
      rSnapDigest' = rSnapDigest.set(r, 1),
      crossTenantLeak' = (crossTenantLeak or planeADomain.get(s) != rReqDomain.get(r)),
      planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
      planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBDredAlive' = planeBDredAlive,
      planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified, planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
      contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
      nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
      recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
    }
  }

  // Mutant M4: Symbolic Escape fires on an UNVERIFIED trajectory.
  action buggyEscapeUnverified(s: int): bool = all {
    SLOTS.contains(s),
    planeBPhase.get(s) == 1,
    planeBDredAlive.get(s),
    slotWriterMode.get(s) == 0,
    planeBPhase' = planeBPhase.set(s, 2),
    planeBPhysPinned' = planeBPhysPinned.set(s, false),
    unverifiedEvap' = (unverifiedEvap or not(planeBVerified.get(s))),
    escapeCount' = escapeCount + 1,
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
    planeBDredAlive' = planeBDredAlive, planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified,
    planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, recallCount' = recallCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // Mutant M5: SRFI-226 resume skips ABA generation check on recycled slot.
  action buggyContResumeSkipGenCheck(c: int): bool = all {
    CONTS.contains(c),
    contSuspended.get(c),
    val s = contCapSlot.get(c)
    all {
      planeBPhase.get(s) != 0,
      planeADomain.get(s) == contCapDomain.get(c),
      contSuspended' = contSuspended.set(c, false),
      contCapSlot' = contCapSlot.set(c, -1),
      contCapGen' = contCapGen.set(c, 0),
      contCapDomain' = contCapDomain.set(c, 0),
      abaHit' = (abaHit or planeACapGen.get(s) != contCapGen.get(c)),
      planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
      planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBDredAlive' = planeBDredAlive,
      planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified, planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
      rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
      rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
      nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
      unverifiedEvap' = unverifiedEvap, recallCount' = recallCount, escapeCount' = escapeCount,
      pricingSweeps' = pricingSweeps, committedReads' = committedReads,
    }
  }

  // Mutant M6: Symbolic Escape forgets to release Tier-1 GPU slab.
  action buggyEscapeKeepTier1Pinned(s: int): bool = all {
    SLOTS.contains(s),
    planeBPhase.get(s) == 1,
    planeBDredAlive.get(s),
    planeBVerified.get(s),
    slotWriterMode.get(s) == 0,
    planeBPhase' = planeBPhase.set(s, 2),
    planeBPhysPinned' = planeBPhysPinned, // BUG: stays true!
    escapeCount' = escapeCount + 1,
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
    planeBDredAlive' = planeBDredAlive, planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified,
    planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap, recallCount' = recallCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  run mutantM1SkipSeqAllowsTornReadTest = {
    init
      .then(eCorePublishBegin(0, 101, 1))
      .then(eCorePublishCommit(0))
      .then(pCoreBeginRead(0, 0, 1))
      .then(eCoreDredInvalidateBegin(0))
      .then(eCoreDredInvalidateCommit(0))
      .then(eCoreReclaimSlot(0))
      .then(eCorePublishBegin(0, 202, 1))
      .then(eCorePublishCommit(0))
      .then(buggyPCommitSkipSeqCheck(0))
      .expect(not(invAll) and tornRead)
  }

  run mutantM2DropFilterAllowsStaleDredHitTest = {
    init
      .then(eCorePublishBegin(0, 101, 1))
      .then(eCorePublishCommit(0))
      .then(buggyDredInvalidateDropFilter(0))
      .then(pCoreBeginRead(1, 0, 1))
      .then(pCoreCommitRead(1))
      .expect(not(invAll) and staleDredHit)
  }

  run mutantM3SkipTenantAllowsCrossTenantLeakTest = {
    init
      .then(eCorePublishBegin(0, 101, 1))
      .then(eCorePublishCommit(0))
      .then(pCoreBeginRead(2, 0, 2))
      .then(buggyPCommitSkipTenantCheck(2))
      .expect(not(invAll) and crossTenantLeak)
  }

  run mutantM4EscapeUnverifiedViolatesSafetyTest = {
    init
      .then(eCorePublishBegin(0, 101, 1))
      .then(eCorePublishCommit(0))
      .then(buggyEscapeUnverified(0))
      .expect(not(invAll) and unverifiedEvap)
  }

  run mutantM5ResumeSkipGenAllowsAbaTest = {
    init
      .then(eCorePublishBegin(0, 101, 1))
      .then(eCorePublishCommit(0))
      .then(contSuspend(0, 0))
      .then(eCoreDredInvalidateBegin(0))
      .then(eCoreDredInvalidateCommit(0))
      .then(eCoreReclaimSlot(0))
      .then(eCorePublishBegin(0, 202, 1))
      .then(eCorePublishCommit(0))
      .then(buggyContResumeSkipGenCheck(0))
      .expect(not(invAll) and abaHit)
  }

  run mutantM6EscapeKeepTier1PinnedLeaksMemoryTest = {
    init
      .then(eCorePublishBegin(0, 101, 1))
      .then(eCorePublishCommit(0))
      .then(eCoreVerifyMilestone(0))
      .then(buggyEscapeKeepTier1Pinned(0))
      .expect(not(invAll) and not(invSymbolicZeroTier1AndVerified))
  }

  // Positive 4-reader concurrent stress round-trip witness
  run validFourReaderDualPlaneLifecycleTest = {
    init
      .then(eCorePublishBegin(0, 101, 1))
      .then(eCorePublishCommit(0))
      .then(pCoreBeginRead(0, 0, 1))
      .then(pCoreBeginRead(1, 0, 1))
      .then(pCoreBeginRead(2, 0, 1))
      .then(pCoreBeginRead(3, 0, 1))
      .then(eCorePricingSweep(0))        // Plane B write does NOT disrupt any of the 4 P-hot readers!
      .then(pCoreCommitRead(0))
      .then(pCoreCommitRead(1))
      .then(pCoreCommitRead(2))
      .then(pCoreCommitRead(3))
      .then(contSuspend(0, 0))
      .then(eCoreVerifyMilestone(0))
      .then(eCoreSymbolicEscape(0))
      .then(eCoreDeterministicRecall(0))
      .then(contResume(0))
      .then(eCoreDredInvalidateBegin(0))
      .then(eCoreDredInvalidateCommit(0))
      .then(eCoreReclaimSlot(0))
      .expect(invAll and committedReads == 4 and pricingSweeps == 1 and escapeCount == 1 and recallCount == 1)
  }
}
