// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeIdwrRouterOpsSafety {
  requirement def RuntimeIdwrRouterOpsSafetyReq {
    doc /* Pure-Scheme IDWR control-plane and small-vector decision ops enforce
           fail-closed profile/trigger validation, OOB Brier label rejection,
           parasitic-halt threshold bounds, and non-negative 5-lane governor clamping. */
  }
  part def IdwrRouterOps {
    attribute sourceModule = "runtime/emmu-kv/idwr-router-ops.ss";
    attribute quintSpec = "dev/proofs/quint/runtime_idwr_router_ops_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/GlobalDefstructAtomicCellAndFifoSafety.lean";
    attribute profileCount = 3;
  }
}
