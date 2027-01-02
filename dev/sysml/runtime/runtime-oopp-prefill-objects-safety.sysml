// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeOoppPrefillObjectsSafety {
  requirement def RuntimeOoppPrefillObjectsSafetyReq {
    doc /* OOPP prefill runtime enforces 64-layer disjoint hybrid masks,
           non-negative ExFold loss and fanin bounds, O(N log N) priority
           wave merge-sorting, pyramid floor invariants, and non-negative
           surprisal bypass guards. */
  }
  part def OoppPrefillObjects {
    attribute sourceModule = "runtime/oopp-prefill/objects.ss";
    attribute quintSpec = "dev/proofs/quint/runtime_oopp_prefill_objects_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/FanoutSpecCoexecAndCudaLoopedSelective.lean";
    attribute maxLayersCount = 64;
  }
}
