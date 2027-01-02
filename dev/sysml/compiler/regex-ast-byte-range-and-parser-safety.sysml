// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RegexAstByteRangeAndParserSafety {
  private import ScalarValues::*;

  requirement def BoundedByteAndRepeatReq {
    doc /* re-byte rejects bytes outside [0, 255] and re-repeat rejects negative min, max < min, or bounds > 64. */
  }

  requirement def JsonSafeStringClampReq {
    doc /* parse-regex-string with json-str-safe? enforces RFC 8259 safe printable ASCII clamping across classes, escapes, and literals. */
  }

  requirement def FiniteCanonicalJsonReq {
    doc /* canonical-json-string rejects non-finite flonums and dedup-sorted-fixnums preserves leading negative sentinels. */
  }

  part def RegexAstModule {
    attribute sourcePath : String = "compiler/contract-decoder/regex-ast.ss";
    attribute maxByte : Integer = 255;
    attribute maxRepeatCap : Integer = 64;
  }
}
