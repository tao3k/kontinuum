// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Abstract Protocol Model: Custody-Isolated Cross-Process Tier-3 Shared-Disk
// Warm KV Failover (`tier3_disk_custody_failover.qnt`).
//
// Includes 3 adversarial negative-control mutants catching:
//   - Mutant 1: `Audit0ULP` shard hydrating a `FastCommodity`-written Tier-3 slab
//               (`invNoCrossCustodyPoisoning`)
//   - Mutant 2: admitting a SHA-256-corrupt peer slab or leaking its HBM slot
//               (`invCorruptRejectedNoLeak`)
//   - Mutant 3: returning warm-hit count exceeding disk-persisted audit blocks
//               (`invWarmHitsBoundedByAuditBlocks`)

module tier3_disk_custody_failover {
  var fastDiskBlocks: int
  var auditDiskBlocks: int
  var auditPeerDiskHits: int
  var crossCustodyHits: int
  var corruptPeerAdmitted: bool
  var leakedHbmSlabs: int
  var corruptRejects: int
  var audit1Alive: bool
  var audit2Alive: bool

  action init = all {
    fastDiskBlocks' = 0,
    auditDiskBlocks' = 0,
    auditPeerDiskHits' = 0,
    crossCustodyHits' = 0,
    corruptPeerAdmitted' = false,
    leakedHbmSlabs' = 0,
    corruptRejects' = 0,
    audit1Alive' = true,
    audit2Alive' = true,
  }

  // `serve-fast-3` persists non-0-ULP slabs under `fast|non0ulp` domain key.
  action fastShardPersistDisk = all {
    fastDiskBlocks == 0,
    fastDiskBlocks' = 24,
    auditDiskBlocks' = auditDiskBlocks,
    auditPeerDiskHits' = auditPeerDiskHits,
    crossCustodyHits' = crossCustodyHits,
    corruptPeerAdmitted' = corruptPeerAdmitted,
    leakedHbmSlabs' = leakedHbmSlabs,
    corruptRejects' = corruptRejects,
    audit1Alive' = audit1Alive,
    audit2Alive' = audit2Alive,
  }

  // `serve-audit-1` persists 0-ULP slabs under `audit|0ulp` domain key.
  action audit1PersistDisk = all {
    audit1Alive,
    auditDiskBlocks == 0,
    auditDiskBlocks' = 24,
    fastDiskBlocks' = fastDiskBlocks,
    auditPeerDiskHits' = auditPeerDiskHits,
    crossCustodyHits' = crossCustodyHits,
    corruptPeerAdmitted' = corruptPeerAdmitted,
    leakedHbmSlabs' = leakedHbmSlabs,
    corruptRejects' = corruptRejects,
    audit1Alive' = audit1Alive,
    audit2Alive' = audit2Alive,
  }

  // `serve-audit-1` receives SIGKILL; `serve-audit-2` peer-discovers verified `audit|0ulp` slabs.
  action sigkillAudit1AndWarmHydrateAudit2 = all {
    audit1Alive,
    audit2Alive,
    auditDiskBlocks > 0,
    audit1Alive' = false,
    auditPeerDiskHits' = auditDiskBlocks,
    fastDiskBlocks' = fastDiskBlocks,
    auditDiskBlocks' = auditDiskBlocks,
    crossCustodyHits' = crossCustodyHits,
    corruptPeerAdmitted' = corruptPeerAdmitted,
    leakedHbmSlabs' = leakedHbmSlabs,
    corruptRejects' = corruptRejects,
    audit2Alive' = audit2Alive,
  }

  // Corrupt peer file probed on disk: rejected fail-closed with 0 leaked HBM slabs!
  action probeCorruptPeerSlabSafe = all {
    audit2Alive,
    corruptRejects' = corruptRejects + 1,
    leakedHbmSlabs' = leakedHbmSlabs,
    corruptPeerAdmitted' = false,
    fastDiskBlocks' = fastDiskBlocks,
    auditDiskBlocks' = auditDiskBlocks,
    auditPeerDiskHits' = auditPeerDiskHits,
    crossCustodyHits' = crossCustodyHits,
    audit1Alive' = audit1Alive,
    audit2Alive' = audit2Alive,
  }

  // --- Adversarial negative-control mutants ---
  action mutantCrossCustodyPoisoning = all {
    fastDiskBlocks > 0,
    audit2Alive,
    // BUG: `audit2` hydrates `fast3`'s non-0-ULP slabs because domain key lacked custody!
    crossCustodyHits' = crossCustodyHits + fastDiskBlocks,
    fastDiskBlocks' = fastDiskBlocks,
    auditDiskBlocks' = auditDiskBlocks,
    auditPeerDiskHits' = auditPeerDiskHits,
    corruptPeerAdmitted' = corruptPeerAdmitted,
    leakedHbmSlabs' = leakedHbmSlabs,
    corruptRejects' = corruptRejects,
    audit1Alive' = audit1Alive,
    audit2Alive' = audit2Alive,
  }

  action mutantCorruptSlabLeaksHbm = all {
    audit2Alive,
    // BUG: corrupt peer slab accepted or tentative HBM slot leaked!
    corruptPeerAdmitted' = true,
    leakedHbmSlabs' = leakedHbmSlabs + 1,
    fastDiskBlocks' = fastDiskBlocks,
    auditDiskBlocks' = auditDiskBlocks,
    auditPeerDiskHits' = auditPeerDiskHits,
    crossCustodyHits' = crossCustodyHits,
    corruptRejects' = corruptRejects,
    audit1Alive' = audit1Alive,
    audit2Alive' = audit2Alive,
  }

  action mutantPhantomWarmHits = all {
    audit2Alive,
    auditDiskBlocks == 0,
    // BUG: claims warm disk hits when no audit slabs were persisted!
    auditPeerDiskHits' = 12,
    fastDiskBlocks' = fastDiskBlocks,
    auditDiskBlocks' = auditDiskBlocks,
    crossCustodyHits' = crossCustodyHits,
    corruptPeerAdmitted' = corruptPeerAdmitted,
    leakedHbmSlabs' = leakedHbmSlabs,
    corruptRejects' = corruptRejects,
    audit1Alive' = audit1Alive,
    audit2Alive' = audit2Alive,
  }

  action step = any {
    fastShardPersistDisk,
    audit1PersistDisk,
    sigkillAudit1AndWarmHydrateAudit2,
    probeCorruptPeerSlabSafe,
  }

  val invNoCrossCustodyPoisoning = crossCustodyHits == 0
  val invCorruptRejectedNoLeak = not(corruptPeerAdmitted) and leakedHbmSlabs == 0
  val invWarmHitsBoundedByAuditBlocks = auditPeerDiskHits <= auditDiskBlocks
  val invAll = invNoCrossCustodyPoisoning and invCorruptRejectedNoLeak and
               invWarmHitsBoundedByAuditBlocks

  run happyCustodyIsolatedWarmFailoverTest =
    init
      .then(fastShardPersistDisk)
      .expect(invAll and crossCustodyHits == 0)
      .then(audit1PersistDisk)
      .then(sigkillAudit1AndWarmHydrateAudit2)
      .expect(invAll and not(audit1Alive) and auditPeerDiskHits == 24)
      .then(probeCorruptPeerSlabSafe)
      .expect(invAll and corruptRejects == 1 and leakedHbmSlabs == 0)

  run mutant1CrossCustodyPoisoningCaughtTest =
    init
      .then(fastShardPersistDisk)
      .then(mutantCrossCustodyPoisoning)
      .expect(not(invNoCrossCustodyPoisoning) and not(invAll))

  run mutant2CorruptSlabLeakCaughtTest =
    init
      .then(mutantCorruptSlabLeaksHbm)
      .expect(not(invCorruptRejectedNoLeak) and not(invAll))

  run mutant3PhantomWarmHitsCaughtTest =
    init
      .then(mutantPhantomWarmHits)
      .expect(not(invWarmHitsBoundedByAuditBlocks) and not(invAll))
}
