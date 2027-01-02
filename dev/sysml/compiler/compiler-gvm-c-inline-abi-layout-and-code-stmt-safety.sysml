// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerGvmCInlineAbiLayoutAndCodeStmtSafety {
  requirement <'REQ-COMPILER-GVM-INLINE-01'> GvmCInlineAbiLayoutAndTagSafety {
    doc /* compiler/abi/gvm-c-inline.ss enforces positive power-of-two min-align, non-empty unique C11 struct fields, aligned sizeof with bounded tail-pad, and closed GVM ABI argument/return tag checking. */
  }
}
