// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerEscalationStreamObjectsSafety {
  requirement def EscalationStreamObjectsSafetyReq {
    doc /* Off-lock L2 slice bound enforcement, pre-enqueue lock-held traps, O(1) atomic pending drain check, and materialized POO exports in server/http-plane/features/escalation-stream/objects.ss. */
  }
  part def EscalationStreamObjectsSubsystem {
    attribute sourceFile : String = "server/http-plane/features/escalation-stream/objects.ss";
    attribute leanProof : String = "dev/proofs/lean/OffLockEscalationAndSpanStreamSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/server_escalation_stream_objects_safety_spec.qnt";
    attribute oracle : String = "t/conformance/server-escalation-stream-objects-safety-itf-conformance.ss";
  }
}
