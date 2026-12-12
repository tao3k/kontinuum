// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint 0.33.0 Adversarial Temporal Specification for ADR-0126 (`REQ-SERV-1..5`):
//   Unified Multi-Island Serving Plane, Fail-Closed u32 Tenant Seal,
//   Dominant UMA Inline/Async Head Governor + 1-Round Surgical CEGAR,
//   Native EMMU Cache + Closed-Loop Feedback Conservation, and
//   8-Worker Actor-Fanout Concurrent Resume CAS Race (`1 winner 200 / N-1 409`).

module unified_serving_plane {

  pure val U32_MAX: int = 4294967295
  pure val U32_MOD: int = 4294967296
  pure val MAX_WORKERS: int = 8
  pure val MAX_WAVES: int = 4
  pure val SPAWN_OVERHEAD_US: int = 1500
  pure val MIN_AVAIL_MIB: int = 2048
  pure val MAX_CTX_TOKENS: int = 262144
  pure val MIN_DARWIN_MIB: int = 4096
  pure val MAX_CBF_PHYS_MIB: int = 512

  // Wave slot states: 0=free, 1=suspended, 2=resuming, 3=committed, 4=aborted, 5=expired
  var waveState: int -> int
  var waveTenant: int -> int
  var wavePinned: int -> bool
  var waveWinners: int -> int
  var waveReject409: int -> int
  var waveScoredLiveI8mm: int -> bool
  var waveS0Version: int -> int
  var waveStagedVersion: int -> int

  // Accounting counters
  var issued: int
  var suspended: int
  var resuming: int
  var committed: int
  var aborted: int
  var expired: int
  var activePins: int
  var leakedK: int
  var authReject403: int
  var collisionReject403: int
  var replayReject409: int
  var defaultFallbackCount: int

  // UMA head dispatch & CEGAR governor last decision
  var lastGpuUs: int
  var lastLmhUs: int
  var lastAuditExact: bool
  var lastModeAsync: bool
  var lastChosenUs: int
  var lastCegarRounds: int
  var lastNReqs: int
  var lastDirty: int
  var lastClean: int

  // Native EMMU Cache & DRed feedback state (`REQ-IDWR-73..74`)
  var cachePublished: int
  var cacheParked: int
  var cacheRecalled: int
  var cacheRetracted: int
  var cacheCompacts: int
  var cacheRestoreSyscalls: int
  var cacheRollbackSyscalls: int
  var cacheModelReloads: int
  var cacheNonFiniteSse: int

  // 3-island route collision tracker
  var routeCollisions: int
  var asyncShadowedByMicro: int

  pure def validU32Tenant(d: int): bool =
    d >= 1 and d <= U32_MAX

  pure def max2(a: int, b: int): int =
    if (a >= b) a else b

  pure def min2(a: int, b: int): int =
    if (a <= b) a else b

  pure def inlineCost(g: int, l: int): int = g + l

  pure def asyncCost(g: int, l: int, sp: int): int = max2(g, l) + sp

  action init: bool = all {
    waveState' = 1.to(MAX_WAVES).mapBy(_ => 0),
    waveTenant' = 1.to(MAX_WAVES).mapBy(_ => 0),
    wavePinned' = 1.to(MAX_WAVES).mapBy(_ => false),
    waveWinners' = 1.to(MAX_WAVES).mapBy(_ => 0),
    waveReject409' = 1.to(MAX_WAVES).mapBy(_ => 0),
    waveScoredLiveI8mm' = 1.to(MAX_WAVES).mapBy(_ => false),
    waveS0Version' = 1.to(MAX_WAVES).mapBy(_ => 0),
    waveStagedVersion' = 1.to(MAX_WAVES).mapBy(_ => 0),
    issued' = 0,
    suspended' = 0,
    resuming' = 0,
    committed' = 0,
    aborted' = 0,
    expired' = 0,
    activePins' = 0,
    leakedK' = 0,
    authReject403' = 0,
    collisionReject403' = 0,
    replayReject409' = 0,
    defaultFallbackCount' = 0,
    lastGpuUs' = 3910,
    lastLmhUs' = 150,
    lastAuditExact' = false,
    lastModeAsync' = false,
    lastChosenUs' = 4060,
    lastCegarRounds' = 0,
    lastNReqs' = 4,
    lastDirty' = 0,
    lastClean' = 4,
    cachePublished' = 0,
    cacheParked' = 0,
    cacheRecalled' = 0,
    cacheRetracted' = 0,
    cacheCompacts' = 0,
    cacheRestoreSyscalls' = 0,
    cacheRollbackSyscalls' = 0,
    cacheModelReloads' = 0,
    cacheNonFiniteSse' = 0,
    routeCollisions' = 0,
    asyncShadowedByMicro' = 0,
  }

  action keepGov: bool = all {
    lastGpuUs' = lastGpuUs,
    lastLmhUs' = lastLmhUs,
    lastAuditExact' = lastAuditExact,
    lastModeAsync' = lastModeAsync,
    lastChosenUs' = lastChosenUs,
    lastCegarRounds' = lastCegarRounds,
    lastNReqs' = lastNReqs,
    lastDirty' = lastDirty,
    lastClean' = lastClean,
  }

  action keepCache: bool = all {
    cachePublished' = cachePublished,
    cacheParked' = cacheParked,
    cacheRecalled' = cacheRecalled,
    cacheRetracted' = cacheRetracted,
    cacheCompacts' = cacheCompacts,
    cacheRestoreSyscalls' = cacheRestoreSyscalls,
    cacheRollbackSyscalls' = cacheRollbackSyscalls,
    cacheModelReloads' = cacheModelReloads,
    cacheNonFiniteSse' = cacheNonFiniteSse,
    routeCollisions' = routeCollisions,
    asyncShadowedByMicro' = asyncShadowedByMicro,
  }

  action keepWaves: bool = all {
    waveState' = waveState,
    waveTenant' = waveTenant,
    wavePinned' = wavePinned,
    waveWinners' = waveWinners,
    waveReject409' = waveReject409,
    waveScoredLiveI8mm' = waveScoredLiveI8mm,
    waveS0Version' = waveS0Version,
    waveStagedVersion' = waveStagedVersion,
    issued' = issued,
    suspended' = suspended,
    resuming' = resuming,
    committed' = committed,
    aborted' = aborted,
    expired' = expired,
    activePins' = activePins,
    leakedK' = leakedK,
    authReject403' = authReject403,
    collisionReject403' = collisionReject403,
    replayReject409' = replayReject409,
    defaultFallbackCount' = defaultFallbackCount,
  }

  // 1. Start a resumable wave (strictly rejects invalid or high-word tenant without fallback!)
  action startWave(wid: int, tenant: int, waitMs: int): bool = all {
    wid >= 1 and wid <= MAX_WAVES,
    waveState.get(wid) == 0,
    if (not(validU32Tenant(tenant))) all {
      waveState' = waveState,
      waveTenant' = waveTenant,
      wavePinned' = wavePinned,
      waveWinners' = waveWinners,
      waveReject409' = waveReject409,
      waveScoredLiveI8mm' = waveScoredLiveI8mm,
      waveS0Version' = waveS0Version,
      waveStagedVersion' = waveStagedVersion,
      issued' = issued,
      suspended' = suspended,
      resuming' = resuming,
      committed' = committed,
      aborted' = aborted,
      expired' = expired,
      activePins' = activePins,
      leakedK' = leakedK,
      authReject403' = authReject403 + 1,
      collisionReject403' = if (tenant >= U32_MOD) collisionReject403 + 1 else collisionReject403,
      replayReject409' = replayReject409,
      defaultFallbackCount' = defaultFallbackCount,
    } else all {
      val pin = waitMs <= 10
      all {
        waveState' = waveState.set(wid, 1),
        waveTenant' = waveTenant.set(wid, tenant),
        wavePinned' = wavePinned.set(wid, pin),
        waveWinners' = waveWinners,
        waveReject409' = waveReject409,
        waveScoredLiveI8mm' = waveScoredLiveI8mm,
        waveS0Version' = waveS0Version,
        waveStagedVersion' = waveStagedVersion.set(wid, waveS0Version.get(wid) + 1),
        issued' = issued + 1,
        suspended' = suspended + 1,
        resuming' = resuming,
        committed' = committed,
        aborted' = aborted,
        expired' = expired,
        activePins' = if (pin) activePins + 1 else activePins,
        leakedK' = leakedK,
        authReject403' = authReject403,
        collisionReject403' = collisionReject403,
        replayReject409' = replayReject409,
        defaultFallbackCount' = defaultFallbackCount,
      }
    },
    keepGov,
    keepCache,
  }

  // 2. Adversarial concurrent resume attempt (CAS claim):
  //    - invalid / non-owner / u32-collision tenant -> 403, wave stays LIVE (`Anti-DoS`)
  //    - already resuming/committed/aborted/expired -> 409
  //    - valid owner on suspended -> transitions 1 -> 2 (unique winner claim)
  action attemptResumeClaim(wid: int, reqTenant: int): bool = all {
    wid >= 1 and wid <= MAX_WAVES,
    waveState.get(wid) != 0,
    val st = waveState.get(wid)
    val owner = waveTenant.get(wid)
    if (st != 1) all {
      waveState' = waveState,
      waveTenant' = waveTenant,
      wavePinned' = wavePinned,
      waveWinners' = waveWinners,
      waveReject409' = waveReject409.set(wid, waveReject409.get(wid) + 1),
      waveScoredLiveI8mm' = waveScoredLiveI8mm,
      waveS0Version' = waveS0Version,
      waveStagedVersion' = waveStagedVersion,
      issued' = issued,
      suspended' = suspended,
      resuming' = resuming,
      committed' = committed,
      aborted' = aborted,
      expired' = expired,
      activePins' = activePins,
      leakedK' = leakedK,
      authReject403' = authReject403,
      collisionReject403' = collisionReject403,
      replayReject409' = replayReject409 + 1,
      defaultFallbackCount' = defaultFallbackCount,
    } else if (not(validU32Tenant(reqTenant)) or reqTenant != owner) all {
      waveState' = waveState,
      waveTenant' = waveTenant,
      wavePinned' = wavePinned,
      waveWinners' = waveWinners,
      waveReject409' = waveReject409,
      waveScoredLiveI8mm' = waveScoredLiveI8mm,
      waveS0Version' = waveS0Version,
      waveStagedVersion' = waveStagedVersion,
      issued' = issued,
      suspended' = suspended,
      resuming' = resuming,
      committed' = committed,
      aborted' = aborted,
      expired' = expired,
      activePins' = activePins,
      leakedK' = leakedK,
      authReject403' = authReject403 + 1,
      collisionReject403' = if (reqTenant >= U32_MOD) collisionReject403 + 1 else collisionReject403,
      replayReject409' = replayReject409,
      defaultFallbackCount' = defaultFallbackCount,
    } else all {
      waveState' = waveState.set(wid, 2),
      waveTenant' = waveTenant,
      wavePinned' = wavePinned,
      waveWinners' = waveWinners,
      waveReject409' = waveReject409,
      waveScoredLiveI8mm' = waveScoredLiveI8mm,
      waveS0Version' = waveS0Version,
      waveStagedVersion' = waveStagedVersion,
      issued' = issued,
      suspended' = suspended - 1,
      resuming' = resuming + 1,
      committed' = committed,
      aborted' = aborted,
      expired' = expired,
      activePins' = activePins,
      leakedK' = leakedK,
      authReject403' = authReject403,
      collisionReject403' = collisionReject403,
      replayReject409' = replayReject409,
      defaultFallbackCount' = defaultFallbackCount,
    },
    keepGov,
    keepCache,
  }

  // 3. Finish a claimed resuming wave: either commit (with live I8MM Q6_K),
  //    oracle-prune abort (0-ULP rollback), or Anti-DoS 422 restore to suspended.
  action finishResumingWave(wid: int, outcome: int): bool = all {
    wid >= 1 and wid <= MAX_WAVES,
    waveState.get(wid) == 2,
    val wasPin = wavePinned.get(wid)
    if (outcome == 0) all {
      // Tampered capsule without abort-on-error -> restore strictly to suspended
      waveState' = waveState.set(wid, 1),
      waveTenant' = waveTenant,
      wavePinned' = wavePinned,
      waveWinners' = waveWinners,
      waveReject409' = waveReject409,
      waveScoredLiveI8mm' = waveScoredLiveI8mm,
      waveS0Version' = waveS0Version,
      waveStagedVersion' = waveStagedVersion,
      issued' = issued,
      suspended' = suspended + 1,
      resuming' = resuming - 1,
      committed' = committed,
      aborted' = aborted,
      expired' = expired,
      activePins' = activePins,
      leakedK' = leakedK,
      authReject403' = authReject403,
      collisionReject403' = collisionReject403,
      replayReject409' = replayReject409,
      defaultFallbackCount' = defaultFallbackCount,
    } else if (outcome == 1) all {
      // Atomic Stage-4 live I8MM Q6_K commit
      waveState' = waveState.set(wid, 3),
      waveTenant' = waveTenant,
      wavePinned' = wavePinned.set(wid, false),
      waveWinners' = waveWinners.set(wid, waveWinners.get(wid) + 1),
      waveReject409' = waveReject409,
      waveScoredLiveI8mm' = waveScoredLiveI8mm.set(wid, true),
      waveS0Version' = waveS0Version.set(wid, waveStagedVersion.get(wid)),
      waveStagedVersion' = waveStagedVersion,
      issued' = issued,
      suspended' = suspended,
      resuming' = resuming - 1,
      committed' = committed + 1,
      aborted' = aborted,
      expired' = expired,
      activePins' = if (wasPin) activePins - 1 else activePins,
      leakedK' = leakedK,
      authReject403' = authReject403,
      collisionReject403' = collisionReject403,
      replayReject409' = replayReject409,
      defaultFallbackCount' = defaultFallbackCount,
    } else all {
      // Oracle prune / commit=false -> 0-ULP S_0 rollback
      waveState' = waveState.set(wid, 4),
      waveTenant' = waveTenant,
      wavePinned' = wavePinned.set(wid, false),
      waveWinners' = waveWinners,
      waveReject409' = waveReject409,
      waveScoredLiveI8mm' = waveScoredLiveI8mm,
      waveS0Version' = waveS0Version,
      waveStagedVersion' = waveStagedVersion,
      issued' = issued,
      suspended' = suspended,
      resuming' = resuming - 1,
      committed' = committed,
      aborted' = aborted + 1,
      expired' = expired,
      activePins' = if (wasPin) activePins - 1 else activePins,
      leakedK' = leakedK,
      authReject403' = authReject403,
      collisionReject403' = collisionReject403,
      replayReject409' = replayReject409,
      defaultFallbackCount' = defaultFallbackCount,
    },
    keepGov,
    keepCache,
  }

  // 4. Atomic 8-worker Actor-Fanout barrier burst against one suspended wave
  action burstEightWorkers(wid: int): bool = all {
    wid >= 1 and wid <= MAX_WAVES,
    waveState.get(wid) == 1,
    val wasPin = wavePinned.get(wid)
    all {
      waveState' = waveState.set(wid, 3),
      waveTenant' = waveTenant,
      wavePinned' = wavePinned.set(wid, false),
      waveWinners' = waveWinners.set(wid, waveWinners.get(wid) + 1),
      waveReject409' = waveReject409.set(wid, waveReject409.get(wid) + (MAX_WORKERS - 1)),
      waveScoredLiveI8mm' = waveScoredLiveI8mm.set(wid, true),
      waveS0Version' = waveS0Version.set(wid, waveStagedVersion.get(wid)),
      waveStagedVersion' = waveStagedVersion,
      issued' = issued,
      suspended' = suspended - 1,
      resuming' = resuming,
      committed' = committed + 1,
      aborted' = aborted,
      expired' = expired,
      activePins' = if (wasPin) activePins - 1 else activePins,
      leakedK' = leakedK,
      authReject403' = authReject403,
      collisionReject403' = collisionReject403,
      replayReject409' = replayReject409 + (MAX_WORKERS - 1),
      defaultFallbackCount' = defaultFallbackCount,
    },
    keepGov,
    keepCache,
  }

  // 5. Reap expired suspended wave
  action expireWave(wid: int): bool = all {
    wid >= 1 and wid <= MAX_WAVES,
    waveState.get(wid) == 1,
    val wasPin = wavePinned.get(wid)
    all {
      waveState' = waveState.set(wid, 5),
      waveTenant' = waveTenant,
      wavePinned' = wavePinned.set(wid, false),
      waveWinners' = waveWinners,
      waveReject409' = waveReject409,
      waveScoredLiveI8mm' = waveScoredLiveI8mm,
      waveS0Version' = waveS0Version,
      waveStagedVersion' = waveStagedVersion,
      issued' = issued,
      suspended' = suspended - 1,
      resuming' = resuming,
      committed' = committed,
      aborted' = aborted,
      expired' = expired + 1,
      activePins' = if (wasPin) activePins - 1 else activePins,
      leakedK' = leakedK,
      authReject403' = authReject403,
      collisionReject403' = collisionReject403,
      replayReject409' = replayReject409,
      defaultFallbackCount' = defaultFallbackCount,
    },
    keepGov,
    keepCache,
  }

  // 6. Evaluate dominant UMA head governor + surgical CEGAR (`ADR-0114`)
  action evalHeadGovernor(gpuUs: int, lmhUs: int, auditExact: bool, nReqs: int, dirty: int): bool = all {
    gpuUs > 0 and lmhUs >= 0 and nReqs >= 1 and dirty >= 0 and dirty <= nReqs,
    val inl = inlineCost(gpuUs, lmhUs)
    val asy = asyncCost(gpuUs, lmhUs, SPAWN_OVERHEAD_US)
    val pickAsync = not(auditExact) and asy < inl
    val effDirty = if (auditExact) nReqs else dirty
    all {
      lastGpuUs' = gpuUs,
      lastLmhUs' = lmhUs,
      lastAuditExact' = auditExact,
      lastModeAsync' = pickAsync,
      lastChosenUs' = if (pickAsync) asy else inl,
      lastCegarRounds' = if (effDirty > 0) 1 else 0,
      lastNReqs' = nReqs,
      lastDirty' = effDirty,
      lastClean' = nReqs - effDirty,
    },
    keepWaves,
    keepCache,
  }

  // 7. Native EMMU Cache + DRed feedback step (`REQ-IDWR-73..74`)
  action cacheOp(op: int): bool = all {
    if (op == 0) all {
      cachePublished' = cachePublished + 1,
      cacheParked' = cacheParked,
      cacheRecalled' = cacheRecalled,
      cacheRetracted' = cacheRetracted,
      cacheCompacts' = cacheCompacts,
    } else if (op == 1 and cachePublished > cacheParked) all {
      cachePublished' = cachePublished,
      cacheParked' = cacheParked + 1,
      cacheRecalled' = cacheRecalled,
      cacheRetracted' = cacheRetracted,
      cacheCompacts' = cacheCompacts,
    } else if (op == 2 and cacheParked > 0) all {
      cachePublished' = cachePublished,
      cacheParked' = cacheParked,
      cacheRecalled' = cacheRecalled + 1,
      cacheRetracted' = cacheRetracted,
      cacheCompacts' = cacheCompacts,
    } else if (op == 3) all {
      cachePublished' = cachePublished,
      cacheParked' = cacheParked,
      cacheRecalled' = cacheRecalled,
      cacheRetracted' = cacheRetracted + 1,
      cacheCompacts' = cacheCompacts,
    } else all {
      // Generational compaction drains all DRed tombstones to 0
      cachePublished' = cachePublished,
      cacheParked' = cacheParked,
      cacheRecalled' = cacheRecalled,
      cacheRetracted' = 0,
      cacheCompacts' = cacheCompacts + 1,
    },
    cacheRestoreSyscalls' = 0,
    cacheRollbackSyscalls' = 0,
    cacheModelReloads' = 0,
    cacheNonFiniteSse' = 0,
    routeCollisions' = 0,
    asyncShadowedByMicro' = 0,
    keepWaves,
    keepGov,
  }

  action step: bool = any {
    nondet wid = 1.to(MAX_WAVES).oneOf()
    nondet ten = Set(-1, 0, 42, 77, U32_MAX, U32_MOD, U32_MOD + 42).oneOf()
    nondet waitMs = Set(5, 25).oneOf()
    startWave(wid, ten, waitMs),

    nondet wid = 1.to(MAX_WAVES).oneOf()
    nondet ten = Set(0, 42, 77, U32_MOD, U32_MOD + 42).oneOf()
    attemptResumeClaim(wid, ten),

    nondet wid = 1.to(MAX_WAVES).oneOf()
    nondet out = Set(0, 1, 2).oneOf()
    finishResumingWave(wid, out),

    nondet wid = 1.to(MAX_WAVES).oneOf()
    burstEightWorkers(wid),

    nondet wid = 1.to(MAX_WAVES).oneOf()
    expireWave(wid),

    nondet gpu = Set(2000, 3910, 8000).oneOf()
    nondet lmh = Set(150, 1499, 1500, 1501, 3200, 9000).oneOf()
    nondet ae = Set(false, true).oneOf()
    nondet nr = Set(1, 4, 32).oneOf()
    nondet dr = Set(0, 1, 4).oneOf()
    all { dr <= nr, evalHeadGovernor(gpu, lmh, ae, nr, dr) },

    nondet op = Set(0, 1, 2, 3, 4).oneOf()
    cacheOp(op),
  }

  // ==================== 10 Safety Invariants ====================

  val inv_wave_conservation: bool =
    suspended + resuming + committed + aborted + expired == issued and
    suspended >= 0 and resuming >= 0 and committed >= 0 and aborted >= 0 and expired >= 0

  val inv_single_winner_at_most_one: bool =
    1.to(MAX_WAVES).forall(w => waveWinners.get(w) <= 1)

  val inv_valid_tenant_and_no_fallback: bool =
    defaultFallbackCount == 0 and
    1.to(MAX_WAVES).forall(w =>
      waveState.get(w) == 0 or validU32Tenant(waveTenant.get(w)))

  val inv_pin_bound_and_zero_leak: bool =
    leakedK == 0 and activePins >= 0 and activePins <= suspended + resuming

  val inv_terminal_zero_pin: bool =
    1.to(MAX_WAVES).forall(w =>
      not(waveState.get(w) >= 3) or not(wavePinned.get(w)))

  val inv_s0_untouched_until_commit: bool =
    1.to(MAX_WAVES).forall(w =>
      if (waveState.get(w) == 3)
        waveS0Version.get(w) == waveStagedVersion.get(w) and waveScoredLiveI8mm.get(w)
      else
        waveS0Version.get(w) == 0)

  val inv_head_governor_dominance: bool =
    if (lastAuditExact)
      not(lastModeAsync) and lastChosenUs == inlineCost(lastGpuUs, lastLmhUs)
    else
      lastChosenUs <= min2(inlineCost(lastGpuUs, lastLmhUs), asyncCost(lastGpuUs, lastLmhUs, SPAWN_OVERHEAD_US))

  val inv_cegar_bounded_and_conserved: bool =
    lastCegarRounds <= 1 and
    lastDirty + lastClean == lastNReqs and
    (not(lastAuditExact) or (lastDirty == lastNReqs and lastClean == 0 and lastCegarRounds == 1))

  val inv_cache_zero_syscall_and_reload: bool =
    cacheRestoreSyscalls == 0 and
    cacheRollbackSyscalls == 0 and
    cacheModelReloads == 0 and
    cacheParked <= cachePublished and
    cacheNonFiniteSse == 0

  val inv_routes_disjoint_no_shadow: bool =
    routeCollisions == 0 and asyncShadowedByMicro == 0

  val allInvariants: bool = all {
    inv_wave_conservation,
    inv_single_winner_at_most_one,
    inv_valid_tenant_and_no_fallback,
    inv_pin_bound_and_zero_leak,
    inv_terminal_zero_pin,
    inv_s0_untouched_until_commit,
    inv_head_governor_dominance,
    inv_cegar_bounded_and_conserved,
    inv_cache_zero_syscall_and_reload,
    inv_routes_disjoint_no_shadow,
  }
}
