// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Specification for GPU-Grounded Bounded Thinking Closure,
// RPC Effort Wire Fidelity, and Origin-Guarded Rare-Atom Diversity Reserve.

module gpu_grounded_bounded_think_closure_spec {
  var gpuInThink: bool
  var hostInThink: bool
  var phantomPush: bool
  var thinkBudget: int
  var maxTokens: int
  var rpcWireVal: int
  var top1Score: int
  var rareScore: int
  var directSlots: int
  var rareReserve: int
  var primarySlots: int

  action init = all {
    gpuInThink' = true,
    hostInThink' = true,
    phantomPush' = false,
    thinkBudget' = 512,
    maxTokens' = 1536,
    rpcWireVal' = 512,
    top1Score' = 1000,
    rareScore' = 820,
    directSlots' = 5,
    rareReserve' = 1,
    primarySlots' = 4,
  }

  action stepGpuClose = all {
    gpuInThink' = false,
    hostInThink' = false,
    phantomPush' = false,
    thinkBudget' = thinkBudget,
    maxTokens' = maxTokens,
    rpcWireVal' = rpcWireVal,
    top1Score' = top1Score,
    rareScore' = rareScore,
    directSlots' = directSlots,
    rareReserve' = rareReserve,
    primarySlots' = primarySlots,
  }

  action stepCalibrateBudget = {
    nondet b = Set(128, 256, 384, 512, 640, 768, 1024).oneOf()
    all {
      gpuInThink' = gpuInThink,
      hostInThink' = hostInThink,
      phantomPush' = false,
      thinkBudget' = b,
      maxTokens' = 1536,
      rpcWireVal' = if (b <= 16384) b else 16384,
      top1Score' = top1Score,
      rareScore' = rareScore,
      directSlots' = directSlots,
      rareReserve' = rareReserve,
      primarySlots' = primarySlots,
    }
  }

  action stepRareReserve = {
    nondet ds = Set(2, 3, 4, 5, 6, 8).oneOf()
    nondet hasRare = Set(true, false).oneOf()
    nondet t1 = Set(200, 500, 1000, 2400).oneOf()
    val rr = if (ds >= 4 and hasRare) 1 else 0
    all {
      gpuInThink' = gpuInThink,
      hostInThink' = hostInThink,
      phantomPush' = false,
      thinkBudget' = thinkBudget,
      maxTokens' = maxTokens,
      rpcWireVal' = rpcWireVal,
      top1Score' = t1,
      rareScore' = (t1 * 82) / 100,
      directSlots' = ds,
      rareReserve' = rr,
      primarySlots' = ds - rr,
    }
  }

  action step = any {
    stepGpuClose,
    stepCalibrateBudget,
    stepRareReserve,
  }

  val invGpuThinkExitParity = (gpuInThink == hostInThink) and not(phantomPush)
  val invRpcWirePreservesBudget = rpcWireVal == thinkBudget and rpcWireVal >= 16 and rpcWireVal <= 16384
  val invAnswerHeadroomBounded = (maxTokens - thinkBudget) >= 512 and thinkBudget >= 64
  val invGraceWindowSafe = {
    val g = if (thinkBudget >= 96) (if (thinkBudget / 4 <= 128) thinkBudget / 4 else 128) else 0
    g >= 24 and g <= 128 and (thinkBudget - g) >= 64
  }
  val invRareReserveConservation =
    (primarySlots + rareReserve == directSlots) and rareReserve <= 1 and rareScore <= top1Score

  val invAll =
    invGpuThinkExitParity and
    invRpcWirePreservesBudget and
    invAnswerHeadroomBounded and
    invGraceWindowSafe and
    invRareReserveConservation
}
