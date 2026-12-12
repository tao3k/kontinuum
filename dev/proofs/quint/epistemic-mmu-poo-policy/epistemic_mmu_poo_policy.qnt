// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for Composable Gerbil-POO EMMU Policy Projection
// (`REQ-EMMU-14`) across Qwen4-35B-A3B, Gemma-4-26B/31B, DeepSeek-V3, Llama-4,
// and dynamic user-extended POO child prototypes.

module epistemic_mmu_poo_policy {
  pure val LAYER_COUNTS: Set[int] = Set(24, 30, 40, 60, 80)
  pure val GLOBAL_INTERVALS: Set[int] = Set(1, 4, 6)
  pure val HEAD_DIMS: Set[int] = Set(128, 256, 512)
  pure val SINK_OVERRIDES: Set[int] = Set(4, 8, 16)
  pure val LOCAL_OVERRIDES: Set[int] = Set(16, 32, 64)

  var nLayers: int
  var nGlobal: int
  var nElided: int
  var kEqV: bool
  var super32Dim: int
  var sinkBlocks: int
  var localBlocks: int
  var retainBps: int
  var baseDualPlane: bool
  var baseAntiTrap: bool
  var cEdits: int

  pure def calcGlobal(nl: int, ge: int): int =
    if (ge <= 1) nl else if (nl / ge < 1) 1 else nl / ge

  pure def calcRetainBps(nl: int, ng: int, kv: bool): int =
    (10000 * ng) / (if (kv) nl * 2 else nl)

  action init = all {
    nLayers' = 40,
    nGlobal' = 10,
    nElided' = 30,
    kEqV' = false,
    super32Dim' = 256,
    sinkBlocks' = 4,
    localBlocks' = 32,
    retainBps' = 2500,
    baseDualPlane' = true,
    baseAntiTrap' = true,
    cEdits' = 0,
  }

  action projectProfile = {
    nondet nl = oneOf(LAYER_COUNTS)
    nondet ge = oneOf(GLOBAL_INTERVALS)
    nondet hd = oneOf(HEAD_DIMS)
    nondet kv = oneOf(Set(true, false))
    val ng = calcGlobal(nl, ge)
    all {
      nLayers' = nl,
      nGlobal' = ng,
      nElided' = nl - ng,
      kEqV' = kv,
      super32Dim' = hd,
      sinkBlocks' = sinkBlocks,
      localBlocks' = localBlocks,
      retainBps' = calcRetainBps(nl, ng, kv),
      baseDualPlane' = true,
      baseAntiTrap' = true,
      cEdits' = 0,
    }
  }

  // Dynamic POO child prototype override (zero C edits, preserves base invariants)
  action applyPooOverride = {
    nondet sk = oneOf(SINK_OVERRIDES)
    nondet lb = oneOf(LOCAL_OVERRIDES)
    all {
      nLayers' = nLayers,
      nGlobal' = nGlobal,
      nElided' = nElided,
      kEqV' = kEqV,
      super32Dim' = super32Dim,
      sinkBlocks' = sk,
      localBlocks' = lb,
      retainBps' = retainBps,
      baseDualPlane' = baseDualPlane,
      baseAntiTrap' = baseAntiTrap,
      cEdits' = 0,
    }
  }

  action step = any {
    projectProfile,
    applyPooOverride,
  }

  val invPooPolicyAll: bool =
    cEdits == 0 and
    baseDualPlane and
    baseAntiTrap and
    nLayers > 0 and
    nGlobal > 0 and
    nElided >= 0 and
    nGlobal + nElided == nLayers and
    super32Dim > 0 and
    super32Dim % 8 == 0 and
    sinkBlocks > 0 and
    localBlocks > 0 and
    retainBps > 0 and
    retainBps <= 10000 and
    (not(kEqV) or retainBps <= (10000 * nGlobal) / (nLayers * 2))
}
