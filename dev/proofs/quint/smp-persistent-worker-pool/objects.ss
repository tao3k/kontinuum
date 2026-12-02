;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SmpPersistentWorkerPoolDescriptor)

(.def SmpPersistentWorkerPoolDescriptor
  model-id: 'smp-persistent-worker-pool
  spec-file: "dev/proofs/quint/smp-persistent-worker-pool/smp_persistent_worker_pool.qnt"
  adversarial-file: "dev/proofs/quint/smp-persistent-worker-pool/smp_persistent_worker_pool_adversarial.qnt"
  invariants: '(invZeroWaveChurn
                invThreadAccounting
                invPendingBounded
                invEpochAndBitExact
                invAll))
