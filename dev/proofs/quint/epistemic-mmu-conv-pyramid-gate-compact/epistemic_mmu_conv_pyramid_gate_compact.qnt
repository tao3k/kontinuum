// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine Model for:
//   - REQ-EMMU-82: Closed-Loop Convergence-Novelty Pyramidal Compaction &
//                  Governor Schedule Synthesis
//   - REQ-EMMU-83: Shared-Gate Adaptive Token Compaction, Warmup-Safe
//                  Non-Spine Router-Mass & Disjoint Compact-Bucket Energy Layout

module epistemic_mmu_conv_pyramid_gate_compact {
    pure val BPS_SCALE         : int = 10000
    pure val MIN_RET_BPS       : int = 2500
    pure val MAX_SH_GATE_TAU   : int = 5000
    pure val MIN_WARMUP_MASS   : int = 8000
    pure val TOTAL_ENERGY_CAP  : int = 2560

    var batchTokens      : int
    var layerCount       : int
    var warmupLayers     : int
    var targetRetBps     : int
    var sinkTokens       : int
    var localTailTokens  : int
    var spinePinned      : int
    var auditExact       : bool
    var curLayer         : int
    var curTokens        : int
    var prevTokens       : int
    var spineKept        : int
    var shGateTauBps     : int
    var warmupMassBps    : int
    var warmupKFloor     : int
    var topK             : int
    var spineShSkipped   : int
    var spineWarmPruned  : int
    var energyCollisions : int
    var lastEnergySlot   : int

    pure def ceilDiv(num: int, den: int): int = (num + den - 1) / den

    pure def max2(a: int, b: int): int = if (a >= b) a else b
    pure def min2(a: int, b: int): int = if (a <= b) a else b

    pure def protectedFloor(b: int, sink: int, locTail: int, sp: int): int =
        min2(max2(sink + locTail + sp, ceilDiv(b * MIN_RET_BPS, BPS_SCALE)), b)

    pure def bucketEnergySlot(bkt: int, g: int): int =
        if (bkt == 4 and g >= 0 and g < 1536) g
        else if (bkt == 3 and g >= 0 and g < 512) 1536 + g
        else if (bkt == 2 and g >= 0 and g < 512) 2048 + g
        else -1

    action init = {
        nondet b = oneOf(Set(1024, 2048, 4096))
        nondet ret = oneOf(Set(2500, 3750, 5000, 7500, 10000))
        nondet aud = oneOf(Set(false, true))
        nondet tau = oneOf(Set(0, 1500, 2500, 3000, 5000))
        nondet wm  = oneOf(Set(8000, 8500, 9000, 10000))
        all {
            batchTokens'      = b,
            layerCount'       = 8,
            warmupLayers'     = 1,
            targetRetBps'     = if (aud) BPS_SCALE else ret,
            sinkTokens'       = 64,
            localTailTokens'  = 128,
            spinePinned'      = 256,
            auditExact'       = aud,
            curLayer'         = 0,
            curTokens'        = b,
            prevTokens'       = b,
            spineKept'        = 256,
            shGateTauBps'     = if (aud) 0 else tau,
            warmupMassBps'    = if (aud) BPS_SCALE else wm,
            warmupKFloor'     = 4,
            topK'             = 8,
            spineShSkipped'   = 0,
            spineWarmPruned'  = 0,
            energyCollisions' = 0,
            lastEnergySlot'   = 0,
        }
    }

    action stepAdvanceLayer = all {
        curLayer < layerCount - 1,
        nondet prunable = oneOf(Set(false, true))
        val nextL = curLayer + 1
        val pf = protectedFloor(batchTokens, sinkTokens, localTailTokens, spinePinned)
        val rawT = max2(ceilDiv(batchTokens * targetRetBps, BPS_SCALE), pf)
        val effT = min2(rawT, batchTokens)
        val nextToks =
            if (auditExact or targetRetBps >= BPS_SCALE or nextL < warmupLayers or not(prunable))
                curTokens
            else
                max2(effT, min2(curTokens, batchTokens - ((batchTokens - effT) * nextL) / (layerCount - 1)))
        all {
            curLayer'         = nextL,
            prevTokens'       = curTokens,
            curTokens'        = nextToks,
            spineKept'        = spinePinned,
            batchTokens'      = batchTokens,
            layerCount'       = layerCount,
            warmupLayers'     = warmupLayers,
            targetRetBps'     = targetRetBps,
            sinkTokens'       = sinkTokens,
            localTailTokens'  = localTailTokens,
            spinePinned'      = spinePinned,
            auditExact'       = auditExact,
            shGateTauBps'     = shGateTauBps,
            warmupMassBps'    = warmupMassBps,
            warmupKFloor'     = warmupKFloor,
            topK'             = topK,
            spineShSkipped'   = spineShSkipped,
            spineWarmPruned'  = spineWarmPruned,
            energyCollisions' = energyCollisions,
            lastEnergySlot'   = lastEnergySlot,
        }
    }

    action stepTokenGateAndWarmup = {
        nondet isSpine = oneOf(Set(false, true))
        nondet isWarm  = oneOf(Set(false, true))
        nondet convByp = oneOf(Set(false, true))
        nondet gateBps = oneOf(Set(0, 1000, 2499, 2500, 4000, 8000, 10000))
        val skipSh = not(auditExact) and not(isSpine) and not(isWarm) and
                     (convByp or (shGateTauBps > 0 and gateBps < shGateTauBps))
        val pruneWarm = not(auditExact) and not(isSpine) and isWarm and warmupMassBps < BPS_SCALE
        all {
            spineShSkipped'   = spineShSkipped + (if (isSpine and skipSh) 1 else 0),
            spineWarmPruned'  = spineWarmPruned + (if (isSpine and pruneWarm) 1 else 0),
            batchTokens'      = batchTokens,
            layerCount'       = layerCount,
            warmupLayers'     = warmupLayers,
            targetRetBps'     = targetRetBps,
            sinkTokens'       = sinkTokens,
            localTailTokens'  = localTailTokens,
            spinePinned'      = spinePinned,
            auditExact'       = auditExact,
            curLayer'         = curLayer,
            curTokens'        = curTokens,
            prevTokens'       = prevTokens,
            spineKept'        = spineKept,
            shGateTauBps'     = shGateTauBps,
            warmupMassBps'    = warmupMassBps,
            warmupKFloor'     = warmupKFloor,
            topK'             = topK,
            energyCollisions' = energyCollisions,
            lastEnergySlot'   = lastEnergySlot,
        }
    }

    action stepCompactEnergySlot = {
        nondet b1 = oneOf(Set(2, 3, 4))
        nondet b2 = oneOf(Set(2, 3, 4))
        nondet g1 = oneOf(Set(0, 1, 255, 511))
        nondet g2 = oneOf(Set(0, 1, 255, 511))
        val s1 = bucketEnergySlot(b1, g1)
        val s2 = bucketEnergySlot(b2, g2)
        val bad = (s1 < 0 or s1 >= TOTAL_ENERGY_CAP or s2 < 0 or s2 >= TOTAL_ENERGY_CAP or
                   (b1 != b2 and s1 == s2))
        all {
            energyCollisions' = energyCollisions + (if (bad) 1 else 0),
            lastEnergySlot'   = s1,
            batchTokens'      = batchTokens,
            layerCount'       = layerCount,
            warmupLayers'     = warmupLayers,
            targetRetBps'     = targetRetBps,
            sinkTokens'       = sinkTokens,
            localTailTokens'  = localTailTokens,
            spinePinned'      = spinePinned,
            auditExact'       = auditExact,
            curLayer'         = curLayer,
            curTokens'        = curTokens,
            prevTokens'       = prevTokens,
            spineKept'        = spineKept,
            shGateTauBps'     = shGateTauBps,
            warmupMassBps'    = warmupMassBps,
            warmupKFloor'     = warmupKFloor,
            topK'             = topK,
            spineShSkipped'   = spineShSkipped,
            spineWarmPruned'  = spineWarmPruned,
        }
    }

    action stepResetWave = init

    action step = any {
        stepAdvanceLayer,
        stepTokenGateAndWarmup,
        stepCompactEnergySlot,
        stepResetWave,
    }

    val invMonotonePyramid = curTokens <= prevTokens and curTokens <= batchTokens
    val invProtectedFloor  = curTokens >= protectedFloor(batchTokens, sinkTokens, localTailTokens, spinePinned)
    val invSpinePreserved  = spineKept == spinePinned
    val invAuditExactFlat  = auditExact implies (curTokens == batchTokens and shGateTauBps == 0 and warmupMassBps == BPS_SCALE)
    val invWarmupExact     = (curLayer < warmupLayers) implies (curTokens == batchTokens)
    val invZeroSpineSkip   = spineShSkipped == 0 and spineWarmPruned == 0
    val invEnergyDisjoint  = energyCollisions == 0 and lastEnergySlot >= 0 and lastEnergySlot < TOTAL_ENERGY_CAP

    val allInvariants =
        invMonotonePyramid and
        invProtectedFloor and
        invSpinePreserved and
        invAuditExactFlat and
        invWarmupExact and
        invZeroSpineSkip and
        invEnergyDisjoint
}
