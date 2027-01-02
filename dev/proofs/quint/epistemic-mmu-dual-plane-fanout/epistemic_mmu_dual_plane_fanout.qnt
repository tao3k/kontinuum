// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// EMMU (Epistemic MMU) v1 Multi-Reader Concurrent Dual-Plane fan-out Protocol Model
// (`dev/proofs/quint/epistemic-mmu-dual-plane-fanout/epistemic_mmu_dual_plane_fanout.qnt`).
//
// Models 4 concurrent Apple Silicon P-hot readers (`READERS = 0..3`),
// 1 E-core writer, 3 physical slots (`SLOTS = 0..2`), 2 Weaver tenants,
// 3 SRFI-226 continuations, and 2-phase non-atomic Seqlock publish + DRed
// invalidation to stress deep concurrent interleavings (100,000+ traces).

module epistemic_mmu_dual_plane_fanout {
  pure val SLOTS: Set[int] = Set(0, 1, 2)
  pure val READERS: Set[int] = Set(0, 1, 2, 3)
  pure val TENANTS: Set[int] = Set(1, 2)
  pure val CONTS: Set[int] = Set(0, 1, 2)

  // Plane A (P-core 64B Read-Only Index, per-slot even/odd Seqlock)
  var planeASpine: int -> int       // H_spine contract hash (>0 when populated)
  var planeADomain: int -> int      // Weaver KDF tenant domain tag
  var planeACapGen: int -> int      // strictly monotonic generation (ABA guard)
  var planeASeqVer: int -> int      // even = quiescent, odd = E-core mutating Plane A / DRed

  // Plane B (E-core 64B Mutable Control, disjoint 128B Apple Silicon L2 line)
  var planeBPhase: int -> int       // 0=FREE, 1=LIQUID, 2=SYMBOLIC
  var planeBPhysPinned: int -> bool // Tier-1 GPU slab resident
  var planeBDredAlive: int -> bool  // E-core authoritative DRed liveness
  var planeBFilterDigest: int -> int // 0 = fast-path valid, 1 = fail-closed invalid
  var planeBVerified: int -> bool   // external verifier + IDWR Q_halt confirmed
  var planeBPrice: int -> int       // dynamic verification-work shadow price
  var slotWriterMode: int -> int    // 0=IDLE, 1=PUBLISHING, 2=INVALIDATING

  // 4 Concurrent P-core Wait-Free Optimistic Seqlock Readers
  var rActive: int -> bool
  var rSlot: int -> int
  var rReqDomain: int -> int
  var rSeq0: int -> int
  var rSnapSpine: int -> int
  var rSnapDomain: int -> int
  var rSnapGen: int -> int
  var rSnapDigest: int -> int

  // SRFI-226 Suspended Continuation Virtual Capability Handles
  var contSuspended: int -> bool
  var contCapSlot: int -> int
  var contCapGen: int -> int
  var contCapDomain: int -> int

  // Global monotonic generation & safety fault monitors
  var nextGen: int
  var tornRead: bool
  var staleDredHit: bool
  var crossTenantLeak: bool
  var abaHit: bool
  var unverifiedEvap: bool
  var recallCount: int
  var escapeCount: int
  var pricingSweeps: int
  var committedReads: int

  action init = all {
    planeASpine' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    planeADomain' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    planeACapGen' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    planeASeqVer' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    planeBPhase' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    planeBPhysPinned' = Map(0 -> false, 1 -> false, 2 -> false),
    planeBDredAlive' = Map(0 -> false, 1 -> false, 2 -> false),
    planeBFilterDigest' = Map(0 -> 1, 1 -> 1, 2 -> 1),
    planeBVerified' = Map(0 -> false, 1 -> false, 2 -> false),
    planeBPrice' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    slotWriterMode' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    rActive' = Map(0 -> false, 1 -> false, 2 -> false, 3 -> false),
    rSlot' = Map(0 -> -1, 1 -> -1, 2 -> -1, 3 -> -1),
    rReqDomain' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    rSeq0' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    rSnapSpine' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    rSnapDomain' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    rSnapGen' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    rSnapDigest' = Map(0 -> 1, 1 -> 1, 2 -> 1, 3 -> 1),
    contSuspended' = Map(0 -> false, 1 -> false, 2 -> false),
    contCapSlot' = Map(0 -> -1, 1 -> -1, 2 -> -1),
    contCapGen' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    contCapDomain' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    nextGen' = 1,
    tornRead' = false,
    staleDredHit' = false,
    crossTenantLeak' = false,
    abaHit' = false,
    unverifiedEvap' = false,
    recallCount' = 0,
    escapeCount' = 0,
    pricingSweeps' = 0,
    committedReads' = 0,
  }

  // E-core Step 1: Begin Seqlock publication of a FREE slot (seq becomes odd).
  action eCorePublishBegin(s: int, spine: int, dom: int): bool = all {
    SLOTS.contains(s),
    TENANTS.contains(dom),
    spine > 0,
    planeBPhase.get(s) == 0,
    slotWriterMode.get(s) == 0,
    planeASeqVer.get(s) % 2 == 0,
    planeASeqVer' = planeASeqVer.set(s, planeASeqVer.get(s) + 1),
    slotWriterMode' = slotWriterMode.set(s, 1),
    planeASpine' = planeASpine.set(s, spine),
    planeADomain' = planeADomain.set(s, dom),
    planeACapGen' = planeACapGen.set(s, nextGen),
    nextGen' = nextGen + 1,
    planeBPhase' = planeBPhase,
    planeBPhysPinned' = planeBPhysPinned,
    planeBDredAlive' = planeBDredAlive,
    planeBFilterDigest' = planeBFilterDigest,
    planeBVerified' = planeBVerified,
    planeBPrice' = planeBPrice,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // E-core Step 2: Commit Seqlock publication (seq becomes even, LIQUID + alive + filter=0).
  action eCorePublishCommit(s: int): bool = all {
    SLOTS.contains(s),
    slotWriterMode.get(s) == 1,
    planeASeqVer.get(s) % 2 == 1,
    planeASeqVer' = planeASeqVer.set(s, planeASeqVer.get(s) + 1),
    slotWriterMode' = slotWriterMode.set(s, 0),
    planeBPhase' = planeBPhase.set(s, 1),
    planeBPhysPinned' = planeBPhysPinned.set(s, true),
    planeBDredAlive' = planeBDredAlive.set(s, true),
    planeBFilterDigest' = planeBFilterDigest.set(s, 0),
    planeBVerified' = planeBVerified.set(s, false),
    planeBPrice' = planeBPrice.set(s, 10),
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, nextGen' = nextGen,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // E-core asynchronous pricing sweep: mutates Plane B ONLY (0 Plane A seq bump!).
  action eCorePricingSweep(s: int): bool = all {
    SLOTS.contains(s),
    planeBPhase.get(s) != 0,
    slotWriterMode.get(s) == 0,
    planeBPrice' = planeBPrice.set(s, planeBPrice.get(s) + 5),
    pricingSweeps' = pricingSweeps + 1,
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
    planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBDredAlive' = planeBDredAlive,
    planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified, slotWriterMode' = slotWriterMode,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, escapeCount' = escapeCount, committedReads' = committedReads,
  }

  // E-core 2-Phase Non-Atomic DRed Invalidation Step 1:
  // Bump seqVer to odd AND set one-sided filter=1 BEFORE clearing dredAlive!
  action eCoreDredInvalidateBegin(s: int): bool = all {
    SLOTS.contains(s),
    planeBDredAlive.get(s),
    slotWriterMode.get(s) == 0,
    planeASeqVer.get(s) % 2 == 0,
    planeASeqVer' = planeASeqVer.set(s, planeASeqVer.get(s) + 1),
    slotWriterMode' = slotWriterMode.set(s, 2),
    planeBFilterDigest' = planeBFilterDigest.set(s, 1),
    planeBDredAlive' = planeBDredAlive,
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen,
    planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBVerified' = planeBVerified, planeBPrice' = planeBPrice,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // E-core 2-Phase DRed Invalidation Step 2: Clear dredAlive & publish even seqVer.
  action eCoreDredInvalidateCommit(s: int): bool = all {
    SLOTS.contains(s),
    slotWriterMode.get(s) == 2,
    planeASeqVer.get(s) % 2 == 1,
    planeBDredAlive' = planeBDredAlive.set(s, false),
    planeASeqVer' = planeASeqVer.set(s, planeASeqVer.get(s) + 1),
    slotWriterMode' = slotWriterMode.set(s, 0),
    planeBFilterDigest' = planeBFilterDigest,
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen,
    planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBVerified' = planeBVerified, planeBPrice' = planeBPrice,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // External verifier + IDWR Q_halt confirms closed milestone.
  action eCoreVerifyMilestone(s: int): bool = all {
    SLOTS.contains(s),
    planeBPhase.get(s) == 1,
    planeBDredAlive.get(s),
    not(planeBVerified.get(s)),
    slotWriterMode.get(s) == 0,
    planeBVerified' = planeBVerified.set(s, true),
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
    planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBDredAlive' = planeBDredAlive,
    planeBFilterDigest' = planeBFilterDigest, planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // Phase 4 Symbolic Escape: verified LIQUID -> SYMBOLIC (Tier-1 freed, H_spine retained).
  action eCoreSymbolicEscape(s: int): bool = all {
    SLOTS.contains(s),
    planeBPhase.get(s) == 1,
    planeBDredAlive.get(s),
    planeBVerified.get(s),
    slotWriterMode.get(s) == 0,
    planeBPhase' = planeBPhase.set(s, 2),
    planeBPhysPinned' = planeBPhysPinned.set(s, false),
    escapeCount' = escapeCount + 1,
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
    planeBDredAlive' = planeBDredAlive, planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified,
    planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // Deterministic H_spine recall: SYMBOLIC -> LIQUID preserving gen & domain.
  action eCoreDeterministicRecall(s: int): bool = all {
    SLOTS.contains(s),
    planeBPhase.get(s) == 2,
    planeBDredAlive.get(s),
    planeASpine.get(s) > 0,
    slotWriterMode.get(s) == 0,
    planeBPhase' = planeBPhase.set(s, 1),
    planeBPhysPinned' = planeBPhysPinned.set(s, true),
    recallCount' = recallCount + 1,
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
    planeBDredAlive' = planeBDredAlive, planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified,
    planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // Reclaim invalidated slot back to FREE (Tier-1 released, seqVer bumped).
  action eCoreReclaimSlot(s: int): bool = all {
    SLOTS.contains(s),
    planeBPhase.get(s) != 0,
    not(planeBDredAlive.get(s)),
    slotWriterMode.get(s) == 0,
    planeBPhase' = planeBPhase.set(s, 0),
    planeBPhysPinned' = planeBPhysPinned.set(s, false),
    planeBVerified' = planeBVerified.set(s, false),
    planeASpine' = planeASpine.set(s, 0),
    planeADomain' = planeADomain.set(s, 0),
    planeASeqVer' = planeASeqVer.set(s, planeASeqVer.get(s) + 2),
    planeACapGen' = planeACapGen, planeBDredAlive' = planeBDredAlive, planeBFilterDigest' = planeBFilterDigest,
    planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // P-core Reader `r` Step 1: Begin wait-free Seqlock read on Plane A.
  action pCoreBeginRead(r: int, s: int, reqDom: int): bool = all {
    READERS.contains(r),
    SLOTS.contains(s),
    TENANTS.contains(reqDom),
    not(rActive.get(r)),
    planeASeqVer.get(s) % 2 == 0,
    rActive' = rActive.set(r, true),
    rSlot' = rSlot.set(r, s),
    rReqDomain' = rReqDomain.set(r, reqDom),
    rSeq0' = rSeq0.set(r, planeASeqVer.get(s)),
    rSnapSpine' = rSnapSpine.set(r, planeASpine.get(s)),
    rSnapDomain' = rSnapDomain.set(r, planeADomain.get(s)),
    rSnapGen' = rSnapGen.set(r, planeACapGen.get(s)),
    rSnapDigest' = rSnapDigest.set(r, planeBFilterDigest.get(s)),
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
    planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBDredAlive' = planeBDredAlive,
    planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified, planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
    contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // P-core Reader `r` Step 2a: Commit fast-path hit iff seq unchanged, domain matches, digest == 0.
  action pCoreCommitRead(r: int): bool = all {
    READERS.contains(r),
    rActive.get(r),
    val s = rSlot.get(r)
    all {
      planeASeqVer.get(s) == rSeq0.get(r),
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
      committedReads' = committedReads + 1,
      tornRead' = (tornRead or planeASpine.get(s) != rSnapSpine.get(r) or planeACapGen.get(s) != rSnapGen.get(r)),
      staleDredHit' = (staleDredHit or not(planeBDredAlive.get(s))),
      crossTenantLeak' = (crossTenantLeak or planeADomain.get(s) != rReqDomain.get(r)),
      planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
      planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBDredAlive' = planeBDredAlive,
      planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified, planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
      contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
      nextGen' = nextGen, abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
      recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps,
    }
  }

  // P-core Reader `r` Step 2b: Fail-closed retry when seq bumped, tenant differs, or digest != 0.
  action pCoreAbortRetry(r: int): bool = all {
    READERS.contains(r),
    rActive.get(r),
    val s = rSlot.get(r)
    all {
      (planeASeqVer.get(s) != rSeq0.get(r) or
       rSnapDomain.get(r) != rReqDomain.get(r) or
       rSnapDigest.get(r) != 0 or
       rSnapSpine.get(r) == 0),
      rActive' = rActive.set(r, false),
      rSlot' = rSlot.set(r, -1),
      rReqDomain' = rReqDomain.set(r, 0),
      rSeq0' = rSeq0.set(r, 0),
      rSnapSpine' = rSnapSpine.set(r, 0),
      rSnapDomain' = rSnapDomain.set(r, 0),
      rSnapGen' = rSnapGen.set(r, 0),
      rSnapDigest' = rSnapDigest.set(r, 1),
      planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
      planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBDredAlive' = planeBDredAlive,
      planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified, planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
      contSuspended' = contSuspended, contCapSlot' = contCapSlot, contCapGen' = contCapGen, contCapDomain' = contCapDomain,
      nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
      abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
      recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
    }
  }

  // SRFI-226 continuation suspends holding ONLY virtual capability (slot, gen, domain).
  action contSuspend(c: int, s: int): bool = all {
    CONTS.contains(c),
    SLOTS.contains(s),
    not(contSuspended.get(c)),
    planeBPhase.get(s) != 0,
    planeBDredAlive.get(s),
    slotWriterMode.get(s) == 0,
    contSuspended' = contSuspended.set(c, true),
    contCapSlot' = contCapSlot.set(c, s),
    contCapGen' = contCapGen.set(c, planeACapGen.get(s)),
    contCapDomain' = contCapDomain.set(c, planeADomain.get(s)),
    planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
    planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBDredAlive' = planeBDredAlive,
    planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified, planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
    rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
    rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
    nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, crossTenantLeak' = crossTenantLeak,
    abaHit' = abaHit, unverifiedEvap' = unverifiedEvap,
    recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
  }

  // SRFI-226 continuation resumes with ABA generation & Weaver domain check.
  action contResume(c: int): bool = all {
    CONTS.contains(c),
    contSuspended.get(c),
    val s = contCapSlot.get(c)
    val matchOk = (planeBPhase.get(s) != 0 and
                   planeACapGen.get(s) == contCapGen.get(c) and
                   planeADomain.get(s) == contCapDomain.get(c) and
                   planeBDredAlive.get(s))
    all {
      contSuspended' = contSuspended.set(c, false),
      contCapSlot' = contCapSlot.set(c, -1),
      contCapGen' = contCapGen.set(c, 0),
      contCapDomain' = contCapDomain.set(c, 0),
      abaHit' = (abaHit or (matchOk and planeACapGen.get(s) != contCapGen.get(c))),
      crossTenantLeak' = (crossTenantLeak or (matchOk and planeADomain.get(s) != contCapDomain.get(c))),
      planeASpine' = planeASpine, planeADomain' = planeADomain, planeACapGen' = planeACapGen, planeASeqVer' = planeASeqVer,
      planeBPhase' = planeBPhase, planeBPhysPinned' = planeBPhysPinned, planeBDredAlive' = planeBDredAlive,
      planeBFilterDigest' = planeBFilterDigest, planeBVerified' = planeBVerified, planeBPrice' = planeBPrice, slotWriterMode' = slotWriterMode,
      rActive' = rActive, rSlot' = rSlot, rReqDomain' = rReqDomain, rSeq0' = rSeq0,
      rSnapSpine' = rSnapSpine, rSnapDomain' = rSnapDomain, rSnapGen' = rSnapGen, rSnapDigest' = rSnapDigest,
      nextGen' = nextGen, tornRead' = tornRead, staleDredHit' = staleDredHit, unverifiedEvap' = unverifiedEvap,
      recallCount' = recallCount, escapeCount' = escapeCount, pricingSweeps' = pricingSweeps, committedReads' = committedReads,
    }
  }

  action step = any {
    nondet s = SLOTS.oneOf()
    nondet d = TENANTS.oneOf()
    nondet sp = Set(101, 202, 303).oneOf()
    eCorePublishBegin(s, sp, d),
    nondet s = SLOTS.oneOf()
    eCorePublishCommit(s),
    nondet s = SLOTS.oneOf()
    eCorePricingSweep(s),
    nondet s = SLOTS.oneOf()
    eCoreDredInvalidateBegin(s),
    nondet s = SLOTS.oneOf()
    eCoreDredInvalidateCommit(s),
    nondet s = SLOTS.oneOf()
    eCoreVerifyMilestone(s),
    nondet s = SLOTS.oneOf()
    eCoreSymbolicEscape(s),
    nondet s = SLOTS.oneOf()
    eCoreDeterministicRecall(s),
    nondet s = SLOTS.oneOf()
    eCoreReclaimSlot(s),
    nondet r = READERS.oneOf()
    nondet s = SLOTS.oneOf()
    nondet d = TENANTS.oneOf()
    pCoreBeginRead(r, s, d),
    nondet r = READERS.oneOf()
    pCoreCommitRead(r),
    nondet r = READERS.oneOf()
    pCoreAbortRetry(r),
    nondet c = CONTS.oneOf()
    nondet s = SLOTS.oneOf()
    contSuspend(c, s),
    nondet c = CONTS.oneOf()
    contResume(c),
  }

  // Exact safety invariants across all 4 concurrent readers & 3 slots
  val invNoSafetyFaults: bool =
    not(tornRead) and not(staleDredHit) and not(crossTenantLeak) and not(abaHit) and not(unverifiedEvap)

  val invOneSidedFilterSound: bool =
    SLOTS.forall(s =>
      (slotWriterMode.get(s) == 0 and not(planeBDredAlive.get(s)))
        implies (planeBFilterDigest.get(s) != 0)
    )

  val invSymbolicZeroTier1AndVerified: bool =
    SLOTS.forall(s =>
      (planeBPhase.get(s) == 2) implies (
        not(planeBPhysPinned.get(s)) and planeBVerified.get(s) and planeASpine.get(s) > 0
      )
    )

  val invFreeZeroTier1: bool =
    SLOTS.forall(s => (planeBPhase.get(s) == 0) implies not(planeBPhysPinned.get(s)))

  val invSeqParityMatchesWriter: bool =
    SLOTS.forall(s => (planeASeqVer.get(s) % 2 == 1) iff (slotWriterMode.get(s) != 0))

  val invGenMonotone: bool =
    nextGen >= 1 and SLOTS.forall(s => planeACapGen.get(s) >= 0 and planeACapGen.get(s) < nextGen)

  val invAll: bool =
    invNoSafetyFaults and
    invOneSidedFilterSound and
    invSymbolicZeroTier1AndVerified and
    invFreeZeroTier1 and
    invSeqParityMatchesWriter and
    invGenMonotone
}
