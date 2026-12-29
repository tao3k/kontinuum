// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerDelimitedControlStreamingSafety {
  requirement def DelimitedControlStreamingReq {
    doc /* Delimited-continuation token emission with zero per-token CAS handler
         * counters, early stop-predicate abort, zero coordinator GPU, and eager
         * POO contract sealing. */
  }
  part def DelimitedControlStreamingComponent {
    attribute sourcePath = "server/http-plane/features/delimited-gateway/streaming.ss";
    attribute quintSpec  = "dev/proofs/quint/server_delimited_control_streaming_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/ZeroSwapStreamingChatLatencySafety.lean";
    attribute maxActiveBig = 1;
  }
}
