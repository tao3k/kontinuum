// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerCausalIrServingCodecSafety {
  requirement def ServerCausalIrServingCodecSafetyReq {
    doc /* Server HTTP-plane Causal-IR serving codec enforces O(1) Kleene and
           precondition-kind LUTs, zero-allocation ASCII CI scanning, bounded KV-int
           parsing, and single-pass bi-temporal interval firewall validation. */
  }
  part def CausalIrServingCodec {
    attribute sourceModule = "server/http-plane/causal-ir-serving-codec.ss";
    attribute quintSpec = "dev/proofs/quint/server_causal_ir_serving_codec_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/PageMaxSim.lean";
    attribute precondCount = 6;
  }
}
