;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export smp-persistent-worker-pool-test)

(def smp-persistent-worker-pool-test
  (test-suite "Proofs.Quint smp-persistent-worker-pool descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose ADR-0043 Quint #49, Lean & CBMC #11 scope"
      (def mod (.get Proofs.Quint smp-persistent-worker-pool))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'smp-persistent-worker-pool)
      (check (.get desc spec-file)
             => "dev/proofs/quint/smp-persistent-worker-pool/smp_persistent_worker_pool.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/smp-persistent-worker-pool/smp_persistent_worker_pool_adversarial.qnt")
      (check (length (.get desc invariants)) => 5)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'smp-persistent-worker-pool)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("server/compute-plane/worker-pool.ss")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
