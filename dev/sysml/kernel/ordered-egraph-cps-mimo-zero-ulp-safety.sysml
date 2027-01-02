// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package OrderedEgraphCpsMimoZeroUlpSafety {
  private import ScalarValues::*;

  part def OrderedEgraphCpsMimoGate {
    attribute phaseCode : Integer;
    attribute primaryRows : Integer;
    attribute totalRows : Integer;
    attribute alienKvRows : Integer;
    attribute launchedTgs : Integer;
    attribute maxResident : Integer;
    attribute sliceUs : Integer;
    attribute fenceOk : Boolean;
    attribute cartridgeBytes : Integer;
    attribute kAnon : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-KRN-EGRAPH-01'> OrderedEgraphCpsMimoZeroUlp {
    doc /* Directed-affine 0-ULP annihilation bounds reject inverted intervals,
           non-finite inputs, negative v-abs-max, and empty output vectors;
           ordered-spine E-graph superoptimizer rejects FP reassociation and
           unguarded FMA contraction; CPS megakernel lowering, AGX ticketed
           ring handoff, phase-split 8x8 MIMO dark-slot multiplexing, and
           < 256 B epistemic trace cartridges enforce strict fail-closed bounds. */
  }
}
