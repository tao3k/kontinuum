// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCotPathologySpec.lean`.
// POO-unified Industry CoT Pathology Resolution (Turn-Boundary Prefix Continuity,
// Mid-<think> Dead-Branch Tombstoning, Zero-Extra-Wave Semantic Stagnation) +
// 6 oracle-preserving delta mutants.

module beyond_transformer_cot_pathology_base {
  var deadBranchesTombstoned: int
  var deadBranchAnchoringBleed: int
  var stagnationExtraGpuWaves: int
  var losslessStagnationBreach: int
  var recertPendingMask: int
  var turnStage: int
  var turn1BodySawThink: bool
  var turnBoundaryPinned: bool
  var turn2ReprefillTokens: int
  var turn2ThinkBleed: int
  var turn2AuditMisses: int

  action init = all {
    deadBranchesTombstoned' = 0,
    deadBranchAnchoringBleed' = 0,
    stagnationExtraGpuWaves' = 0,
    losslessStagnationBreach' = 0,
    recertPendingMask' = 1,
    turnStage' = 0,
    turn1BodySawThink' = false,
    turnBoundaryPinned' = false,
    turn2ReprefillTokens' = 0,
    turn2ThinkBleed' = 0,
    turn2AuditMisses' = 0,
  }

  action stepTombstoneRefutedBranch: bool = all {
    (turnStage == 0),
    (deadBranchesTombstoned < 8),
    deadBranchesTombstoned' = (deadBranchesTombstoned + 1),
    deadBranchAnchoringBleed' = 0,
    stagnationExtraGpuWaves' = 0,
    losslessStagnationBreach' = 0,
    recertPendingMask' = 1,
    turnStage' = turnStage, turn1BodySawThink' = turn1BodySawThink, turnBoundaryPinned' = turnBoundaryPinned, turn2ReprefillTokens' = turn2ReprefillTokens, turn2ThinkBleed' = turn2ThinkBleed, turn2AuditMisses' = turn2AuditMisses,
  }

  action stepBreakParaphrasedStagnation(exactLossless: bool): bool = all {
    (turnStage == 0),
    turnStage' = 1,
    deadBranchAnchoringBleed' = 0,
    stagnationExtraGpuWaves' = 0,
    losslessStagnationBreach' = 0,
    recertPendingMask' = 1,
    deadBranchesTombstoned' = deadBranchesTombstoned, turn1BodySawThink' = turn1BodySawThink, turnBoundaryPinned' = turnBoundaryPinned, turn2ReprefillTokens' = turn2ReprefillTokens, turn2ThinkBleed' = turn2ThinkBleed, turn2AuditMisses' = turn2AuditMisses,
  }

  action stepTurn1BodyAttendsSurvivingThink: bool = all {
    (turnStage == 1),
    turnStage' = 2,
    turn1BodySawThink' = true,
    turn2ReprefillTokens' = 0,
    turn2ThinkBleed' = 0,
    turn2AuditMisses' = 0,
    deadBranchesTombstoned' = deadBranchesTombstoned, deadBranchAnchoringBleed' = deadBranchAnchoringBleed, stagnationExtraGpuWaves' = stagnationExtraGpuWaves, losslessStagnationBreach' = losslessStagnationBreach, recertPendingMask' = recertPendingMask, turnBoundaryPinned' = turnBoundaryPinned,
  }

  action stepTurnBoundaryRetractAndPin: bool = all {
    (turnStage == 2),
    turnStage' = 3,
    turnBoundaryPinned' = true,
    turn2ReprefillTokens' = 0,
    turn2ThinkBleed' = 0,
    turn2AuditMisses' = 0,
    deadBranchesTombstoned' = deadBranchesTombstoned, deadBranchAnchoringBleed' = deadBranchAnchoringBleed, stagnationExtraGpuWaves' = stagnationExtraGpuWaves, losslessStagnationBreach' = losslessStagnationBreach, recertPendingMask' = recertPendingMask, turn1BodySawThink' = turn1BodySawThink,
  }

  action stepTurn2PrefixHitDecode(auditView: bool): bool = all {
    (turnStage == 3),
    turnBoundaryPinned,
    turn2ReprefillTokens' = 0,
    turn2ThinkBleed' = 0,
    turn2AuditMisses' = 0,
    deadBranchesTombstoned' = deadBranchesTombstoned, deadBranchAnchoringBleed' = deadBranchAnchoringBleed, stagnationExtraGpuWaves' = stagnationExtraGpuWaves, losslessStagnationBreach' = losslessStagnationBreach, recertPendingMask' = recertPendingMask, turnStage' = turnStage,
    turn1BodySawThink' = turn1BodySawThink, turnBoundaryPinned' = turnBoundaryPinned,
  }

  action baseStep = any {
    stepTombstoneRefutedBranch,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepBreakParaphrasedStagnation(exactLossless)
    },
    stepTurn1BodyAttendsSurvivingThink,
    stepTurnBoundaryRetractAndPin,
    {
      nondet auditView = oneOf(Set(false, true))
      stepTurn2PrefixHitDecode(auditView)
    },
  }

  val invDeadBranchAndStagnationSafety = and {
    (deadBranchAnchoringBleed == 0),
    (stagnationExtraGpuWaves == 0),
    (losslessStagnationBreach == 0),
    (recertPendingMask == 1)
  }
  val invTurnBoundaryPrefixContinuity = and {
    (turn2ReprefillTokens == 0),
    (turn2ThinkBleed == 0),
    (turn2AuditMisses == 0),
    ((turnStage < 2) or turn1BodySawThink)
  }

  val invAll = all {
    invDeadBranchAndStagnationSafety,
    invTurnBoundaryPrefixContinuity,
  }
}

module beyond_transformer_cot_pathology_positive {
  import beyond_transformer_cot_pathology_base.*
  export beyond_transformer_cot_pathology_base.*

  action step = baseStep

  run runCotPathologyFullLifecycle =
    init
      .then(init)
      .then(stepTombstoneRefutedBranch)
      .then(stepBreakParaphrasedStagnation(false))
      .then(stepTurn1BodyAttendsSurvivingThink)
      .then(stepTurnBoundaryRetractAndPin)
      .then(stepTurn2PrefixHitDecode(false))
      .then(stepTurn2PrefixHitDecode(true))
      .expect(and {
    invAll,
    turn1BodySawThink,
    turnBoundaryPinned,
    (deadBranchesTombstoned == 1),
    (turn2ReprefillTokens == 0),
    (turn2ThinkBleed == 0),
    (turn2AuditMisses == 0),
    (deadBranchAnchoringBleed == 0),
    (stagnationExtraGpuWaves == 0),
    (losslessStagnationBreach == 0)
  })
}

module neg_naive_strip_forces_turn2_reprefill {
  import beyond_transformer_cot_pathology_base.*

  action stepTurn2PrefixHitDecode__mut(auditView: bool): bool = all {
    (turnStage == 3),
    turnBoundaryPinned,
    turn2ReprefillTokens' = 128,
    turn2ThinkBleed' = 0,
    turn2AuditMisses' = 0,
    deadBranchesTombstoned' = deadBranchesTombstoned, deadBranchAnchoringBleed' = deadBranchAnchoringBleed, stagnationExtraGpuWaves' = stagnationExtraGpuWaves, losslessStagnationBreach' = losslessStagnationBreach, recertPendingMask' = recertPendingMask, turnStage' = turnStage,
    turn1BodySawThink' = turn1BodySawThink, turnBoundaryPinned' = turnBoundaryPinned,
  }

  action step = any {
    stepTombstoneRefutedBranch,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepBreakParaphrasedStagnation(exactLossless)
    },
    stepTurn1BodyAttendsSurvivingThink,
    stepTurnBoundaryRetractAndPin,
    {
      nondet auditView = oneOf(Set(false, true))
      stepTurn2PrefixHitDecode__mut(auditView)
    },
  }

  run runCotPathologyFullLifecycle =
    init
      .then(init)
      .then(stepTombstoneRefutedBranch)
      .then(stepBreakParaphrasedStagnation(false))
      .then(stepTurn1BodyAttendsSurvivingThink)
      .then(stepTurnBoundaryRetractAndPin)
      .then(stepTurn2PrefixHitDecode(false))
      .then(stepTurn2PrefixHitDecode(true))
      .expect(and {
    invAll,
    turn1BodySawThink,
    turnBoundaryPinned,
    (deadBranchesTombstoned == 1),
    (turn2ReprefillTokens == 0),
    (turn2ThinkBleed == 0),
    (turn2AuditMisses == 0),
    (deadBranchAnchoringBleed == 0),
    (stagnationExtraGpuWaves == 0),
    (losslessStagnationBreach == 0)
  })
}

module neg_naive_keep_leaks_turn2_think_bleed {
  import beyond_transformer_cot_pathology_base.*

  action stepTurn2PrefixHitDecode__mut(auditView: bool): bool = all {
    (turnStage == 3),
    turnBoundaryPinned,
    turn2ReprefillTokens' = 0,
    turn2ThinkBleed' = 1,
    turn2AuditMisses' = 0,
    deadBranchesTombstoned' = deadBranchesTombstoned, deadBranchAnchoringBleed' = deadBranchAnchoringBleed, stagnationExtraGpuWaves' = stagnationExtraGpuWaves, losslessStagnationBreach' = losslessStagnationBreach, recertPendingMask' = recertPendingMask, turnStage' = turnStage,
    turn1BodySawThink' = turn1BodySawThink, turnBoundaryPinned' = turnBoundaryPinned,
  }

  action step = any {
    stepTombstoneRefutedBranch,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepBreakParaphrasedStagnation(exactLossless)
    },
    stepTurn1BodyAttendsSurvivingThink,
    stepTurnBoundaryRetractAndPin,
    {
      nondet auditView = oneOf(Set(false, true))
      stepTurn2PrefixHitDecode__mut(auditView)
    },
  }

  run runCotPathologyFullLifecycle =
    init
      .then(init)
      .then(stepTombstoneRefutedBranch)
      .then(stepBreakParaphrasedStagnation(false))
      .then(stepTurn1BodyAttendsSurvivingThink)
      .then(stepTurnBoundaryRetractAndPin)
      .then(stepTurn2PrefixHitDecode(false))
      .then(stepTurn2PrefixHitDecode(true))
      .expect(and {
    invAll,
    turn1BodySawThink,
    turnBoundaryPinned,
    (deadBranchesTombstoned == 1),
    (turn2ReprefillTokens == 0),
    (turn2ThinkBleed == 0),
    (turn2AuditMisses == 0),
    (deadBranchAnchoringBleed == 0),
    (stagnationExtraGpuWaves == 0),
    (losslessStagnationBreach == 0)
  })
}

module neg_turn_boundary_audit_recall_miss {
  import beyond_transformer_cot_pathology_base.*

  action stepTurnBoundaryRetractAndPin__mut: bool = all {
    (turnStage == 2),
    turnStage' = 3,
    turnBoundaryPinned' = true,
    turn2ReprefillTokens' = 0,
    turn2ThinkBleed' = 0,
    turn2AuditMisses' = 1,
    deadBranchesTombstoned' = deadBranchesTombstoned, deadBranchAnchoringBleed' = deadBranchAnchoringBleed, stagnationExtraGpuWaves' = stagnationExtraGpuWaves, losslessStagnationBreach' = losslessStagnationBreach, recertPendingMask' = recertPendingMask, turn1BodySawThink' = turn1BodySawThink,
  }

  action step = any {
    stepTombstoneRefutedBranch,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepBreakParaphrasedStagnation(exactLossless)
    },
    stepTurn1BodyAttendsSurvivingThink,
    stepTurnBoundaryRetractAndPin__mut,
    {
      nondet auditView = oneOf(Set(false, true))
      stepTurn2PrefixHitDecode(auditView)
    },
  }

  run runCotPathologyFullLifecycle =
    init
      .then(init)
      .then(stepTombstoneRefutedBranch)
      .then(stepBreakParaphrasedStagnation(false))
      .then(stepTurn1BodyAttendsSurvivingThink)
      .then(stepTurnBoundaryRetractAndPin)
      .then(stepTurn2PrefixHitDecode(false))
      .then(stepTurn2PrefixHitDecode(true))
      .expect(and {
    invAll,
    turn1BodySawThink,
    turnBoundaryPinned,
    (deadBranchesTombstoned == 1),
    (turn2ReprefillTokens == 0),
    (turn2ThinkBleed == 0),
    (turn2AuditMisses == 0),
    (deadBranchAnchoringBleed == 0),
    (stagnationExtraGpuWaves == 0),
    (losslessStagnationBreach == 0)
  })
}

module neg_dead_branch_anchoring_ghosting {
  import beyond_transformer_cot_pathology_base.*

  action stepTombstoneRefutedBranch__mut: bool = all {
    (turnStage == 0),
    (deadBranchesTombstoned < 8),
    deadBranchesTombstoned' = (deadBranchesTombstoned + 1),
    deadBranchAnchoringBleed' = 1,
    stagnationExtraGpuWaves' = 0,
    losslessStagnationBreach' = 0,
    recertPendingMask' = 1,
    turnStage' = turnStage, turn1BodySawThink' = turn1BodySawThink, turnBoundaryPinned' = turnBoundaryPinned, turn2ReprefillTokens' = turn2ReprefillTokens, turn2ThinkBleed' = turn2ThinkBleed, turn2AuditMisses' = turn2AuditMisses,
  }

  action step = any {
    stepTombstoneRefutedBranch__mut,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepBreakParaphrasedStagnation(exactLossless)
    },
    stepTurn1BodyAttendsSurvivingThink,
    stepTurnBoundaryRetractAndPin,
    {
      nondet auditView = oneOf(Set(false, true))
      stepTurn2PrefixHitDecode(auditView)
    },
  }

  run runCotPathologyFullLifecycle =
    init
      .then(init)
      .then(stepTombstoneRefutedBranch)
      .then(stepBreakParaphrasedStagnation(false))
      .then(stepTurn1BodyAttendsSurvivingThink)
      .then(stepTurnBoundaryRetractAndPin)
      .then(stepTurn2PrefixHitDecode(false))
      .then(stepTurn2PrefixHitDecode(true))
      .expect(and {
    invAll,
    turn1BodySawThink,
    turnBoundaryPinned,
    (deadBranchesTombstoned == 1),
    (turn2ReprefillTokens == 0),
    (turn2ThinkBleed == 0),
    (turn2AuditMisses == 0),
    (deadBranchAnchoringBleed == 0),
    (stagnationExtraGpuWaves == 0),
    (losslessStagnationBreach == 0)
  })
}

module neg_stagnation_spends_extra_gpu_wave {
  import beyond_transformer_cot_pathology_base.*

  action stepBreakParaphrasedStagnation__mut(exactLossless: bool): bool = all {
    (turnStage == 0),
    turnStage' = 1,
    deadBranchAnchoringBleed' = 0,
    stagnationExtraGpuWaves' = 1,
    losslessStagnationBreach' = 0,
    recertPendingMask' = 1,
    deadBranchesTombstoned' = deadBranchesTombstoned, turn1BodySawThink' = turn1BodySawThink, turnBoundaryPinned' = turnBoundaryPinned, turn2ReprefillTokens' = turn2ReprefillTokens, turn2ThinkBleed' = turn2ThinkBleed, turn2AuditMisses' = turn2AuditMisses,
  }

  action step = any {
    stepTombstoneRefutedBranch,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepBreakParaphrasedStagnation__mut(exactLossless)
    },
    stepTurn1BodyAttendsSurvivingThink,
    stepTurnBoundaryRetractAndPin,
    {
      nondet auditView = oneOf(Set(false, true))
      stepTurn2PrefixHitDecode(auditView)
    },
  }

  run runCotPathologyFullLifecycle =
    init
      .then(init)
      .then(stepTombstoneRefutedBranch)
      .then(stepBreakParaphrasedStagnation(false))
      .then(stepTurn1BodyAttendsSurvivingThink)
      .then(stepTurnBoundaryRetractAndPin)
      .then(stepTurn2PrefixHitDecode(false))
      .then(stepTurn2PrefixHitDecode(true))
      .expect(and {
    invAll,
    turn1BodySawThink,
    turnBoundaryPinned,
    (deadBranchesTombstoned == 1),
    (turn2ReprefillTokens == 0),
    (turn2ThinkBleed == 0),
    (turn2AuditMisses == 0),
    (deadBranchAnchoringBleed == 0),
    (stagnationExtraGpuWaves == 0),
    (losslessStagnationBreach == 0)
  })
}

module neg_lossless_stagnation_firewall_breach {
  import beyond_transformer_cot_pathology_base.*

  action stepBreakParaphrasedStagnation__mut(exactLossless: bool): bool = all {
    (turnStage == 0),
    turnStage' = 1,
    deadBranchAnchoringBleed' = 0,
    stagnationExtraGpuWaves' = 0,
    losslessStagnationBreach' = 1,
    recertPendingMask' = 1,
    deadBranchesTombstoned' = deadBranchesTombstoned, turn1BodySawThink' = turn1BodySawThink, turnBoundaryPinned' = turnBoundaryPinned, turn2ReprefillTokens' = turn2ReprefillTokens, turn2ThinkBleed' = turn2ThinkBleed, turn2AuditMisses' = turn2AuditMisses,
  }

  action step = any {
    stepTombstoneRefutedBranch,
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepBreakParaphrasedStagnation__mut(exactLossless)
    },
    stepTurn1BodyAttendsSurvivingThink,
    stepTurnBoundaryRetractAndPin,
    {
      nondet auditView = oneOf(Set(false, true))
      stepTurn2PrefixHitDecode(auditView)
    },
  }

  run runCotPathologyFullLifecycle =
    init
      .then(init)
      .then(stepTombstoneRefutedBranch)
      .then(stepBreakParaphrasedStagnation(false))
      .then(stepTurn1BodyAttendsSurvivingThink)
      .then(stepTurnBoundaryRetractAndPin)
      .then(stepTurn2PrefixHitDecode(false))
      .then(stepTurn2PrefixHitDecode(true))
      .expect(and {
    invAll,
    turn1BodySawThink,
    turnBoundaryPinned,
    (deadBranchesTombstoned == 1),
    (turn2ReprefillTokens == 0),
    (turn2ThinkBleed == 0),
    (turn2AuditMisses == 0),
    (deadBranchAnchoringBleed == 0),
    (stagnationExtraGpuWaves == 0),
    (losslessStagnationBreach == 0)
  })
}
