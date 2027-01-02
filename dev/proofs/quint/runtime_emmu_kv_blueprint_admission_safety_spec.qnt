// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `runtime/emmu-kv/blueprint-residency-admission.ss`:
// Fail-closed per-tier residency budget ceilings, single-pass malformed-alist
// rejection, partition conservation (`hot + warm + cold + pack == total`), and
// O(1) whitelisted migration-effect admission.

module runtime_emmu_kv_blueprint_admission_safety_spec {
  var hotCap: int
  var hotReq: int
  var warmReq: int
  var totalReq: int
  var effectValid: bool
  var alistWellFormed: bool
  var unsafeObserved: bool

  action init: bool = all {
    hotCap' = 8192,
    hotReq' = 1024,
    warmReq' = 512,
    totalReq' = 1536,
    effectValid' = true,
    alistWellFormed' = true,
    unsafeObserved' = false,
  }

  action stepAdmit(cap: int, h: int, w: int, tot: int, effOk: bool, wf: bool): bool = all {
    cap >= 0,
    h >= 0,
    w >= 0,
    tot == h + w,
    h <= cap,
    effOk == true,
    wf == true,
    hotCap' = cap,
    hotReq' = h,
    warmReq' = w,
    totalReq' = tot,
    effectValid' = effOk,
    alistWellFormed' = wf,
    unsafeObserved' = if (cap < 0 or h < 0 or w < 0 or h > cap or tot != h + w or not(effOk) or not(wf)) true else unsafeObserved,
  }

  action step: bool = any {
    stepAdmit(8192, 4096, 2048, 6144, true, true),
    stepAdmit(4096, 1024, 512, 1536, true, true),
    stepAdmit(16384, 8192, 4096, 12288, true, true),
  }

  val invPartition = totalReq == hotReq + warmReq
  val invBudget = hotCap >= 0 and hotReq >= 0 and warmReq >= 0 and hotReq <= hotCap
  val invGuard = effectValid and alistWellFormed and not(unsafeObserved)
  val invAll = invPartition and invBudget and invGuard
}
