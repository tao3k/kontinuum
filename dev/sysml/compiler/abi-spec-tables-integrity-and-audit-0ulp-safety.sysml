// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package AbiSpecTablesIntegrityAndAudit0ulpSafety {
  private import ScalarValues::*;

  part def AbiSpecTablesContract {
    attribute flagBit : Integer;
    attribute require0Ulp : Boolean;
    attribute fastOnlySet : Boolean;
    attribute maxW : Integer;
    attribute stride : Integer;
    attribute dtypeSlot : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-COMP-ABI-01'> AbiSpecTablesIntegrityAndAudit0ulp {
    doc /* Single-source ABI spec tables enforce unique 0..31 DAG flag bits,
           strict Audit0ULP exclusion of fast-only flags, stride = maxW + 1,
           contiguous 0..7 dtype capability slots with power-of-2 block sizes,
           and load-time fail-closed integrity verification. */
  }
}
