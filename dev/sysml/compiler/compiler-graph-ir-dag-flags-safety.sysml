// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerGraphIrDagFlagsSafety {
  requirement def DagFlagsCustodyAndDisjointnessSafety {
    doc /* compiler/graph-ir/dag-flags.ss enforces compile-time macro
         * verification of unique [0,31] bit positions, pairwise disjoint
         * category masks, O(1) unknown-bit rejection, and fail-closed
         * Audit0ULP custody latch sanitization. */
  }

  part def DagFlags {
    attribute sourcePath : String = "compiler/graph-ir/dag-flags.ss";
    attribute leanProof  : String = "dev/proofs/lean/MoeStrataLookaheadSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/compiler_graph_ir_dag_flags_safety_spec.qnt";
  }
}
