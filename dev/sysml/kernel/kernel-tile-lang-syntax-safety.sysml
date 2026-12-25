// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelTileLangSyntaxSafety {
  requirement def TileLangPortableSyntaxSafety {
    doc /* kernel/tile-lang/syntax.ss enforces single-source O(1) portable
         * Tile-IR op-arity lookup, compile-time and runtime prohibition of
         * raw vendor GPU tokens, and sealed arg-kind contract validation. */
  }

  part def TileLangSyntax {
    attribute sourcePath : String = "kernel/tile-lang/syntax.ss";
    attribute leanProof  : String = "dev/proofs/lean/TreeCancelRadixRefinement.lean";
    attribute quintSpec  : String = "dev/proofs/quint/kernel_tile_lang_syntax_safety_spec.qnt";
  }
}
