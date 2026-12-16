// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package DfaCompilerSchemaAndNfaSafety {
  private import ScalarValues::*;

  requirement def SchemaBoundsAndEmptySetFailClosedReq {
    doc /* JSON Schema compilation enforces depth in [0, 12], rejects empty enum/anyOf/type lists, rejects negative or inverted string/array length bounds, and deduplicates required keys. */
  }

  requirement def ByteRangeAndLiveDfaBudgetReq {
    doc /* Thompson NFA compilation rejects malformed AST nodes and out-of-range byte intervals outside [0, 255], and live DFA state count remains within [1, 4096] with a reachable accepting path. */
  }

  part def DfaCompilerModule {
    attribute sourcePath : String = "compiler/contract-decoder/dfa-compiler.ss";
    attribute maxSchemaDepth : Integer = 12;
    attribute maxDfaStates : Integer = 4096;
  }
}
