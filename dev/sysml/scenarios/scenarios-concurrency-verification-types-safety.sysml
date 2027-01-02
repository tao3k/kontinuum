// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ScenariosConcurrencyVerificationTypesSafety {
  requirement def ConcurrencyVerificationTypesSafetyReq {
    doc /* Fail-closed structural report validators, linear oneshot exclusivity, zero-leak consistency, O(1) verdict LUT, and materialized POO types in scenarios/concurrency-verification/types.ss. */
  }
  part def ConcurrencyVerificationTypesSubsystem {
    attribute sourceFile : String = "scenarios/concurrency-verification/types.ss";
    attribute leanProof : String = "dev/proofs/lean/GlobalExceptionCatcherAccountingAndCrossThreadBoxHandoffSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/scenarios_concurrency_verification_types_safety_spec.qnt";
    attribute oracle : String = "t/conformance/scenarios-concurrency-verification-types-safety-itf-conformance.ss";
  }
}
