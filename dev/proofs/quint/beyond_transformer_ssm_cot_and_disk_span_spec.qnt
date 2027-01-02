// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerSsmCotAndDiskSpanSpec.lean`.
// POO-unified Hybrid-SSM Pre-<think> Clean-State Checkpointing, RoPE-Safe BPE Delimiter Resync,
// and Domain-Fenced Disk CoT Span Sidecar Integrity + 6 oracle-preserving mutants.

module beyond_transformer_ssm_cot_and_disk_span_base {
  var bpeResyncStage: int
  var bpeRopeDrift: int
  var bpeUnmaskedGhosts: int
  var diskStage: int
  var diskZombieThinkTokens: int
  var tamperedHydrateAccepted: int
  var ssmStage: int
  var preThinkSnapshotCaptured: int
  var ssmTaintTokens: int
  var turn2PromptReprefill: int

  action init = all {
    bpeResyncStage' = 0,
    bpeRopeDrift' = 0,
    bpeUnmaskedGhosts' = 0,
    diskStage' = 0,
    diskZombieThinkTokens' = 0,
    tamperedHydrateAccepted' = 0,
    ssmStage' = 0,
    preThinkSnapshotCaptured' = 0,
    ssmTaintTokens' = 0,
    turn2PromptReprefill' = 0,
  }

  action stepBpeDelimiterAbsorbedResync: bool = all {
    (bpeResyncStage == 0),
    bpeResyncStage' = 1,
    bpeRopeDrift' = 0,
    bpeUnmaskedGhosts' = 0,
    diskStage' = diskStage, diskZombieThinkTokens' = diskZombieThinkTokens, tamperedHydrateAccepted' = tamperedHydrateAccepted, ssmStage' = ssmStage, preThinkSnapshotCaptured' = preThinkSnapshotCaptured, ssmTaintTokens' = ssmTaintTokens,
    turn2PromptReprefill' = turn2PromptReprefill,
  }

  action stepDiskPersistAndCleanHydrateSidecar: bool = all {
    (diskStage == 0),
    diskStage' = 1,
    diskZombieThinkTokens' = 0,
    bpeResyncStage' = bpeResyncStage, bpeRopeDrift' = bpeRopeDrift, bpeUnmaskedGhosts' = bpeUnmaskedGhosts, tamperedHydrateAccepted' = tamperedHydrateAccepted, ssmStage' = ssmStage, preThinkSnapshotCaptured' = preThinkSnapshotCaptured,
    ssmTaintTokens' = ssmTaintTokens, turn2PromptReprefill' = turn2PromptReprefill,
  }

  action stepDiskRejectTamperedSidecarFailClosed: bool = all {
    (diskStage == 1),
    diskStage' = 2,
    diskZombieThinkTokens' = 0,
    tamperedHydrateAccepted' = 0,
    bpeResyncStage' = bpeResyncStage, bpeRopeDrift' = bpeRopeDrift, bpeUnmaskedGhosts' = bpeUnmaskedGhosts, ssmStage' = ssmStage, preThinkSnapshotCaptured' = preThinkSnapshotCaptured, ssmTaintTokens' = ssmTaintTokens,
    turn2PromptReprefill' = turn2PromptReprefill,
  }

  action stepCapturePreThinkSsmSnapshot: bool = all {
    (ssmStage == 0),
    ssmStage' = 1,
    preThinkSnapshotCaptured' = 1,
    bpeResyncStage' = bpeResyncStage, bpeRopeDrift' = bpeRopeDrift, bpeUnmaskedGhosts' = bpeUnmaskedGhosts, diskStage' = diskStage, diskZombieThinkTokens' = diskZombieThinkTokens, tamperedHydrateAccepted' = tamperedHydrateAccepted,
    ssmTaintTokens' = ssmTaintTokens, turn2PromptReprefill' = turn2PromptReprefill,
  }

  action stepTurnBoundaryRestoreAndReplayBody: bool = all {
    (ssmStage == 1),
    (preThinkSnapshotCaptured == 1),
    ssmStage' = 2,
    ssmTaintTokens' = 0,
    turn2PromptReprefill' = 0,
    bpeResyncStage' = bpeResyncStage, bpeRopeDrift' = bpeRopeDrift, bpeUnmaskedGhosts' = bpeUnmaskedGhosts, diskStage' = diskStage, diskZombieThinkTokens' = diskZombieThinkTokens, tamperedHydrateAccepted' = tamperedHydrateAccepted,
    preThinkSnapshotCaptured' = preThinkSnapshotCaptured,
  }

  action stepTurn2HybridSsmCleanHit: bool = all {
    (ssmStage == 2),
    ssmStage' = 3,
    ssmTaintTokens' = 0,
    turn2PromptReprefill' = 0,
    bpeResyncStage' = bpeResyncStage, bpeRopeDrift' = bpeRopeDrift, bpeUnmaskedGhosts' = bpeUnmaskedGhosts, diskStage' = diskStage, diskZombieThinkTokens' = diskZombieThinkTokens, tamperedHydrateAccepted' = tamperedHydrateAccepted,
    preThinkSnapshotCaptured' = preThinkSnapshotCaptured,
  }

  action baseStep = any {
    stepBpeDelimiterAbsorbedResync,
    stepDiskPersistAndCleanHydrateSidecar,
    stepDiskRejectTamperedSidecarFailClosed,
    stepCapturePreThinkSsmSnapshot,
    stepTurnBoundaryRestoreAndReplayBody,
    stepTurn2HybridSsmCleanHit,
  }

  val invBpeDelimiterResyncZeroRopeDrift = (bpeRopeDrift == 0)
  val invBpeDelimiterResyncZeroUnmaskedGhosts = (bpeUnmaskedGhosts == 0)
  val invDiskSidecarZeroZombieThink = (diskZombieThinkTokens == 0)
  val invDiskTamperedSidecarRejected = (tamperedHydrateAccepted == 0)
  val invSsmCleanZeroTaint = (ssmTaintTokens == 0)
  val invSsmTurn2ZeroPromptReprefill = (turn2PromptReprefill == 0)

  val invAll = all {
    invBpeDelimiterResyncZeroRopeDrift,
    invBpeDelimiterResyncZeroUnmaskedGhosts,
    invDiskSidecarZeroZombieThink,
    invDiskTamperedSidecarRejected,
    invSsmCleanZeroTaint,
    invSsmTurn2ZeroPromptReprefill,
  }
}

module beyond_transformer_ssm_cot_and_disk_span_positive {
  import beyond_transformer_ssm_cot_and_disk_span_base.*
  export beyond_transformer_ssm_cot_and_disk_span_base.*

  action step = baseStep

  run runSsmCleanCheckpointBpeResyncAndDiskSidecar =
    init
      .then(init)
      .then(stepCapturePreThinkSsmSnapshot)
      .then(stepTurnBoundaryRestoreAndReplayBody)
      .then(stepTurn2HybridSsmCleanHit)
      .then(stepBpeDelimiterAbsorbedResync)
      .then(stepDiskPersistAndCleanHydrateSidecar)
      .then(stepDiskRejectTamperedSidecarFailClosed)
}

module neg_kv_mask_only_leaks_ssm_taint {
  import beyond_transformer_ssm_cot_and_disk_span_base.*

  action stepTurnBoundaryRestoreAndReplayBody__mut: bool = all {
    (ssmStage == 1),
    (preThinkSnapshotCaptured == 1),
    ssmStage' = 2,
    ssmTaintTokens' = 64,
    turn2PromptReprefill' = 0,
    bpeResyncStage' = bpeResyncStage, bpeRopeDrift' = bpeRopeDrift, bpeUnmaskedGhosts' = bpeUnmaskedGhosts, diskStage' = diskStage, diskZombieThinkTokens' = diskZombieThinkTokens, tamperedHydrateAccepted' = tamperedHydrateAccepted,
    preThinkSnapshotCaptured' = preThinkSnapshotCaptured,
  }

  action step = any {
    stepBpeDelimiterAbsorbedResync,
    stepDiskPersistAndCleanHydrateSidecar,
    stepDiskRejectTamperedSidecarFailClosed,
    stepCapturePreThinkSsmSnapshot,
    stepTurnBoundaryRestoreAndReplayBody__mut,
    stepTurn2HybridSsmCleanHit,
  }

  run runSsmCleanCheckpointBpeResyncAndDiskSidecar =
    init
      .then(init)
      .then(stepCapturePreThinkSsmSnapshot)
      .then(stepTurnBoundaryRestoreAndReplayBody)
      .then(stepTurn2HybridSsmCleanHit)
      .then(stepBpeDelimiterAbsorbedResync)
      .then(stepDiskPersistAndCleanHydrateSidecar)
      .then(stepDiskRejectTamperedSidecarFailClosed)
}

module neg_ssm_fail_closed_forces_prompt_reprefill {
  import beyond_transformer_ssm_cot_and_disk_span_base.*

  action stepTurn2HybridSsmCleanHit__mut: bool = all {
    (ssmStage == 2),
    ssmStage' = 3,
    ssmTaintTokens' = 0,
    turn2PromptReprefill' = 512,
    bpeResyncStage' = bpeResyncStage, bpeRopeDrift' = bpeRopeDrift, bpeUnmaskedGhosts' = bpeUnmaskedGhosts, diskStage' = diskStage, diskZombieThinkTokens' = diskZombieThinkTokens, tamperedHydrateAccepted' = tamperedHydrateAccepted,
    preThinkSnapshotCaptured' = preThinkSnapshotCaptured,
  }

  action step = any {
    stepBpeDelimiterAbsorbedResync,
    stepDiskPersistAndCleanHydrateSidecar,
    stepDiskRejectTamperedSidecarFailClosed,
    stepCapturePreThinkSsmSnapshot,
    stepTurnBoundaryRestoreAndReplayBody,
    stepTurn2HybridSsmCleanHit__mut,
  }

  run runSsmCleanCheckpointBpeResyncAndDiskSidecar =
    init
      .then(init)
      .then(stepCapturePreThinkSsmSnapshot)
      .then(stepTurnBoundaryRestoreAndReplayBody)
      .then(stepTurn2HybridSsmCleanHit)
      .then(stepBpeDelimiterAbsorbedResync)
      .then(stepDiskPersistAndCleanHydrateSidecar)
      .then(stepDiskRejectTamperedSidecarFailClosed)
}

module neg_bpe_uncompensated_skip_causes_rope_drift {
  import beyond_transformer_ssm_cot_and_disk_span_base.*

  action stepBpeDelimiterAbsorbedResync__mut: bool = all {
    (bpeResyncStage == 0),
    bpeResyncStage' = 1,
    bpeRopeDrift' = 1,
    bpeUnmaskedGhosts' = 0,
    diskStage' = diskStage, diskZombieThinkTokens' = diskZombieThinkTokens, tamperedHydrateAccepted' = tamperedHydrateAccepted, ssmStage' = ssmStage, preThinkSnapshotCaptured' = preThinkSnapshotCaptured, ssmTaintTokens' = ssmTaintTokens,
    turn2PromptReprefill' = turn2PromptReprefill,
  }

  action step = any {
    stepBpeDelimiterAbsorbedResync__mut,
    stepDiskPersistAndCleanHydrateSidecar,
    stepDiskRejectTamperedSidecarFailClosed,
    stepCapturePreThinkSsmSnapshot,
    stepTurnBoundaryRestoreAndReplayBody,
    stepTurn2HybridSsmCleanHit,
  }

  run runSsmCleanCheckpointBpeResyncAndDiskSidecar =
    init
      .then(init)
      .then(stepCapturePreThinkSsmSnapshot)
      .then(stepTurnBoundaryRestoreAndReplayBody)
      .then(stepTurn2HybridSsmCleanHit)
      .then(stepBpeDelimiterAbsorbedResync)
      .then(stepDiskPersistAndCleanHydrateSidecar)
      .then(stepDiskRejectTamperedSidecarFailClosed)
}

module neg_bpe_unmasked_delimiter_leaks_ghost {
  import beyond_transformer_ssm_cot_and_disk_span_base.*

  action stepBpeDelimiterAbsorbedResync__mut: bool = all {
    (bpeResyncStage == 0),
    bpeResyncStage' = 1,
    bpeRopeDrift' = 0,
    bpeUnmaskedGhosts' = 1,
    diskStage' = diskStage, diskZombieThinkTokens' = diskZombieThinkTokens, tamperedHydrateAccepted' = tamperedHydrateAccepted, ssmStage' = ssmStage, preThinkSnapshotCaptured' = preThinkSnapshotCaptured, ssmTaintTokens' = ssmTaintTokens,
    turn2PromptReprefill' = turn2PromptReprefill,
  }

  action step = any {
    stepBpeDelimiterAbsorbedResync__mut,
    stepDiskPersistAndCleanHydrateSidecar,
    stepDiskRejectTamperedSidecarFailClosed,
    stepCapturePreThinkSsmSnapshot,
    stepTurnBoundaryRestoreAndReplayBody,
    stepTurn2HybridSsmCleanHit,
  }

  run runSsmCleanCheckpointBpeResyncAndDiskSidecar =
    init
      .then(init)
      .then(stepCapturePreThinkSsmSnapshot)
      .then(stepTurnBoundaryRestoreAndReplayBody)
      .then(stepTurn2HybridSsmCleanHit)
      .then(stepBpeDelimiterAbsorbedResync)
      .then(stepDiskPersistAndCleanHydrateSidecar)
      .then(stepDiskRejectTamperedSidecarFailClosed)
}

module neg_disk_hydrate_without_sidecar_resurrects_zombie {
  import beyond_transformer_ssm_cot_and_disk_span_base.*

  action stepDiskPersistAndCleanHydrateSidecar__mut: bool = all {
    (diskStage == 0),
    diskStage' = 1,
    diskZombieThinkTokens' = 128,
    bpeResyncStage' = bpeResyncStage, bpeRopeDrift' = bpeRopeDrift, bpeUnmaskedGhosts' = bpeUnmaskedGhosts, tamperedHydrateAccepted' = tamperedHydrateAccepted, ssmStage' = ssmStage, preThinkSnapshotCaptured' = preThinkSnapshotCaptured,
    ssmTaintTokens' = ssmTaintTokens, turn2PromptReprefill' = turn2PromptReprefill,
  }

  action step = any {
    stepBpeDelimiterAbsorbedResync,
    stepDiskPersistAndCleanHydrateSidecar__mut,
    stepDiskRejectTamperedSidecarFailClosed,
    stepCapturePreThinkSsmSnapshot,
    stepTurnBoundaryRestoreAndReplayBody,
    stepTurn2HybridSsmCleanHit,
  }

  run runSsmCleanCheckpointBpeResyncAndDiskSidecar =
    init
      .then(init)
      .then(stepCapturePreThinkSsmSnapshot)
      .then(stepTurnBoundaryRestoreAndReplayBody)
      .then(stepTurn2HybridSsmCleanHit)
      .then(stepBpeDelimiterAbsorbedResync)
      .then(stepDiskPersistAndCleanHydrateSidecar)
      .then(stepDiskRejectTamperedSidecarFailClosed)
}

module neg_disk_accepts_tampered_sidecar {
  import beyond_transformer_ssm_cot_and_disk_span_base.*

  action stepDiskRejectTamperedSidecarFailClosed__mut: bool = all {
    (diskStage == 1),
    diskStage' = 2,
    diskZombieThinkTokens' = 0,
    tamperedHydrateAccepted' = 1,
    bpeResyncStage' = bpeResyncStage, bpeRopeDrift' = bpeRopeDrift, bpeUnmaskedGhosts' = bpeUnmaskedGhosts, ssmStage' = ssmStage, preThinkSnapshotCaptured' = preThinkSnapshotCaptured, ssmTaintTokens' = ssmTaintTokens,
    turn2PromptReprefill' = turn2PromptReprefill,
  }

  action step = any {
    stepBpeDelimiterAbsorbedResync,
    stepDiskPersistAndCleanHydrateSidecar,
    stepDiskRejectTamperedSidecarFailClosed__mut,
    stepCapturePreThinkSsmSnapshot,
    stepTurnBoundaryRestoreAndReplayBody,
    stepTurn2HybridSsmCleanHit,
  }

  run runSsmCleanCheckpointBpeResyncAndDiskSidecar =
    init
      .then(init)
      .then(stepCapturePreThinkSsmSnapshot)
      .then(stepTurnBoundaryRestoreAndReplayBody)
      .then(stepTurn2HybridSsmCleanHit)
      .then(stepBpeDelimiterAbsorbedResync)
      .then(stepDiskPersistAndCleanHydrateSidecar)
      .then(stepDiskRejectTamperedSidecarFailClosed)
}
