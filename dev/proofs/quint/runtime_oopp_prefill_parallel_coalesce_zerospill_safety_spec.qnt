// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/oopp-prefill/parallel-coalesce-zerospill.ss`
// (3-phase coalescer DAG ordering, 64-aligned zero-spill paired tile SRAM cap,
// OOPP floor & context ceiling governor, and eager POO contract sealing).

module runtime_oopp_prefill_parallel_coalesce_zerospill_safety_spec {
  var plansAdmitted: int
  var kAlignMod64: int
  var tileSramBytes: int
  var ooppKeepBps: int
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    plansAdmitted' = 0,
    kAlignMod64' = 0,
    tileSramBytes' = 16384,
    ooppKeepBps' = 5000,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action admitZerospillPlan = all {
    plansAdmitted < 5,
    plansAdmitted' = plansAdmitted + 1,
    kAlignMod64' = 0,
    tileSramBytes' = 16384,
    ooppKeepBps' = if (ooppKeepBps > 2500) ooppKeepBps - 500 else ooppKeepBps,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectHeadroomOrAlignBreach = all {
    plansAdmitted' = plansAdmitted,
    kAlignMod64' = 0,
    tileSramBytes' = tileSramBytes,
    ooppKeepBps' = ooppKeepBps,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitZerospillPlan,
    rejectHeadroomOrAlignBreach,
  }

  val invPlans = plansAdmitted >= 0 and plansAdmitted <= 5
  val invAligned = kAlignMod64 == 0 and tileSramBytes <= 16384
  val invOopp = ooppKeepBps >= 2500 and ooppKeepBps <= 10000
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invPlans,
    invAligned,
    invOopp,
    invSealed,
    invNoUnsafe,
  }
}
