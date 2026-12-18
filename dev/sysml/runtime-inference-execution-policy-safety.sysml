// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeInferenceExecutionPolicySafety {
  requirement def InferenceExecutionPolicyReq {
    doc /* Single-authority inference execution-policy coordinator enforcing
         * mandatory cold-novelty zero-ULP custody, non-cyclic eagerly sealed
         * CLOS-MOP prototype slots, and wait-free policy snapshots. */
  }
  part def InferenceExecutionPolicyComponent {
    attribute sourcePath = "runtime/inference-engine/execution-policy.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_inference_execution_policy_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/InferenceExecutionPolicySafety.lean";
  }
}
