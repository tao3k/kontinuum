// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerVirtualPrefixCotSpec.lean`.
// POO-unified Multi-Turn Client-Stripped CoT Virtual-to-Physical Prefix Alignment,
// Multi-Turn <think> Archiving & Zero-Extra-Wave Logprob Entropy + 6 oracle-preserving mutants.

module beyond_transformer_virtual_prefix_cot_base {
  var archivedThinkBleed: int
  var archivedAuditMisses: int
  var logprobExtraGpuWaves: int
  var losslessFirewallBreach: int
  var recertPendingMask: int
  var turnIdx: int
  var archivedSpans: int
  var bodyReprefillTokens: int
  var ropeDiscontinuity: int
  var projectedOverflow: int

  action init = all {
    archivedThinkBleed' = 0,
    archivedAuditMisses' = 0,
    logprobExtraGpuWaves' = 0,
    losslessFirewallBreach' = 0,
    recertPendingMask' = 1,
    turnIdx' = 0,
    archivedSpans' = 0,
    bodyReprefillTokens' = 0,
    ropeDiscontinuity' = 0,
    projectedOverflow' = 0,
  }

  action stepTurn2OpenThinkPreservingTurn1Archive: bool = all {
    (turnIdx == 2),
    archivedThinkBleed' = 0,
    archivedAuditMisses' = 0,
    logprobExtraGpuWaves' = logprobExtraGpuWaves, losslessFirewallBreach' = losslessFirewallBreach, recertPendingMask' = recertPendingMask, turnIdx' = turnIdx, archivedSpans' = archivedSpans, bodyReprefillTokens' = bodyReprefillTokens,
    ropeDiscontinuity' = ropeDiscontinuity, projectedOverflow' = projectedOverflow,
  }

  action stepObserveLogprobEntropyZeroWave(exactLossless: bool): bool = all {
    (turnIdx >= 1),
    logprobExtraGpuWaves' = 0,
    losslessFirewallBreach' = 0,
    recertPendingMask' = 1,
    archivedThinkBleed' = archivedThinkBleed, archivedAuditMisses' = archivedAuditMisses, turnIdx' = turnIdx, archivedSpans' = archivedSpans, bodyReprefillTokens' = bodyReprefillTokens, ropeDiscontinuity' = ropeDiscontinuity,
    projectedOverflow' = projectedOverflow,
  }

  action stepTurn3AuditRecallAllArchivedSpans: bool = all {
    (turnIdx == 3),
    (archivedSpans >= 2),
    archivedThinkBleed' = 0,
    archivedAuditMisses' = 0,
    logprobExtraGpuWaves' = logprobExtraGpuWaves, losslessFirewallBreach' = losslessFirewallBreach, recertPendingMask' = recertPendingMask, turnIdx' = turnIdx, archivedSpans' = archivedSpans, bodyReprefillTokens' = bodyReprefillTokens,
    ropeDiscontinuity' = ropeDiscontinuity, projectedOverflow' = projectedOverflow,
  }

  action stepTurn1ArchiveThinkAndPin: bool = all {
    (turnIdx == 0),
    turnIdx' = 1,
    archivedSpans' = 1,
    bodyReprefillTokens' = 0,
    ropeDiscontinuity' = 0,
    projectedOverflow' = 0,
    archivedThinkBleed' = archivedThinkBleed, archivedAuditMisses' = archivedAuditMisses, logprobExtraGpuWaves' = logprobExtraGpuWaves, losslessFirewallBreach' = losslessFirewallBreach, recertPendingMask' = recertPendingMask,
  }

  action stepTurn2ClientStrippedVirtualHit: bool = all {
    (turnIdx == 1),
    (archivedSpans >= 1),
    turnIdx' = 2,
    bodyReprefillTokens' = 0,
    ropeDiscontinuity' = 0,
    projectedOverflow' = 0,
    archivedThinkBleed' = archivedThinkBleed, archivedAuditMisses' = archivedAuditMisses, logprobExtraGpuWaves' = logprobExtraGpuWaves, losslessFirewallBreach' = losslessFirewallBreach, recertPendingMask' = recertPendingMask, archivedSpans' = archivedSpans,
  }

  action stepTurn2ArchiveAndTurn3MultiSpanHit: bool = all {
    (turnIdx == 2),
    turnIdx' = 3,
    archivedSpans' = 2,
    bodyReprefillTokens' = 0,
    ropeDiscontinuity' = 0,
    projectedOverflow' = 0,
    archivedThinkBleed' = archivedThinkBleed, archivedAuditMisses' = archivedAuditMisses, logprobExtraGpuWaves' = logprobExtraGpuWaves, losslessFirewallBreach' = losslessFirewallBreach, recertPendingMask' = recertPendingMask,
  }

  action baseStep = any {
    stepTurn2OpenThinkPreservingTurn1Archive,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepObserveLogprobEntropyZeroWave(exactLossless)
    },
    stepTurn3AuditRecallAllArchivedSpans,
    stepTurn1ArchiveThinkAndPin,
    stepTurn2ClientStrippedVirtualHit,
    stepTurn2ArchiveAndTurn3MultiSpanHit,
  }

  val invMultiTurnArchiveAndEntropy = and {
    (archivedThinkBleed == 0),
    (archivedAuditMisses == 0),
    (logprobExtraGpuWaves == 0),
    (losslessFirewallBreach == 0),
    (recertPendingMask == 1)
  }
  val invVirtualPrefixAlignment = and {
    (bodyReprefillTokens == 0),
    (ropeDiscontinuity == 0),
    (projectedOverflow == 0),
    (archivedSpans >= 0)
  }

  val invAll = all {
    invMultiTurnArchiveAndEntropy,
    invVirtualPrefixAlignment,
  }
}

module beyond_transformer_virtual_prefix_cot_positive {
  import beyond_transformer_virtual_prefix_cot_base.*
  export beyond_transformer_virtual_prefix_cot_base.*

  action step = baseStep

  run runClientStrippedThreeTurnVirtualPrefixAndAudit =
    init
      .then(init)
      .then(stepTurn1ArchiveThinkAndPin)
      .then(stepTurn2ClientStrippedVirtualHit)
      .then(stepTurn2OpenThinkPreservingTurn1Archive)
      .then(stepObserveLogprobEntropyZeroWave(true))
      .then(stepObserveLogprobEntropyZeroWave(false))
      .then(stepTurn2ArchiveAndTurn3MultiSpanHit)
      .then(stepTurn3AuditRecallAllArchivedSpans)
}

module neg_linear_prefix_forces_body_reprefill {
  import beyond_transformer_virtual_prefix_cot_base.*

  action stepTurn2ClientStrippedVirtualHit__mut: bool = all {
    (turnIdx == 1),
    (archivedSpans >= 1),
    turnIdx' = 2,
    bodyReprefillTokens' = 32,
    ropeDiscontinuity' = 0,
    projectedOverflow' = 0,
    archivedThinkBleed' = archivedThinkBleed, archivedAuditMisses' = archivedAuditMisses, logprobExtraGpuWaves' = logprobExtraGpuWaves, losslessFirewallBreach' = losslessFirewallBreach, recertPendingMask' = recertPendingMask, archivedSpans' = archivedSpans,
  }

  action step = any {
    stepTurn2OpenThinkPreservingTurn1Archive,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepObserveLogprobEntropyZeroWave(exactLossless)
    },
    stepTurn3AuditRecallAllArchivedSpans,
    stepTurn1ArchiveThinkAndPin,
    stepTurn2ClientStrippedVirtualHit__mut,
    stepTurn2ArchiveAndTurn3MultiSpanHit,
  }

  run runClientStrippedThreeTurnVirtualPrefixAndAudit =
    init
      .then(init)
      .then(stepTurn1ArchiveThinkAndPin)
      .then(stepTurn2ClientStrippedVirtualHit)
      .then(stepTurn2OpenThinkPreservingTurn1Archive)
      .then(stepObserveLogprobEntropyZeroWave(true))
      .then(stepObserveLogprobEntropyZeroWave(false))
      .then(stepTurn2ArchiveAndTurn3MultiSpanHit)
      .then(stepTurn3AuditRecallAllArchivedSpans)
}

module neg_virtual_shift_breaks_rope_monotonicity {
  import beyond_transformer_virtual_prefix_cot_base.*

  action stepTurn2ClientStrippedVirtualHit__mut: bool = all {
    (turnIdx == 1),
    (archivedSpans >= 1),
    turnIdx' = 2,
    bodyReprefillTokens' = 0,
    ropeDiscontinuity' = 1,
    projectedOverflow' = 0,
    archivedThinkBleed' = archivedThinkBleed, archivedAuditMisses' = archivedAuditMisses, logprobExtraGpuWaves' = logprobExtraGpuWaves, losslessFirewallBreach' = losslessFirewallBreach, recertPendingMask' = recertPendingMask, archivedSpans' = archivedSpans,
  }

  action step = any {
    stepTurn2OpenThinkPreservingTurn1Archive,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepObserveLogprobEntropyZeroWave(exactLossless)
    },
    stepTurn3AuditRecallAllArchivedSpans,
    stepTurn1ArchiveThinkAndPin,
    stepTurn2ClientStrippedVirtualHit__mut,
    stepTurn2ArchiveAndTurn3MultiSpanHit,
  }

  run runClientStrippedThreeTurnVirtualPrefixAndAudit =
    init
      .then(init)
      .then(stepTurn1ArchiveThinkAndPin)
      .then(stepTurn2ClientStrippedVirtualHit)
      .then(stepTurn2OpenThinkPreservingTurn1Archive)
      .then(stepObserveLogprobEntropyZeroWave(true))
      .then(stepObserveLogprobEntropyZeroWave(false))
      .then(stepTurn2ArchiveAndTurn3MultiSpanHit)
      .then(stepTurn3AuditRecallAllArchivedSpans)
}

module neg_single_slot_overwrite_leaks_turn1_think {
  import beyond_transformer_virtual_prefix_cot_base.*

  action stepTurn2OpenThinkPreservingTurn1Archive__mut: bool = all {
    (turnIdx == 2),
    archivedThinkBleed' = 40,
    archivedAuditMisses' = 0,
    logprobExtraGpuWaves' = logprobExtraGpuWaves, losslessFirewallBreach' = losslessFirewallBreach, recertPendingMask' = recertPendingMask, turnIdx' = turnIdx, archivedSpans' = archivedSpans, bodyReprefillTokens' = bodyReprefillTokens,
    ropeDiscontinuity' = ropeDiscontinuity, projectedOverflow' = projectedOverflow,
  }

  action step = any {
    stepTurn2OpenThinkPreservingTurn1Archive__mut,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepObserveLogprobEntropyZeroWave(exactLossless)
    },
    stepTurn3AuditRecallAllArchivedSpans,
    stepTurn1ArchiveThinkAndPin,
    stepTurn2ClientStrippedVirtualHit,
    stepTurn2ArchiveAndTurn3MultiSpanHit,
  }

  run runClientStrippedThreeTurnVirtualPrefixAndAudit =
    init
      .then(init)
      .then(stepTurn1ArchiveThinkAndPin)
      .then(stepTurn2ClientStrippedVirtualHit)
      .then(stepTurn2OpenThinkPreservingTurn1Archive)
      .then(stepObserveLogprobEntropyZeroWave(true))
      .then(stepObserveLogprobEntropyZeroWave(false))
      .then(stepTurn2ArchiveAndTurn3MultiSpanHit)
      .then(stepTurn3AuditRecallAllArchivedSpans)
}

module neg_archived_turn_audit_miss {
  import beyond_transformer_virtual_prefix_cot_base.*

  action stepTurn3AuditRecallAllArchivedSpans__mut: bool = all {
    (turnIdx == 3),
    (archivedSpans >= 2),
    archivedThinkBleed' = 0,
    archivedAuditMisses' = 1,
    logprobExtraGpuWaves' = logprobExtraGpuWaves, losslessFirewallBreach' = losslessFirewallBreach, recertPendingMask' = recertPendingMask, turnIdx' = turnIdx, archivedSpans' = archivedSpans, bodyReprefillTokens' = bodyReprefillTokens,
    ropeDiscontinuity' = ropeDiscontinuity, projectedOverflow' = projectedOverflow,
  }

  action step = any {
    stepTurn2OpenThinkPreservingTurn1Archive,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepObserveLogprobEntropyZeroWave(exactLossless)
    },
    stepTurn3AuditRecallAllArchivedSpans__mut,
    stepTurn1ArchiveThinkAndPin,
    stepTurn2ClientStrippedVirtualHit,
    stepTurn2ArchiveAndTurn3MultiSpanHit,
  }

  run runClientStrippedThreeTurnVirtualPrefixAndAudit =
    init
      .then(init)
      .then(stepTurn1ArchiveThinkAndPin)
      .then(stepTurn2ClientStrippedVirtualHit)
      .then(stepTurn2OpenThinkPreservingTurn1Archive)
      .then(stepObserveLogprobEntropyZeroWave(true))
      .then(stepObserveLogprobEntropyZeroWave(false))
      .then(stepTurn2ArchiveAndTurn3MultiSpanHit)
      .then(stepTurn3AuditRecallAllArchivedSpans)
}

module neg_logprob_entropy_spends_extra_gpu_wave {
  import beyond_transformer_virtual_prefix_cot_base.*

  action stepObserveLogprobEntropyZeroWave__mut(exactLossless: bool): bool = all {
    (turnIdx >= 1),
    logprobExtraGpuWaves' = 1,
    losslessFirewallBreach' = 0,
    recertPendingMask' = 1,
    archivedThinkBleed' = archivedThinkBleed, archivedAuditMisses' = archivedAuditMisses, turnIdx' = turnIdx, archivedSpans' = archivedSpans, bodyReprefillTokens' = bodyReprefillTokens, ropeDiscontinuity' = ropeDiscontinuity,
    projectedOverflow' = projectedOverflow,
  }

  action step = any {
    stepTurn2OpenThinkPreservingTurn1Archive,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepObserveLogprobEntropyZeroWave__mut(exactLossless)
    },
    stepTurn3AuditRecallAllArchivedSpans,
    stepTurn1ArchiveThinkAndPin,
    stepTurn2ClientStrippedVirtualHit,
    stepTurn2ArchiveAndTurn3MultiSpanHit,
  }

  run runClientStrippedThreeTurnVirtualPrefixAndAudit =
    init
      .then(init)
      .then(stepTurn1ArchiveThinkAndPin)
      .then(stepTurn2ClientStrippedVirtualHit)
      .then(stepTurn2OpenThinkPreservingTurn1Archive)
      .then(stepObserveLogprobEntropyZeroWave(true))
      .then(stepObserveLogprobEntropyZeroWave(false))
      .then(stepTurn2ArchiveAndTurn3MultiSpanHit)
      .then(stepTurn3AuditRecallAllArchivedSpans)
}

module neg_logprob_entropy_breaches_lossless {
  import beyond_transformer_virtual_prefix_cot_base.*

  action stepObserveLogprobEntropyZeroWave__mut(exactLossless: bool): bool = all {
    (turnIdx >= 1),
    logprobExtraGpuWaves' = 0,
    losslessFirewallBreach' = 1,
    recertPendingMask' = 1,
    archivedThinkBleed' = archivedThinkBleed, archivedAuditMisses' = archivedAuditMisses, turnIdx' = turnIdx, archivedSpans' = archivedSpans, bodyReprefillTokens' = bodyReprefillTokens, ropeDiscontinuity' = ropeDiscontinuity,
    projectedOverflow' = projectedOverflow,
  }

  action step = any {
    stepTurn2OpenThinkPreservingTurn1Archive,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepObserveLogprobEntropyZeroWave__mut(exactLossless)
    },
    stepTurn3AuditRecallAllArchivedSpans,
    stepTurn1ArchiveThinkAndPin,
    stepTurn2ClientStrippedVirtualHit,
    stepTurn2ArchiveAndTurn3MultiSpanHit,
  }

  run runClientStrippedThreeTurnVirtualPrefixAndAudit =
    init
      .then(init)
      .then(stepTurn1ArchiveThinkAndPin)
      .then(stepTurn2ClientStrippedVirtualHit)
      .then(stepTurn2OpenThinkPreservingTurn1Archive)
      .then(stepObserveLogprobEntropyZeroWave(true))
      .then(stepObserveLogprobEntropyZeroWave(false))
      .then(stepTurn2ArchiveAndTurn3MultiSpanHit)
      .then(stepTurn3AuditRecallAllArchivedSpans)
}
