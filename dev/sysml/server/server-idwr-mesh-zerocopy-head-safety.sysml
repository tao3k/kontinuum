// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerIdwrMeshZerocopyHeadSafety {
  requirement <'REQ-SERVER-IDWR-MESH-ZEROCOPY-HEAD-01'> ServerIdwrMeshZerocopyHeadSafety {
    doc /* server/http-plane/features/cluster-gateway/zerocopy-head-and-breath.ss eagerly materializes ZeroCopyEmbdHead., guards closed handles with acquire/release atomic ordering, validates NEON wavefront, shortlist, and spine-breathe u32vector stride bounds fail-closed, and uses unboxed fixnum/flonum hot loops. */
  }
}
