// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeDynamicConfigCodecSafety {
  requirement def DynamicConfigCodecReq {
    doc /* Deterministic C4 domain-stack precedence, zero-alloc hash-for-each JSON
         * normalization, retired-slot tombstone rejection, cold-slot live firewall,
         * and eager POO contract sealing. */
  }
  part def DynamicConfigCodecComponent {
    attribute sourcePath = "runtime/config/dynamic-config-codec.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_dynamic_config_codec_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/TotalConsoleAddressPathRuntimeDecouplingSafety.lean";
    attribute maxLayers  = 5;
  }
}
