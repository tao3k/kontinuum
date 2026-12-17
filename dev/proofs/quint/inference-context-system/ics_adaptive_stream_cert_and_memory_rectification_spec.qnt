// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsAdaptiveStreamCertAndMemoryRectificationSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_adaptive_stream_cert_and_memory_rectification_base {
  var liveEpoch: int
  var turnClock: int
  var rectEpoch: int
  var maxTombstones: int
  var tombstoneCount: int
  var globalMinAdmissibleTurn: int
  var callerFloorRank: int
  var spanGuardRank: int
  var inProtectedSpan: int
  var effCertRank: int
  var cs32Rank: int
  var holoRank: int
  var slabRank: int
  var calmDwell: int
  var spanSnaps: int
  var mrrImports: int
  var zombieRejects: int
  var floorWeakenErr: int
  var spanRelaxErr: int
  var marginSnapMissErr: int
  var unwitnessedRectErr: int
  var zombieResurrectErr: int
  var expiredImportErr: int
  var crossTenantImportErr: int
  var tombstonedMarkovErr: int

  action init = all {
    liveEpoch' = 1,
    turnClock' = 1,
    rectEpoch' = 1,
    maxTombstones' = 4,
    tombstoneCount' = 0,
    globalMinAdmissibleTurn' = 0,
    callerFloorRank' = 0,
    spanGuardRank' = 2,
    inProtectedSpan' = 0,
    effCertRank' = 2,
    cs32Rank' = 2,
    holoRank' = 2,
    slabRank' = 2,
    calmDwell' = 0,
    spanSnaps' = 0,
    mrrImports' = 0,
    zombieRejects' = 0,
    floorWeakenErr' = 0,
    spanRelaxErr' = 0,
    marginSnapMissErr' = 0,
    unwitnessedRectErr' = 0,
    zombieResurrectErr' = 0,
    expiredImportErr' = 0,
    crossTenantImportErr' = 0,
    tombstonedMarkovErr' = 0,
  }

  action enterProtectedSpan: bool = all {
    (inProtectedSpan == 0),
    inProtectedSpan' = 1,
    effCertRank' = 2,
    cs32Rank' = 2,
    holoRank' = 2,
    slabRank' = 2,
    calmDwell' = 0,
    spanSnaps' = (spanSnaps + 1),
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr, spanRelaxErr' = spanRelaxErr,
    marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr, zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action exitProtectedSpan: bool = all {
    (inProtectedSpan == 1),
    inProtectedSpan' = 0,
    calmDwell' = 0,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank,
    spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr, spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr,
    unwitnessedRectErr' = unwitnessedRectErr, zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action observeCalmProseRelax: bool = all {
    (inProtectedSpan == 0),
    (callerFloorRank < effCertRank),
    effCertRank' = (effCertRank - 1),
    cs32Rank' = (effCertRank - 1),
    holoRank' = (effCertRank - 1),
    slabRank' = (effCertRank - 1),
    calmDwell' = 0,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects,
    floorWeakenErr' = floorWeakenErr, spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr, zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr,
    crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action observeNarrowMarginSnap: bool = all {
    effCertRank' = 2,
    cs32Rank' = 2,
    holoRank' = 2,
    slabRank' = 2,
    calmDwell' = 0,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects,
    floorWeakenErr' = floorWeakenErr, spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr, zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr,
    crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action rectifyDefeatedTopic: bool = all {
    (tombstoneCount < maxTombstones),
    turnClock' = (turnClock + 1),
    rectEpoch' = (rectEpoch + 1),
    tombstoneCount' = (tombstoneCount + 1),
    liveEpoch' = liveEpoch, maxTombstones' = maxTombstones, globalMinAdmissibleTurn' = globalMinAdmissibleTurn, callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan,
    effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank, calmDwell' = calmDwell, spanSnaps' = spanSnaps,
    mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr, spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr,
    zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action rectifyDefeatedTopicSaturated: bool = all {
    (tombstoneCount == maxTombstones),
    turnClock' = (turnClock + 1),
    rectEpoch' = (rectEpoch + 1),
    globalMinAdmissibleTurn' = (turnClock + 1),
    liveEpoch' = liveEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan,
    effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank, calmDwell' = calmDwell, spanSnaps' = spanSnaps,
    mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr, spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr,
    zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action importVerifiedMrrRecord: bool = all {
    turnClock' = (turnClock + 1),
    mrrImports' = (mrrImports + 1),
    liveEpoch' = liveEpoch, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn, callerFloorRank' = callerFloorRank,
    spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank,
    calmDwell' = calmDwell, spanSnaps' = spanSnaps, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr, spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr,
    unwitnessedRectErr' = unwitnessedRectErr, zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action rejectZombieOrExpiredImport: bool = all {
    zombieRejects' = (zombieRejects + 1),
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, calmDwell' = calmDwell, spanSnaps' = spanSnaps, mrrImports' = mrrImports, floorWeakenErr' = floorWeakenErr, spanRelaxErr' = spanRelaxErr,
    marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr, zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action baseStep = any {
    enterProtectedSpan,
    exitProtectedSpan,
    observeCalmProseRelax,
    observeNarrowMarginSnap,
    rectifyDefeatedTopic,
    rectifyDefeatedTopicSaturated,
    importVerifiedMrrRecord,
    rejectZombieOrExpiredImport,
  }

  val streamCertAndTriParityInv = and {
    (callerFloorRank <= effCertRank),
    (effCertRank <= 2),
    (cs32Rank == effCertRank),
    (holoRank == effCertRank),
    (slabRank == effCertRank),
    ((inProtectedSpan == 0) or and {
    (spanGuardRank <= effCertRank),
    (calmDwell == 0)
  }),
    (tombstoneCount <= maxTombstones),
    (globalMinAdmissibleTurn <= turnClock)
  }
  val zeroStreamRectFaultsInv = and {
    (floorWeakenErr == 0),
    (spanRelaxErr == 0),
    (marginSnapMissErr == 0),
    (unwitnessedRectErr == 0),
    (zombieResurrectErr == 0),
    (expiredImportErr == 0),
    (crossTenantImportErr == 0),
    (tombstonedMarkovErr == 0)
  }

  val invAll = all {
    streamCertAndTriParityInv,
    zeroStreamRectFaultsInv,
  }
}

module ics_adaptive_stream_cert_and_memory_rectification_spec {
  import ics_adaptive_stream_cert_and_memory_rectification_base.*
  export ics_adaptive_stream_cert_and_memory_rectification_base.*

  action step = baseStep

  run streamCertAndMemoryRectificationRun =
    init
      .then(enterProtectedSpan)
      .then(exitProtectedSpan)
      .then(observeCalmProseRelax)
      .then(observeCalmProseRelax)
      .then(observeNarrowMarginSnap)
      .then(rectifyDefeatedTopic)
      .then(importVerifiedMrrRecord)
      .then(rejectZombieOrExpiredImport)
      .expect(and {
    (callerFloorRank <= effCertRank),
    (effCertRank <= 2),
    (cs32Rank == effCertRank),
    (holoRank == effCertRank),
    (slabRank == effCertRank),
    (tombstoneCount <= maxTombstones),
    (globalMinAdmissibleTurn <= turnClock),
    (floorWeakenErr == 0),
    (spanRelaxErr == 0),
    (marginSnapMissErr == 0),
    (unwitnessedRectErr == 0),
    (zombieResurrectErr == 0),
    (expiredImportErr == 0),
    (crossTenantImportErr == 0),
    (tombstonedMarkovErr == 0)
  })
}

module neg1_stream_caller_floor_weaken {
  import ics_adaptive_stream_cert_and_memory_rectification_base.*

  action attackWeakenCallerFloor: bool = all {
    floorWeakenErr' = 1,
    callerFloorRank' = 2,
    effCertRank' = 0,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank, calmDwell' = calmDwell,
    spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects, spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr,
    zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action step = any {
    baseStep,
    attackWeakenCallerFloor,
  }
}

module neg2_stream_protected_span_relax {
  import ics_adaptive_stream_cert_and_memory_rectification_base.*

  action attackRelaxInsideProtectedSpan: bool = all {
    spanRelaxErr' = 1,
    inProtectedSpan' = 1,
    effCertRank' = 0,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank, calmDwell' = calmDwell,
    spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr, marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr,
    zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action step = any {
    baseStep,
    attackRelaxInsideProtectedSpan,
  }
}

module neg3_stream_margin_snap_missed {
  import ics_adaptive_stream_cert_and_memory_rectification_base.*

  action attackSkipNarrowMarginSnap: bool = all {
    marginSnapMissErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, calmDwell' = calmDwell, spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr,
    spanRelaxErr' = spanRelaxErr, unwitnessedRectErr' = unwitnessedRectErr, zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action step = any {
    baseStep,
    attackSkipNarrowMarginSnap,
  }
}

module neg4_memory_unwitnessed_rectification {
  import ics_adaptive_stream_cert_and_memory_rectification_base.*

  action attackUnwitnessedRectify: bool = all {
    unwitnessedRectErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, calmDwell' = calmDwell, spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr,
    spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr, zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action step = any {
    baseStep,
    attackUnwitnessedRectify,
  }
}

module neg5_memory_zombie_resurrection {
  import ics_adaptive_stream_cert_and_memory_rectification_base.*

  action attackResurrectTombstonedTopic: bool = all {
    zombieResurrectErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, calmDwell' = calmDwell, spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr,
    spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action step = any {
    baseStep,
    attackResurrectTombstonedTopic,
  }
}

module neg6_memory_expired_mrr_import {
  import ics_adaptive_stream_cert_and_memory_rectification_base.*

  action attackImportExpiredMrrRow: bool = all {
    expiredImportErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, calmDwell' = calmDwell, spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr,
    spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr, zombieResurrectErr' = zombieResurrectErr, crossTenantImportErr' = crossTenantImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action step = any {
    baseStep,
    attackImportExpiredMrrRow,
  }
}

module neg7_memory_cross_tenant_mrr_import {
  import ics_adaptive_stream_cert_and_memory_rectification_base.*

  action attackImportCrossTenantMrrRow: bool = all {
    crossTenantImportErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, calmDwell' = calmDwell, spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr,
    spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr, zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, tombstonedMarkovErr' = tombstonedMarkovErr,
  }

  action step = any {
    baseStep,
    attackImportCrossTenantMrrRow,
  }
}

module neg8_memory_tombstoned_markov_prefetch {
  import ics_adaptive_stream_cert_and_memory_rectification_base.*

  action attackMarkovPrefetchTombstoned: bool = all {
    tombstonedMarkovErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, rectEpoch' = rectEpoch, maxTombstones' = maxTombstones, tombstoneCount' = tombstoneCount, globalMinAdmissibleTurn' = globalMinAdmissibleTurn,
    callerFloorRank' = callerFloorRank, spanGuardRank' = spanGuardRank, inProtectedSpan' = inProtectedSpan, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, calmDwell' = calmDwell, spanSnaps' = spanSnaps, mrrImports' = mrrImports, zombieRejects' = zombieRejects, floorWeakenErr' = floorWeakenErr,
    spanRelaxErr' = spanRelaxErr, marginSnapMissErr' = marginSnapMissErr, unwitnessedRectErr' = unwitnessedRectErr, zombieResurrectErr' = zombieResurrectErr, expiredImportErr' = expiredImportErr, crossTenantImportErr' = crossTenantImportErr,
  }

  action step = any {
    baseStep,
    attackMarkovPrefetchTombstoned,
  }
}
