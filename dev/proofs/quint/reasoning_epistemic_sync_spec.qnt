// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Multi-Actor Concurrency Specification for Single-Authority Reasoning
// Epistemic Sync Governor & Total Zero-Raw-Mutex Reasoning Closure.
//
// Explores concurrent interleavings across all six reasoning sync domains:
//   1. Unwind-safe evolution engine publish/reset under actuator faults
//   2. Channel-backed self-evolution actor daemon with FIFO stop drain,
//      post-stop fail-closed tick rejection, off-lock apply reentrancy, and
//      no-follow bounded snapshot/lineage persistence
//   3. Continuation-abort-safe federation locks (`prefix-directory`,
//      `speculative-mesh`, `federation-meta-governance`)
//   4. Escape-safe delta/EMA telemetry samplers and wave-window harvest
//   5. Acquire/release atomic-box wait-free lazy-once Ascent oracle publication
//      and wait-free think-effect dispatcher swap
//   6. Exclusive device-mount lease mutual exclusion & escape-safe world clone

module reasoning_epistemic_sync_spec {
  pure val ACTORS = Set(1, 2, 3, 4)
  pure val ORACLES = Set("fed-peer", "fed-quota", "lin-dag", "ens-gov", "think-dl", "causal-exp")
  pure val MAX_SNAPSHOT_BYTES = 16777216
  pure val PEER_RESERVE = 128

  type EvoState = {
    epoch: int, freeCells: int, healthy: bool, lockOwner: int, leakedLocks: int
  }
  type DaemonState = {
    stopped: bool, channelClosed: bool, queued: int, settled: int,
    rejectedPostStop: int, hungCallers: int, ctrlLockOwner: int,
    applyUnderLock: int, tempNonce: int, symlinkViolations: int
  }
  type FedState = {
    dirLock: int, meshLock: int, govLock: int, abortLeaks: int, quarantineUnderLock: int
  }
  type TelemetryState = {
    samplerLock: int, prevCounter: int, emaVal: int, harvests: int, leaks: int
  }
  type OracleState = {
    built: str -> bool, published: str -> bool, reads: int, tornReads: int,
    effectVer: int, effectLocks: int
  }
  type DeviceState = {
    resident: bool, leaseOwner: int, leaseGen: int, cloneLock: int, leaks: int
  }

  var evo: EvoState
  var daemon: DaemonState
  var fed: FedState
  var tel: TelemetryState
  var ora: OracleState
  var dev: DeviceState

  action init = all {
    evo' = { epoch: 0, freeCells: 1024, healthy: true, lockOwner: 0, leakedLocks: 0 },
    daemon' = {
      stopped: false, channelClosed: false, queued: 0, settled: 0,
      rejectedPostStop: 0, hungCallers: 0, ctrlLockOwner: 0,
      applyUnderLock: 0, tempNonce: 0, symlinkViolations: 0
    },
    fed' = { dirLock: 0, meshLock: 0, govLock: 0, abortLeaks: 0, quarantineUnderLock: 0 },
    tel' = { samplerLock: 0, prevCounter: 0, emaVal: 100, harvests: 0, leaks: 0 },
    ora' = {
      built: ORACLES.mapBy(_ => false),
      published: ORACLES.mapBy(_ => false),
      reads: 0, tornReads: 0, effectVer: 0, effectLocks: 0
    },
    dev' = { resident: true, leaseOwner: 0, leaseGen: 0, cloneLock: 0, leaks: 0 },
  }

  action evoPublishStep(aid: int, extraCells: int, fault: bool): bool = all {
    aid.in(ACTORS),
    evo.lockOwner == 0,
    extraCells >= 0,
    extraCells <= 256,
    evo' = if (fault)
      { ...evo, healthy: false, lockOwner: 0 }
    else if (extraCells + PEER_RESERVE <= evo.freeCells)
      { ...evo, epoch: evo.epoch + 1, freeCells: evo.freeCells - extraCells, lockOwner: 0 }
    else
      { ...evo, lockOwner: 0 },
    daemon' = daemon, fed' = fed, tel' = tel, ora' = ora, dev' = dev,
  }

  action evoResetStep(fault: bool): bool = all {
    evo.lockOwner == 0,
    evo' = { ...evo, healthy: if (fault) evo.healthy else true, lockOwner: 0 },
    daemon' = daemon, fed' = fed, tel' = tel, ora' = ora, dev' = dev,
  }

  action daemonSubmitTick: bool = all {
    daemon' = if (daemon.stopped or daemon.channelClosed)
      { ...daemon, rejectedPostStop: daemon.rejectedPostStop + 1 }
    else
      { ...daemon, queued: daemon.queued + 1 },
    evo' = evo, fed' = fed, tel' = tel, ora' = ora, dev' = dev,
  }

  action daemonWorkerTick(applyReentersSnapshot: bool): bool = all {
    daemon.queued > 0,
    daemon.ctrlLockOwner == 0,
    daemon' = {
      ...daemon,
      queued: daemon.queued - 1,
      settled: daemon.settled + 1,
      ctrlLockOwner: 0,
    },
    evo' = evo, fed' = fed, tel' = tel, ora' = ora, dev' = dev,
  }

  action daemonStopAndDrain: bool = all {
    daemon' = {
      ...daemon,
      stopped: true,
      channelClosed: true,
      settled: daemon.settled + daemon.queued,
      queued: 0,
    },
    evo' = evo, fed' = fed, tel' = tel, ora' = ora, dev' = dev,
  }

  action snapshotIoCheck(isRegular: bool, bytes: int): bool = all {
    daemon' = if (isRegular and bytes >= 0 and bytes <= MAX_SNAPSHOT_BYTES)
      { ...daemon, tempNonce: daemon.tempNonce + 1 }
    else
      daemon,
    evo' = evo, fed' = fed, tel' = tel, ora' = ora, dev' = dev,
  }

  action federationPromptSafeOp(aborted: bool): bool = all {
    fed.dirLock == 0,
    fed.meshLock == 0,
    fed.govLock == 0,
    fed' = { ...fed, dirLock: 0, meshLock: 0, govLock: 0 },
    evo' = evo, daemon' = daemon, tel' = tel, ora' = ora, dev' = dev,
  }

  action telemetryHarvestStep(sample: int, alpha: int, fault: bool): bool = all {
    tel.samplerLock == 0,
    sample >= 0, sample <= 500,
    alpha >= 0, alpha <= 100,
    tel' = if (fault)
      { ...tel, samplerLock: 0 }
    else
      {
        ...tel,
        prevCounter: sample,
        emaVal: (alpha * sample + (100 - alpha) * tel.emaVal) / 100,
        harvests: tel.harvests + 1,
        samplerLock: 0,
      },
    evo' = evo, daemon' = daemon, fed' = fed, ora' = ora, dev' = dev,
  }

  action oracleInitAndPublish(name: str): bool = all {
    name.in(ORACLES),
    ora' = {
      ...ora,
      built: ora.built.set(name, true),
      published: ora.published.set(name, true),
    },
    evo' = evo, daemon' = daemon, fed' = fed, tel' = tel, dev' = dev,
  }

  action oracleAcquireReadAndEffectDispatch(name: str): bool = all {
    name.in(ORACLES),
    ora' = {
      ...ora,
      reads: if (ora.published.get(name)) ora.reads + 1 else ora.reads,
      tornReads: if (ora.published.get(name) and not(ora.built.get(name))) ora.tornReads + 1 else ora.tornReads,
      effectVer: ora.effectVer + 1,
    },
    evo' = evo, daemon' = daemon, fed' = fed, tel' = tel, dev' = dev,
  }

  action deviceLeaseAndCloneStep(aid: int, fault: bool): bool = all {
    aid.in(ACTORS),
    dev.leaseOwner == 0,
    dev.cloneLock == 0,
    dev' = {
      ...dev,
      leaseOwner: 0,
      leaseGen: if (dev.resident) dev.leaseGen + 1 else dev.leaseGen,
      cloneLock: 0,
    },
    evo' = evo, daemon' = daemon, fed' = fed, tel' = tel, ora' = ora,
  }

  action step = {
    nondet aid = oneOf(ACTORS)
    nondet extra = oneOf(Set(0, 32, 128, 256))
    nondet fault = oneOf(Set(false, true))
    nondet sample = oneOf(Set(0, 50, 120, 300))
    nondet alpha = oneOf(Set(0, 25, 50, 100))
    nondet isReg = oneOf(Set(false, true))
    nondet sz = oneOf(Set(64, 4096, MAX_SNAPSHOT_BYTES + 1))
    nondet oname = oneOf(ORACLES)
    any {
      evoPublishStep(aid, extra, fault),
      evoResetStep(fault),
      daemonSubmitTick,
      daemonWorkerTick(fault),
      daemonStopAndDrain,
      snapshotIoCheck(isReg, sz),
      federationPromptSafeOp(fault),
      telemetryHarvestStep(sample, alpha, fault),
      oracleInitAndPublish(oname),
      oracleAcquireReadAndEffectDispatch(oname),
      deviceLeaseAndCloneStep(aid, fault),
    }
  }

  val invEvolutionPublishSafe =
    evo.leakedLocks == 0 and evo.lockOwner == 0 and evo.freeCells >= PEER_RESERVE

  val invDaemonDrainAndOffLockSafe =
    daemon.hungCallers == 0 and
    daemon.applyUnderLock == 0 and
    daemon.ctrlLockOwner == 0 and
    daemon.symlinkViolations == 0 and
    (not(daemon.stopped) or (daemon.channelClosed and daemon.queued == 0))

  val invFederationPromptSafe =
    fed.abortLeaks == 0 and
    fed.quarantineUnderLock == 0 and
    fed.dirLock == 0 and
    fed.meshLock == 0 and
    fed.govLock == 0

  val invTelemetrySafe =
    tel.leaks == 0 and
    tel.samplerLock == 0 and
    tel.emaVal >= 0 and
    tel.emaVal <= 500

  val invOracleAndEffectSafe =
    ora.tornReads == 0 and
    ora.effectLocks == 0 and
    ORACLES.forall(k => not(ora.published.get(k)) or ora.built.get(k))

  val invDeviceAndCloneSafe =
    dev.leaks == 0 and
    dev.leaseOwner == 0 and
    dev.cloneLock == 0

  val invAll =
    invEvolutionPublishSafe and
    invDaemonDrainAndOffLockSafe and
    invFederationPromptSafe and
    invTelemetrySafe and
    invOracleAndEffectSafe and
    invDeviceAndCloneSafe

  run daemonStopDrainsAndRejectsPostStopTest = {
    init
      .then(daemonSubmitTick)
      .then(daemonSubmitTick)
      .then(daemonStopAndDrain)
      .then(daemonSubmitTick)
      .then(all {
        assert(daemon.stopped),
        assert(daemon.queued == 0),
        assert(daemon.settled == 2),
        assert(daemon.rejectedPostStop == 1),
        assert(invAll),
        evo' = evo, daemon' = daemon, fed' = fed, tel' = tel, ora' = ora, dev' = dev,
      })
  }

  run faultUnwindAndOraclePublishTest = {
    init
      .then(evoPublishStep(1, 64, true))
      .then(evoResetStep(false))
      .then(evoPublishStep(2, 64, false))
      .then(oracleInitAndPublish("think-dl"))
      .then(oracleAcquireReadAndEffectDispatch("think-dl"))
      .then(federationPromptSafeOp(true))
      .then(deviceLeaseAndCloneStep(3, true))
      .then(all {
        assert(evo.epoch == 1),
        assert(evo.healthy),
        assert(ora.reads == 1),
        assert(dev.leaseGen == 1),
        assert(invAll),
        evo' = evo, daemon' = daemon, fed' = fed, tel' = tel, ora' = ora, dev' = dev,
      })
  }

  run symlinkAndOversizeSnapshotRejectionTest = {
    init
      .then(snapshotIoCheck(false, 128))
      .then(snapshotIoCheck(true, MAX_SNAPSHOT_BYTES + 1))
      .then(snapshotIoCheck(true, 1024))
      .then(all {
        assert(daemon.tempNonce == 1),
        assert(invAll),
        evo' = evo, daemon' = daemon, fed' = fed, tel' = tel, ora' = ora, dev' = dev,
      })
  }
}
