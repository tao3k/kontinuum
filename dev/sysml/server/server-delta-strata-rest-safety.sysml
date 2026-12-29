// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerDeltaStrataRestSafety {
  requirement def ServerDeltaStrataRestSafetyReq {
    doc /* Delta-Strata REST control-plane adapter enforces O(1) 8-route dispatch,
           pre-interned zero-alloc error JSON responses, 413 body-size cap,
           fail-closed JSON and nonempty identifier validation, and loopback parameter guards. */
  }
  part def DeltaStrataRest {
    attribute sourceModule = "server/http-plane/features/microkernel-gateway/rest.ss";
    attribute quintSpec = "dev/proofs/quint/server_delta_strata_rest_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/ZeroShiftHoistedAndCoalescedNarrowMmaSafety.lean";
    attribute routeCount = 8;
  }
}
