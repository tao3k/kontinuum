;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export FanoutPersistentWorkerPoolDescriptor
        FanoutPersistentWorkerPoolFunflow)

(.def FanoutPersistentWorkerPoolDescriptor
  model-id: 'fanout-persistent-worker-pool
  spec-file: "dev/proofs/quint/fanout-persistent-worker-pool/fanout_persistent_worker_pool.qnt"
  adversarial-file: "dev/proofs/quint/fanout-persistent-worker-pool/fanout_persistent_worker_pool_adversarial.qnt"
  invariants: '(invZeroWaveChurn
                invThreadAccounting
                invPendingBounded
                invEpochAndBitExact
                invAll))

(def FanoutPersistentWorkerPoolFunflow
  (make-formal-proof-funflow
    identity: 'fanout-persistent-worker-pool
    scope-paths: '("runtime/concurrency/features/actor-worker-pool/pool.ss"
                   "server/compute-plane/batch-prep.ss"
                   "server/scheduler-plane/features/speculative-cascade/spec-batch.ss")
    quint-spec: "dev/proofs/quint/fanout-persistent-worker-pool/fanout_persistent_worker_pool.qnt"
    quint-adversarial: "dev/proofs/quint/fanout-persistent-worker-pool/fanout_persistent_worker_pool_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/FanoutPersistentPoolAndBarrierSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/fanout-worker-pool-epoch-pso/harness.c")))
