// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerDeltaStrataTimelineSafety {
  requirement def PolicyTimelineRouteLutAndPathSafety {
    doc /* server/http-plane/features/microkernel-gateway/timeline-binding.ss enforces O(1) POST route
         * dispatch, fail-closed 503 unavailable timeline guard, zero-alloc
         * non-empty required field validation, and traversal-free disk path
         * validation. */
  }

  part def PolicyTimelineRouteAdapter {
    attribute sourcePath : String = "server/http-plane/features/microkernel-gateway/timeline-binding.ss";
    attribute leanProof  : String = "dev/proofs/lean/StreamingRaceCalmSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/server_delta_strata_timeline_safety_spec.qnt";
  }
}
