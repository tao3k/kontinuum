// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package SubstrateIsaCapsPortCapabilitySafety {
  private import ScalarValues::*;

  part def SubstrateIsaCapsPortContractModel {
    attribute roleMask : Integer;
    attribute policyBits : Integer;
    attribute isaMask : Integer;
    attribute poolThreads : Integer;
    attribute kTileBlks : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-SICP-01'> SubstrateIsaCapsPortFailClosed {
    doc /* Tier-1 Substrate ISA capability port enforces 32-bit FNV-64 signed
           zero-policy manifest validity, rejects truncated ISA masks and
           partial multi-bit checks, and blocks rogue capability providers. */
  }
}
