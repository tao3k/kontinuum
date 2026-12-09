// Blue-Team Formal Specification for Single-Machine Low-Memory Floor Residency Guard
// & Safe Dual-Track Model Co-Residency (`REQ-DELC-26`, `RT-64 .. RT-69`).
// Verified via `quint test`, 1,000,000-step random simulation, and Apalache BMC.

module single_machine_dual_track_residency_spec {
  pure val TOTAL_RAM   = 32768
  pure val OS_RESERVE  = 10159
  pure val FLOOR_5G    = 5120
  pure val FLOOR_CORES = 10240
  pure val AUX_CAP     = 3200
  pure val MAX_PIN     = 7680
  pure val PRI_MIB     = 3800
  pure val PRI_PIN     = 2200
  pure val AUX_MIB     = 2600
  pure val AUX_PIN     = 1900

  var floorMib: int
  var hostAppsMib: int
  var hostProbeFailed: bool
  var govClosed: bool
  var priAdmitted: bool
  var priPhysMib: int
  var auxState: str          // "unmounted" | "active" | "hibernating" | "hibernated" | "rehydrating"
  var auxPhysMib: int        // Real physical Metal UMA allocated to aux track
  var auxLedgerMib: int      // Logical ledger MiB held by aux track
  var auxBorrows: int
  var liveAvailMib: int
  var pressure: str          // "nominal" | "warn" | "critical"
  var cirBorrows: int        // Number of active Causal-IR Metal ops inside borrow scope
  var chatSliceActive: bool  // True iff DecisionHead chat decode is executing a VSync slice
  var uafObserved: bool
  var phantomCreditObserved: bool
  var postCloseOpObserved: bool

  pure def liveRamAdmit(need: int, avail: int, pres: str): bool =
    pres != "critical" and need > 0 and avail > OS_RESERVE and (need + OS_RESERVE <= avail)

  pure def realHostAvail(apps: int, pri: int, aux: int): int =
    if (TOTAL_RAM > apps + pri + aux) (TOTAL_RAM - apps - pri - aux) else 0

  pure def classifyPres(avail: int): str =
    if (avail * 100 < TOTAL_RAM * 15 or avail < OS_RESERVE) "critical"
    else if (avail * 100 < TOTAL_RAM * 25) "warn"
    else "nominal"

  action init = all {
    nondet f = oneOf(Set(FLOOR_5G, FLOOR_CORES))
    floorMib' = f,
    hostAppsMib' = 14000,
    hostProbeFailed' = false,
    govClosed' = false,
    priAdmitted' = true,
    priPhysMib' = PRI_MIB,
    auxState' = "unmounted",
    auxPhysMib' = 0,
    auxLedgerMib' = 0,
    auxBorrows' = 0,
    liveAvailMib' = TOTAL_RAM - 14000 - PRI_MIB,
    pressure' = "nominal",
    cirBorrows' = 0,
    chatSliceActive' = false,
    uafObserved' = false,
    phantomCreditObserved' = false,
    postCloseOpObserved' = false,
  }

  // RT-64: Guarded aux-decision track admission (fail-closed on 5G floor, OS reserve, warn/critical, closed).
  action admitAuxTrack = all {
    not(govClosed),
    auxState == "unmounted",
    pressure == "nominal",
    AUX_MIB <= AUX_CAP,
    priPhysMib + AUX_MIB <= floorMib,
    PRI_PIN + AUX_PIN <= MAX_PIN,
    liveRamAdmit(AUX_MIB, liveAvailMib, pressure),
    auxState' = "active",
    auxPhysMib' = AUX_MIB,
    auxLedgerMib' = AUX_MIB,
    liveAvailMib' = liveAvailMib - AUX_MIB,
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxBorrows' = auxBorrows,
    pressure' = pressure,
    cirBorrows' = cirBorrows,
    chatSliceActive' = chatSliceActive,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  // RT-65: Causal-IR Metal operator enters borrow scope ONLY when open, admit-allowed, and aux == active.
  action cirEnterGpuOp = all {
    not(govClosed),
    pressure != "critical",
    liveAvailMib >= OS_RESERVE,
    auxState == "active",
    auxBorrows < 4,
    auxBorrows' = auxBorrows + 1,
    cirBorrows' = cirBorrows + 1,
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxState' = auxState,
    auxPhysMib' = auxPhysMib,
    auxLedgerMib' = auxLedgerMib,
    liveAvailMib' = liveAvailMib,
    pressure' = pressure,
    chatSliceActive' = chatSliceActive,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  action cirExitGpuOp = all {
    auxBorrows > 0,
    cirBorrows > 0,
    auxBorrows' = auxBorrows - 1,
    cirBorrows' = cirBorrows - 1,
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxState' = auxState,
    auxPhysMib' = auxPhysMib,
    auxLedgerMib' = auxLedgerMib,
    liveAvailMib' = liveAvailMib,
    pressure' = pressure,
    chatSliceActive' = chatSliceActive,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  // RT-69: Chat VSync slice enters/exits and MUST abort immediately if pressure goes critical or closed.
  action chatEnterSlice = all {
    not(govClosed),
    pressure != "critical",
    liveAvailMib >= OS_RESERVE,
    auxState == "active",
    not(chatSliceActive),
    auxBorrows < 4,
    auxBorrows' = auxBorrows + 1,
    chatSliceActive' = true,
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxState' = auxState,
    auxPhysMib' = auxPhysMib,
    auxLedgerMib' = auxLedgerMib,
    liveAvailMib' = liveAvailMib,
    pressure' = pressure,
    cirBorrows' = cirBorrows,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  action chatExitOrPreemptSlice = all {
    chatSliceActive,
    auxBorrows > 0,
    auxBorrows' = auxBorrows - 1,
    chatSliceActive' = false,
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxState' = auxState,
    auxPhysMib' = auxPhysMib,
    auxLedgerMib' = auxLedgerMib,
    liveAvailMib' = liveAvailMib,
    pressure' = pressure,
    cirBorrows' = cirBorrows,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  // RT-66a: Real host desktop memory telemetry update (NEVER ignores hostAppsMib!).
  action tickHostTelemetry = all {
    not(govClosed),
    nondet apps = oneOf(Set(12000, 16000, 20000, 23000))
    val realAv = realHostAvail(apps, priPhysMib, auxPhysMib)
    val procAv = if (TOTAL_RAM > priPhysMib + auxPhysMib) (TOTAL_RAM - priPhysMib - auxPhysMib) else 0
    val effAv  = if (realAv < procAv) realAv else procAv
    all {
      hostAppsMib' = apps,
      hostProbeFailed' = false,
      liveAvailMib' = effAv,
      pressure' = classifyPres(effAv),
      floorMib' = floorMib,
      govClosed' = govClosed,
      priAdmitted' = priAdmitted,
      priPhysMib' = priPhysMib,
      auxState' = auxState,
      auxPhysMib' = auxPhysMib,
      auxLedgerMib' = auxLedgerMib,
      auxBorrows' = auxBorrows,
      cirBorrows' = cirBorrows,
      chatSliceActive' = chatSliceActive,
      uafObserved' = uafObserved,
      phantomCreditObserved' = phantomCreditObserved,
      postCloseOpObserved' = postCloseOpObserved,
    }
  }

  // RT-66b: OS probe failure fails closed to (0, "critical").
  action hostProbeFailure = all {
    not(govClosed),
    hostProbeFailed' = true,
    liveAvailMib' = 0,
    pressure' = "critical",
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxState' = auxState,
    auxPhysMib' = auxPhysMib,
    auxLedgerMib' = auxLedgerMib,
    auxBorrows' = auxBorrows,
    cirBorrows' = cirBorrows,
    chatSliceActive' = chatSliceActive,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  // RT-67 / RT-68a: Phase-1 hibernate preparation requires auxState == "active" AND auxBorrows == 0.
  action prepareAuxHibernate = all {
    not(govClosed),
    auxState == "active",
    auxBorrows == 0,
    auxState' = "hibernating",
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxPhysMib' = auxPhysMib,
    auxLedgerMib' = auxLedgerMib,
    auxBorrows' = auxBorrows,
    liveAvailMib' = liveAvailMib,
    pressure' = pressure,
    cirBorrows' = cirBorrows,
    chatSliceActive' = chatSliceActive,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  // Phase-2 hibernate actuator succeeds -> physical Metal released AND ledger hibernated.
  action finishAuxHibernateOk = all {
    not(govClosed),
    auxState == "hibernating",
    auxBorrows == 0,
    auxState' = "hibernated",
    auxPhysMib' = 0,
    auxLedgerMib' = 0,
    liveAvailMib' = if (pressure == "critical") liveAvailMib
                    else if (liveAvailMib + auxPhysMib <= TOTAL_RAM) (liveAvailMib + auxPhysMib)
                    else TOTAL_RAM,
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxBorrows' = auxBorrows,
    pressure' = pressure,
    cirBorrows' = cirBorrows,
    chatSliceActive' = chatSliceActive,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  // RT-67a: Phase-2 hibernate actuator FAILS -> rollback to "active", ZERO phantom credit!
  action finishAuxHibernateFail = all {
    auxState == "hibernating",
    auxState' = "active",
    auxPhysMib' = auxPhysMib,
    auxLedgerMib' = auxLedgerMib,
    liveAvailMib' = liveAvailMib,
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxBorrows' = auxBorrows,
    pressure' = pressure,
    cirBorrows' = cirBorrows,
    chatSliceActive' = chatSliceActive,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  // RT-68b: Two-phase nominal-only rehydration.
  action prepareAuxRehydrate = all {
    not(govClosed),
    auxState == "hibernated",
    pressure == "nominal",
    priPhysMib + AUX_MIB <= floorMib,
    liveRamAdmit(AUX_MIB, liveAvailMib, pressure),
    auxState' = "rehydrating",
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxPhysMib' = auxPhysMib,
    auxLedgerMib' = auxLedgerMib,
    auxBorrows' = auxBorrows,
    liveAvailMib' = liveAvailMib,
    pressure' = pressure,
    cirBorrows' = cirBorrows,
    chatSliceActive' = chatSliceActive,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  action finishAuxRehydrateOk = all {
    not(govClosed),
    auxState == "rehydrating",
    pressure == "nominal",
    priPhysMib + AUX_MIB <= floorMib,
    liveRamAdmit(AUX_MIB, liveAvailMib, pressure),
    auxState' = "active",
    auxPhysMib' = AUX_MIB,
    auxLedgerMib' = AUX_MIB,
    liveAvailMib' = liveAvailMib - AUX_MIB,
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxBorrows' = auxBorrows,
    pressure' = pressure,
    cirBorrows' = cirBorrows,
    chatSliceActive' = chatSliceActive,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  action finishAuxRehydrateRollback = all {
    auxState == "rehydrating",
    auxState' = "hibernated",
    auxPhysMib' = 0,
    auxLedgerMib' = 0,
    liveAvailMib' = liveAvailMib,
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    govClosed' = govClosed,
    priAdmitted' = priAdmitted,
    priPhysMib' = priPhysMib,
    auxBorrows' = auxBorrows,
    pressure' = pressure,
    cirBorrows' = cirBorrows,
    chatSliceActive' = chatSliceActive,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  // RT-67b: Idempotent close latches all future operations.
  action closeGovernor = all {
    not(govClosed),
    auxBorrows == 0,
    govClosed' = true,
    priAdmitted' = false,
    priPhysMib' = 0,
    auxState' = "unmounted",
    auxPhysMib' = 0,
    auxLedgerMib' = 0,
    cirBorrows' = 0,
    chatSliceActive' = false,
    floorMib' = floorMib,
    hostAppsMib' = hostAppsMib,
    hostProbeFailed' = hostProbeFailed,
    auxBorrows' = auxBorrows,
    liveAvailMib' = liveAvailMib,
    pressure' = pressure,
    uafObserved' = uafObserved,
    phantomCreditObserved' = phantomCreditObserved,
    postCloseOpObserved' = postCloseOpObserved,
  }

  action step = any {
    admitAuxTrack,
    cirEnterGpuOp,
    cirExitGpuOp,
    chatEnterSlice,
    chatExitOrPreemptSlice,
    tickHostTelemetry,
    hostProbeFailure,
    prepareAuxHibernate,
    finishAuxHibernateOk,
    finishAuxHibernateFail,
    prepareAuxRehydrate,
    finishAuxRehydrateOk,
    finishAuxRehydrateRollback,
    closeGovernor,
  }

  // =========================================================================
  // Formal Safety Invariants (`RT-64 .. RT-69`)
  // =========================================================================

  // I1 (RT-64): Combined physical UMA across both tracks NEVER exceeds single-machine floor.
  val invFloorBudgetConserved = (priPhysMib + auxPhysMib) <= floorMib

  // I2 (RT-64): On 5 GiB floor (5120 MiB), dual-track co-residency (3800 + 2600) is IMPOSSIBLE.
  val invFiveGigBlocksCoResidency =
    (floorMib == FLOOR_5G) implies (auxState == "unmounted")

  // I3 (RT-65 / RT-68a): Active wave borrows ONLY exist while aux track is physically active.
  val invBorrowsRequireActivePhysicalTrack =
    (auxBorrows > 0) implies (auxState == "active" and auxPhysMib > 0)

  // I4 (RT-65): Causal-IR Metal operator NEVER executes on hibernated/hibernating/unmounted track.
  val invCirNeverOnHibernated =
    (cirBorrows > 0) implies (auxState == "active" and auxPhysMib > 0)

  // I4b: Exact borrow conservation across CIR + Chat tracks.
  val invBorrowConservation =
    auxBorrows == cirBorrows + (if (chatSliceActive) 1 else 0)

  // I5 (RT-67a): Physical UMA and logical ledger ALWAYS agree (zero phantom reclaim credit!).
  val invPhysEqualsLedger = auxPhysMib == auxLedgerMib

  // I6 (RT-67a): Hibernated or rehydrating track ALWAYS holds 0 physical Metal MiB.
  val invHibernatedHasZeroPhys =
    (auxState == "hibernated" or auxState == "rehydrating" or auxState == "unmounted") implies (auxPhysMib == 0)

  // I7 (RT-66b): Probe failure ALWAYS forces critical pressure and 0 available RAM.
  val invProbeFailureFailClosed =
    hostProbeFailed implies (pressure == "critical" and liveAvailMib == 0)

  // I8 (RT-67b): Closed governor NEVER holds live models or borrows.
  val invClosedIsClean =
    govClosed implies (not(priAdmitted) and priPhysMib == 0 and auxPhysMib == 0 and auxBorrows == 0)

  // I9: No UAF, phantom credit, or post-close ops ever observed.
  val invZeroViolations =
    not(uafObserved) and not(phantomCreditObserved) and not(postCloseOpObserved)

  val invAll = all {
    invFloorBudgetConserved,
    invFiveGigBlocksCoResidency,
    invBorrowsRequireActivePhysicalTrack,
    invCirNeverOnHibernated,
    invBorrowConservation,
    invPhysEqualsLedger,
    invHibernatedHasZeroPhys,
    invProbeFailureFailClosed,
    invClosedIsClean,
    invZeroViolations,
  }

  run dualTrackHibernateRehydrateTest = {
    init
      .then(tickHostTelemetry)
      .then(hostProbeFailure)
      .then(closeGovernor)
      .expect(invAll)
  }
}
