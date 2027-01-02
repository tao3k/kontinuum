// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine model for `profiles/inference/model-graph-contract.ss`:
// Closed-enum mode validation, GDN head-ratio divisibility, finite non-negative
// softcap, non-negative token ID lists, and PLE tensor requirements under CLOS-MOP.

module model_graph_contract_and_mop_admissibility_safety_spec {
  var admittedCount: int
  var rejectedCount: int
  var lastGdnNk: int
  var lastGdnNv: int
  var unsafeProfile: bool

  pure def validModelGraph(modeKnown: bool, softcapNonNeg: bool, tokensNonNeg: bool,
                           nk: int, nv: int, dk: int, pleValid: bool): bool =
    and {
      modeKnown,
      softcapNonNeg,
      tokensNonNeg,
      nk >= 1,
      nv >= 1,
      dk >= 1,
      nv % nk == 0,
      pleValid,
    }

  action init = all {
    admittedCount' = 1,
    rejectedCount' = 0,
    lastGdnNk' = 16,
    lastGdnNv' = 32,
    unsafeProfile' = false,
  }

  action admitValidProfile(nk: int, nv: int, dk: int): bool = all {
    validModelGraph(true, true, true, nk, nv, dk, true),
    admittedCount' = admittedCount + 1,
    rejectedCount' = rejectedCount,
    lastGdnNk' = nk,
    lastGdnNv' = nv,
    unsafeProfile' = unsafeProfile,
  }

  action rejectInvalidProfile(modeKnown: bool, softcapNonNeg: bool, tokensNonNeg: bool,
                              nk: int, nv: int, dk: int, pleValid: bool): bool = all {
    not(validModelGraph(modeKnown, softcapNonNeg, tokensNonNeg, nk, nv, dk, pleValid)),
    admittedCount' = admittedCount,
    rejectedCount' = rejectedCount + 1,
    lastGdnNk' = lastGdnNk,
    lastGdnNv' = lastGdnNv,
    unsafeProfile' = if (rejectedCount < 0) true else unsafeProfile,
  }

  action step = any {
    admitValidProfile(16, 32, 128),
    admitValidProfile(8, 48, 128),
    rejectInvalidProfile(false, true, true, 16, 32, 128, true),
    rejectInvalidProfile(true, false, true, 16, 32, 128, true),
    rejectInvalidProfile(true, true, false, 16, 32, 128, true),
    rejectInvalidProfile(true, true, true, 16, 30, 128, true),
    rejectInvalidProfile(true, true, true, 16, 32, 128, false),
  }

  val invAll = and {
    admittedCount >= 1,
    rejectedCount >= 0,
    lastGdnNk >= 1,
    lastGdnNv >= 1,
    lastGdnNv % lastGdnNk == 0,
    not(unsafeProfile),
  }
}
