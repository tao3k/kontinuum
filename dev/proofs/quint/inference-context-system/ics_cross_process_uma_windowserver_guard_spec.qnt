// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsCrossProcessUmaWindowServerGuardSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_cross_process_uma_windowserver_guard_base {
  var totalRamMb: int
  var osReserveMb: int
  var liveExternalUsedMb: int
  var procAReservedMb: int
  var procBReservedMb: int
  var activePrimaries: int
  var kernelPressureLevel: int
  var swapoutRate: int
  var lazyMmapRaceErr: int
  var windowServerFloorErr: int
  var swapAdmitErr: int
  var stalePidLeakErr: int
  var dualPrimaryErr: int
  var releaseLeakErr: int
  var bgReloadPressureErr: int

  action init = all {
    totalRamMb' = 32768,
    osReserveMb' = 11468,
    liveExternalUsedMb' = 3000,
    procAReservedMb' = 0,
    procBReservedMb' = 0,
    activePrimaries' = 0,
    kernelPressureLevel' = 0,
    swapoutRate' = 0,
    lazyMmapRaceErr' = 0,
    windowServerFloorErr' = 0,
    swapAdmitErr' = 0,
    stalePidLeakErr' = 0,
    dualPrimaryErr' = 0,
    releaseLeakErr' = 0,
    bgReloadPressureErr' = 0,
  }

  action procAAcquirePrimary: bool = all {
    (procAReservedMb == 0),
    (activePrimaries == 0),
    (kernelPressureLevel < 2),
    (swapoutRate == 0),
    ((((liveExternalUsedMb + 15000) + procBReservedMb) + osReserveMb) <= totalRamMb),
    procAReservedMb' = 15000,
    activePrimaries' = (activePrimaries + 1),
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate,
    lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr,
    bgReloadPressureErr' = bgReloadPressureErr,
  }

  action procBAcquireAux: bool = all {
    (procBReservedMb == 0),
    (kernelPressureLevel < 2),
    (swapoutRate == 0),
    ((((liveExternalUsedMb + procAReservedMb) + 2500) + osReserveMb) <= totalRamMb),
    procBReservedMb' = 2500,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, activePrimaries' = activePrimaries, kernelPressureLevel' = kernelPressureLevel,
    swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr,
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr,
  }

  action procAReleasePrimary: bool = all {
    (procAReservedMb == 15000),
    (activePrimaries >= 1),
    procAReservedMb' = 0,
    activePrimaries' = (activePrimaries - 1),
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate,
    lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr,
    bgReloadPressureErr' = bgReloadPressureErr,
  }

  action procACrashAndReapStalePid: bool = all {
    (procAReservedMb == 15000),
    (activePrimaries >= 1),
    procAReservedMb' = 0,
    activePrimaries' = (activePrimaries - 1),
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate,
    lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr,
    bgReloadPressureErr' = bgReloadPressureErr,
  }

  action procBReleaseAux: bool = all {
    (procBReservedMb == 2500),
    procBReservedMb' = 0,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, activePrimaries' = activePrimaries, kernelPressureLevel' = kernelPressureLevel,
    swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr,
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr,
  }

  action bgReloadUnderNominalHeadroom: bool = all {
    (kernelPressureLevel == 0),
    (swapoutRate == 0),
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, activePrimaries' = activePrimaries,
    kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr,
    dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr,
  }

  action baseStep = any {
    procAAcquirePrimary,
    procBAcquireAux,
    procAReleasePrimary,
    procACrashAndReapStalePid,
    procBReleaseAux,
    bgReloadUnderNominalHeadroom,
  }

  val windowServerFloorAndBudgetInv = and {
    (procAReservedMb >= 0),
    (procBReservedMb >= 0),
    (activePrimaries >= 0),
    (activePrimaries <= 1),
    ((((liveExternalUsedMb + procAReservedMb) + procBReservedMb) + osReserveMb) <= totalRamMb)
  }
  val zeroCrossProcessGuardFaultsInv = and {
    (lazyMmapRaceErr == 0),
    (windowServerFloorErr == 0),
    (swapAdmitErr == 0),
    (stalePidLeakErr == 0),
    (dualPrimaryErr == 0),
    (releaseLeakErr == 0),
    (bgReloadPressureErr == 0)
  }

  val invAll = all {
    windowServerFloorAndBudgetInv,
    zeroCrossProcessGuardFaultsInv,
  }
}

module ics_cross_process_uma_windowserver_guard_spec {
  import ics_cross_process_uma_windowserver_guard_base.*
  export ics_cross_process_uma_windowserver_guard_base.*

  action step = baseStep

  run crossProcessUmaWindowServerGuardTest =
    init
      .then(procAAcquirePrimary)
      .then(procBAcquireAux)
      .then(bgReloadUnderNominalHeadroom)
      .then(procACrashAndReapStalePid)
      .then(procAAcquirePrimary)
      .then(procAReleasePrimary)
      .then(procBReleaseAux)
      .expect(and {
    (procAReservedMb == 0),
    (procBReservedMb == 0),
    (activePrimaries == 0),
    (lazyMmapRaceErr == 0),
    (windowServerFloorErr == 0),
    (swapAdmitErr == 0),
    (stalePidLeakErr == 0),
    (dualPrimaryErr == 0),
    (releaseLeakErr == 0),
    (bgReloadPressureErr == 0)
  })
}

module neg1_lazy_mmap_second_primary_admitted {
  import ics_cross_process_uma_windowserver_guard_base.*

  action bugAdmitSecond14GbPrimaryOverLazyMmap: bool = all {
    (lazyMmapRaceErr == 0),
    lazyMmapRaceErr' = 1,
    activePrimaries' = 2,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel,
    swapoutRate' = swapoutRate, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr,
    bgReloadPressureErr' = bgReloadPressureErr,
  }

  action step = any {
    baseStep,
    bugAdmitSecond14GbPrimaryOverLazyMmap,
  }
}

module neg2_windowserver_os_floor_breached {
  import ics_cross_process_uma_windowserver_guard_base.*

  action bugAdmitModelBreachingWindowServerFloor: bool = all {
    (windowServerFloorErr == 0),
    windowServerFloorErr' = 1,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, activePrimaries' = activePrimaries,
    kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr,
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr,
  }

  action step = any {
    baseStep,
    bugAdmitModelBreachingWindowServerFloor,
  }
}

module neg3_admit_model_during_active_swapout {
  import ics_cross_process_uma_windowserver_guard_base.*

  action bugAdmitModelWhileWindowServerSwapping: bool = all {
    (swapAdmitErr == 0),
    swapAdmitErr' = 1,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, activePrimaries' = activePrimaries,
    kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr,
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr,
  }

  action step = any {
    baseStep,
    bugAdmitModelWhileWindowServerSwapping,
  }
}

module neg4_stale_dead_pid_lease_not_reaped {
  import ics_cross_process_uma_windowserver_guard_base.*

  action bugLeakDeadPidReservationForever: bool = all {
    (stalePidLeakErr == 0),
    stalePidLeakErr' = 1,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, activePrimaries' = activePrimaries,
    kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, dualPrimaryErr' = dualPrimaryErr,
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr,
  }

  action step = any {
    baseStep,
    bugLeakDeadPidReservationForever,
  }
}

module neg5_dual_primary_cross_process_collision {
  import ics_cross_process_uma_windowserver_guard_base.*

  action bugBypassCrossProcessSinglePrimaryMutex: bool = all {
    (dualPrimaryErr == 0),
    dualPrimaryErr' = 1,
    activePrimaries' = 2,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel,
    swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, releaseLeakErr' = releaseLeakErr,
    bgReloadPressureErr' = bgReloadPressureErr,
  }

  action step = any {
    baseStep,
    bugBypassCrossProcessSinglePrimaryMutex,
  }
}

module neg6_session_close_leaks_uma_lease {
  import ics_cross_process_uma_windowserver_guard_base.*

  action bugCloseSessionWithoutReleasingUmaLease: bool = all {
    (releaseLeakErr == 0),
    releaseLeakErr' = 1,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, activePrimaries' = activePrimaries,
    kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr,
    dualPrimaryErr' = dualPrimaryErr, bgReloadPressureErr' = bgReloadPressureErr,
  }

  action step = any {
    baseStep,
    bugCloseSessionWithoutReleasingUmaLease,
  }
}

module neg7_bg_cold_reload_ignores_host_pressure {
  import ics_cross_process_uma_windowserver_guard_base.*

  action bugBgReloadPromotesSlabUnderKernelWarnOrSwap: bool = all {
    (bgReloadPressureErr == 0),
    bgReloadPressureErr' = 1,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, activePrimaries' = activePrimaries,
    kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr,
    dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr,
  }

  action step = any {
    baseStep,
    bugBgReloadPromotesSlabUnderKernelWarnOrSwap,
  }
}
