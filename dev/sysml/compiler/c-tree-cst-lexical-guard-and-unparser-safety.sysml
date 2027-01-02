// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CTreeCstLexicalGuardAndUnparserSafety {
  requirement def R_CTreeLexicalAndDimensionSafety {
    doc /* compiler/abi/c/tree.ss must reject malformed identifiers, unclosed or
           prematurely terminated block comments, whitespace punctuation, raw
           quotes/newlines in static-assert messages, non-positive array/struct
           dimensions, negative Metal attribute slots, and empty var decls. */
  }
  part def CTreeCstBuilderAndUnparser {
    attribute modulePath = "compiler/abi/c/tree.ss";
    attribute proofFile = "dev/proofs/lean/AsyncPrefetchEnvelopeItl.lean";
    attribute quintSpec = "dev/proofs/quint/c_tree_cst_lexical_guard_and_unparser_safety_spec.qnt";
  }
}
