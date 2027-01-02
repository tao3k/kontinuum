// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Declarative POO Model Decision-Head Profile
// Contract & Finite Calibration Resolution (`models/profile/decision-head-profile.ss`).

module decision_head_profile_contract_safety_spec {
  pure val KIND_OPTION_SET = 0
  pure val KIND_LINEAR     = 1
  pure val KIND_MLP        = 2

  var lastAction         : str
  var headKind           : int
  var setDim             : int
  var setHeads           : int
  var tempMilli          : int
  var tempFinite         : bool
  var bindingsCount      : int
  var explicitOverride   : bool
  var faultCount         : int
  var contractViolations : int

  action init = all {
    lastAction'         = "init",
    headKind'           = KIND_OPTION_SET,
    setDim'             = 0,
    setHeads'           = 0,
    tempMilli'          = 1000,
    tempFinite'         = true,
    bindingsCount'      = 19,
    explicitOverride'   = false,
    faultCount'         = 0,
    contractViolations' = 0,
  }

  action deriveProfile(kind: int, dim: int, heads: int, tMilli: int): bool = all {
    kind >= KIND_OPTION_SET and kind <= KIND_MLP,
    dim > 0 and heads > 0,
    dim % heads == 0,
    tMilli > 0 and tMilli <= 10000,
    lastAction'         = "derive-profile",
    headKind'           = kind,
    setDim'             = dim,
    setHeads'           = heads,
    tempMilli'          = tMilli,
    tempFinite'         = true,
    bindingsCount'      = if (kind == KIND_OPTION_SET) 19 else if (kind == KIND_LINEAR) 2 else 4,
    explicitOverride'   = true,
    faultCount'         = faultCount,
    contractViolations' = if (dim % heads != 0) contractViolations + 1 else contractViolations,
  }

  action resolveFromDirKeepOverride(dirDim: int, dirHeads: int, dirTempMilli: int): bool = all {
    dirDim > 0 and dirHeads > 0,
    dirDim % dirHeads == 0,
    dirTempMilli > 0 and dirTempMilli <= 10000,
    lastAction'         = "resolve-dir",
    headKind'           = headKind,
    setDim'             = if (explicitOverride and setDim > 0) setDim else dirDim,
    setHeads'           = if (explicitOverride and setHeads > 0) setHeads else dirHeads,
    tempMilli'          = dirTempMilli,
    tempFinite'         = true,
    bindingsCount'      = bindingsCount,
    explicitOverride'   = explicitOverride,
    faultCount'         = faultCount,
    contractViolations' = contractViolations,
  }

  action recordCorruptJsonFault = all {
    faultCount < 8,
    lastAction'         = "corrupt-json-fault",
    headKind'           = headKind,
    setDim'             = setDim,
    setHeads'           = setHeads,
    tempMilli'          = tempMilli,
    tempFinite'         = tempFinite,
    bindingsCount'      = bindingsCount,
    explicitOverride'   = explicitOverride,
    faultCount'         = faultCount + 1,
    contractViolations' = contractViolations,
  }

  action step = any {
    nondet k = oneOf(Set(KIND_OPTION_SET, KIND_LINEAR, KIND_MLP))
    nondet d = oneOf(Set(64, 128, 256))
    nondet h = oneOf(Set(4, 8))
    nondet t = oneOf(Set(500, 1000, 1500))
    deriveProfile(k, d, h, t),
    resolveFromDirKeepOverride(128, 8, 750),
    recordCorruptJsonFault,
  }

  val invAll =
    headKind >= KIND_OPTION_SET and headKind <= KIND_MLP and
    ((setDim == 0 or setHeads == 0) or (setDim > 0 and setHeads > 0 and setDim % setHeads == 0)) and
    tempFinite and tempMilli > 0 and bindingsCount >= 2 and
    contractViolations == 0
}
