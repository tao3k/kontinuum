// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerDeltaStrataIncrementalWitnessSafety {
  requirement def IncrementalWitnessRouteSafety {
    doc /* server/http-plane/features/microkernel-gateway/incremental-witness.ss enforces fail-closed
         * POST /v1/timelines/diff-snapshots route matching, 64 KiB body-size
         * DoS ceiling (413), single-pass zero-alloc snapshot reference
         * validation rejecting control chars and .. traversal, and
         * pre-serialized error payload sealing. */
  }

  part def IncrementalWitnessRoute {
    attribute sourcePath : String = "server/http-plane/features/microkernel-gateway/incremental-witness.ss";
    attribute leanProof  : String = "dev/proofs/lean/OcpMxfp4Microscaling.lean";
    attribute quintSpec  : String = "dev/proofs/quint/server_delta_strata_incremental_witness_safety_spec.qnt";
  }
}
