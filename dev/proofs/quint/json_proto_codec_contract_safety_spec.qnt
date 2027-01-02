// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Plane-1 Typed `json-proto` Codec & Prototype
// Composition Contract (`profiles/inference/json-proto-codec.ss`).

module json_proto_codec_contract_safety_spec {
  var workers : int
  var regimeCode : int
  var temperatureMilli : int
  var extendedSlots : int
  var unknownSlotRejects : int
  var invalidDecodeViolations : int
  var lastAction : str

  action init = all {
    workers' = 4,
    regimeCode' = 1,
    temperatureMilli' = 700,
    extendedSlots' = 3,
    unknownSlotRejects' = 0,
    invalidDecodeViolations' = 0,
    lastAction' = "init",
  }

  action composeOverride(w: int, r: int, t: int): bool = all {
    w >= 1,
    w <= 64,
    r >= 1,
    r <= 3,
    t > 0,
    t <= 2000,
    workers' = w,
    regimeCode' = r,
    temperatureMilli' = t,
    extendedSlots' = extendedSlots,
    unknownSlotRejects' = unknownSlotRejects,
    invalidDecodeViolations' = if (r < 1 or r > 3) invalidDecodeViolations + 1 else invalidDecodeViolations,
    lastAction' = "compose_override",
  }

  action extendContract: bool = all {
    extendedSlots < 6,
    workers' = workers,
    regimeCode' = regimeCode,
    temperatureMilli' = temperatureMilli,
    extendedSlots' = extendedSlots + 1,
    unknownSlotRejects' = unknownSlotRejects,
    invalidDecodeViolations' = invalidDecodeViolations,
    lastAction' = "extend_contract",
  }

  action rejectUnknownOrNonFinite: bool = all {
    workers' = workers,
    regimeCode' = regimeCode,
    temperatureMilli' = temperatureMilli,
    extendedSlots' = extendedSlots,
    unknownSlotRejects' = unknownSlotRejects + 1,
    invalidDecodeViolations' = invalidDecodeViolations,
    lastAction' = "reject_unknown_or_non_finite",
  }

  action step = any {
    composeOverride(8, 2, 1000),
    composeOverride(12, 3, 250),
    composeOverride(4, 1, 700),
    extendContract,
    rejectUnknownOrNonFinite,
  }

  val invDecodedDomain : bool =
    workers >= 1 and workers <= 64 and
    regimeCode >= 1 and regimeCode <= 3 and
    temperatureMilli > 0 and temperatureMilli <= 2000 and
    extendedSlots >= 3 and extendedSlots <= 6

  val invZeroViolations : bool =
    invalidDecodeViolations == 0

  val invAll : bool =
    invDecodedDomain and invZeroViolations
}
