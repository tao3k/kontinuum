// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & Negative-Mutant Verification for the
// 9-Module Runtime & Server Atomic Lifecycle Snapshot Convergence Wave.

module runtime_lifecycle_snapshot_base {
  // ---- 1. KV Disk Store atomic config snapshot + shutdown drain ----
  var diskCfgStoreId: int
  var diskCfgPrefixReady: bool
  var diskInflightOnStore: int
  var diskDestroyedId: int
  var diskUafObserved: bool
  var diskTornConfigObserved: bool

  // ---- 2. Compute DAG atomic controller snapshot ----
  var dagGen: int
  var planGen: int
  var dagTornObserved: bool

  // ---- 3. Host OS telemetry dynamic snapshot ----
  var hostDynEpoch: int
  var hostDetEpoch: int
  var hostPeakKb: int
  var hostMinPeakSeen: int
  var hostTornOrRegressed: bool

  // ---- 4. Profile Bundle double-buffer snapshot ----
  var pbActiveIdx: int
  var pbSlot0Gen: int
  var pbSlot1Gen: int
  var pbTickets0: int
  var pbTickets1: int
  var pbMaxGen: int
  var pbCanRollback: bool
  var pbPinnedOverwrite: bool

  // ---- 5. Prefill Coalescer atomic 3-table bundle & Mode Selector wave CAS ----
  var sfLeadersEpoch: int
  var sfWaitersEpoch: int
  var sfTornResetObserved: bool
  var modeLast: int
  var modeSwitches: int
  var modeLostSwitch: bool

  action baseInit = all {
    diskCfgStoreId' = 0,
    diskCfgPrefixReady' = false,
    diskInflightOnStore' = 0,
    diskDestroyedId' = 0,
    diskUafObserved' = false,
    diskTornConfigObserved' = false,
    dagGen' = 0,
    planGen' = 0,
    dagTornObserved' = false,
    hostDynEpoch' = 0,
    hostDetEpoch' = 0,
    hostPeakKb' = 100,
    hostMinPeakSeen' = 100,
    hostTornOrRegressed' = false,
    pbActiveIdx' = -1,
    pbSlot0Gen' = 0,
    pbSlot1Gen' = 0,
    pbTickets0' = 0,
    pbTickets1' = 0,
    pbMaxGen' = 0,
    pbCanRollback' = false,
    pbPinnedOverwrite' = false,
    sfLeadersEpoch' = 1,
    sfWaitersEpoch' = 1,
    sfTornResetObserved' = false,
    modeLast' = 0,
    modeSwitches' = 0,
    modeLostSwitch' = false,
  }

  action keepOthersDisk = all {
    dagGen' = dagGen, planGen' = planGen, dagTornObserved' = dagTornObserved,
    hostDynEpoch' = hostDynEpoch, hostDetEpoch' = hostDetEpoch,
    hostPeakKb' = hostPeakKb, hostMinPeakSeen' = hostMinPeakSeen,
    hostTornOrRegressed' = hostTornOrRegressed,
    pbActiveIdx' = pbActiveIdx, pbSlot0Gen' = pbSlot0Gen, pbSlot1Gen' = pbSlot1Gen,
    pbTickets0' = pbTickets0, pbTickets1' = pbTickets1, pbMaxGen' = pbMaxGen,
    pbCanRollback' = pbCanRollback, pbPinnedOverwrite' = pbPinnedOverwrite,
    sfLeadersEpoch' = sfLeadersEpoch, sfWaitersEpoch' = sfWaitersEpoch,
    sfTornResetObserved' = sfTornResetObserved,
    modeLast' = modeLast, modeSwitches' = modeSwitches, modeLostSwitch' = modeLostSwitch,
  }

  action keepOthersDag = all {
    diskCfgStoreId' = diskCfgStoreId, diskCfgPrefixReady' = diskCfgPrefixReady,
    diskInflightOnStore' = diskInflightOnStore, diskDestroyedId' = diskDestroyedId,
    diskUafObserved' = diskUafObserved, diskTornConfigObserved' = diskTornConfigObserved,
    hostDynEpoch' = hostDynEpoch, hostDetEpoch' = hostDetEpoch,
    hostPeakKb' = hostPeakKb, hostMinPeakSeen' = hostMinPeakSeen,
    hostTornOrRegressed' = hostTornOrRegressed,
    pbActiveIdx' = pbActiveIdx, pbSlot0Gen' = pbSlot0Gen, pbSlot1Gen' = pbSlot1Gen,
    pbTickets0' = pbTickets0, pbTickets1' = pbTickets1, pbMaxGen' = pbMaxGen,
    pbCanRollback' = pbCanRollback, pbPinnedOverwrite' = pbPinnedOverwrite,
    sfLeadersEpoch' = sfLeadersEpoch, sfWaitersEpoch' = sfWaitersEpoch,
    sfTornResetObserved' = sfTornResetObserved,
    modeLast' = modeLast, modeSwitches' = modeSwitches, modeLostSwitch' = modeLostSwitch,
  }

  action keepOthersHost = all {
    diskCfgStoreId' = diskCfgStoreId, diskCfgPrefixReady' = diskCfgPrefixReady,
    diskInflightOnStore' = diskInflightOnStore, diskDestroyedId' = diskDestroyedId,
    diskUafObserved' = diskUafObserved, diskTornConfigObserved' = diskTornConfigObserved,
    dagGen' = dagGen, planGen' = planGen, dagTornObserved' = dagTornObserved,
    pbActiveIdx' = pbActiveIdx, pbSlot0Gen' = pbSlot0Gen, pbSlot1Gen' = pbSlot1Gen,
    pbTickets0' = pbTickets0, pbTickets1' = pbTickets1, pbMaxGen' = pbMaxGen,
    pbCanRollback' = pbCanRollback, pbPinnedOverwrite' = pbPinnedOverwrite,
    sfLeadersEpoch' = sfLeadersEpoch, sfWaitersEpoch' = sfWaitersEpoch,
    sfTornResetObserved' = sfTornResetObserved,
    modeLast' = modeLast, modeSwitches' = modeSwitches, modeLostSwitch' = modeLostSwitch,
  }

  action keepOthersPb = all {
    diskCfgStoreId' = diskCfgStoreId, diskCfgPrefixReady' = diskCfgPrefixReady,
    diskInflightOnStore' = diskInflightOnStore, diskDestroyedId' = diskDestroyedId,
    diskUafObserved' = diskUafObserved, diskTornConfigObserved' = diskTornConfigObserved,
    dagGen' = dagGen, planGen' = planGen, dagTornObserved' = dagTornObserved,
    hostDynEpoch' = hostDynEpoch, hostDetEpoch' = hostDetEpoch,
    hostPeakKb' = hostPeakKb, hostMinPeakSeen' = hostMinPeakSeen,
    hostTornOrRegressed' = hostTornOrRegressed,
    sfLeadersEpoch' = sfLeadersEpoch, sfWaitersEpoch' = sfWaitersEpoch,
    sfTornResetObserved' = sfTornResetObserved,
    modeLast' = modeLast, modeSwitches' = modeSwitches, modeLostSwitch' = modeLostSwitch,
  }

  action keepOthersSfMode = all {
    diskCfgStoreId' = diskCfgStoreId, diskCfgPrefixReady' = diskCfgPrefixReady,
    diskInflightOnStore' = diskInflightOnStore, diskDestroyedId' = diskDestroyedId,
    diskUafObserved' = diskUafObserved, diskTornConfigObserved' = diskTornConfigObserved,
    dagGen' = dagGen, planGen' = planGen, dagTornObserved' = dagTornObserved,
    hostDynEpoch' = hostDynEpoch, hostDetEpoch' = hostDetEpoch,
    hostPeakKb' = hostPeakKb, hostMinPeakSeen' = hostMinPeakSeen,
    hostTornOrRegressed' = hostTornOrRegressed,
    pbActiveIdx' = pbActiveIdx, pbSlot0Gen' = pbSlot0Gen, pbSlot1Gen' = pbSlot1Gen,
    pbTickets0' = pbTickets0, pbTickets1' = pbTickets1, pbMaxGen' = pbMaxGen,
    pbCanRollback' = pbCanRollback, pbPinnedOverwrite' = pbPinnedOverwrite,
  }

  // ---- Disk Store: atomic publish, reader start/finish, unpublish-then-drain-then-destroy ----
  action diskConfigure: bool = all {
    diskCfgStoreId == 0,
    diskInflightOnStore == 0,
    diskCfgStoreId' = diskDestroyedId + 1,
    diskCfgPrefixReady' = true,
    diskInflightOnStore' = 0,
    diskDestroyedId' = diskDestroyedId,
    diskUafObserved' = diskUafObserved,
    diskTornConfigObserved' = diskTornConfigObserved,
    keepOthersDisk,
  }

  action diskAsyncStart: bool = all {
    diskCfgStoreId > 0,
    diskInflightOnStore < 3,
    diskCfgStoreId' = diskCfgStoreId,
    diskCfgPrefixReady' = diskCfgPrefixReady,
    diskInflightOnStore' = diskInflightOnStore + 1,
    diskDestroyedId' = diskDestroyedId,
    diskUafObserved' = (diskUafObserved or (diskCfgStoreId == diskDestroyedId)),
    diskTornConfigObserved' = (diskTornConfigObserved or (not(diskCfgPrefixReady))),
    keepOthersDisk,
  }

  action diskAsyncFinish: bool = all {
    diskInflightOnStore > 0,
    diskCfgStoreId' = diskCfgStoreId,
    diskCfgPrefixReady' = diskCfgPrefixReady,
    diskInflightOnStore' = diskInflightOnStore - 1,
    diskDestroyedId' = diskDestroyedId,
    diskUafObserved' = diskUafObserved,
    diskTornConfigObserved' = diskTornConfigObserved,
    keepOthersDisk,
  }

  action diskShutdownAtomic: bool = all {
    diskCfgStoreId > 0,
    diskCfgStoreId' = 0,
    diskCfgPrefixReady' = false,
    diskInflightOnStore' = 0,
    diskDestroyedId' = diskCfgStoreId,
    diskUafObserved' = diskUafObserved,
    diskTornConfigObserved' = diskTornConfigObserved,
    keepOthersDisk,
  }

  // ---- Compute DAG: atomic (dagGen, planGen) publish + concurrent /health read ----
  action dagAtomicInstall: bool = all {
    dagGen < 6,
    dagGen' = dagGen + 1,
    planGen' = dagGen + 1,
    dagTornObserved' = dagTornObserved,
    keepOthersDag,
  }

  action dagHealthRead: bool = all {
    dagGen' = dagGen,
    planGen' = planGen,
    dagTornObserved' = (dagTornObserved or (dagGen != planGen)),
    keepOthersDag,
  }

  // ---- Host OS Probe: atomic (dyn, det, peakKb) refresh + wait-free fast-path read ----
  action hostRefresh(rssSample: int): bool = all {
    hostDynEpoch < 6,
    hostDynEpoch' = hostDynEpoch + 1,
    hostDetEpoch' = hostDynEpoch + 1,
    hostPeakKb' = if (rssSample > hostPeakKb) rssSample else hostPeakKb,
    hostMinPeakSeen' = hostMinPeakSeen,
    hostTornOrRegressed' = hostTornOrRegressed,
    keepOthersHost,
  }

  action hostWaitFreeRead: bool = all {
    hostDynEpoch' = hostDynEpoch,
    hostDetEpoch' = hostDetEpoch,
    hostPeakKb' = hostPeakKb,
    hostMinPeakSeen' = if (hostPeakKb > hostMinPeakSeen) hostPeakKb else hostMinPeakSeen,
    hostTornOrRegressed' = (hostTornOrRegressed or (hostDynEpoch != hostDetEpoch) or (hostPeakKb < hostMinPeakSeen)),
    keepOthersHost,
  }

  // ---- Profile Bundle: ticket pin/release + double-buffer install + rollback ----
  action pbAcquireTicket: bool = all {
    pbActiveIdx >= 0,
    pbActiveIdx' = pbActiveIdx,
    pbSlot0Gen' = pbSlot0Gen,
    pbSlot1Gen' = pbSlot1Gen,
    pbTickets0' = if (pbActiveIdx == 0 and pbTickets0 < 3) pbTickets0 + 1 else pbTickets0,
    pbTickets1' = if (pbActiveIdx == 1 and pbTickets1 < 3) pbTickets1 + 1 else pbTickets1,
    pbMaxGen' = pbMaxGen,
    pbCanRollback' = pbCanRollback,
    pbPinnedOverwrite' = pbPinnedOverwrite,
    keepOthersPb,
  }

  action pbReleaseTicket: bool = all {
    pbTickets0 > 0 or pbTickets1 > 0,
    pbActiveIdx' = pbActiveIdx,
    pbSlot0Gen' = pbSlot0Gen,
    pbSlot1Gen' = pbSlot1Gen,
    pbTickets0' = if (pbTickets0 > 0) pbTickets0 - 1 else 0,
    pbTickets1' = if (pbTickets0 == 0 and pbTickets1 > 0) pbTickets1 - 1 else pbTickets1,
    pbMaxGen' = pbMaxGen,
    pbCanRollback' = pbCanRollback,
    pbPinnedOverwrite' = pbPinnedOverwrite,
    keepOthersPb,
  }

  action pbInstallSafe: bool = {
    val nxt = if (pbActiveIdx == 0) 1 else 0
    val nxtTickets = if (nxt == 0) pbTickets0 else pbTickets1
    all {
      pbMaxGen < 6,
      nxtTickets == 0,
      pbActiveIdx' = nxt,
      pbSlot0Gen' = if (nxt == 0) pbMaxGen + 1 else pbSlot0Gen,
      pbSlot1Gen' = if (nxt == 1) pbMaxGen + 1 else pbSlot1Gen,
      pbTickets0' = pbTickets0,
      pbTickets1' = pbTickets1,
      pbMaxGen' = pbMaxGen + 1,
      pbCanRollback' = pbActiveIdx >= 0,
      pbPinnedOverwrite' = pbPinnedOverwrite,
      keepOthersPb,
    }
  }

  action pbRollbackSafe: bool = all {
    pbCanRollback,
    pbActiveIdx >= 0,
    pbActiveIdx' = if (pbActiveIdx == 0) 1 else 0,
    pbSlot0Gen' = pbSlot0Gen,
    pbSlot1Gen' = pbSlot1Gen,
    pbTickets0' = pbTickets0,
    pbTickets1' = pbTickets1,
    pbMaxGen' = pbMaxGen,
    pbCanRollback' = false,
    pbPinnedOverwrite' = pbPinnedOverwrite,
    keepOthersPb,
  }

  // ---- Prefill Coalescer atomic 3-table reset & Mode Selector CAS bump ----
  action sfAtomicReset: bool = all {
    sfLeadersEpoch < 6,
    sfLeadersEpoch' = sfLeadersEpoch + 1,
    sfWaitersEpoch' = sfLeadersEpoch + 1,
    sfTornResetObserved' = sfTornResetObserved,
    modeLast' = modeLast,
    modeSwitches' = modeSwitches,
    modeLostSwitch' = modeLostSwitch,
    keepOthersSfMode,
  }

  action sfObserve: bool = all {
    sfLeadersEpoch' = sfLeadersEpoch,
    sfWaitersEpoch' = sfWaitersEpoch,
    sfTornResetObserved' = (sfTornResetObserved or (sfLeadersEpoch != sfWaitersEpoch)),
    modeLast' = modeLast,
    modeSwitches' = modeSwitches,
    modeLostSwitch' = modeLostSwitch,
    keepOthersSfMode,
  }

  action modeBumpCas(nextMode: int): bool = all {
    modeSwitches < 10,
    sfLeadersEpoch' = sfLeadersEpoch,
    sfWaitersEpoch' = sfWaitersEpoch,
    sfTornResetObserved' = sfTornResetObserved,
    modeLast' = nextMode,
    modeSwitches' = if (nextMode != modeLast) modeSwitches + 1 else modeSwitches,
    modeLostSwitch' = modeLostSwitch,
    keepOthersSfMode,
  }

  val invNoDiskUaf: bool = not(diskUafObserved)
  val invNoTornDiskConfig: bool = not(diskTornConfigObserved)
  val invNoTornDagPlan: bool = not(dagTornObserved)
  val invHostOsCoherent: bool = not(hostTornOrRegressed)
  val invPbTicketAndObserverSafe: bool =
    not(pbPinnedOverwrite) and
    (pbActiveIdx < 0 or (pbActiveIdx == 0 and pbSlot0Gen > 0) or (pbActiveIdx == 1 and pbSlot1Gen > 0))
  val invModeAndCoalescerCoherent: bool = not(sfTornResetObserved) and not(modeLostSwitch)

  val invAll: bool =
    invNoDiskUaf and
    invNoTornDiskConfig and
    invNoTornDagPlan and
    invHostOsCoherent and
    invPbTicketAndObserverSafe and
    invModeAndCoalescerCoherent
}

module runtime_lifecycle_snapshot_positive {
  import runtime_lifecycle_snapshot_base.*

  action init = baseInit

  action step = any {
    diskConfigure,
    diskAsyncStart,
    diskAsyncFinish,
    diskShutdownAtomic,
    dagAtomicInstall,
    dagHealthRead,
    hostRefresh(80),
    hostRefresh(220),
    hostWaitFreeRead,
    pbAcquireTicket,
    pbReleaseTicket,
    pbInstallSafe,
    pbRollbackSafe,
    sfAtomicReset,
    sfObserve,
    modeBumpCas(0),
    modeBumpCas(1),
    modeBumpCas(2),
  }

  run positiveLifecycleTest =
    init
      .then(diskConfigure)
      .then(diskAsyncStart)
      .then(diskShutdownAtomic)
      .then(dagAtomicInstall)
      .then(dagHealthRead)
      .then(hostRefresh(220))
      .then(hostRefresh(80))
      .then(hostWaitFreeRead)
      .then(pbInstallSafe)
      .then(pbAcquireTicket)
      .then(pbInstallSafe)
      .then(pbRollbackSafe)
      .then(sfAtomicReset)
      .then(sfObserve)
      .then(modeBumpCas(2))
      .expect(invAll)
}

// ============================================================================
// 6 Surgical Negative Mutants (Each MUST violate invAll!)
// ============================================================================

// NEG-1: Legacy shutdown destroys disk store BEFORE unpublishing config -> UAF!
module neg1_disk_destroy_before_unpublish {
  import runtime_lifecycle_snapshot_base.*
  action init = baseInit
  action badDestroyFirst: bool = all {
    diskCfgStoreId > 0,
    diskDestroyedId' = diskCfgStoreId,
    diskCfgStoreId' = diskCfgStoreId,
    diskCfgPrefixReady' = diskCfgPrefixReady,
    diskInflightOnStore' = diskInflightOnStore,
    diskUafObserved' = diskUafObserved,
    diskTornConfigObserved' = diskTornConfigObserved,
    keepOthersDisk,
  }
  action step = any {
    diskConfigure,
    badDestroyFirst,
    diskAsyncStart,
  }
}

// NEG-2: Legacy disk configure publishes store BEFORE engine-prefix -> torn config!
module neg2_disk_torn_publish_prefix {
  import runtime_lifecycle_snapshot_base.*
  action init = baseInit
  action badTornConfigure: bool = all {
    diskCfgStoreId == 0,
    diskCfgStoreId' = diskDestroyedId + 1,
    diskCfgPrefixReady' = false,
    diskInflightOnStore' = 0,
    diskDestroyedId' = diskDestroyedId,
    diskUafObserved' = diskUafObserved,
    diskTornConfigObserved' = diskTornConfigObserved,
    keepOthersDisk,
  }
  action step = any {
    badTornConfigure,
    diskAsyncStart,
  }
}

// NEG-3: Legacy DAG installer publishes active-plan BEFORE active-dag -> torn /health!
module neg3_dag_torn_plan_before_dag {
  import runtime_lifecycle_snapshot_base.*
  action init = baseInit
  action badPlanFirst: bool = all {
    planGen < 6,
    dagGen' = dagGen,
    planGen' = planGen + 1,
    dagTornObserved' = dagTornObserved,
    keepOthersDag,
  }
  action step = any {
    badPlanFirst,
    dagHealthRead,
  }
}

// NEG-4: Non-monotonic peak RSS clobber during unsynchronized refresh -> regression!
module neg4_host_peak_rss_regression {
  import runtime_lifecycle_snapshot_base.*
  action init = baseInit
  action badClobberPeak(rssSample: int): bool = all {
    hostDynEpoch < 6,
    hostDynEpoch' = hostDynEpoch + 1,
    hostDetEpoch' = hostDynEpoch + 1,
    hostPeakKb' = rssSample,
    hostMinPeakSeen' = hostMinPeakSeen,
    hostTornOrRegressed' = hostTornOrRegressed,
    keepOthersHost,
  }
  action step = any {
    hostRefresh(220),
    hostWaitFreeRead,
    badClobberPeak(80),
  }
}

// NEG-5: Profile bundle install ignores pinned ticket on inactive slot!
module neg5_pb_overwrite_pinned_slot {
  import runtime_lifecycle_snapshot_base.*
  action init = baseInit
  action badInstallIgnoreTickets: bool = {
    val nxt = if (pbActiveIdx == 0) 1 else 0
    val nxtTickets = if (nxt == 0) pbTickets0 else pbTickets1
    all {
      pbMaxGen < 6,
      pbActiveIdx' = nxt,
      pbSlot0Gen' = if (nxt == 0) pbMaxGen + 1 else pbSlot0Gen,
      pbSlot1Gen' = if (nxt == 1) pbMaxGen + 1 else pbSlot1Gen,
      pbTickets0' = pbTickets0,
      pbTickets1' = pbTickets1,
      pbMaxGen' = pbMaxGen + 1,
      pbCanRollback' = pbActiveIdx >= 0,
      pbPinnedOverwrite' = (pbPinnedOverwrite or (nxtTickets > 0)),
      keepOthersPb,
    }
  }
  action step = any {
    pbInstallSafe,
    pbAcquireTicket,
    badInstallIgnoreTickets,
  }
}

// NEG-6: Legacy prefill coalescer clears leaders before waiters -> torn reset!
module neg6_prefill_coalescer_torn_reset {
  import runtime_lifecycle_snapshot_base.*
  action init = baseInit
  action badHalfReset: bool = all {
    sfLeadersEpoch < 6,
    sfLeadersEpoch' = sfLeadersEpoch + 1,
    sfWaitersEpoch' = sfWaitersEpoch,
    sfTornResetObserved' = sfTornResetObserved,
    modeLast' = modeLast,
    modeSwitches' = modeSwitches,
    modeLostSwitch' = modeLostSwitch,
    keepOthersSfMode,
  }
  action step = any {
    badHalfReset,
    sfObserve,
  }
}
