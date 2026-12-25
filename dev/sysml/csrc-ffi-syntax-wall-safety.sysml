// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CsrcFfiSyntaxWallSafety {
  requirement def FfiSyntaxWallReq {
    doc /* csrc/ffi-syntax.ss: fail-closed C header injection guard, exact 4-tuple
           fn & 5-tuple gvm-inline spec validation, zero duplicate binding symbols,
           hardware-only 37-binding cap (ADR-0204), and sealed FfiSyntaxContract. POO facade. */
  }
}
