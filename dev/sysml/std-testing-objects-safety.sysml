// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdTestingObjectsSafety {
  requirement def StdTestingObjectsReq {
    doc /* POO-extensible AlgorithmVerificationSpec., fail-closed non-finite fixed-decimal
         * formatting, pure admissibility gate, single-pass summary aggregation, and
         * eager POO contract sealing. */
  }
  part def StdTestingObjectsComponent {
    attribute sourcePath = "std/testing/objects.ss";
    attribute quintSpec  = "dev/proofs/quint/std_testing_objects_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/AscentWorkflowPlannerPrewriteTxAdmissionAndSavepointConfinementSafety.lean";
  }
}
