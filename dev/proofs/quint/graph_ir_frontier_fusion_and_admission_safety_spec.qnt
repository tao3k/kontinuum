// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/graph-ir/objects.ss` (ADR-0005, ADR-0035, ADR-0036).

module graph_ir_frontier_fusion_and_admission_safety_spec {
  var archKind : int        // 0=gqa-dense, 1=mla-moe, 2=hybrid-ssm-moe, 3=looped-qwen35-ptq1
  var nLayers : int         // >= 0
  var generation : int      // >= 1 after cold compile
  var backendCode : int     // 1=cpu/amx, 2=metal, 3=cuda
  var batchSize : int       // >= 1
  var audit0Ulp : bool
  var fusedNodes : int
  var savedDispatches : int
  var cAbiAdmitted : bool
  var unsafeObserved : bool

  pure def validArch(a: int): bool = a >= 0 and a <= 3
  pure def validBackend(b: int): bool = b >= 1 and b <= 3

  val invAll : bool =
    and {
      validArch(archKind),
      nLayers >= 0,
      generation >= 1,
      validBackend(backendCode),
      batchSize >= 1,
      fusedNodes >= 1,
      savedDispatches >= 0,
      not(unsafeObserved),
    }

  action init = all {
    archKind' = 0,
    nLayers' = 2,
    generation' = 1,
    backendCode' = 2,
    batchSize' = 8,
    audit0Ulp' = true,
    fusedNodes' = 22,
    savedDispatches' = 0,
    cAbiAdmitted' = false,
    unsafeObserved' = false,
  }

  action repairStep(nextGen: int): bool = all {
    nextGen == generation + 1,
    generation' = nextGen,
    archKind' = archKind,
    nLayers' = nLayers,
    backendCode' = backendCode,
    batchSize' = batchSize,
    audit0Ulp' = audit0Ulp,
    fusedNodes' = fusedNodes,
    savedDispatches' = savedDispatches,
    cAbiAdmitted' = cAbiAdmitted,
    unsafeObserved' = if (generation < 0) true else unsafeObserved,
  }

  action fuseFrontierStep(arch: int, layers: int, be: int, bs: int, audit: bool): bool = all {
    validArch(arch),
    layers >= 0,
    layers <= 4,
    validBackend(be),
    bs >= 1,
    bs <= 32,
    archKind' = arch,
    nLayers' = layers,
    generation' = generation + 1,
    backendCode' = be,
    batchSize' = bs,
    audit0Ulp' = audit,
    fusedNodes' = 4 + layers * 4,
    savedDispatches' = if (be == 3 or (be == 2 and bs <= 16)) layers * 4 else if (be == 2) layers * 2 else 0,
    cAbiAdmitted' = cAbiAdmitted,
    unsafeObserved' = false,
  }

  action admitCAbiStep(nonEmptyId: bool, beMatch: bool, crossesCont: bool, touchesCow: bool, fastMath: bool, hasReceipt: bool): bool = all {
    nonEmptyId,
    beMatch,
    not(crossesCont),
    not(touchesCow),
    not(audit0Ulp and fastMath),
    not(audit0Ulp and not(hasReceipt)),
    cAbiAdmitted' = true,
    archKind' = archKind,
    nLayers' = nLayers,
    generation' = generation,
    backendCode' = backendCode,
    batchSize' = batchSize,
    audit0Ulp' = audit0Ulp,
    fusedNodes' = fusedNodes,
    savedDispatches' = savedDispatches,
    unsafeObserved' = false,
  }

  action step = any {
    repairStep(generation + 1),
    nondet arch = oneOf(Set(0, 1, 2, 3))
    nondet layers = oneOf(Set(1, 2))
    nondet be = oneOf(Set(1, 2, 3))
    nondet bs = oneOf(Set(8, 24))
    nondet audit = oneOf(Set(true, false))
    fuseFrontierStep(arch, layers, be, bs, audit),
    admitCAbiStep(true, true, false, false, false, true),
  }
}
