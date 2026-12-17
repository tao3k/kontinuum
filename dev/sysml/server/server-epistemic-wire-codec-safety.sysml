// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerEpistemicWireCodecSafety {
  requirement def ServerEpistemicWireCodecSafetyReq {
    doc /* Staged OpenAI JSON and SSE wire codec enforces 6 declarative codec
           families, fail-closed buffer offset and index bounds, immediate
           overflow abort in batch encoding, and automatic still-wire-ring slot
           release on overflow. */
  }
  part def EpistemicWireCodec {
    attribute sourceModule = "server/wire/epistemic-wire-codec.ss";
    attribute quintSpec = "dev/proofs/quint/server_epistemic_wire_codec_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/UnifiedCheckpointProtocol.lean";
    attribute codecFamilies = 6;
  }
}
