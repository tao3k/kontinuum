// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuKvDelcRightAffineSafety {
  requirement def DelcRightAffineSemigroupAndBridgeSafety {
    doc /* runtime/emmu-kv/delc-right-affine-algebra.ss enforces exact Gated
         * DeltaNet Householder contraction stability, cache-friendly ikj
         * right-affine semigroup composition with ping-pong direct verification,
         * strict < 800 bps AST Def-Use micro-bridge & cone refresh gating, and
         * equidistant virtual RoPE layout sealing. */
  }

  part def DelcRightAffineEngine {
    attribute sourcePath : String = "runtime/emmu-kv/delc-right-affine-algebra.ss";
    attribute leanProof  : String = "dev/proofs/lean/Q6kMixedQuantLayerGraphSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/runtime_emmu_kv_delc_right_affine_safety_spec.qnt";
  }
}
