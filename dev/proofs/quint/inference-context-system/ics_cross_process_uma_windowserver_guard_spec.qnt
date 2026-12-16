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
  var procAActiveWsMb: int
  var procADirtyKvMb: int
  var effectiveAvailMb: int
  var zeroSwapAvailMb: int
  var antiSwapMarginMb: int
  var moeSpoofErr: int
  var dirtyKvSwapFloorErr: int
  var dualPrimaryWsBypassErr: int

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
    procAActiveWsMb' = 0,
    procADirtyKvMb' = 0,
    effectiveAvailMb' = 7305,
    zeroSwapAvailMb' = 5498,
    antiSwapMarginMb' = 1638,
    moeSpoofErr' = 0,
    dirtyKvSwapFloorErr' = 0,
    dualPrimaryWsBypassErr' = 0,
  }

  action procAAcquirePrimary: bool = all {
    (procAReservedMb == 0),
    (activePrimaries == 0),
    (kernelPressureLevel < 2),
    (swapoutRate == 0),
    ((((liveExternalUsedMb + 15000) + procBReservedMb) + osReserveMb) <= totalRamMb),
    procAReservedMb' = 15000,
    procAActiveWsMb' = 0,
    procADirtyKvMb' = 0,
    activePrimaries' = (activePrimaries + 1),
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate,
    lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr,
    bgReloadPressureErr' = bgReloadPressureErr, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb, antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr,
    dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action procAAcquireSparseMoEPrimary: bool = all {
    (procAReservedMb == 0),
    (activePrimaries == 0),
    (kernelPressureLevel < 2),
    (swapoutRate == 0),
    ((((liveExternalUsedMb + 14411) + procBReservedMb) + osReserveMb) <= totalRamMb),
    ((4901 + antiSwapMarginMb) <= effectiveAvailMb),
    ((640 + antiSwapMarginMb) <= zeroSwapAvailMb),
    procAReservedMb' = 14411,
    procAActiveWsMb' = 4901,
    procADirtyKvMb' = 640,
    activePrimaries' = (activePrimaries + 1),
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate,
    lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr,
    bgReloadPressureErr' = bgReloadPressureErr, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb, antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr,
    dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action procBAcquireAux: bool = all {
    (procBReservedMb == 0),
    (kernelPressureLevel < 2),
    (swapoutRate == 0),
    ((((liveExternalUsedMb + procAReservedMb) + 2500) + osReserveMb) <= totalRamMb),
    procBReservedMb' = 2500,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, activePrimaries' = activePrimaries, kernelPressureLevel' = kernelPressureLevel,
    swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr,
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb,
    antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action procAReleasePrimary: bool = all {
    (procAReservedMb == 15000),
    (procAActiveWsMb == 0),
    (activePrimaries >= 1),
    procAReservedMb' = 0,
    procAActiveWsMb' = 0,
    procADirtyKvMb' = 0,
    activePrimaries' = (activePrimaries - 1),
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate,
    lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr,
    bgReloadPressureErr' = bgReloadPressureErr, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb, antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr,
    dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action procAReleaseSparseMoEPrimary: bool = all {
    (procAReservedMb == 14411),
    (procAActiveWsMb == 4901),
    (activePrimaries >= 1),
    procAReservedMb' = 0,
    procAActiveWsMb' = 0,
    procADirtyKvMb' = 0,
    activePrimaries' = (activePrimaries - 1),
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate,
    lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr,
    bgReloadPressureErr' = bgReloadPressureErr, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb, antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr,
    dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action procACrashAndReapStalePid: bool = all {
    (procAReservedMb >= 14411),
    (activePrimaries >= 1),
    procAReservedMb' = 0,
    procAActiveWsMb' = 0,
    procADirtyKvMb' = 0,
    activePrimaries' = (activePrimaries - 1),
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate,
    lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr,
    bgReloadPressureErr' = bgReloadPressureErr, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb, antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr,
    dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action procBReleaseAux: bool = all {
    (procBReservedMb == 2500),
    procBReservedMb' = 0,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, activePrimaries' = activePrimaries, kernelPressureLevel' = kernelPressureLevel,
    swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr,
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb,
    antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action bgReloadUnderNominalHeadroom: bool = all {
    (kernelPressureLevel == 0),
    (swapoutRate == 0),
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, activePrimaries' = activePrimaries,
    kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr,
    dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb,
    zeroSwapAvailMb' = zeroSwapAvailMb, antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action baseStep = any {
    procAAcquirePrimary,
    procAAcquireSparseMoEPrimary,
    procBAcquireAux,
    procAReleasePrimary,
    procAReleaseSparseMoEPrimary,
    procACrashAndReapStalePid,
    procBReleaseAux,
    bgReloadUnderNominalHeadroom,
  }

  val windowServerFloorAndBudgetInv = and {
    (procAReservedMb >= 0),
    (procAActiveWsMb >= 0),
    (procAActiveWsMb <= procAReservedMb),
    (procBReservedMb >= 0),
    (activePrimaries >= 0),
    (activePrimaries <= 1),
    ((((liveExternalUsedMb + procAReservedMb) + procBReservedMb) + osReserveMb) <= totalRamMb),
    ((procAActiveWsMb == 0) or ((procAActiveWsMb + antiSwapMarginMb) <= effectiveAvailMb)),
    ((procADirtyKvMb == 0) or ((procADirtyKvMb + antiSwapMarginMb) <= zeroSwapAvailMb))
  }
  val zeroCrossProcessGuardFaultsInv = and {
    (lazyMmapRaceErr == 0),
    (windowServerFloorErr == 0),
    (swapAdmitErr == 0),
    (stalePidLeakErr == 0),
    (dualPrimaryErr == 0),
    (releaseLeakErr == 0),
    (bgReloadPressureErr == 0),
    (moeSpoofErr == 0),
    (dirtyKvSwapFloorErr == 0),
    (dualPrimaryWsBypassErr == 0)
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
      .then(procAAcquireSparseMoEPrimary)
      .then(procAReleaseSparseMoEPrimary)
      .then(procAAcquirePrimary)
      .then(procAReleasePrimary)
      .then(procBReleaseAux)
      .expect(and {
    (procAReservedMb == 0),
    (procAActiveWsMb == 0),
    (procADirtyKvMb == 0),
    (procBReservedMb == 0),
    (activePrimaries == 0),
    (lazyMmapRaceErr == 0),
    (windowServerFloorErr == 0),
    (swapAdmitErr == 0),
    (stalePidLeakErr == 0),
    (dualPrimaryErr == 0),
    (releaseLeakErr == 0),
    (bgReloadPressureErr == 0),
    (moeSpoofErr == 0),
    (dirtyKvSwapFloorErr == 0),
    (dualPrimaryWsBypassErr == 0)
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
    bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb, antiSwapMarginMb' = antiSwapMarginMb,
    moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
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
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb,
    antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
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
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb,
    antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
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
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb,
    antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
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
    bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb, antiSwapMarginMb' = antiSwapMarginMb,
    moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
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
    dualPrimaryErr' = dualPrimaryErr, bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb,
    antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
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
    dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb,
    antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action step = any {
    baseStep,
    bugBgReloadPromotesSlabUnderKernelWarnOrSwap,
  }
}

module neg8_moe_metadata_spoof_drops_below_floor {
  import ics_cross_process_uma_windowserver_guard_base.*

  action bugAdmitSpoofedMoeBelowAntiSpoofFloor: bool = all {
    (moeSpoofErr == 0),
    moeSpoofErr' = 1,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, activePrimaries' = activePrimaries,
    kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr,
    dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb,
    zeroSwapAvailMb' = zeroSwapAvailMb, antiSwapMarginMb' = antiSwapMarginMb, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action step = any {
    baseStep,
    bugAdmitSpoofedMoeBelowAntiSpoofFloor,
  }
}

module neg9_dirty_kv_breaches_zero_swap_floor {
  import ics_cross_process_uma_windowserver_guard_base.*

  action bugAdmitDirtyKvWithoutZeroSwapCushion: bool = all {
    (dirtyKvSwapFloorErr == 0),
    dirtyKvSwapFloorErr' = 1,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, activePrimaries' = activePrimaries,
    kernelPressureLevel' = kernelPressureLevel, swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr,
    dualPrimaryErr' = dualPrimaryErr, releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb,
    zeroSwapAvailMb' = zeroSwapAvailMb, antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dualPrimaryWsBypassErr' = dualPrimaryWsBypassErr,
  }

  action step = any {
    baseStep,
    bugAdmitDirtyKvWithoutZeroSwapCushion,
  }
}

module neg10_dual_primary_uses_active_ws_bypass {
  import ics_cross_process_uma_windowserver_guard_base.*

  action bugAdmitSecondMoePrimaryUsingActiveWsPoolCap: bool = all {
    (dualPrimaryWsBypassErr == 0),
    dualPrimaryWsBypassErr' = 1,
    activePrimaries' = 2,
    totalRamMb' = totalRamMb, osReserveMb' = osReserveMb, liveExternalUsedMb' = liveExternalUsedMb, procAReservedMb' = procAReservedMb, procBReservedMb' = procBReservedMb, kernelPressureLevel' = kernelPressureLevel,
    swapoutRate' = swapoutRate, lazyMmapRaceErr' = lazyMmapRaceErr, windowServerFloorErr' = windowServerFloorErr, swapAdmitErr' = swapAdmitErr, stalePidLeakErr' = stalePidLeakErr, dualPrimaryErr' = dualPrimaryErr,
    releaseLeakErr' = releaseLeakErr, bgReloadPressureErr' = bgReloadPressureErr, procAActiveWsMb' = procAActiveWsMb, procADirtyKvMb' = procADirtyKvMb, effectiveAvailMb' = effectiveAvailMb, zeroSwapAvailMb' = zeroSwapAvailMb,
    antiSwapMarginMb' = antiSwapMarginMb, moeSpoofErr' = moeSpoofErr, dirtyKvSwapFloorErr' = dirtyKvSwapFloorErr,
  }

  action step = any {
    baseStep,
    bugAdmitSecondMoePrimaryUsingActiveWsPoolCap,
  }
}
