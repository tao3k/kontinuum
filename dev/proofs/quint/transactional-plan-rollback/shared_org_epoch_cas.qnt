// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Responsibility (SysML v2 verification split):
//   Concurrent protocol interleavings, epoch-rollover races, peer CAS exclusion,
//   and fault-injected split-brain mutants for Peer-to-Peer Shared `Org-mode as Context`.
//   (Unbounded discrete global optimality of compaction period R* and amortization
//   formulas belong exclusively to `dev/proofs/lean/SharedOrgEpochAmortization.lean`.)
module shared_org_epoch_cas {
  type Slot = { claimedBy: int, epoch: int, done: bool } // claimedBy == -1 => unclaimed

  pure def casClaim(s: Slot, peer: int, expectedEpoch: int): { slot: Slot, ok: bool } =
    if (s.claimedBy == -1 and not(s.done) and s.epoch == expectedEpoch)
      { slot: { claimedBy: peer, epoch: s.epoch + 1, done: false }, ok: true }
    else
      { slot: s, ok: false }

  pure def commitDone(s: Slot, peer: int, heldEpoch: int): { slot: Slot, ok: bool } =
    if (s.claimedBy == peer and not(s.done) and s.epoch == heldEpoch)
      { slot: { claimedBy: peer, epoch: s.epoch + 1, done: true }, ok: true }
    else
      { slot: s, ok: false }

  // Exhaustive race over all 6 permutations of 3 symmetric peers claiming an unclaimed
  // Org WAIT task at epoch 0, followed by stale-epoch, wrong-owner, and replay attempts.
  pure val perms = [
    [0, 1, 2], [0, 2, 1], [1, 0, 2],
    [1, 2, 0], [2, 0, 1], [2, 1, 0]
  ]

  run peerCasRaceTest = assert(
    perms.foldl(true, (ok, order) => {
      val s0 = { claimedBy: -1, epoch: 0, done: false }
      val r0 = casClaim(s0, order.nth(0), 0)
      val r1 = casClaim(r0.slot, order.nth(1), 0)
      val r2 = casClaim(r1.slot, order.nth(2), 0)
      val badStale = commitDone(r2.slot, order.nth(0), 0)
      val badPeer  = commitDone(r2.slot, order.nth(1), 1)
      val good     = commitDone(r2.slot, order.nth(0), 1)
      val replay   = commitDone(good.slot, order.nth(0), 1)
      ok and r0.ok and not(r1.ok) and not(r2.ok) and
        r2.slot.claimedBy == order.nth(0) and r2.slot.epoch == 1 and
        not(badStale.ok) and not(badPeer.ok) and good.ok and good.slot.done and
        not(replay.ok)
    })
  )

  // Negative mutant control: claiming WITHOUT checking `claimedBy == -1` allows
  // split-brain double execution across symmetric peers.
  pure def buggyClaim(s: Slot, peer: int): Slot = { claimedBy: peer, epoch: s.epoch + 1, done: false }
  run splitBrainMutantCaughtTest = assert({
    val s0 = { claimedBy: -1, epoch: 0, done: false }
    val after0 = buggyClaim(s0, 0)
    val after1 = buggyClaim(after0, 1)
    after0.claimedBy == 0 and after1.claimedBy == 1 and after1.claimedBy != after0.claimedBy
  })

  // Stateful epoch-rollover & cross-peer scoped-delta protocol transition test:
  // Peers 0, 1, 2 read shared frozen L0/L1 epoch E. Peer 0 writes to scope 0;
  // peers 1 and 2 must see zero prefix or tail invalidation until epoch compaction
  // advances `frozenEpoch` atomically and clears pending scoped deltas.
  type EpochWorld = { frozenEpoch: int, prefixHash: int, scopeDeltas: int -> int }
  pure def writeScope(w: EpochWorld, sc: int): EpochWorld =
    { ...w, scopeDeltas: w.scopeDeltas.set(sc, w.scopeDeltas.get(sc) + 1) }
  pure def compactEpoch(w: EpochWorld): EpochWorld =
    { frozenEpoch: w.frozenEpoch + 1, prefixHash: w.prefixHash + 1,
      scopeDeltas: Map(0 -> 0, 1 -> 0, 2 -> 0) }

  run epochRolloverProtocolTest = assert({
    val w0 = { frozenEpoch: 1, prefixHash: 700, scopeDeltas: Map(0 -> 0, 1 -> 0, 2 -> 0) }
    val w1 = writeScope(writeScope(w0, 0), 0)
    val w2 = compactEpoch(w1)
    // Before compaction: shared prefix hash unchanged, only scope 0 has delta == 2
    w1.frozenEpoch == 1 and w1.prefixHash == 700 and
      w1.scopeDeltas.get(0) == 2 and w1.scopeDeltas.get(1) == 0 and w1.scopeDeltas.get(2) == 0 and
      // After compaction: new epoch & fresh prefix hash, all scoped deltas reset cleanly
      w2.frozenEpoch == 2 and w2.prefixHash == 701 and
      w2.scopeDeltas.get(0) == 0 and w2.scopeDeltas.get(1) == 0 and w2.scopeDeltas.get(2) == 0
  })

  // Phase 4: 4-peer concurrent CAS + shared COW prefix + selective 4->3 Lever B
  // reclaim + crash-safe baseline preservation on transient reconcile HTTP failure.
  type PeerCluster = {
    sharedPrefixSlabs: int,
    peerPrivateSlabs: int -> int,
    pinnedPeers: Set[int],
    advisoryCount: int,
    baselineDigest: int,
    currentAstDigest: int
  }

  pure def totalCowSlabs(c: PeerCluster): int =
    c.sharedPrefixSlabs +
      c.pinnedPeers.fold(0, (acc, p) => acc + c.peerPrivateSlabs.get(p))

  pure def selectiveReclaimPeer(c: PeerCluster, victim: int): PeerCluster =
    { ...c, pinnedPeers: c.pinnedPeers.exclude(Set(victim)) }

  pure def syncDriftFailClosed(c: PeerCluster, kontHealthy: bool): { cluster: PeerCluster, pendingDrift: bool } =
    if (c.baselineDigest == c.currentAstDigest)
      { cluster: c, pendingDrift: false }
    else if (kontHealthy)
      { cluster: { ...c, baselineDigest: c.currentAstDigest }, pendingDrift: false }
    else
      // Fail-closed: preserve old baselineDigest so the next search_step retries!
      { cluster: c, pendingDrift: true }

  run multiPeerConcurrentCasAndReclaimTest = assert({
    // 1. 4 peers race on a registered task at epoch 1: exactly 1 winner, fenced commit.
    val s0 = { claimedBy: -1, epoch: 1, done: false }
    val c0 = casClaim(s0, 2, 1)
    val c1 = casClaim(c0.slot, 0, 1)
    val c2 = casClaim(c1.slot, 1, 1)
    val c3 = casClaim(c2.slot, 3, 1)
    val badNonOwner = commitDone(c3.slot, 0, 2)
    val badStale = commitDone(c3.slot, 2, 1)
    val goodCommit = commitDone(c3.slot, 2, 2)
    val badReplay = commitDone(goodCommit.slot, 2, 2)

    // 2. 4 pinned peers share 256 backbone slabs + 9 private slabs = 265 (vs 1,024 naive).
    val k0 = {
      sharedPrefixSlabs: 256,
      peerPrivateSlabs: Map(0 -> 3, 1 -> 2, 2 -> 2, 3 -> 2),
      pinnedPeers: Set(0, 1, 2, 3),
      advisoryCount: 1,
      baselineDigest: 100,
      currentAstDigest: 101
    }
    // 3. Transient 503 during structural reconcile preserves baselineDigest == 100;
    //    subsequent retry after recovery advances baseline and selectively reclaims peer 0!
    val failStep = syncDriftFailClosed(k0, false)
    val retryStep = syncDriftFailClosed(failStep.cluster, true)
    val kAfter = selectiveReclaimPeer(retryStep.cluster, 0)

    c0.ok and not(c1.ok) and not(c2.ok) and not(c3.ok) and
      not(badNonOwner.ok) and not(badStale.ok) and goodCommit.ok and not(badReplay.ok) and
      totalCowSlabs(k0) == 265 and
      failStep.pendingDrift and failStep.cluster.baselineDigest == 100 and
      not(retryStep.pendingDrift) and retryStep.cluster.baselineDigest == 101 and
      kAfter.pinnedPeers == Set(1, 2, 3) and
      totalCowSlabs(kAfter) == 262 and
      kAfter.sharedPrefixSlabs == 256 and
      kAfter.advisoryCount == 1
  })
}
