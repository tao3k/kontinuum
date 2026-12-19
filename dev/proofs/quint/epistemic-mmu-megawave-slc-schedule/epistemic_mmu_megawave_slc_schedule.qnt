// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine Model for Layer-Stationary Weight-Amortized Mega-Wave
// Execution, Adaptive Multi-Tile Bucket Promotion & Serpentine Cross-Wave
// SLC Hot-Boundary Scheduling (`REQ-EMMU-66..67`).

module epistemic_mmu_megawave_slc_schedule {
    val MAX_EXPERTS       : int = 256
    val MAX_GROUPS_CAP    : int = 512
    val MAX_WORKSPACE_MIB : int = 256
    val MIN_HEADROOM_MIB  : int = 4096
    val HALF_CORE_SRAM    : int = 16384
    val COALESCE_SRAM     : int = 12380

    var waveEpoch         : int
    var wavesFused        : int
    var megaBatch         : int
    var topK              : int
    var groupCap          : int
    var workspaceMib      : int
    var liveAvailMib      : int
    var osPressure        : int
    var slcWarmWithHot    : bool
    var lastHotPhase      : int
    var lastColdPhase     : int
    var visitedExperts    : int
    var promotedMultitile : bool

    pure def serpentinePhase(isHot: bool, parity: int): int =
        if (isHot) {
            if (parity == 0) 1 else 0
        } else {
            if (parity == 0) 0 else 1
        }

    pure def groupBound(nE: int, pairs: int, cap: int): int =
        nE + (pairs / cap)

    action init = all {
        waveEpoch'         = 0,
        wavesFused'        = 1,
        megaBatch'         = 1024,
        topK'              = 4,
        groupCap'          = 128,
        workspaceMib'      = 48,
        liveAvailMib'      = 12288,
        osPressure'        = 0,
        slcWarmWithHot'    = false,
        lastHotPhase'      = 1,
        lastColdPhase'     = 0,
        visitedExperts'    = MAX_EXPERTS,
        promotedMultitile' = false
    }

    action stepMemoryEnvironment = {
        nondet avail = oneOf(Set(3072, 4608, 6144, 8192, 12288, 16384))
        nondet press = oneOf(Set(0, 1, 2, 3))
        all {
            liveAvailMib'      = avail,
            osPressure'        = press,
            waveEpoch'         = waveEpoch,
            wavesFused'        = if (press >= 2 or avail < MIN_HEADROOM_MIB + 64) 1 else wavesFused,
            megaBatch'         = if (press >= 2 or avail < MIN_HEADROOM_MIB + 64) 1024 else megaBatch,
            topK'              = topK,
            groupCap'          = groupCap,
            workspaceMib'      = if (press >= 2 or avail < MIN_HEADROOM_MIB + 64) 48 else workspaceMib,
            slcWarmWithHot'    = slcWarmWithHot,
            lastHotPhase'      = lastHotPhase,
            lastColdPhase'     = lastColdPhase,
            visitedExperts'    = visitedExperts,
            promotedMultitile' = promotedMultitile
        }
    }

    action stepDispatchMegawave = {
        nondet reqWaves = oneOf(Set(1, 2, 4))
        nondet reqK     = oneOf(Set(2, 4, 8))
        val wsEst       = reqWaves * reqK * 12
        val canFuse     = (osPressure < 2) and (liveAvailMib >= MIN_HEADROOM_MIB + wsEst) and (wsEst <= MAX_WORKSPACE_MIB)
        val effWaves    = if (canFuse) reqWaves else 1
        val effBatch    = effWaves * 1024
        val effCap      = if (effBatch >= 2048) 256 else 128
        val effWs       = if (canFuse) wsEst else 48
        val parity      = waveEpoch % 2
        val hotPh       = serpentinePhase(true, parity)
        val coldPh      = serpentinePhase(false, parity)
        val hotCount    = 16
        val coldCount   = MAX_EXPERTS - hotCount
        val pass0Visits = (if (hotPh == 0) hotCount else 0) + (if (coldPh == 0) coldCount else 0)
        val pass1Visits = (if (hotPh == 1) hotCount else 0) + (if (coldPh == 1) coldCount else 0)
        all {
            waveEpoch'         = waveEpoch + 1,
            wavesFused'        = effWaves,
            megaBatch'         = effBatch,
            topK'              = reqK,
            groupCap'          = effCap,
            workspaceMib'      = effWs,
            liveAvailMib'      = liveAvailMib,
            osPressure'        = osPressure,
            slcWarmWithHot'    = (hotPh == 1),
            lastHotPhase'      = hotPh,
            lastColdPhase'     = coldPh,
            visitedExperts'    = pass0Visits + pass1Visits,
            promotedMultitile' = (effCap == 256)
        }
    }

    action step = any {
        stepMemoryEnvironment,
        stepDispatchMegawave
    }

    val invHalfCoreSram      : bool = COALESCE_SRAM <= HALF_CORE_SRAM
    val invGroupBoundSafe    : bool = groupBound(MAX_EXPERTS, megaBatch * topK, groupCap) <= MAX_GROUPS_CAP
    val invPressureNoFuse    : bool = (osPressure >= 2) implies (wavesFused == 1)
    val invWorkspaceCapped   : bool = workspaceMib <= MAX_WORKSPACE_MIB
    val invSerpentineBiject  : bool = visitedExperts == MAX_EXPERTS and lastHotPhase != lastColdPhase
    val invMultitileSound    : bool = (megaBatch >= 2048) implies (groupCap == 256)
    val invBatchConsistent   : bool = megaBatch == wavesFused * 1024

    val allInvariants : bool =
        invHalfCoreSram and
        invGroupBoundSafe and
        invPressureNoFuse and
        invWorkspaceCapped and
        invSerpentineBiject and
        invMultitileSound and
        invBatchConsistent
}
