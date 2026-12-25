// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint concurrent state-machine model for the 3-Stage Lock-Free Gambit SMP
// Actor Wave Pipeline (`three_stage_actor_wave_pipeline_spec.qnt`).

module three_stage_actor_wave_pipeline_spec {
  pure val RING_CAP: int = 4

  var gpuProduced: int
  var r1Head: int
  var r1Tail: int
  var r1Closed: bool

  var stabEvaluated: int
  var stabApproved: int
  var stabStopped: bool
  var stopRequested: bool

  var r2Head: int
  var r2Tail: int
  var r2Closed: bool

  var egressEmitted: int
  var egressDone: bool
  var govDirectivesSent: int
  var govDirectivesApplied: int

  action init = all {
    gpuProduced' = 0,
    r1Head' = 0,
    r1Tail' = 0,
    r1Closed' = false,
    stabEvaluated' = 0,
    stabApproved' = 0,
    stabStopped' = false,
    stopRequested' = false,
    r2Head' = 0,
    r2Tail' = 0,
    r2Closed' = false,
    egressEmitted' = 0,
    egressDone' = false,
    govDirectivesSent' = 0,
    govDirectivesApplied' = 0,
  }

  // Stage 1 (GPU Feeder): produce wave & push into Ring 1 (S1 -> S2)
  action stage1ProduceWave = all {
    not(r1Closed),
    not(stopRequested),
    r1Tail - r1Head < RING_CAP,
    gpuProduced' = gpuProduced + 1,
    r1Tail' = r1Tail + 1,
    r1Head' = r1Head,
    r1Closed' = r1Closed,
    stabEvaluated' = stabEvaluated,
    stabApproved' = stabApproved,
    stabStopped' = stabStopped,
    stopRequested' = stopRequested,
    r2Head' = r2Head,
    r2Tail' = r2Tail,
    r2Closed' = r2Closed,
    egressEmitted' = egressEmitted,
    egressDone' = egressDone,
    govDirectivesSent' = govDirectivesSent,
    govDirectivesApplied' = govDirectivesApplied,
  }

  // Stage 1 drains pending atomic governance directive from Stage 2
  action stage1ApplyDirective = all {
    govDirectivesApplied < govDirectivesSent,
    govDirectivesApplied' = govDirectivesSent,
    gpuProduced' = gpuProduced,
    r1Head' = r1Head,
    r1Tail' = r1Tail,
    r1Closed' = r1Closed,
    stabEvaluated' = stabEvaluated,
    stabApproved' = stabApproved,
    stabStopped' = stabStopped,
    stopRequested' = stopRequested,
    r2Head' = r2Head,
    r2Tail' = r2Tail,
    r2Closed' = r2Closed,
    egressEmitted' = egressEmitted,
    egressDone' = egressDone,
    govDirectivesSent' = govDirectivesSent,
  }

  // Stage 1 finishes turn (EOS / max_tokens / stopRequested) -> closes Ring 1
  action stage1Close = all {
    not(r1Closed),
    r1Closed' = true,
    gpuProduced' = gpuProduced,
    r1Head' = r1Head,
    r1Tail' = r1Tail,
    stabEvaluated' = stabEvaluated,
    stabApproved' = stabApproved,
    stabStopped' = stabStopped,
    stopRequested' = stopRequested,
    r2Head' = r2Head,
    r2Tail' = r2Tail,
    r2Closed' = r2Closed,
    egressEmitted' = egressEmitted,
    egressDone' = egressDone,
    govDirectivesSent' = govDirectivesSent,
    govDirectivesApplied' = govDirectivesApplied,
  }

  // Stage 2 (Stability Actor): pop wave from Ring 1, approve healthy wave -> push to Ring 2
  action stage2ApproveWave = all {
    not(r2Closed),
    not(stabStopped),
    r1Head < r1Tail,
    r2Tail - r2Head < RING_CAP,
    r1Head' = r1Head + 1,
    stabEvaluated' = stabEvaluated + 1,
    stabApproved' = stabApproved + 1,
    r2Tail' = r2Tail + 1,
    gpuProduced' = gpuProduced,
    r1Tail' = r1Tail,
    r1Closed' = r1Closed,
    stabStopped' = stabStopped,
    stopRequested' = stopRequested,
    r2Head' = r2Head,
    r2Closed' = r2Closed,
    egressEmitted' = egressEmitted,
    egressDone' = egressDone,
    govDirectivesSent' = govDirectivesSent,
    govDirectivesApplied' = govDirectivesApplied,
  }

  // Stage 2 detects periodic loop/stop: truncates & approves final wave (or drops), arms stop fence!
  action stage2TriggerStopFence = all {
    not(r2Closed),
    not(stabStopped),
    r1Head < r1Tail,
    r2Tail - r2Head < RING_CAP,
    r1Head' = r1Head + 1,
    stabEvaluated' = stabEvaluated + 1,
    stabApproved' = stabApproved + 1,
    stabStopped' = true,
    stopRequested' = true,
    r2Tail' = r2Tail + 1,
    govDirectivesSent' = govDirectivesSent + 1,
    gpuProduced' = gpuProduced,
    r1Tail' = r1Tail,
    r1Closed' = r1Closed,
    r2Head' = r2Head,
    r2Closed' = r2Closed,
    egressEmitted' = egressEmitted,
    egressDone' = egressDone,
    govDirectivesApplied' = govDirectivesApplied,
  }

  // Stage 2 drains any extra in-flight wave after stop fence WITHOUT approving it!
  action stage2DrainPostStop = all {
    stabStopped,
    r1Head < r1Tail,
    r1Head' = r1Head + 1,
    stabEvaluated' = stabEvaluated + 1,
    stabApproved' = stabApproved,
    gpuProduced' = gpuProduced,
    r1Tail' = r1Tail,
    r1Closed' = r1Closed,
    stabStopped' = stabStopped,
    stopRequested' = stopRequested,
    r2Head' = r2Head,
    r2Tail' = r2Tail,
    r2Closed' = r2Closed,
    egressEmitted' = egressEmitted,
    egressDone' = egressDone,
    govDirectivesSent' = govDirectivesSent,
    govDirectivesApplied' = govDirectivesApplied,
  }

  // Stage 2 closes Ring 2 strictly after Ring 1 is closed and drained
  action stage2Close = all {
    not(r2Closed),
    r1Closed,
    r1Head == r1Tail,
    r2Closed' = true,
    gpuProduced' = gpuProduced,
    r1Head' = r1Head,
    r1Tail' = r1Tail,
    r1Closed' = r1Closed,
    stabEvaluated' = stabEvaluated,
    stabApproved' = stabApproved,
    stabStopped' = stabStopped,
    stopRequested' = stopRequested,
    r2Head' = r2Head,
    r2Tail' = r2Tail,
    egressEmitted' = egressEmitted,
    egressDone' = egressDone,
    govDirectivesSent' = govDirectivesSent,
    govDirectivesApplied' = govDirectivesApplied,
  }

  // Stage 3 (Egress Actor): pops approved wave from Ring 2 & writes SSE/RPC frames
  action stage3EmitWave = all {
    not(egressDone),
    r2Head < r2Tail,
    r2Head' = r2Head + 1,
    egressEmitted' = egressEmitted + 1,
    gpuProduced' = gpuProduced,
    r1Head' = r1Head,
    r1Tail' = r1Tail,
    r1Closed' = r1Closed,
    stabEvaluated' = stabEvaluated,
    stabApproved' = stabApproved,
    stabStopped' = stabStopped,
    stopRequested' = stopRequested,
    r2Tail' = r2Tail,
    r2Closed' = r2Closed,
    egressDone' = egressDone,
    govDirectivesSent' = govDirectivesSent,
    govDirectivesApplied' = govDirectivesApplied,
  }

  // Stage 3 finishes strictly after Ring 2 is closed and completely drained
  action stage3Finish = all {
    not(egressDone),
    r2Closed,
    r2Head == r2Tail,
    egressDone' = true,
    gpuProduced' = gpuProduced,
    r1Head' = r1Head,
    r1Tail' = r1Tail,
    r1Closed' = r1Closed,
    stabEvaluated' = stabEvaluated,
    stabApproved' = stabApproved,
    stabStopped' = stabStopped,
    stopRequested' = stopRequested,
    r2Head' = r2Head,
    r2Tail' = r2Tail,
    r2Closed' = r2Closed,
    egressEmitted' = egressEmitted,
    govDirectivesSent' = govDirectivesSent,
    govDirectivesApplied' = govDirectivesApplied,
  }

  action step = any {
    stage1ProduceWave,
    stage1ApplyDirective,
    stage1Close,
    stage2ApproveWave,
    stage2TriggerStopFence,
    stage2DrainPostStop,
    stage2Close,
    stage3EmitWave,
    stage3Finish,
  }

  val invRingBounds: bool =
    r1Head <= r1Tail and r1Tail - r1Head <= RING_CAP and
    r2Head <= r2Tail and r2Tail - r2Head <= RING_CAP

  val invCausalOrder: bool =
    egressEmitted <= stabApproved and
    stabApproved <= stabEvaluated and
    stabEvaluated <= gpuProduced

  val invFifoExactCounts: bool =
    r1Tail == gpuProduced and
    r1Head == stabEvaluated and
    r2Tail == stabApproved and
    r2Head == egressEmitted

  val invCleanDrainCompleteness: bool =
    (r2Closed implies (r1Closed and stabEvaluated == gpuProduced)) and
    (egressDone implies (r2Closed and egressEmitted == stabApproved))

  val invDirectiveMonotone: bool =
    govDirectivesApplied <= govDirectivesSent

  val allInvariants: bool =
    invRingBounds and
    invCausalOrder and
    invFifoExactCounts and
    invCleanDrainCompleteness and
    invDirectiveMonotone
}
