;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export FanoutConcurrentPrepArenaSpecDescriptor
        FanoutConcurrentPrepArenaSpecFunflow)

(.def FanoutConcurrentPrepArenaSpecDescriptor
  model-id: 'fanout-concurrent-prep-and-arena-spec
  spec-file: "dev/proofs/quint/fanout-concurrent-prep-and-arena-spec/fanout_concurrent_prep_and_arena_spec.qnt"
  adversarial-file: "dev/proofs/quint/fanout-concurrent-prep-and-arena-spec/fanout_concurrent_prep_and_arena_spec_adversarial.qnt"
  invariants: '(invFanoutPrepBitExact
                invNoAbaStaleRetain
                invCowSnapshotIsolated
                invSlabLiveConservation
                invSpecProgressAndBlocks
                invSsmStepRingExact
                invAll))

(def FanoutConcurrentPrepArenaSpecFunflow
  (make-formal-proof-funflow
    identity: 'fanout-concurrent-prep-and-arena-spec
    scope-paths: '("models/oracles/core-oracles.ss"
                   "server/compute-plane/batch-prep.ss"
                   "server/scheduler-plane/features/speculative-cascade/spec-batch.ss"
                   "csrc/core/arena.c"
                   "csrc/core/speculative.c"
                   "csrc/core/lineage_pool.c")
    quint-spec: "dev/proofs/quint/fanout-concurrent-prep-and-arena-spec/fanout_concurrent_prep_and_arena_spec.qnt"
    quint-adversarial: "dev/proofs/quint/fanout-concurrent-prep-and-arena-spec/fanout_concurrent_prep_and_arena_spec_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/FanoutConcurrentPrepAndArenaSpecSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/arena-slab-cow-pso/harness.c"
                      "dev/proofs/cbmc/speculative-tree-rollback-c11/harness.c"
                      "dev/proofs/cbmc/lineage-pool-rwlock-pso/harness.c")))
