// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdTypesCoreGeometrySafety {
  requirement def StdTypesCoreGeometryReq {
    doc /* Foundational Std.Types descriptors with O(1) 16-symbol DType LUT,
         * 3-symbol NumericPrecision LUT, overflow-safe byte spans, disjoint
         * half-open range slices, strided tensor views, and eager POO sealing. */
  }
  part def StdTypesCoreGeometryComponent {
    attribute sourcePath     = "std/types/types.ss";
    attribute quintSpec      = "dev/proofs/quint/std_types_core_geometry_safety_spec.qnt";
    attribute leanProof      = "dev/proofs/lean/ActorWorkStealAndMerkleKvSafety.lean";
    attribute dtypeCount     = 16;
    attribute precisionCount = 3;
  }
}
