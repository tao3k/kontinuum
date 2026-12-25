// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdProtocolsSyntaxSafety {
  requirement def StdProtocolsSyntaxReq {
    doc /* Zero-FFI hygienic Std.Protocols syntax macros: compile-time checked
         * defprotocol-snapshot, zero-closure defpipeline-chain, atomic-epoch
         * defmethod/tracked, and eager POO contract sealing. */
  }
  part def StdProtocolsSyntaxComponent {
    attribute sourcePath = "std/protocols/syntax.ss";
    attribute quintSpec  = "dev/proofs/quint/std_protocols_syntax_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/BridgeRoleBucketsAndProtoStructSafety.lean";
    attribute macroForms = 3;
  }
}
