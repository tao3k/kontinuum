;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export mmap-decoupled-ssm-pool-test)

(def mmap-decoupled-ssm-pool-test
  (test-suite "Proofs.Quint mmap-decoupled-ssm-pool descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint, Lean 4 & CBMC"
      (def mod (.get Proofs.Quint mmap-decoupled-ssm-pool))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'mmap-decoupled-ssm-pool)
      (check (.get desc spec-file)
             => "dev/proofs/quint/mmap-decoupled-ssm-pool/mmap_decoupled_ssm_pool.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/mmap-decoupled-ssm-pool/mmap_decoupled_ssm_pool_adversarial.qnt")
      (check (length (.get desc invariants)) => 8)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'mmap-decoupled-ssm-pool)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("csrc/backends/metal/metal_mmap_pool.m")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
