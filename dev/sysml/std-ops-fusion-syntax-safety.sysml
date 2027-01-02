// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdOpsFusionSyntaxSafety {
  requirement def FusionSyntaxReq {
    doc /* Closed 8-op FP64 algebraic transform alphabet, compile-time/runtime
         * differential parity, fail-closed softcap & slice-bounds guards,
         * SRFI-226 zero-capture escape, and eager POO sealing. */
  }
  part def FusionSyntaxComponent {
    attribute sourcePath = "std/ops/fusion-syntax.ss";
    attribute quintSpec  = "dev/proofs/quint/std_ops_fusion_syntax_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/EmmuConvPyramidGateCompactSafety.lean";
    attribute alphabetSize = 8;
  }
}
