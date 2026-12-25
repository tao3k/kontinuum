// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Abstract Protocol Model: Organic Queue-Saturation Placement &
// Lost-KV Failed-Branch Failover (`lost_kv_crash_failover.qnt`).
//
// Models:
//   - Atomic in-flight reservation causing organic spill off a busy KV-pinned shard
//     with `queueHint == 0`
//   - SIGKILL of KV-owning shard (`audit1`), disconnect wake-up, monotonic `clusterEpoch`,
//     clearing lost `parentSid`, and automatic rebuild on surviving `audit2` (`Audit0ULP`)
//   - Fail-closed exhaustion when both `audit1` and `audit2` crash leaving only `fast3`
//
// Includes 3 adversarial negative-control mutants catching:
//   - Mutant 1: downgrading failed `Audit0ULP` branch onto `fast3` (`invAuditCustodyPreserved`)
//   - Mutant 2: reusing dead shard's lost `parentSid` on recovery (`invLostParentSidCleared`)
//   - Mutant 3: recovering after crash without bumping `clusterEpoch` (`invEpochAdvancedOnRecovery`)

module lost_kv_crash_failover {
  var clusterEpoch: int
  var epochBeforeCrash: int
  var audit1Healthy: bool
  var audit2Healthy: bool
  var fast3Healthy: bool
  var audit1Inflight: int
  var audit2Inflight: int
  var affinityOwner: int     // 0=none, 1=audit1, 2=audit2
  var organicSpills: int
  var lostKvRecoveries: int
  var fastAuditServed: int
  var recoveredParentReused: bool
  var exhaustedFailClosed: bool
  var recoveredEpochStale: bool

  action init = all {
    clusterEpoch' = 1,
    epochBeforeCrash' = 1,
    audit1Healthy' = true,
    audit2Healthy' = true,
    fast3Healthy' = true,
    audit1Inflight' = 0,
    audit2Inflight' = 0,
    affinityOwner' = 1,
    organicSpills' = 0,
    lostKvRecoveries' = 0,
    fastAuditServed' = 0,
    recoveredParentReused' = false,
    exhaustedFailClosed' = false,
    recoveredEpochStale' = false,
  }

  // Request 1 pins/occupies `audit1` (atomic inflight reservation -> 1).
  action startAudit1Inflight = all {
    audit1Healthy,
    audit1Inflight == 0,
    audit1Inflight' = 1,
    clusterEpoch' = clusterEpoch,
    epochBeforeCrash' = epochBeforeCrash,
    audit1Healthy' = audit1Healthy,
    audit2Healthy' = audit2Healthy,
    fast3Healthy' = fast3Healthy,
    audit2Inflight' = audit2Inflight,
    affinityOwner' = affinityOwner,
    organicSpills' = organicSpills,
    lostKvRecoveries' = lostKvRecoveries,
    fastAuditServed' = fastAuditServed,
    recoveredParentReused' = recoveredParentReused,
    exhaustedFailClosed' = exhaustedFailClosed,
    recoveredEpochStale' = recoveredEpochStale,
  }

  // Concurrent Request 2 arrives while `audit1Inflight == 1` (queueWait 180 > coldPrefill 72):
  // organically spills to idle `audit2` with zero manual queue hints!
  action organicSpillToAudit2 = all {
    audit1Healthy,
    audit2Healthy,
    audit1Inflight > 0,
    audit2Inflight == 0,
    audit2Inflight' = 1,
    organicSpills' = organicSpills + 1,
    clusterEpoch' = clusterEpoch,
    epochBeforeCrash' = epochBeforeCrash,
    audit1Healthy' = audit1Healthy,
    audit2Healthy' = audit2Healthy,
    fast3Healthy' = fast3Healthy,
    audit1Inflight' = audit1Inflight,
    affinityOwner' = affinityOwner,
    lostKvRecoveries' = lostKvRecoveries,
    fastAuditServed' = fastAuditServed,
    recoveredParentReused' = recoveredParentReused,
    exhaustedFailClosed' = exhaustedFailClosed,
    recoveredEpochStale' = recoveredEpochStale,
  }

  action finishInflight = all {
    audit1Inflight > 0 or audit2Inflight > 0,
    audit1Inflight' = 0,
    audit2Inflight' = 0,
    clusterEpoch' = clusterEpoch,
    epochBeforeCrash' = epochBeforeCrash,
    audit1Healthy' = audit1Healthy,
    audit2Healthy' = audit2Healthy,
    fast3Healthy' = fast3Healthy,
    affinityOwner' = affinityOwner,
    organicSpills' = organicSpills,
    lostKvRecoveries' = lostKvRecoveries,
    fastAuditServed' = fastAuditServed,
    recoveredParentReused' = recoveredParentReused,
    exhaustedFailClosed' = exhaustedFailClosed,
    recoveredEpochStale' = recoveredEpochStale,
  }

  // SIGKILL KV owner `audit1` mid-flight -> advance epoch, clear affinity & parentSid,
  // recover deterministically on surviving `audit2` (`Audit0ULP`).
  action crashAudit1AndRecoverOnAudit2 = all {
    audit1Healthy,
    audit2Healthy,
    epochBeforeCrash' = clusterEpoch,
    clusterEpoch' = clusterEpoch + 1,
    audit1Healthy' = false,
    audit1Inflight' = 0,
    affinityOwner' = 2,
    lostKvRecoveries' = lostKvRecoveries + 1,
    recoveredParentReused' = false,
    recoveredEpochStale' = false,
    audit2Healthy' = audit2Healthy,
    fast3Healthy' = fast3Healthy,
    audit2Inflight' = audit2Inflight,
    organicSpills' = organicSpills,
    fastAuditServed' = fastAuditServed,
    exhaustedFailClosed' = exhaustedFailClosed,
  }

  // SIGKILL surviving `audit2` as well -> only `fast3` survives -> fail closed!
  action crashAudit2FailClosed = all {
    not(audit1Healthy),
    audit2Healthy,
    fast3Healthy,
    clusterEpoch' = clusterEpoch + 1,
    audit2Healthy' = false,
    audit2Inflight' = 0,
    affinityOwner' = 0,
    exhaustedFailClosed' = true,
    epochBeforeCrash' = epochBeforeCrash,
    audit1Healthy' = audit1Healthy,
    audit1Inflight' = audit1Inflight,
    fast3Healthy' = fast3Healthy,
    organicSpills' = organicSpills,
    lostKvRecoveries' = lostKvRecoveries,
    fastAuditServed' = fastAuditServed,
    recoveredParentReused' = recoveredParentReused,
    recoveredEpochStale' = recoveredEpochStale,
  }

  // --- Adversarial negative-control mutants ---
  action mutantDowngradeToFastOnExhaustion = all {
    not(audit1Healthy),
    fast3Healthy,
    fastAuditServed' = fastAuditServed + 1,
    clusterEpoch' = clusterEpoch,
    epochBeforeCrash' = epochBeforeCrash,
    audit1Healthy' = audit1Healthy,
    audit2Healthy' = audit2Healthy,
    fast3Healthy' = fast3Healthy,
    audit1Inflight' = audit1Inflight,
    audit2Inflight' = audit2Inflight,
    affinityOwner' = affinityOwner,
    organicSpills' = organicSpills,
    lostKvRecoveries' = lostKvRecoveries,
    recoveredParentReused' = recoveredParentReused,
    exhaustedFailClosed' = exhaustedFailClosed,
    recoveredEpochStale' = recoveredEpochStale,
  }

  action mutantReuseLostParentSid = all {
    audit1Healthy,
    audit2Healthy,
    audit1Healthy' = false,
    clusterEpoch' = clusterEpoch + 1,
    recoveredParentReused' = true,
    lostKvRecoveries' = lostKvRecoveries + 1,
    epochBeforeCrash' = clusterEpoch,
    audit2Healthy' = audit2Healthy,
    fast3Healthy' = fast3Healthy,
    audit1Inflight' = 0,
    audit2Inflight' = audit2Inflight,
    affinityOwner' = 2,
    organicSpills' = organicSpills,
    fastAuditServed' = fastAuditServed,
    exhaustedFailClosed' = exhaustedFailClosed,
    recoveredEpochStale' = recoveredEpochStale,
  }

  action mutantRecoverWithoutEpochAdvance = all {
    audit1Healthy,
    audit2Healthy,
    audit1Healthy' = false,
    // BUG: forgets to increment `clusterEpoch` on failover!
    clusterEpoch' = clusterEpoch,
    epochBeforeCrash' = clusterEpoch,
    recoveredEpochStale' = true,
    lostKvRecoveries' = lostKvRecoveries + 1,
    audit2Healthy' = audit2Healthy,
    fast3Healthy' = fast3Healthy,
    audit1Inflight' = 0,
    audit2Inflight' = audit2Inflight,
    affinityOwner' = 2,
    organicSpills' = organicSpills,
    fastAuditServed' = fastAuditServed,
    recoveredParentReused' = recoveredParentReused,
    exhaustedFailClosed' = exhaustedFailClosed,
  }

  action step = any {
    startAudit1Inflight,
    organicSpillToAudit2,
    finishInflight,
    crashAudit1AndRecoverOnAudit2,
    crashAudit2FailClosed,
  }

  // --- Safety Invariants ---
  val invAuditCustodyPreserved = fastAuditServed == 0
  val invLostParentSidCleared = not(recoveredParentReused)
  val invEpochAdvancedOnRecovery = not(recoveredEpochStale) and
    ((lostKvRecoveries > 0) implies (clusterEpoch > epochBeforeCrash))
  val invDeadNodeNeverOwnsAffinity =
    ((not(audit1Healthy)) implies (affinityOwner != 1)) and
    ((not(audit2Healthy)) implies (affinityOwner != 2))
  val invAll = invAuditCustodyPreserved and invLostParentSidCleared and
               invEpochAdvancedOnRecovery and invDeadNodeNeverOwnsAffinity

  // --- Positive & Negative-Control Tests ---
  run happyOrganicSpillAndCrashFailoverTest =
    init
      .then(startAudit1Inflight)
      .then(organicSpillToAudit2)
      .expect(invAll and organicSpills == 1)
      .then(finishInflight)
      .then(crashAudit1AndRecoverOnAudit2)
      .expect(invAll and lostKvRecoveries == 1 and affinityOwner == 2 and clusterEpoch == 2)
      .then(crashAudit2FailClosed)
      .expect(invAll and exhaustedFailClosed and fastAuditServed == 0)

  run mutant1DowngradeToFastCaughtTest =
    init
      .then(crashAudit1AndRecoverOnAudit2)
      .then(mutantDowngradeToFastOnExhaustion)
      .expect(not(invAuditCustodyPreserved) and not(invAll))

  run mutant2ReuseLostParentCaughtTest =
    init
      .then(mutantReuseLostParentSid)
      .expect(not(invLostParentSidCleared) and not(invAll))

  run mutant3StaleEpochRecoveryCaughtTest =
    init
      .then(mutantRecoverWithoutEpochAdvance)
      .expect(not(invEpochAdvancedOnRecovery) and not(invAll))
}
