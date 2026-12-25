// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerDecisionStreamObjectsSafety {
  requirement def ServerDecisionStreamObjectsSafetyReq {
    doc /* Decoupled decision-stream objects enforce wait-free CAS MPSC
           pending-slot reservation without capacity overshoot, exact-once
           DONE delivery, off-lock drain accounting, forward-progress
           step-stream execution, and monotonic vsync bounds. */
  }
  part def DecisionStreamObjects {
    attribute sourceModule = "server/http-plane/features/decision-stream/objects.ss";
    attribute quintSpec = "dev/proofs/quint/server_decision_stream_objects_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/CasToolchainStampOptimizedUpstreamAndHttpPlaneIntHardeningSafety.lean";
    attribute builtinFamilyCount = 4;
  }
}
