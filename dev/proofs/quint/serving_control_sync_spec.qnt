// Quint concurrent state-machine specification for the single-authority
// serving control synchronization governor across continuation, epistemic,
// delimited-control, and scheduler planes (`REQ-DELC-40`).

module serving_control_sync_spec {

  type OracleState = {
    compiled: bool,
    published: bool,
    publishEpoch: int,
    lockHeld: bool,
    activeOpeners: int,
    parallelRunners: int
  }

  type FastweightState = {
    dredEpoch: int,
    invConeBits: Set[int],
    ruleCount: int,
    publishedRuleCount: int,
    lastRuleEpoch: int
  }

  type CowCacheState = {
    maxCap: int,
    cachedKeys: Set[int],
    publishedKeys: Set[int],
    callerOwnedLive: int,
    totalAllocated: int,
    totalDestroyed: int
  }

  type CheckpointState = {
    lastAcceptedCursor: int,
    lastAcceptedTarget: int,
    rejectedNegativeCount: int,
    rejectedSymlinkOrOversizeCount: int,
    tableGen: int,
    tableCustody: bool,
    allZeroUlp: bool,
    snapGen: int,
    snapCustody: bool,
    snapAllZeroUlp: bool
  }

  type ModeSelectorState = {
    activeEntries: Set[int],
    holdMin: int,
    holdRem: int,
    modeSwitches: int,
    totalSelectUs: int
  }

  type AdmissionState = {
    lockDepth: int,
    inFlightBig: int,
    maxInFlightBig: int,
    serializedOps: int,
    tempSeq: int,
    bridgePublished: bool,
    bridgeClosed: bool,
    closeWinners: int,
    observerCount: int,
    publishedObserverCount: int
  }

  var oracle: OracleState
  var fastweight: FastweightState
  var cowCache: CowCacheState
  var ckpt: CheckpointState
  var modeSel: ModeSelectorState
  var adm: AdmissionState

  pure val MAX_CACHE_CAP = 3
  pure val MAX_FILE_BYTES = 65536
  pure val HOLD_MIN = 2
  pure val KEYS = Set(1, 2, 3, 4, 5)
  pure val CONE_BITS = Set(0, 1, 2, 3)

  action init = all {
    oracle' = {
      compiled: false,
      published: false,
      publishEpoch: 0,
      lockHeld: false,
      activeOpeners: 0,
      parallelRunners: 0
    },
    fastweight' = {
      dredEpoch: 0,
      invConeBits: Set(),
      ruleCount: 0,
      publishedRuleCount: 0,
      lastRuleEpoch: 0
    },
    cowCache' = {
      maxCap: MAX_CACHE_CAP,
      cachedKeys: Set(),
      publishedKeys: Set(),
      callerOwnedLive: 0,
      totalAllocated: 0,
      totalDestroyed: 0
    },
    ckpt' = {
      lastAcceptedCursor: 0,
      lastAcceptedTarget: 0,
      rejectedNegativeCount: 0,
      rejectedSymlinkOrOversizeCount: 0,
      tableGen: 1,
      tableCustody: true,
      allZeroUlp: true,
      snapGen: 1,
      snapCustody: true,
      snapAllZeroUlp: true
    },
    modeSel' = {
      activeEntries: Set(),
      holdMin: HOLD_MIN,
      holdRem: 0,
      modeSwitches: 0,
      totalSelectUs: 0
    },
    adm' = {
      lockDepth: 0,
      inFlightBig: 0,
      maxInFlightBig: 0,
      serializedOps: 0,
      tempSeq: 0,
      bridgePublished: false,
      bridgeClosed: false,
      closeWinners: 0,
      observerCount: 0,
      publishedObserverCount: 0
    }
  }

  action oracleBeginOpen = all {
    not(oracle.lockHeld),
    oracle' = {
      compiled: true,
      published: true,
      publishEpoch: if (oracle.published) oracle.publishEpoch else oracle.publishEpoch + 1,
      lockHeld: true,
      activeOpeners: 1,
      parallelRunners: oracle.parallelRunners
    },
    fastweight' = fastweight,
    cowCache' = cowCache,
    ckpt' = ckpt,
    modeSel' = modeSel,
    adm' = adm
  }

  action oracleEndOpen = all {
    oracle.activeOpeners == 1,
    oracle' = {
      ...oracle,
      lockHeld: false,
      activeOpeners: 0,
      parallelRunners: oracle.parallelRunners + 1
    },
    fastweight' = fastweight,
    cowCache' = cowCache,
    ckpt' = ckpt,
    modeSel' = modeSel,
    adm' = adm
  }

  action oracleUnwindOrFinish = all {
    oracle.activeOpeners == 1 or oracle.parallelRunners > 0,
    oracle' = if (oracle.activeOpeners == 1)
      { ...oracle, lockHeld: false, activeOpeners: 0 }
    else
      { ...oracle, parallelRunners: oracle.parallelRunners - 1 },
    fastweight' = fastweight,
    cowCache' = cowCache,
    ckpt' = ckpt,
    modeSel' = modeSel,
    adm' = adm
  }

  action fastweightInvalidateAction(incomingEp: int, bit: int): bool = all {
    fastweight' = {
      ...fastweight,
      dredEpoch: if (incomingEp > fastweight.dredEpoch) incomingEp else fastweight.dredEpoch,
      invConeBits: fastweight.invConeBits.union(Set(bit))
    },
    oracle' = oracle,
    cowCache' = cowCache,
    ckpt' = ckpt,
    modeSel' = modeSel,
    adm' = adm
  }

  action fastweightDistillAction(proposer: int, endorser: int, rootValid: bool, hasCone: bool): bool = all {
    fastweight' = if (proposer != endorser and rootValid and hasCone)
      {
        ...fastweight,
        ruleCount: fastweight.ruleCount + 1,
        publishedRuleCount: fastweight.ruleCount + 1,
        lastRuleEpoch: fastweight.dredEpoch
      }
    else fastweight,
    oracle' = oracle,
    cowCache' = cowCache,
    ckpt' = ckpt,
    modeSel' = modeSel,
    adm' = adm
  }

  action cowCacheMissAction(k: int): bool = all {
    cowCache' = if (cowCache.cachedKeys.contains(k))
      {
        ...cowCache,
        totalAllocated: cowCache.totalAllocated + 1,
        totalDestroyed: cowCache.totalDestroyed + 1
      }
    else if (cowCache.cachedKeys.size() < cowCache.maxCap)
      {
        ...cowCache,
        cachedKeys: cowCache.cachedKeys.union(Set(k)),
        publishedKeys: cowCache.cachedKeys.union(Set(k)),
        totalAllocated: cowCache.totalAllocated + 1
      }
    else
      {
        ...cowCache,
        callerOwnedLive: cowCache.callerOwnedLive + 1,
        totalAllocated: cowCache.totalAllocated + 1
      },
    oracle' = oracle,
    fastweight' = fastweight,
    ckpt' = ckpt,
    modeSel' = modeSel,
    adm' = adm
  }

  action cowCacheDestroyOwnedAction = all {
    cowCache.callerOwnedLive > 0,
    cowCache' = {
      ...cowCache,
      callerOwnedLive: cowCache.callerOwnedLive - 1,
      totalDestroyed: cowCache.totalDestroyed + 1
    },
    oracle' = oracle,
    fastweight' = fastweight,
    ckpt' = ckpt,
    modeSel' = modeSel,
    adm' = adm
  }

  action checkpointValidateAction(cursorTok: int, targetToks: int, isReg: bool, isSym: bool, sz: int): bool = all {
    val domainOk = cursorTok >= 0 and targetToks >= 0 and cursorTok <= targetToks
    val fileOk = isReg and not(isSym) and sz <= MAX_FILE_BYTES
    ckpt' = if (domainOk and fileOk)
      { ...ckpt, lastAcceptedCursor: cursorTok, lastAcceptedTarget: targetToks }
    else if (not(domainOk))
      { ...ckpt, rejectedNegativeCount: ckpt.rejectedNegativeCount + 1 }
    else
      { ...ckpt, rejectedSymlinkOrOversizeCount: ckpt.rejectedSymlinkOrOversizeCount + 1 },
    oracle' = oracle,
    fastweight' = fastweight,
    cowCache' = cowCache,
    modeSel' = modeSel,
    adm' = adm
  }

  action kdtMutateAndSnapAction(captureSnap: bool, nextZeroUlp: bool): bool = all {
    ckpt' = if (captureSnap)
      {
        ...ckpt,
        snapGen: ckpt.tableGen,
        snapCustody: ckpt.tableCustody,
        snapAllZeroUlp: ckpt.allZeroUlp
      }
    else if (ckpt.tableCustody and not(nextZeroUlp))
      ckpt
    else
      {
        ...ckpt,
        tableGen: ckpt.tableGen + 1,
        allZeroUlp: ckpt.allZeroUlp and nextZeroUlp
      },
    oracle' = oracle,
    fastweight' = fastweight,
    cowCache' = cowCache,
    modeSel' = modeSel,
    adm' = adm
  }

  action modeSelectorStepAction(k: int, op: int, dtUs: int): bool = all {
    modeSel' = if (op == 0)
      { ...modeSel, activeEntries: modeSel.activeEntries.union(Set(k)) }
    else if (op == 1)
      { ...modeSel, activeEntries: modeSel.activeEntries.exclude(Set(k)) }
    else if (op == 2)
      { ...modeSel, activeEntries: Set(), holdRem: 0, modeSwitches: 0, totalSelectUs: 0 }
    else {
      val switched = (op == 3)
      val nextHold = if (switched) modeSel.holdMin else modeSel.holdRem
      val decHold = if (nextHold > 0) nextHold - 1 else 0
      {
        ...modeSel,
        holdRem: decHold,
        modeSwitches: if (switched) modeSel.modeSwitches + 1 else modeSel.modeSwitches,
        totalSelectUs: modeSel.totalSelectUs + dtUs
      }
    },
    oracle' = oracle,
    fastweight' = fastweight,
    cowCache' = cowCache,
    ckpt' = ckpt,
    adm' = adm
  }

  action admissionEnterExitAction = all {
    adm' = if (adm.lockDepth == 0) {
      val nextIn = adm.inFlightBig + 1
      val nextMax = if (nextIn > adm.maxInFlightBig) nextIn else adm.maxInFlightBig
      {
        ...adm,
        lockDepth: 1,
        inFlightBig: nextIn,
        maxInFlightBig: nextMax,
        serializedOps: adm.serializedOps + 1
      }
    } else {
      {
        ...adm,
        lockDepth: 0,
        inFlightBig: if (adm.inFlightBig > 0) adm.inFlightBig - 1 else 0
      }
    },
    oracle' = oracle,
    fastweight' = fastweight,
    cowCache' = cowCache,
    ckpt' = ckpt,
    modeSel' = modeSel
  }

  action seqBridgeObserverAction(op: int): bool = all {
    adm' = if (op == 0)
      { ...adm, tempSeq: adm.tempSeq + 1 }
    else if (op == 1)
      { ...adm, bridgePublished: true }
    else if (op == 2)
      if (adm.bridgeClosed) adm
      else { ...adm, bridgeClosed: true, closeWinners: adm.closeWinners + 1 }
    else if (op == 3)
      { ...adm, observerCount: adm.observerCount + 1, publishedObserverCount: adm.observerCount + 1 }
    else if (adm.observerCount > 0)
      { ...adm, observerCount: adm.observerCount - 1, publishedObserverCount: adm.observerCount - 1 }
    else adm,
    oracle' = oracle,
    fastweight' = fastweight,
    cowCache' = cowCache,
    ckpt' = ckpt,
    modeSel' = modeSel
  }

  action step = any {
    oracleBeginOpen,
    oracleEndOpen,
    oracleUnwindOrFinish,
    nondet ep = oneOf(Set(0, 1, 2, 3, 4))
    nondet b = oneOf(CONE_BITS)
    fastweightInvalidateAction(ep, b),
    nondet p = oneOf(Set(1, 2))
    nondet e = oneOf(Set(1, 2))
    nondet rv = oneOf(Set(true, false))
    nondet hc = oneOf(Set(true, false))
    fastweightDistillAction(p, e, rv, hc),
    nondet k = oneOf(KEYS)
    cowCacheMissAction(k),
    cowCacheDestroyOwnedAction,
    nondet cur = oneOf(Set(-1, 0, 16, 64))
    nondet tgt = oneOf(Set(0, 32, 64))
    nondet reg = oneOf(Set(true, false))
    nondet sym = oneOf(Set(true, false))
    nondet sz = oneOf(Set(128, 70000))
    checkpointValidateAction(cur, tgt, reg, sym, sz),
    nondet snap = oneOf(Set(true, false))
    nondet z = oneOf(Set(true, false))
    kdtMutateAndSnapAction(snap, z),
    nondet mk = oneOf(KEYS)
    nondet mop = oneOf(Set(0, 1, 2, 3, 4))
    nondet dt = oneOf(Set(0, 5, 25))
    modeSelectorStepAction(mk, mop, dt),
    admissionEnterExitAction,
    nondet aop = oneOf(Set(0, 1, 2, 3, 4))
    seqBridgeObserverAction(aop)
  }

  val invOracle =
    (oracle.published implies (oracle.compiled and oracle.publishEpoch >= 1)) and
    oracle.activeOpeners <= 1 and
    ((oracle.activeOpeners == 1) implies oracle.lockHeld)

  val invFastweight =
    fastweight.publishedRuleCount == fastweight.ruleCount and
    fastweight.lastRuleEpoch <= fastweight.dredEpoch and
    fastweight.dredEpoch >= 0

  val invCowCache =
    cowCache.cachedKeys.size() <= cowCache.maxCap and
    cowCache.publishedKeys == cowCache.cachedKeys and
    cowCache.cachedKeys.size() + cowCache.callerOwnedLive + cowCache.totalDestroyed == cowCache.totalAllocated

  val invCheckpoint =
    ckpt.lastAcceptedCursor >= 0 and
    ckpt.lastAcceptedTarget >= 0 and
    ckpt.lastAcceptedCursor <= ckpt.lastAcceptedTarget and
    (ckpt.tableCustody implies ckpt.allZeroUlp) and
    (ckpt.snapCustody implies ckpt.snapAllZeroUlp) and
    ckpt.snapGen <= ckpt.tableGen

  val invModeSelector =
    modeSel.holdRem >= 0 and
    modeSel.holdRem <= modeSel.holdMin and
    modeSel.totalSelectUs >= 0

  val invAdmission =
    adm.lockDepth <= 1 and
    adm.inFlightBig <= 1 and
    adm.maxInFlightBig <= 1 and
    adm.inFlightBig <= adm.maxInFlightBig and
    adm.closeWinners <= 1 and
    (adm.bridgeClosed implies adm.closeWinners == 1) and
    adm.publishedObserverCount == adm.observerCount

  val invAll =
    invOracle and invFastweight and invCowCache and
    invCheckpoint and invModeSelector and invAdmission

  run oracleAndFastweightTraceTest =
    init
      .then(oracleBeginOpen)
      .then(oracleEndOpen)
      .then(fastweightInvalidateAction(5, 2))
      .then(fastweightInvalidateAction(2, 1))
      .expect(fastweight.dredEpoch == 5 and fastweight.invConeBits == Set(1, 2))
      .then(fastweightDistillAction(1, 2, true, true))
      .expect(invAll and fastweight.lastRuleEpoch == 5)

  run cowCacheOverflowAndCleanupTest =
    init
      .then(cowCacheMissAction(1))
      .then(cowCacheMissAction(2))
      .then(cowCacheMissAction(3))
      .then(cowCacheMissAction(3))
      .then(cowCacheMissAction(4))
      .expect(cowCache.cachedKeys.size() == 3 and cowCache.callerOwnedLive == 1)
      .then(cowCacheDestroyOwnedAction)
      .expect(invAll and cowCache.callerOwnedLive == 0 and cowCache.totalDestroyed == 2)

  run checkpointAdmissionCloseTest =
    init
      .then(checkpointValidateAction(-5, 64, true, false, 128))
      .then(checkpointValidateAction(16, 64, true, true, 128))
      .then(checkpointValidateAction(16, 64, true, false, 128))
      .then(admissionEnterExitAction)
      .then(admissionEnterExitAction)
      .then(seqBridgeObserverAction(2))
      .then(seqBridgeObserverAction(2))
      .expect(invAll and ckpt.lastAcceptedCursor == 16 and adm.closeWinners == 1 and adm.inFlightBig == 0)
}
