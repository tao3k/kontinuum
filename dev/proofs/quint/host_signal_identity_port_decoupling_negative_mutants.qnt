// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Quint verification model for Kontinuum's 8-Slice Physical-World Port
// Architecture (`host.signal`, `host.storage` advisory flock, `host.process` PID/cwd,
// `host.telemetry` processor-count/arch/headroom, and obsolete sidecar eradication).
//
// Includes 1 positive invariant and 5 adversarial negative mutants (NEG_MUTANT_1..5)
// that MUST be caught by `quint run`.

module host_signal_identity_port_decoupling_negative_mutants {
  // 8 orthogonal slices: 1=blindGpu, 2=env, 3=process, 4=telemetry,
  //                      5=clock, 6=storage, 7=transport, 8=signal
  var sliceProvider: int -> int
  var overrideStack: List[{ slice: int, prev: int }]

  // Hermetic signal slice state (1=sighup, 2=sigterm, 3=sigint)
  var sigInstalled: int -> bool
  var sigInvocations: int -> int
  var osKillCount: int

  // Hermetic advisory flock state (path IDs 1..4)
  var flockHeld: int -> bool
  var flockDoubleAcquire: bool
  var osFlockSyscallCount: int

  // Virtual host identity / topology & obsolete sidecar counters
  var virtPid: int
  var virtProcCount: int
  var virtTotalMb: int
  var virtAvailMb: int
  var osIntrospectCount: int
  var sidecarDispatchCount: int

  action init = all {
    sliceProvider' = Map(1 -> 10, 2 -> 20, 3 -> 30, 4 -> 40,
                         5 -> 50, 6 -> 60, 7 -> 70, 8 -> 80),
    overrideStack' = [],
    sigInstalled' = Map(1 -> false, 2 -> false, 3 -> false),
    sigInvocations' = Map(1 -> 0, 2 -> 0, 3 -> 0),
    osKillCount' = 0,
    flockHeld' = Map(1 -> false, 2 -> false, 3 -> false, 4 -> false),
    flockDoubleAcquire' = false,
    osFlockSyscallCount' = 0,
    virtPid' = 4201,
    virtProcCount' = 8,
    virtTotalMb' = 32768,
    virtAvailMb' = 16384,
    osIntrospectCount' = 0,
    sidecarDispatchCount' = 0,
  }

  action pushOverride(s: int, newPid: int): bool = all {
    overrideStack.length() < 4,
    sliceProvider' = sliceProvider.set(s, newPid),
    overrideStack' = overrideStack.append({ slice: s, prev: sliceProvider.get(s) }),
    sigInstalled' = sigInstalled,
    sigInvocations' = sigInvocations,
    osKillCount' = osKillCount,
    flockHeld' = flockHeld,
    flockDoubleAcquire' = flockDoubleAcquire,
    osFlockSyscallCount' = osFlockSyscallCount,
    virtPid' = virtPid,
    virtProcCount' = virtProcCount,
    virtTotalMb' = virtTotalMb,
    virtAvailMb' = virtAvailMb,
    osIntrospectCount' = osIntrospectCount,
    sidecarDispatchCount' = sidecarDispatchCount,
  }

  action popOverride: bool = all {
    overrideStack.length() > 0,
    val top = overrideStack[overrideStack.length() - 1]
    all {
      sliceProvider' = sliceProvider.set(top.slice, top.prev),
      overrideStack' = overrideStack.slice(0, overrideStack.length() - 1),
    },
    sigInstalled' = sigInstalled,
    sigInvocations' = sigInvocations,
    osKillCount' = osKillCount,
    flockHeld' = flockHeld,
    flockDoubleAcquire' = flockDoubleAcquire,
    osFlockSyscallCount' = osFlockSyscallCount,
    virtPid' = virtPid,
    virtProcCount' = virtProcCount,
    virtTotalMb' = virtTotalMb,
    virtAvailMb' = virtAvailMb,
    osIntrospectCount' = osIntrospectCount,
    sidecarDispatchCount' = sidecarDispatchCount,
  }

  action installSignal(sig: int): bool = all {
    sigInstalled' = sigInstalled.set(sig, true),
    sigInvocations' = sigInvocations,
    osKillCount' = osKillCount,
    sliceProvider' = sliceProvider,
    overrideStack' = overrideStack,
    flockHeld' = flockHeld,
    flockDoubleAcquire' = flockDoubleAcquire,
    osFlockSyscallCount' = osFlockSyscallCount,
    virtPid' = virtPid,
    virtProcCount' = virtProcCount,
    virtTotalMb' = virtTotalMb,
    virtAvailMb' = virtAvailMb,
    osIntrospectCount' = osIntrospectCount,
    sidecarDispatchCount' = sidecarDispatchCount,
  }

  action removeSignal(sig: int): bool = all {
    sigInstalled' = sigInstalled.set(sig, false),
    sigInvocations' = sigInvocations,
    osKillCount' = osKillCount,
    sliceProvider' = sliceProvider,
    overrideStack' = overrideStack,
    flockHeld' = flockHeld,
    flockDoubleAcquire' = flockDoubleAcquire,
    osFlockSyscallCount' = osFlockSyscallCount,
    virtPid' = virtPid,
    virtProcCount' = virtProcCount,
    virtTotalMb' = virtTotalMb,
    virtAvailMb' = virtAvailMb,
    osIntrospectCount' = osIntrospectCount,
    sidecarDispatchCount' = sidecarDispatchCount,
  }

  action raiseHermeticSignal(sig: int): bool = all {
    sigInstalled' = sigInstalled,
    sigInvocations' =
      if (sigInstalled.get(sig))
        sigInvocations.set(sig, sigInvocations.get(sig) + 1)
      else
        sigInvocations,
    osKillCount' = osKillCount,
    sliceProvider' = sliceProvider,
    overrideStack' = overrideStack,
    flockHeld' = flockHeld,
    flockDoubleAcquire' = flockDoubleAcquire,
    osFlockSyscallCount' = osFlockSyscallCount,
    virtPid' = virtPid,
    virtProcCount' = virtProcCount,
    virtTotalMb' = virtTotalMb,
    virtAvailMb' = virtAvailMb,
    osIntrospectCount' = osIntrospectCount,
    sidecarDispatchCount' = sidecarDispatchCount,
  }

  action acquireFlock(pathId: int): bool = all {
    flockHeld' =
      if (not(flockHeld.get(pathId))) flockHeld.set(pathId, true)
      else flockHeld,
    flockDoubleAcquire' = flockDoubleAcquire,
    osFlockSyscallCount' = osFlockSyscallCount,
    sliceProvider' = sliceProvider,
    overrideStack' = overrideStack,
    sigInstalled' = sigInstalled,
    sigInvocations' = sigInvocations,
    osKillCount' = osKillCount,
    virtPid' = virtPid,
    virtProcCount' = virtProcCount,
    virtTotalMb' = virtTotalMb,
    virtAvailMb' = virtAvailMb,
    osIntrospectCount' = osIntrospectCount,
    sidecarDispatchCount' = sidecarDispatchCount,
  }

  action releaseFlock(pathId: int): bool = all {
    flockHeld' = flockHeld.set(pathId, false),
    flockDoubleAcquire' = flockDoubleAcquire,
    osFlockSyscallCount' = osFlockSyscallCount,
    sliceProvider' = sliceProvider,
    overrideStack' = overrideStack,
    sigInstalled' = sigInstalled,
    sigInvocations' = sigInvocations,
    osKillCount' = osKillCount,
    virtPid' = virtPid,
    virtProcCount' = virtProcCount,
    virtTotalMb' = virtTotalMb,
    virtAvailMb' = virtAvailMb,
    osIntrospectCount' = osIntrospectCount,
    sidecarDispatchCount' = sidecarDispatchCount,
  }

  action updateVirtualTopology(procs: int, avail: int): bool = all {
    procs >= 1,
    avail >= 0,
    avail <= virtTotalMb,
    virtProcCount' = procs,
    virtAvailMb' = avail,
    virtPid' = virtPid,
    virtTotalMb' = virtTotalMb,
    osIntrospectCount' = osIntrospectCount,
    sidecarDispatchCount' = sidecarDispatchCount,
    sliceProvider' = sliceProvider,
    overrideStack' = overrideStack,
    sigInstalled' = sigInstalled,
    sigInvocations' = sigInvocations,
    osKillCount' = osKillCount,
    flockHeld' = flockHeld,
    flockDoubleAcquire' = flockDoubleAcquire,
    osFlockSyscallCount' = osFlockSyscallCount,
  }

  action step = {
    nondet s = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8))
    nondet pid = oneOf(Set(101, 202, 303))
    nondet sig = oneOf(Set(1, 2, 3))
    nondet pathId = oneOf(Set(1, 2, 3, 4))
    nondet procs = oneOf(Set(1, 4, 8, 16))
    nondet avail = oneOf(Set(2048, 8192, 16384, 32768))
    any {
      pushOverride(s, pid),
      popOverride,
      installSignal(sig),
      removeSignal(sig),
      raiseHermeticSignal(sig),
      acquireFlock(pathId),
      releaseFlock(pathId),
      updateVirtualTopology(procs, avail),
    }
  }

  // Positive Safety Invariant
  val InvSafe = and {
    osKillCount == 0,
    osFlockSyscallCount == 0,
    not(flockDoubleAcquire),
    virtPid > 0,
    virtProcCount >= 1,
    virtAvailMb >= 0,
    virtAvailMb <= virtTotalMb,
    osIntrospectCount == 0,
    sidecarDispatchCount == 0,
    // When no override is active, every slice holds its canonical base provider.
    (overrideStack.length() == 0) implies (
      sliceProvider.get(1) == 10 and
      sliceProvider.get(2) == 20 and
      sliceProvider.get(3) == 30 and
      sliceProvider.get(4) == 40 and
      sliceProvider.get(5) == 50 and
      sliceProvider.get(6) == 60 and
      sliceProvider.get(7) == 70 and
      sliceProvider.get(8) == 80
    ),
  }

  // ── 5 Adversarial Negative Mutants (Each MUST violate InvSafe!) ──

  // NEG_MUTANT_1: Signal raise escapes to real OS kill()
  action negMutant1Step = any {
    step,
    all {
      osKillCount' = osKillCount + 1,
      sliceProvider' = sliceProvider,
      overrideStack' = overrideStack,
      sigInstalled' = sigInstalled,
      sigInvocations' = sigInvocations,
      flockHeld' = flockHeld,
      flockDoubleAcquire' = flockDoubleAcquire,
      osFlockSyscallCount' = osFlockSyscallCount,
      virtPid' = virtPid,
      virtProcCount' = virtProcCount,
      virtTotalMb' = virtTotalMb,
      virtAvailMb' = virtAvailMb,
      osIntrospectCount' = osIntrospectCount,
      sidecarDispatchCount' = sidecarDispatchCount,
    }
  }

  // NEG_MUTANT_2: Advisory flock allows double-acquire on an already held path
  action negMutant2Step = any {
    step,
    all {
      flockHeld.get(1),
      flockDoubleAcquire' = true,
      flockHeld' = flockHeld,
      osFlockSyscallCount' = osFlockSyscallCount,
      sliceProvider' = sliceProvider,
      overrideStack' = overrideStack,
      sigInstalled' = sigInstalled,
      sigInvocations' = sigInvocations,
      osKillCount' = osKillCount,
      virtPid' = virtPid,
      virtProcCount' = virtProcCount,
      virtTotalMb' = virtTotalMb,
      virtAvailMb' = virtAvailMb,
      osIntrospectCount' = osIntrospectCount,
      sidecarDispatchCount' = sidecarDispatchCount,
    }
  }

  // NEG_MUTANT_3: Signal slice override corrupts sibling host.process slice (3)
  action negMutant3Step = any {
    step,
    all {
      overrideStack.length() == 0,
      sliceProvider' = sliceProvider.set(3, 999),
      overrideStack' = overrideStack,
      sigInstalled' = sigInstalled,
      sigInvocations' = sigInvocations,
      osKillCount' = osKillCount,
      flockHeld' = flockHeld,
      flockDoubleAcquire' = flockDoubleAcquire,
      osFlockSyscallCount' = osFlockSyscallCount,
      virtPid' = virtPid,
      virtProcCount' = virtProcCount,
      virtTotalMb' = virtTotalMb,
      virtAvailMb' = virtAvailMb,
      osIntrospectCount' = osIntrospectCount,
      sidecarDispatchCount' = sidecarDispatchCount,
    }
  }

  // NEG_MUTANT_4: Direct OS introspection bypasses HostProcessCap / HostOsTelemetryCap
  action negMutant4Step = any {
    step,
    all {
      osIntrospectCount' = osIntrospectCount + 1,
      sliceProvider' = sliceProvider,
      overrideStack' = overrideStack,
      sigInstalled' = sigInstalled,
      sigInvocations' = sigInvocations,
      osKillCount' = osKillCount,
      flockHeld' = flockHeld,
      flockDoubleAcquire' = flockDoubleAcquire,
      osFlockSyscallCount' = osFlockSyscallCount,
      virtPid' = virtPid,
      virtProcCount' = virtProcCount,
      virtTotalMb' = virtTotalMb,
      virtAvailMb' = virtAvailMb,
      sidecarDispatchCount' = sidecarDispatchCount,
    }
  }

  // NEG_MUTANT_5: Obsolete numeric-opcode idwr-sidecar-cap-query! invoked
  action negMutant5Step = any {
    step,
    all {
      sidecarDispatchCount' = sidecarDispatchCount + 1,
      sliceProvider' = sliceProvider,
      overrideStack' = overrideStack,
      sigInstalled' = sigInstalled,
      sigInvocations' = sigInvocations,
      osKillCount' = osKillCount,
      flockHeld' = flockHeld,
      flockDoubleAcquire' = flockDoubleAcquire,
      osFlockSyscallCount' = osFlockSyscallCount,
      virtPid' = virtPid,
      virtProcCount' = virtProcCount,
      virtTotalMb' = virtTotalMb,
      virtAvailMb' = virtAvailMb,
      osIntrospectCount' = osIntrospectCount,
    }
  }
}
