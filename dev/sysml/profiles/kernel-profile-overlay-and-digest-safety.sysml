// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelProfileOverlayAndDigestSafety {
  private import ScalarValues::*;

  part def KernelProfileOverlayContract {
    attribute backendCode : Integer;
    attribute stateKind : Integer;
    attribute maxSramBytes : Integer;
    attribute bmWidth : Integer;
    attribute requireAudit0Ulp : Boolean;
    attribute specAudit0Ulp : Boolean;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-PROF-KP-01'> KernelProfileOverlayAndDigest {
    doc /* Pure immutable KernelProfile overlays enforce closed backend enums,
           bounded state-kind in [-1, 2], positive max-sram-bytes, valid staged
           kernel specs, monotonic Audit0ULP custody latch, and validated
           non-zero FNV-64 profile digests. */
  }
}
