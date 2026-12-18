// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeConcurrencyActorCoordinationSafety {
  requirement def ActorCoordinationReq {
    doc /* Single-authority CLOS-MOP actor concurrency coordinator with zero redundant
         * alias wrappers, bounded regime-aware work-stealing chunks, fail-closed worker
         * and pool admissibility, and eager POO contract sealing. */
  }
  part def ActorCoordinationComponent {
    attribute sourcePath = "runtime/concurrency/actor-coordination.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_concurrency_actor_coordination_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/PostBandwidthEpistemicConvergenceSafety.lean";
    attribute minWorkers = 1;
  }
}
