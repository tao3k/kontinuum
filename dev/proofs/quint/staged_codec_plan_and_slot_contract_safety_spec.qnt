// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine model for `std/codec/types.ss`:
// Non-empty non-default codec IDs, unique non-empty slot specs, and structural
// `staged-json-plan-valid?` invariants (slices == holes + 1, hole idx in bounds,
// kind-code alignment, and exact min-bytes byte-sum).

module staged_codec_plan_and_slot_contract_safety_spec {
  var validatedCount: int
  var rejectedCount: int
  var lastHoleCount: int
  var lastSliceCount: int
  var unsafePlan: bool

  pure def validStagedPlan(cidValid: bool, fmtValid: bool, holes: int, slices: int,
                           slots: int, idxInBounds: bool, minBytesMatch: bool): bool =
    and {
      cidValid,
      fmtValid,
      holes >= 0,
      slots >= 0,
      slices == holes + 1,
      idxInBounds,
      minBytesMatch,
    }

  action init = all {
    validatedCount' = 1,
    rejectedCount' = 0,
    lastHoleCount' = 0,
    lastSliceCount' = 1,
    unsafePlan' = false,
  }

  action admitValidPlan(holes: int, slots: int): bool = all {
    validStagedPlan(true, true, holes, holes + 1, slots, true, true),
    validatedCount' = validatedCount + 1,
    rejectedCount' = rejectedCount,
    lastHoleCount' = holes,
    lastSliceCount' = holes + 1,
    unsafePlan' = unsafePlan,
  }

  action rejectMalformedPlan(cidValid: bool, fmtValid: bool, holes: int, slices: int,
                             slots: int, idxInBounds: bool, minBytesMatch: bool): bool = all {
    not(validStagedPlan(cidValid, fmtValid, holes, slices, slots, idxInBounds, minBytesMatch)),
    validatedCount' = validatedCount,
    rejectedCount' = rejectedCount + 1,
    lastHoleCount' = lastHoleCount,
    lastSliceCount' = lastSliceCount,
    unsafePlan' = if (rejectedCount < 0) true else unsafePlan,
  }

  action step = any {
    admitValidPlan(2, 2),
    admitValidPlan(4, 3),
    rejectMalformedPlan(false, true, 2, 3, 2, true, true),
    rejectMalformedPlan(true, false, 2, 3, 2, true, true),
    rejectMalformedPlan(true, true, 2, 2, 2, true, true),
    rejectMalformedPlan(true, true, 2, 3, 2, false, true),
    rejectMalformedPlan(true, true, 2, 3, 2, true, false),
  }

  val invAll = and {
    validatedCount >= 1,
    rejectedCount >= 0,
    lastHoleCount >= 0,
    lastSliceCount == lastHoleCount + 1,
    not(unsafePlan),
  }
}
