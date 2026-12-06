// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State-Machine Specification for Online Self-Measured Residual-
// Convergence Epistemic Depth-Skip & Unified Compact-Activation Zero-Dead-Write
// FFN Pipeline (`REQ-EMMU-76..77`).

module epistemic_mmu_convergence_skip_compact_act {
  val MAX_TAU_BPS : int = 5000
  val MAX_STREAK_LIMIT : int = 3
  val HALF_CORE_SRAM_CAP : int = 16384

  var layerIdx : int
  var convTauBps : int
  var maxSkipStreak : int
  var auditExact : bool
  var spineStreak : int
  var nonSpineStreak : int
  var spineSkippedCount : int
  var warmupSkippedCount : int
  var lastConvRatioBps : int
  var allConsumersCompact : bool
  var emitWideXnorm : bool
  var reduceSramBytes : int
  var savedBytesTotal : int

  action init = all {
    layerIdx' = 0,
    convTauBps' = 2500,
    maxSkipStreak' = 2,
    auditExact' = false,
    spineStreak' = 0,
    nonSpineStreak' = 0,
    spineSkippedCount' = 0,
    warmupSkippedCount' = 0,
    lastConvRatioBps' = 10000,
    allConsumersCompact' = true,
    emitWideXnorm' = false,
    reduceSramBytes' = 256,
    savedBytesTotal' = 0,
  }

  // Step 1: Advance one transformer layer with closed-loop residual convergence evaluation
  action advanceLayer = all {
    nondet ratio = Set(500, 1500, 2400, 3500, 7500).oneOf()
    val canSkipNonSpine = (not(auditExact)) and (convTauBps > 0) and (layerIdx >= 1) and
                          (nonSpineStreak < maxSkipStreak) and (ratio < convTauBps)
    val nextNonSpineStreak = if (canSkipNonSpine) nonSpineStreak + 1 else 0
    val nextLayer = if (layerIdx < 15) layerIdx + 1 else 0
    all {
      layerIdx' = nextLayer,
      // Reset streak cleanly on new wave (nextLayer == 0)
      nonSpineStreak' = if (nextLayer == 0) 0 else nextNonSpineStreak,
      spineStreak' = 0,
      spineSkippedCount' = spineSkippedCount,
      warmupSkippedCount' = warmupSkippedCount,
      lastConvRatioBps' = ratio,
      savedBytesTotal' = if (not(emitWideXnorm)) savedBytesTotal + 1 else savedBytesTotal,
      convTauBps' = convTauBps,
      maxSkipStreak' = maxSkipStreak,
      auditExact' = auditExact,
      allConsumersCompact' = allConsumersCompact,
      emitWideXnorm' = emitWideXnorm,
      reduceSramBytes' = reduceSramBytes,
    }
  }

  // Step 2: Reconfigure policy between Normal Convergence-Skip and Audit-Exact mode
  action togglePolicy = all {
    nondet aud = Set(false, true).oneOf()
    nondet tau = Set(0, 1500, 2500, 4000).oneOf()
    nondet ms  = Set(1, 2, 3).oneOf()
    val effTau = if (aud) 0 else tau
    all {
      auditExact' = aud,
      convTauBps' = effTau,
      maxSkipStreak' = ms,
      layerIdx' = 0,
      nonSpineStreak' = 0,
      spineStreak' = 0,
      spineSkippedCount' = spineSkippedCount,
      warmupSkippedCount' = warmupSkippedCount,
      lastConvRatioBps' = 10000,
      allConsumersCompact' = allConsumersCompact,
      emitWideXnorm' = emitWideXnorm,
      reduceSramBytes' = reduceSramBytes,
      savedBytesTotal' = savedBytesTotal,
    }
  }

  // Step 3: Toggle compact-only vs wide-compatibility activation pipeline mode
  action toggleCompactPipe = all {
    nondet allComp = Set(true, false).oneOf()
    all {
      allConsumersCompact' = allComp,
      emitWideXnorm' = not(allComp),
      reduceSramBytes' = 256,
      layerIdx' = layerIdx,
      convTauBps' = convTauBps,
      maxSkipStreak' = maxSkipStreak,
      auditExact' = auditExact,
      spineStreak' = spineStreak,
      nonSpineStreak' = nonSpineStreak,
      spineSkippedCount' = spineSkippedCount,
      warmupSkippedCount' = warmupSkippedCount,
      lastConvRatioBps' = lastConvRatioBps,
      savedBytesTotal' = savedBytesTotal,
    }
  }

  action step = any {
    advanceLayer,
    togglePolicy,
    toggleCompactPipe,
  }

  val invTauBounds = convTauBps >= 0 and convTauBps <= MAX_TAU_BPS
  val invAuditDisablesSkip = auditExact implies (convTauBps == 0 and nonSpineStreak == 0)
  val invStreakBounded = nonSpineStreak >= 0 and nonSpineStreak <= maxSkipStreak and maxSkipStreak <= MAX_STREAK_LIMIT
  val invSpineNeverSkipped = spineSkippedCount == 0 and spineStreak == 0
  val invWarmupNeverSkipped = warmupSkippedCount == 0
  val invCompactPipeSound = (not(emitWideXnorm)) implies allConsumersCompact
  val invReduceSramHalfCore = reduceSramBytes > 0 and reduceSramBytes <= HALF_CORE_SRAM_CAP

  val allInvariants = and {
    invTauBounds,
    invAuditDisablesSkip,
    invStreakBounded,
    invSpineNeverSkipped,
    invWarmupNeverSkipped,
    invCompactPipeSound,
    invReduceSramHalfCore,
  }
}
