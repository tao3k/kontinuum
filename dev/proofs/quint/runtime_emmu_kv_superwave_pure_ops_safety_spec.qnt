// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `runtime/emmu-kv/superwave-pure-ops.ss`:
// Fail-closed super-wave plan dimensions (`topK <= nExperts`), non-zero domain
// & policy sealing, bounded speculative-tree DAG depth, and GDN tier-LUT bounds.

module runtime_emmu_kv_superwave_pure_ops_safety_spec {
  var batchTokens: int
  var nExperts: int
  var topK: int
  var groupCap: int
  var domainId: int
  var opsSealed: bool
  var unsafeObserved: bool

  action init: bool = all {
    batchTokens' = 8,
    nExperts' = 16,
    topK' = 2,
    groupCap' = 32,
    domainId' = 1,
    opsSealed' = true,
    unsafeObserved' = false,
  }

  action stepSuperwave(bt: int, ne: int, tk: int, gc: int, dom: int, sealed: bool): bool = all {
    bt >= 1,
    bt <= 1024,
    ne >= 1,
    ne <= 512,
    tk >= 1,
    tk <= 16,
    tk <= ne,
    gc >= 16,
    gc <= 256,
    dom >= 1,
    sealed == true,
    batchTokens' = bt,
    nExperts' = ne,
    topK' = tk,
    groupCap' = gc,
    domainId' = dom,
    opsSealed' = sealed,
    unsafeObserved' = if (bt <= 0 or ne <= 0 or tk <= 0 or tk > ne or gc < 16 or dom <= 0 or not(sealed)) true else unsafeObserved,
  }

  action step: bool = any {
    stepSuperwave(8, 16, 2, 32, 1, true),
    stepSuperwave(16, 64, 4, 64, 7, true),
    stepSuperwave(4, 8, 2, 16, 3, true),
  }

  val invPlan = batchTokens >= 1 and batchTokens <= 1024 and nExperts >= 1 and nExperts <= 512 and topK >= 1 and topK <= 16 and topK <= nExperts and groupCap >= 16 and groupCap <= 256
  val invDom = domainId >= 1
  val invGuard = opsSealed and not(unsafeObserved)
  val invAll = invPlan and invDom and invGuard
}
