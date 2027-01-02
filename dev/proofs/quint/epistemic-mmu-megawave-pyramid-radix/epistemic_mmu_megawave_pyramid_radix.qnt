// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine Model for O(B) Linear-Time Half-Core Radix-Histogram
// Mega-Wave Pyramidal Compaction & Adaptive Survival Curve (`REQ-EMMU-68..69`).

module epistemic_mmu_megawave_pyramid_radix {
    val RADIX_SRAM_BYTES     : int = 2112
    val MULTITILE_SRAM_BYTES : int = 15360
    val HALF_CORE_SRAM_CAP   : int = 16384
    val PINNED_BIN           : int = 255
    val MEGA_BATCH           : int = 4096
    val SHALLOW_END          : int = 4
    val MID_END              : int = 10
    val TOTAL_LAYERS         : int = 16

    var layerIdx         : int
    var curTokens        : int
    var prevTokens       : int
    var pinnedTokens     : int
    var minSurvivalBps   : int
    var keptPinned       : int
    var keptTotal        : int
    var epistemicAligned : bool
    var causalOrdered    : bool
    var tauBin           : int

    pure def layerTarget(l: int, floorBps: int, pinned: int): int = {
        val effFloor = if (floorBps < 2500) 2500 else if (floorBps > 10000) 10000 else floorBps
        val qDeep = if (effFloor >= 10000) 4 else if (effFloor >= 7500) 3 else if (effFloor >= 5000) 2 else 1
        val qMid  = if (effFloor >= 10000) 4 else if (effFloor >= 7500) 3 else 2
        val raw   = if (l >= MID_END) (MEGA_BATCH * qDeep) / 4
                    else if (l >= SHALLOW_END) (MEGA_BATCH * qMid) / 4
                    else MEGA_BATCH
        val clamped = if (raw < pinned) pinned else raw
        if (clamped > MEGA_BATCH) MEGA_BATCH else clamped
    }

    action init = all {
        layerIdx'         = 0,
        curTokens'        = MEGA_BATCH,
        prevTokens'       = MEGA_BATCH,
        pinnedTokens'     = 512,
        minSurvivalBps'   = 2500,
        keptPinned'       = 512,
        keptTotal'        = MEGA_BATCH,
        epistemicAligned' = true,
        causalOrdered'    = true,
        tauBin'           = 0
    }

    action stepStartNewWave = {
        nondet pinned  = oneOf(Set(128, 256, 512, 768, 1024))
        nondet survBps = oneOf(Set(2500, 3750, 5000, 7500, 10000))
        all {
            layerIdx'         = 0,
            curTokens'        = MEGA_BATCH,
            prevTokens'       = MEGA_BATCH,
            pinnedTokens'     = pinned,
            minSurvivalBps'   = survBps,
            keptPinned'       = pinned,
            keptTotal'        = MEGA_BATCH,
            epistemicAligned' = true,
            causalOrdered'    = true,
            tauBin'           = 0
        }
    }

    action stepAdvanceLayer = {
        val nextL = layerIdx + 1
        val nextT = layerTarget(nextL, minSurvivalBps, pinnedTokens)
        val effNext = if (nextT > curTokens) curTokens else nextT
        val doCompact = effNext < curTokens
        val newTau = if (not(doCompact)) tauBin else if (effNext == pinnedTokens) PINNED_BIN else 128
        all {
            layerIdx < TOTAL_LAYERS - 1,
            layerIdx'         = nextL,
            prevTokens'       = curTokens,
            curTokens'        = effNext,
            pinnedTokens'     = pinnedTokens,
            minSurvivalBps'   = minSurvivalBps,
            keptPinned'       = pinnedTokens,
            keptTotal'        = effNext,
            epistemicAligned' = true,
            causalOrdered'    = true,
            tauBin'           = newTau
        }
    }

    action step = any {
        stepStartNewWave,
        stepAdvanceLayer
    }

    val invHalfCoreSram      : bool = RADIX_SRAM_BYTES <= HALF_CORE_SRAM_CAP and MULTITILE_SRAM_BYTES <= HALF_CORE_SRAM_CAP
    val invMonotoneTokens    : bool = curTokens <= prevTokens and curTokens <= MEGA_BATCH
    val invPinnedImmune      : bool = keptPinned == pinnedTokens and curTokens >= pinnedTokens
    val invHardFloor25Pct    : bool = curTokens >= MEGA_BATCH / 4
    val invExactCardinality  : bool = keptTotal == curTokens
    val invAlignedCausal     : bool = epistemicAligned and causalOrdered
    val invTauBounded        : bool = tauBin >= 0 and tauBin <= PINNED_BIN

    val allInvariants : bool =
        invHalfCoreSram and
        invMonotoneTokens and
        invPinnedImmune and
        invHardFloor25Pct and
        invExactCardinality and
        invAlignedCausal and
        invTauBounded
}
