;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export SmpPersistentWorkerPoolDescriptor
        SmpPersistentWorkerPoolFunflow)

(.def SmpPersistentWorkerPoolDescriptor
  model-id: 'smp-persistent-worker-pool
  spec-file: "dev/proofs/quint/smp-persistent-worker-pool/smp_persistent_worker_pool.qnt"
  adversarial-file: "dev/proofs/quint/smp-persistent-worker-pool/smp_persistent_worker_pool_adversarial.qnt"
  invariants: '(invZeroWaveChurn
                invThreadAccounting
                invPendingBounded
                invEpochAndBitExact
                invAll))

(def SmpPersistentWorkerPoolFunflow
  (make-formal-proof-funflow
    identity: 'smp-persistent-worker-pool
    scope-paths: '("server/compute-plane/worker-pool.ss"
                   "server/compute-plane/batch-prep.ss"
                   "server/speculative-plane/spec-batch.ss")
    quint-spec: "dev/proofs/quint/smp-persistent-worker-pool/smp_persistent_worker_pool.qnt"
    quint-adversarial: "dev/proofs/quint/smp-persistent-worker-pool/smp_persistent_worker_pool_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/SmpPersistentPoolAndBarrierSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/smp-worker-pool-epoch-pso/harness.c")))
