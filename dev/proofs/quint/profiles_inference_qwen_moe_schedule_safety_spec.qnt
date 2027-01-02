// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `profiles/inference/qwen-moe.ss`:
// Validated Qwen4-MoE hybrid GDN/QSA layer schedule (`(l + 1) % qsaEvery == 0`),
// bounded PLE layer resolution, positive generation, and closed regime domain.

module profiles_inference_qwen_moe_schedule_safety_spec {
  var nLayers: int
  var qsaEvery: int
  var qsaCount: int
  var pleLayerId: int
  var regimeIdx: int
  var generation: int
  var unsafeObserved: bool

  action init = all {
    nLayers' = 4,
    qsaEvery' = 4,
    qsaCount' = 1,
    pleLayerId' = 1,
    regimeIdx' = 2,
    generation' = 1,
    unsafeObserved' = false,
  }

  action selectPlan = {
    nondet nl = oneOf(Set(4, 16, 40))
    nondet qe = oneOf(Set(4, 8))
    nondet ri = oneOf(Set(0, 1, 2))
    nondet gen = oneOf(Set(1, 2, 7))
    val qc = nl / qe
    val ple = if (1 < nl) 1 else -1
    all {
      nLayers' = nl,
      qsaEvery' = qe,
      qsaCount' = qc,
      pleLayerId' = ple,
      regimeIdx' = ri,
      generation' = gen,
      unsafeObserved' = if (nl <= 0 or qe <= 0 or ri < 0 or ri > 2 or gen <= 0 or ple >= nl) true else unsafeObserved,
    }
  }

  action step = selectPlan

  val invAll =
    not(unsafeObserved) and
    nLayers > 0 and
    qsaEvery > 0 and
    qsaCount == nLayers / qsaEvery and
    pleLayerId >= -1 and pleLayerId < nLayers and
    regimeIdx >= 0 and regimeIdx <= 2 and
    generation > 0
}
