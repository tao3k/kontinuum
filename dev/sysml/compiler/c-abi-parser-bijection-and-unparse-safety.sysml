// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CAbiParserBijectionAndUnparseSafety {
  private import ScalarValues::*;

  part def CAbiParserPipeline {
    attribute sourceKind : Integer;
    attribute lineConts : Integer;
    attribute hasNulByte : Boolean;
    attribute artifactOk : Boolean;
    attribute policyOk : Boolean;
    attribute roundtripOk : Boolean;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-CMP-CPARSER-01'> CAbiParserBijectionAndUnparse {
    doc /* ISO C11 Phase-2 line-continuation splicing, embedded NUL byte rejection,
           lossless 1:1 c-tree <-> gerbil-parser CST bijection, KontCUnparserPolicy
           POO/MOP unparsing, and dual roundtrip isomorphism fail closed on failed
           artifacts, invalid CST roots, and malformed policies. */
  }
}
