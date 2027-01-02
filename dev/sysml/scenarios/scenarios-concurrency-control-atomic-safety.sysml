// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ScenariosConcurrencyControlAtomicSafety {
  requirement def ScenariosConcurrencyControlAtomicSafetyReq {
    doc /* Concurrency control-atomic stress scenario enforces bounded
           contender (1..4096) and COW branch (1..1024) parameters, exact
           single-winner one-shot CAS conservation, 3-verdict barrier precheck
           classification, and zero-leak COW arena report admission. */
  }
  part def ConcurrencyControlAtomic {
    attribute sourceModule = "scenarios/concurrency-verification/control-atomic.ss";
    attribute quintSpec = "dev/proofs/quint/scenarios_concurrency_control_atomic_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/MarginCertifiedDepthAdaptiveExitSafety.lean";
    attribute barrierVerdictCount = 3;
  }
}
