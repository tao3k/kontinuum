;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export smp-persistent-worker-pool-test)

(def smp-persistent-worker-pool-test
  (test-suite "Proofs.Quint smp-persistent-worker-pool descriptor contract"
    (test-case "descriptor exposes ADR-0043 Quint Spec #49 files and 5 invariants"
      (def desc (.get (.get Proofs.Quint smp-persistent-worker-pool) descriptor))
      (check (.get desc model-id) => 'smp-persistent-worker-pool)
      (check (.get desc spec-file)
             => "dev/proofs/quint/smp-persistent-worker-pool/smp_persistent_worker_pool.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/smp-persistent-worker-pool/smp_persistent_worker_pool_adversarial.qnt")
      (check (length (.get desc invariants)) => 5)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
