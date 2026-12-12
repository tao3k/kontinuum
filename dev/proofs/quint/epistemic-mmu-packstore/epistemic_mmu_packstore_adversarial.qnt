// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Deterministic Adversarial Tests for EMMU Tier-3 Unified Pack-Store & Coordinator.

module epistemic_mmu_packstore_adversarial {
  pure def restoreAdmitted(state: int, eDom: int, rDom: int, spineOk: bool,
                           crcOk: bool, seamOk: bool, cowCnt: int, parentOk: bool): bool =
    state == 2 and rDom > 0 and eDom == rDom and spineOk and crcOk and seamOk and
    (cowCnt == 0 or parentOk)

  pure def dedupAdmitted(bDom: int, rDom: int, bTier: int, rTier: int,
                         bHash: int, rHash: int, exactBytes: bool): bool =
    rDom > 0 and bDom == rDom and bTier == rTier and bHash != 0 and bHash == rHash and exactBytes

  pure def putAdmitted(rDom: int, alreadyLive: bool, seamOk: bool): bool =
    rDom > 0 and not(alreadyLive) and seamOk

  pure def compactAdmitted(oldGen: int, newGen: int, liveBefore: int,
                           liveAfter: int, retractedAfter: int, renameOk: bool): bool =
    newGen == oldGen + 1 and liveAfter == liveBefore and retractedAfter == 0 and renameOk

  pure def coordAdmitted(frameOk: bool, quarantined: bool, tenantOk: bool, retracted: bool): bool =
    frameOk and not(quarantined) and tenantOk and not(retracted)

  run restoreRetractedRejectedTest =
    assert(not(restoreAdmitted(3, 77, 77, true, true, true, 0, true)))

  run restoreCrossTenantRejectedTest =
    assert(not(restoreAdmitted(2, 77, 88, true, true, true, 0, true)))

  run dedupCrossTenantRejectedTest =
    assert(not(dedupAdmitted(77, 88, 3, 3, 999, 999, true)))

  run dedupHashCollisionRejectedTest =
    assert(not(dedupAdmitted(77, 77, 3, 3, 999, 999, false)))

  run writeOnceRejectsDuplicateLiveTest =
    assert(not(putAdmitted(77, true, true)))

  run compactRejectsLeakedTombstoneTest =
    assert(not(compactAdmitted(4, 5, 10, 10, 1, true)))

  run coordinatorQuarantineRejectedTest =
    assert(not(coordAdmitted(true, true, true, false)))
}
